package com.attentionlens.attention_lens

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent

class BootRescheduleReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val action = intent.action ?: return
        if (action == Intent.ACTION_BOOT_COMPLETED ||
            action == Intent.ACTION_MY_PACKAGE_REPLACED ||
            action == Intent.ACTION_TIME_CHANGED ||
            action == Intent.ACTION_TIMEZONE_CHANGED ||
            action == Intent.ACTION_DATE_CHANGED
        ) {
            NotificationChannelsHelper.ensureAllChannels(context)
            NativeSnapshotStore.migrateUpgradeIfNeeded(context)
            NativeSnapshotStore.applyExpiredCooldownIfNeeded(context)
            if (action == Intent.ACTION_DATE_CHANGED) {
                NativeSnapshotStore.prefs(context).edit()
                    .putBoolean("flutter.native_snapshot_resync_needed", true)
                    .apply()
            }
            AlarmHelper.rescheduleAllFromPrefs(context)

            val flutterPrefs = context.getSharedPreferences(
                "FlutterSharedPreferences",
                Context.MODE_PRIVATE
            )
            PaymentModeManager.getStatus(context)
            val protectionEnabled = flutterPrefs.getBoolean("flutter.protection_master_enabled", true)
            if (protectionEnabled && flutterPrefs.getBoolean("flutter.notif_fg_monitor_enabled", true)) {
                AttentionMonitorService.startSafely(context)
            }
            PaymentModeManager.requestTileRefresh(context)
            AttentionAccessibilityService.requestReevaluate()
        }
    }
}
