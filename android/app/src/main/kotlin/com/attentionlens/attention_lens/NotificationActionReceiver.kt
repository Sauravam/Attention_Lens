package com.attentionlens.attention_lens

import android.app.NotificationManager
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent

class NotificationActionReceiver : BroadcastReceiver() {
    companion object {
        const val ACTION_DISMISS_HABIT = "com.attentionlens.attention_lens.DISMISS_HABIT"
        const val ACTION_CANCEL_COOLDOWN = "com.attentionlens.attention_lens.CANCEL_PROTECTION_COOLDOWN"
        const val ACTION_TOGGLE_PAYMENT_MODE = "com.attentionlens.attention_lens.TOGGLE_PAYMENT_MODE"
        const val ACTION_QUICK_PAUSE_5M = "com.attentionlens.attention_lens.QUICK_PAUSE_5M"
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
            ACTION_TOGGLE_PAYMENT_MODE -> {
                val status = PaymentModeManager.getStatus(context)
                if (status.isPaymentModeActive) {
                    val restored = PaymentModeManager.disablePaymentMode(
                        context = context,
                        source = "notification_action",
                    )
                    if (restored.protectionMode == ProtectionMode.FULL &&
                        !AttentionAccessibilityService.isServiceEnabled(context)
                    ) {
                        try {
                            context.startActivity(
                                Intent(android.provider.Settings.ACTION_ACCESSIBILITY_SETTINGS).apply {
                                    flags = Intent.FLAG_ACTIVITY_NEW_TASK
                                }
                            )
                        } catch (_: Exception) {}
                    }
                } else {
                    PaymentModeManager.enablePaymentMode(
                        context = context,
                        durationMinutes = PaymentModePolicy.DEFAULT_DURATION_MINUTES,
                        source = "notification_action",
                    )
                }
            }
            ACTION_QUICK_PAUSE_5M -> {
                SingleOverlayCoordinator.dismissAll("notification_pause_5m")
                NativeSnapshotStore.activate5MinPause(
                    context = context,
                    categoryId = "all",
                    packageId = "notification",
                    overspendMinutes = 0,
                )
                AttentionAccessibilityService.requestReevaluate()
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
