package com.attentionlens.attention_lens

import android.app.NotificationManager
import android.app.PendingIntent
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.provider.Settings
import android.service.quicksettings.TileService
import androidx.core.app.NotificationCompat
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale

data class PaymentModeStatus(
    val isPaymentModeActive: Boolean,
    val protectionMode: String,
    val previousMode: String,
    val untilMs: Long,
    val usedToday: Int,
    val remainingToday: Int,
    val maxPerDay: Int = PaymentModePolicy.MAX_USES_PER_DAY,
    val capped: Boolean = false,
)

/**
 * Pure-Kotlin state & quota logic for Banking / Payment Mode (`6/day`, `<= 15 min`),
 * shared by Quick Settings Tile, Notification actions, Dashboard button, and Alarms.
 */
object PaymentModePolicy {
    const val MAX_USES_PER_DAY = 6
    const val MAX_DURATION_MINUTES = 15
    const val DEFAULT_DURATION_MINUTES = 15

    fun canActivatePaymentMode(usedToday: Int): Boolean = usedToday < MAX_USES_PER_DAY

    fun clampDurationMinutes(durationMinutes: Int?): Int? {
        if (durationMinutes == null || durationMinutes <= 0) return null
        return durationMinutes.coerceIn(1, MAX_DURATION_MINUTES)
    }

    fun isPaymentModeActiveNow(
        protectionMode: String,
        untilMs: Long,
        nowMs: Long,
    ): Boolean {
        if (ProtectionMode.normalize(protectionMode) != ProtectionMode.PAYMENT_SAFE) {
            return false
        }
        return untilMs <= 0L || nowMs < untilMs
    }
}

object PaymentModeManager {
    const val PAYMENT_RESUME_ALARM_ID = 9903
    const val PAYMENT_RESUME_NOTIFY_ID = 9904
    const val KEY_MODE = "flutter.protection_mode"
    const val KEY_PREV_MODE = "flutter.pre_payment_protection_mode"
    const val KEY_UNTIL_MS = "flutter.payment_mode_until_ms"

    private fun usedTodayKey(dateKey: String): String = "flutter.payment_mode_used_$dateKey"

    fun todayDateKey(nowMs: Long = System.currentTimeMillis()): String =
        SimpleDateFormat("yyyy-MM-dd", Locale.US).format(Date(nowMs))

    fun getStatus(context: Context, nowMs: Long = System.currentTimeMillis()): PaymentModeStatus {
        val prefs = NativeSnapshotStore.prefs(context)
        val today = todayDateKey(nowMs)
        val rawMode = ProtectionMode.normalize(prefs.getString(KEY_MODE, ProtectionMode.FULL))
        val prevMode = ProtectionMode.normalize(
            prefs.getString(
                KEY_PREV_MODE,
                if (AttentionAccessibilityService.isServiceEnabled(context)) ProtectionMode.FULL
                else ProtectionMode.BASIC,
            )
        )
        var untilMs = prefs.getLong(KEY_UNTIL_MS, 0L)
        val used = prefs.getLong(usedTodayKey(today), 0L).toInt().coerceAtLeast(0)

        var active = PaymentModePolicy.isPaymentModeActiveNow(rawMode, untilMs, nowMs)
        var effectiveMode = rawMode
        if (rawMode == ProtectionMode.PAYMENT_SAFE && untilMs > 0L && nowMs >= untilMs) {
            // Timed Payment mode expired; restore base mode cleanly (user can tap Accessibility if needed).
            effectiveMode = if (prevMode == ProtectionMode.PAYMENT_SAFE) ProtectionMode.BASIC else prevMode
            untilMs = 0L
            active = false
            prefs.edit()
                .putString(KEY_MODE, effectiveMode)
                .putLong(KEY_UNTIL_MS, 0L)
                .apply()
        }

        val rem = (PaymentModePolicy.MAX_USES_PER_DAY - used).coerceAtLeast(0)
        return PaymentModeStatus(
            isPaymentModeActive = active,
            protectionMode = effectiveMode,
            previousMode = prevMode,
            untilMs = untilMs,
            usedToday = used,
            remainingToday = rem,
            capped = rem <= 0,
        )
    }

    fun enablePaymentMode(
        context: Context,
        durationMinutes: Int? = PaymentModePolicy.DEFAULT_DURATION_MINUTES,
        source: String = "app",
    ): PaymentModeStatus {
        val nowMs = System.currentTimeMillis()
        val today = todayDateKey(nowMs)
        val prefs = NativeSnapshotStore.prefs(context)
        val currentStatus = getStatus(context, nowMs)

        if (!currentStatus.isPaymentModeActive && !PaymentModePolicy.canActivatePaymentMode(currentStatus.usedToday)) {
            return currentStatus.copy(capped = true)
        }

        val prevNonPayment = if (currentStatus.protectionMode != ProtectionMode.PAYMENT_SAFE) {
            currentStatus.protectionMode
        } else {
            currentStatus.previousMode
        }
        val clampedMins = PaymentModePolicy.clampDurationMinutes(durationMinutes)
        val untilMs = if (clampedMins != null) nowMs + clampedMins * 60_000L else 0L
        val nextUsed = if (currentStatus.isPaymentModeActive) {
            currentStatus.usedToday
        } else {
            currentStatus.usedToday + 1
        }

        prefs.edit()
            .putString(KEY_PREV_MODE, prevNonPayment)
            .putString(KEY_MODE, ProtectionMode.PAYMENT_SAFE)
            .putLong(KEY_UNTIL_MS, untilMs)
            .putLong(usedTodayKey(today), nextUsed.toLong())
            .apply()

        SingleOverlayCoordinator.dismissAll("payment_mode_enabled")
        OverlayAudioFocusCoordinator.release()
        NativeSnapshotStore.clearMissedEnforcement(context)
        AttentionAccessibilityService.requestDisableForPaymentMode()

        // Cancel any lingering budget-overrun popups immediately.
        val nm = context.getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager
        nm?.cancel(PAYMENT_RESUME_NOTIFY_ID)

        if (untilMs > 0L) {
            AlarmHelper.scheduleAlarm(
                context = context,
                alarmId = PAYMENT_RESUME_ALARM_ID,
                triggerAtMs = untilMs,
                alarmType = "payment_mode_resume",
                categoryId = "",
                title = "Back to full protection",
                body = "Your 15-min Payment mode window ended. Tap to resume full protection.",
                actionLabel = "Back to full protection",
                actionCategory = null,
                actionDurationMin = 0,
                windowKey = null,
                dateKey = today,
                persistForBoot = true,
            )
        } else {
            AlarmHelper.cancelAlarm(context, PAYMENT_RESUME_ALARM_ID)
        }

        if (!currentStatus.isPaymentModeActive) {
            NativeSnapshotStore.appendPendingProtectionEvent(
                context = context,
                feature = "payment_mode",
                fromState = prevNonPayment,
                toState = ProtectionMode.PAYMENT_SAFE,
                source = source,
                note = if (clampedMins != null) {
                    "Payment mode enabled for ${clampedMins}m ($nextUsed/${PaymentModePolicy.MAX_USES_PER_DAY} today)"
                } else {
                    "Payment mode enabled ($nextUsed/${PaymentModePolicy.MAX_USES_PER_DAY} today)"
                },
            )
        }

        AttentionMonitorService.refreshNotificationIfRunning(context)
        requestTileRefresh(context)
        AttentionAccessibilityService.requestReevaluate()

        val rem = (PaymentModePolicy.MAX_USES_PER_DAY - nextUsed).coerceAtLeast(0)
        return PaymentModeStatus(
            isPaymentModeActive = true,
            protectionMode = ProtectionMode.PAYMENT_SAFE,
            previousMode = prevNonPayment,
            untilMs = untilMs,
            usedToday = nextUsed,
            remainingToday = rem,
            capped = rem <= 0,
        )
    }

    fun disablePaymentMode(
        context: Context,
        source: String = "app",
    ): PaymentModeStatus {
        val nowMs = System.currentTimeMillis()
        val prefs = NativeSnapshotStore.prefs(context)
        val status = getStatus(context, nowMs)
        val restored = if (status.previousMode == ProtectionMode.PAYMENT_SAFE) {
            ProtectionMode.FULL
        } else {
            status.previousMode
        }

        prefs.edit()
            .putString(KEY_MODE, restored)
            .putLong(KEY_UNTIL_MS, 0L)
            .apply()

        AlarmHelper.cancelAlarm(context, PAYMENT_RESUME_ALARM_ID)
        val nm = context.getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager
        nm?.cancel(PAYMENT_RESUME_NOTIFY_ID)

        if (status.isPaymentModeActive) {
            NativeSnapshotStore.appendPendingProtectionEvent(
                context = context,
                feature = "payment_mode",
                fromState = ProtectionMode.PAYMENT_SAFE,
                toState = restored,
                source = source,
                note = "Exited Payment mode back to $restored",
            )
        }

        AttentionMonitorService.refreshNotificationIfRunning(context)
        requestTileRefresh(context)
        AttentionAccessibilityService.requestReevaluate()

        return getStatus(context, nowMs)
    }

    fun setOperatingMode(
        context: Context,
        mode: String,
        source: String = "app",
    ): PaymentModeStatus {
        val normalized = ProtectionMode.normalize(mode)
        if (normalized == ProtectionMode.PAYMENT_SAFE) {
            return enablePaymentMode(context, durationMinutes = null, source = source)
        }
        val nowMs = System.currentTimeMillis()
        val prefs = NativeSnapshotStore.prefs(context)
        val prev = ProtectionMode.normalize(prefs.getString(KEY_MODE, ProtectionMode.FULL))
        prefs.edit()
            .putString(KEY_MODE, normalized)
            .putString(KEY_PREV_MODE, normalized)
            .putLong(KEY_UNTIL_MS, 0L)
            .apply()

        AlarmHelper.cancelAlarm(context, PAYMENT_RESUME_ALARM_ID)
        val nm = context.getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager
        nm?.cancel(PAYMENT_RESUME_NOTIFY_ID)

        if (normalized == ProtectionMode.BASIC) {
            // Basic mode uses Usage Access without Accessibility Service.
            NativeSnapshotStore.clearMissedEnforcement(context)
            AttentionAccessibilityService.requestDisableForPaymentMode()
        } else {
            NativeSnapshotStore.clearMissedEnforcement(context)
        }

        if (prev != normalized) {
            NativeSnapshotStore.appendPendingProtectionEvent(
                context = context,
                feature = "protection_mode",
                fromState = prev,
                toState = normalized,
                source = source,
                note = "Operating mode switched to $normalized",
            )
        }

        AttentionMonitorService.refreshNotificationIfRunning(context)
        requestTileRefresh(context)
        AttentionAccessibilityService.requestReevaluate()
        return getStatus(context, nowMs)
    }

    fun handleAutoResumeAlarm(context: Context) {
        val restored = disablePaymentMode(context, source = "auto_resume_15m")
        NotificationChannelsHelper.ensureAllChannels(context)
        val nm = context.getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager ?: return

        val needsA11yReenable = restored.protectionMode == ProtectionMode.FULL &&
            !AttentionAccessibilityService.isServiceEnabled(context)

        val tapIntent = if (needsA11yReenable) {
            Intent(Settings.ACTION_ACCESSIBILITY_SETTINGS).apply {
                flags = Intent.FLAG_ACTIVITY_NEW_TASK
            }
        } else {
            Intent(context, MainActivity::class.java).apply {
                flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP
                putExtra("deep_link_route", "/settings/permissions-protection")
            }
        }
        val tapPi = PendingIntent.getActivity(
            context,
            PAYMENT_RESUME_NOTIFY_ID,
            tapIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )

        val bodyText = if (needsA11yReenable) {
            "Your 15-min Payment mode window ended. Tap to re-enable Accessibility Guard for full protection."
        } else {
            "Your 15-min Payment mode window ended. Attention Lens protection is active again."
        }

        val notification = NotificationCompat.Builder(
            context,
            NotificationChannelsHelper.CHANNEL_MONITOR_FGS,
        )
            .setSmallIcon(R.mipmap.ic_launcher)
            .setContentTitle("Back to full protection")
            .setContentText(bodyText)
            .setStyle(NotificationCompat.BigTextStyle().bigText(bodyText))
            .setPriority(NotificationCompat.PRIORITY_DEFAULT)
            .setAutoCancel(true)
            .setContentIntent(tapPi)
            .addAction(
                0,
                if (needsA11yReenable) "Enable Full Guard" else "Open App",
                tapPi,
            )
            .build()
        nm.notify(PAYMENT_RESUME_NOTIFY_ID, notification)
    }

    fun requestTileRefresh(context: Context) {
        try {
            TileService.requestListeningState(
                context,
                ComponentName(context, AttentionProtectionTileService::class.java),
            )
        } catch (_: Exception) {}
    }
}
