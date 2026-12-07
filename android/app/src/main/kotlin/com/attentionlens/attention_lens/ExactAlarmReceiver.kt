package com.attentionlens.attention_lens

import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import androidx.core.app.NotificationCompat
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale

class ExactAlarmReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        NotificationChannelsHelper.ensureAllChannels(context)

        val alarmId = intent.getIntExtra("alarm_id", 2001)
        val alarmType = intent.getStringExtra("alarm_type") ?: "coach"
        val categoryId = intent.getStringExtra("category_id") ?: ""
        val title = intent.getStringExtra("title") ?: "Attention Lens"
        val body = intent.getStringExtra("body") ?: ""
        val actionLabel = intent.getStringExtra("action_label")
        val actionCategory = intent.getStringExtra("action_category")
        val actionDuration = intent.getIntExtra("action_duration_min", 25)
        val windowKey = intent.getStringExtra("window_key")
        val dateKey = intent.getStringExtra("date_key")
            ?: SimpleDateFormat("yyyy-MM-dd", Locale.US).format(Date())

        AlarmHelper.removePendingAlarm(context, alarmId)

        val flutterPrefs = context.getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)
        if (alarmType == "payment_mode_resume") {
            PaymentModeManager.handleAutoResumeAlarm(context)
            return
        }
        if (alarmType == "protection_cooldown") {
            val nm = context.getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager
            nm?.cancel(NotificationActionReceiver.COOLDOWN_NOTIFY_ID)
            val appliedFeature = NativeSnapshotStore.applyExpiredCooldownIfNeeded(context)
            if (appliedFeature == "protection_enabled" || appliedFeature == "live_tracking") {
                val protOn = flutterPrefs.getBoolean("flutter.protection_master_enabled", true)
                val liveOn = flutterPrefs.getBoolean("flutter.notif_fg_monitor_enabled", true)
                if (!protOn || !liveOn) {
                    AttentionMonitorService.stop(context)
                }
            }
            AttentionAccessibilityService.requestReevaluate()
            if (appliedFeature == null || !flutterPrefs.getBoolean("flutter.notif_master_enabled", true)) {
                return
            }
        } else {
            if (!flutterPrefs.getBoolean("flutter.notif_master_enabled", true)) return
            if (isQuietNow(flutterPrefs)) return
            val status = PaymentModeManager.getStatus(context)
            if (status.isPaymentModeActive || RuntimeSafetyResolver.isInFinancialCooldown()) {
                return
            }
        }

        when (alarmType) {
            "pre_exhaustion" -> {
                if (!flutterPrefs.getBoolean("flutter.notif_budget_alerts", true)) return
                val firedKey = "flutter.pre_exhaustion_fired_${categoryId}_$dateKey"
                if (flutterPrefs.getBoolean(firedKey, false)) return
                flutterPrefs.edit().putBoolean(firedKey, true).apply()
            }
            "habit_prevention" -> {
                if (!flutterPrefs.getBoolean("flutter.notif_habit_prevention", true)) return
                if (!windowKey.isNullOrEmpty() &&
                    flutterPrefs.getBoolean("flutter.habit_dismissed_${dateKey}_$windowKey", false)
                ) {
                    return
                }
                val countKey = "flutter.habit_alerts_count_$dateKey"
                val count = flutterPrefs.getLong(countKey, 0L).toInt()
                if (count >= 2) return
                flutterPrefs.edit()
                    .putLong(countKey, (count + 1).toLong())
                    .putLong("flutter.last_coach_or_habit_ts_$dateKey", System.currentTimeMillis())
                    .apply()
            }
            "coach" -> {
                if (!flutterPrefs.getBoolean("flutter.notif_coach_enabled", true)) return
                val countKey = "flutter.coach_alerts_count_$dateKey"
                val count = flutterPrefs.getLong(countKey, 0L).toInt()
                if (count >= 4) return
                val lastCoord = flutterPrefs.getLong("flutter.last_coach_or_habit_ts_$dateKey", 0L)
                if (lastCoord > 0L && System.currentTimeMillis() - lastCoord < 30 * 60 * 1000L) {
                    return // Coordinated 30-min spacing with #6
                }
                flutterPrefs.edit()
                    .putLong(countKey, (count + 1).toLong())
                    .putLong("flutter.last_coach_or_habit_ts_$dateKey", System.currentTimeMillis())
                    .apply()
            }
        }

        val channelId = when (alarmType) {
            "pre_exhaustion" -> NotificationChannelsHelper.CHANNEL_PRE_EXHAUSTION
            "habit_prevention" -> NotificationChannelsHelper.CHANNEL_HABIT_PREVENTION
            else -> NotificationChannelsHelper.CHANNEL_COACH
        }

        val contentIntent = Intent(context, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP
            putExtra("deep_link_route", if (actionCategory != null) "/timer" else "/dashboard")
            if (actionCategory != null) {
                putExtra("focus_category", actionCategory)
                putExtra("focus_minutes", actionDuration)
            }
        }
        val contentPi = PendingIntent.getActivity(
            context,
            alarmId + 10000,
            contentIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )

        val builder = NotificationCompat.Builder(context, channelId)
            .setSmallIcon(R.mipmap.ic_launcher)
            .setContentTitle(title)
            .setContentText(body)
            .setStyle(NotificationCompat.BigTextStyle().bigText(body))
            .setPriority(
                if (alarmType == "coach") NotificationCompat.PRIORITY_DEFAULT
                else NotificationCompat.PRIORITY_HIGH
            )
            .setAutoCancel(true)
            .setContentIntent(contentPi)

        if (!actionLabel.isNullOrEmpty() && !actionCategory.isNullOrEmpty()) {
            val timerIntent = Intent(context, MainActivity::class.java).apply {
                flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP
                putExtra("deep_link_route", "/timer")
                putExtra("focus_category", actionCategory)
                putExtra("focus_minutes", actionDuration)
            }
            val actionPi = PendingIntent.getActivity(
                context,
                alarmId + 20000,
                timerIntent,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
            )
            builder.addAction(0, actionLabel, actionPi)
        }

        if (alarmType == "habit_prevention" && !windowKey.isNullOrEmpty()) {
            val dismissIntent = Intent(context, NotificationActionReceiver::class.java).apply {
                action = NotificationActionReceiver.ACTION_DISMISS_HABIT
                putExtra("date_key", dateKey)
                putExtra("window_key", windowKey)
            }
            val dismissPi = PendingIntent.getBroadcast(
                context,
                alarmId + 30000,
                dismissIntent,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
            )
            builder.setDeleteIntent(dismissPi)
        }

        val nm = context.getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager
            ?: return
        nm.notify(alarmId, builder.build())
    }

    private fun isQuietNow(prefs: android.content.SharedPreferences): Boolean {
        if (!prefs.getBoolean("flutter.notif_quiet_enabled", false)) return false
        val start = prefs.getString("flutter.notif_quiet_start", "22:00") ?: "22:00"
        val end = prefs.getString("flutter.notif_quiet_end", "07:00") ?: "07:00"
        val startMin = parseHhMm(start) ?: return false
        val endMin = parseHhMm(end) ?: return false
        if (startMin == endMin) return false
        val cal = java.util.Calendar.getInstance()
        val nowMin = cal.get(java.util.Calendar.HOUR_OF_DAY) * 60 + cal.get(java.util.Calendar.MINUTE)
        return if (startMin < endMin) {
            nowMin in startMin until endMin
        } else {
            nowMin >= startMin || nowMin < endMin
        }
    }

    private fun parseHhMm(value: String): Int? {
        val parts = value.split(":")
        if (parts.size != 2) return null
        val h = parts[0].toIntOrNull() ?: return null
        val m = parts[1].toIntOrNull() ?: return null
        if (h !in 0..23 || m !in 0..59) return null
        return h * 60 + m
    }
}
