package com.attentionlens.attention_lens

import android.app.Application
import android.os.StrictMode

/**
 * Debug-only Application class enabling Android [StrictMode] thread & VM
 * policy logging alongside LeakCanary to detect leaked Closeables, Services,
 * Activities, and accidental main-thread I/O during development.
 */
class DebugApplication : Application() {
    override fun onCreate() {
        StrictMode.setThreadPolicy(
            StrictMode.ThreadPolicy.Builder()
                .detectDiskReads()
                .detectDiskWrites()
                .detectNetwork()
                .penaltyLog()
                .build()
        )
        StrictMode.setVmPolicy(
            StrictMode.VmPolicy.Builder()
                .detectLeakedClosableObjects()
                .detectLeakedRegistrationObjects()
                .detectActivityLeaks()
                .penaltyLog()
                .build()
        )
        super.onCreate()
    }
}
