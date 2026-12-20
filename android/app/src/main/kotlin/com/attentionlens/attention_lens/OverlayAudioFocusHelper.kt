package com.attentionlens.attention_lens

import android.content.Context
import android.media.AudioAttributes
import android.media.AudioFocusRequest
import android.media.AudioManager
import android.os.Build

/**
 * Abstracts Android [AudioManager] transient focus acquisition/abandonment so
 * both hardware runtime and JVM/Robolectric unit tests can assert that audio
 * focus is requested on overlay display and released on every removal path.
 */
interface AudioFocusBackend {
    fun requestTransientFocus(): Boolean
    fun abandonFocus()
}

class AndroidAudioFocusBackend(context: Context) : AudioFocusBackend {
    private val appContext = context.applicationContext
    private val audioManager =
        appContext.getSystemService(Context.AUDIO_SERVICE) as? AudioManager
    private val focusChangeListener = AudioManager.OnAudioFocusChangeListener { _ -> }
    private var activeRequest: AudioFocusRequest? = null

    override fun requestTransientFocus(): Boolean {
        val am = audioManager ?: return false
        return try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                val attrs = AudioAttributes.Builder()
                    .setUsage(AudioAttributes.USAGE_ASSISTANCE_ACCESSIBILITY)
                    .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH)
                    .build()
                val req = AudioFocusRequest.Builder(AudioManager.AUDIOFOCUS_GAIN_TRANSIENT)
                    .setAudioAttributes(attrs)
                    .setAcceptsDelayedFocusGain(false)
                    .setWillPauseWhenDucked(true)
                    .setOnAudioFocusChangeListener(focusChangeListener)
                    .build()
                activeRequest = req
                val res = am.requestAudioFocus(req)
                res == AudioManager.AUDIOFOCUS_REQUEST_GRANTED
            } else {
                @Suppress("DEPRECATION")
                val res = am.requestAudioFocus(
                    focusChangeListener,
                    AudioManager.STREAM_MUSIC,
                    AudioManager.AUDIOFOCUS_GAIN_TRANSIENT,
                )
                res == AudioManager.AUDIOFOCUS_REQUEST_GRANTED
            }
        } catch (_: Throwable) {
            false
        }
    }

    override fun abandonFocus() {
        val am = audioManager ?: return
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                activeRequest?.let { req ->
                    am.abandonAudioFocusRequest(req)
                }
                activeRequest = null
            } else {
                @Suppress("DEPRECATION")
                am.abandonAudioFocus(focusChangeListener)
            }
        } catch (_: Throwable) {
            activeRequest = null
        }
    }
}

/**
 * Coordinates transient audio focus while an overdrawn overlay is visible.
 * Guarantees focus is requested at most once across managers and abandoned
 * cleanly whenever zero overlays remain, on screen-off, `onUnbind`, or `onDestroy`.
 */
object OverlayAudioFocusCoordinator {
    private val lock = Any()

    @Volatile
    private var focusRequested: Boolean = false

    @Volatile
    private var lastBoundBackend: AudioFocusBackend? = null

    fun acquireIfEnabled(backend: AudioFocusBackend, enabled: Boolean) {
        if (!enabled) {
            release(backend)
            return
        }
        synchronized(lock) {
            lastBoundBackend = backend
            if (focusRequested) return
            backend.requestTransientFocus()
            // Track request attempt even if delayed/declined so abandon always pairs cleanly.
            focusRequested = true
        }
    }

    fun release(backend: AudioFocusBackend? = null) {
        synchronized(lock) {
            val target = backend ?: lastBoundBackend
            if (!focusRequested && target == null) return
            val hadFocus = focusRequested
            focusRequested = false
            if (hadFocus && target != null) {
                target.abandonFocus()
            }
        }
    }

    fun isHoldingFocus(): Boolean = focusRequested
}
