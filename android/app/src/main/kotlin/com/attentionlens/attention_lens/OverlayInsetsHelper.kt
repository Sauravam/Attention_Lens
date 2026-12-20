package com.attentionlens.attention_lens

import android.content.Context
import android.graphics.Point
import android.os.Build
import android.provider.Settings
import android.view.WindowInsets
import android.view.WindowManager
import kotlin.math.max
import kotlin.math.roundToInt

/**
 * Unified runtime display & window-inset reader for both Accessibility and
 * Fallback overlay managers (`v1.7.2`).
 *
 * Unlike v1.7, this NEVER reads `WindowInsets.Type.systemGestures()` so
 * left/right/bottom strips of the underlying enforced app are never left uncovered.
 */
object OverlayInsetsHelper {

    fun readScreenBounds(context: Context): WindowBounds {
        val wm = context.getSystemService(Context.WINDOW_SERVICE) as WindowManager
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            val b = wm.currentWindowMetrics.bounds
            WindowBounds(b.left, b.top, b.right, b.bottom)
        } else {
            val pt = Point()
            @Suppress("DEPRECATION")
            wm.defaultDisplay.getRealSize(pt)
            WindowBounds(0, 0, pt.x, pt.y)
        }
    }

    fun isGestureNavigation(context: Context): Boolean {
        val mode = try {
            Settings.Secure.getInt(context.contentResolver, "navigation_mode", -1)
        } catch (_: Exception) {
            -1
        }
        if (mode == 2) return true
        if (mode == 0 || mode == 1) return false

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            return try {
                val wm = context.getSystemService(Context.WINDOW_SERVICE) as WindowManager
                val ins = wm.currentWindowMetrics.windowInsets
                val tappable = ins.getInsetsIgnoringVisibility(WindowInsets.Type.tappableElement())
                val nav = ins.getInsetsIgnoringVisibility(WindowInsets.Type.navigationBars())
                val density = context.resources.displayMetrics.density
                tappable.bottom == 0 && tappable.left == 0 && tappable.right == 0 &&
                    nav.bottom < (40f * density).roundToInt()
            } catch (_: Exception) {
                true
            }
        }
        return false
    }

    fun readOverlayExclusionInsets(context: Context): SafeInsets {
        val wm = context.getSystemService(Context.WINDOW_SERVICE) as WindowManager
        val gestureNav = isGestureNavigation(context)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            val ins = wm.currentWindowMetrics.windowInsets
            val status = ins.getInsetsIgnoringVisibility(WindowInsets.Type.statusBars())
            val nav = ins.getInsetsIgnoringVisibility(WindowInsets.Type.navigationBars())
            val tappable = ins.getInsetsIgnoringVisibility(WindowInsets.Type.tappableElement())
            return SystemWindowSafetyGate.computeOverlayExclusionInsets(
                statusTop = status.top,
                statusLeft = status.left,
                statusRight = status.right,
                navBottom = nav.bottom,
                tappableLeft = tappable.left,
                tappableRight = tappable.right,
                tappableBottom = tappable.bottom,
                isGestureNav = gestureNav,
            )
        }
        val statusTop = readDimenPx(context, "status_bar_height")
            ?: (28f * context.resources.displayMetrics.density).roundToInt()
        val navBot = if (gestureNav) {
            0
        } else {
            readDimenPx(context, "navigation_bar_height")
                ?: (48f * context.resources.displayMetrics.density).roundToInt()
        }
        return SystemWindowSafetyGate.computeOverlayExclusionInsets(
            statusTop = statusTop,
            navBottom = navBot,
            isGestureNav = gestureNav,
        )
    }

    fun readHorizontalCutoutInset(
        context: Context,
        overlayBounds: WindowBounds,
        screenBounds: WindowBounds,
    ): Int {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            return try {
                val wm = context.getSystemService(Context.WINDOW_SERVICE) as WindowManager
                val cutout = wm.currentWindowMetrics.windowInsets.displayCutout ?: return 0
                SystemWindowSafetyGate.computeSymmetricHorizontalCutoutInset(
                    overlayBounds = overlayBounds,
                    cutoutLeftPx = cutout.safeInsetLeft,
                    cutoutRightPx = cutout.safeInsetRight,
                    screenBounds = screenBounds,
                )
            } catch (_: Exception) {
                0
            }
        }
        return 0
    }

    private fun readDimenPx(context: Context, name: String): Int? {
        return try {
            val res = context.resources
            val id = res.getIdentifier(name, "dimen", "android")
            if (id > 0) max(0, res.getDimensionPixelSize(id)) else null
        } catch (_: Exception) {
            null
        }
    }
}
