package com.attentionlens.attention_lens

import android.app.NotificationManager
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent

class NotificationActionReceiver : BroadcastReceiver() {
    companion object {
        const val ACTION_DISMISS_HABIT = "com.attentionlens.attention_lens.DISMISS_HABIT"
        const val ACTION_CANCEL_COOLDOWN = "com.attentionlens.attention_lens.CANCEL_PROTECTION_COOLDOWN"
        const val COOLDOWN_ALARM_ID = 9901
        const val COOLDOWN_NOTIFY_ID = 9902
    }

    override fun onReceive(context: Context, intent: Intent) {
        when (intent.action) {
            ACTION_DISMISS_HABIT -> {
                val dateKey = intent.getStringExtra("date_key") ?: return
                val windowKey = intent.getStringExtra("window_key") ?: return
                val flutterPrefs = context.getSharedPreferences(
                    "FlutterSharedPreferences",
                    Context.MODE_PRIVATE
                )
                flutterPrefs.edit()
                    .putBoolean("flutter.habit_dismissed_${dateKey}_$windowKey", true)
                    .apply()
            }
            ACTION_CANCEL_COOLDOWN -> {
                val flutterPrefs = context.getSharedPreferences(
                    "FlutterSharedPreferences",
                    Context.MODE_PRIVATE
                )
                val target = flutterPrefs.getString(
                    "flutter.protection_cooldown_target_feature",
                    null
                ) ?: "protection_enabled"
                flutterPrefs.edit()
                    .remove("flutter.protection_cooldown_target_feature")
                    .remove("flutter.protection_cooldown_until_ms")
                    .apply()
                AlarmHelper.cancelAlarm(context, COOLDOWN_ALARM_ID)
                val nm = context.getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager
                nm?.cancel(COOLDOWN_NOTIFY_ID)
                NativeSnapshotStore.appendPendingProtectionEvent(
                    context = context,
                    feature = target,
                    fromState = "pending_off",
                    toState = "on",
                    source = "cooldown_cancelled",
                    note = "Cancelled from notification",
                )
                AttentionAccessibilityService.requestReevaluate()
            }
        }
    }
}
