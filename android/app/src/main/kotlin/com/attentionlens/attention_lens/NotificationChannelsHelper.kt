package com.attentionlens.attention_lens

import android.app.NotificationChannel
import android.app.NotificationManager
import android.content.Context
import android.os.Build

object NotificationChannelsHelper {
    const val CHANNEL_TIMER_DONE = "nudge_channel"
    const val CHANNEL_PRE_EXHAUSTION = "pre_exhaustion_alerts"
    const val CHANNEL_HABIT_PREVENTION = "habit_prevention_alerts"
    const val CHANNEL_COACH = "completion_coach_alerts"
    const val CHANNEL_MONITOR_FGS = "attention_monitor_service"
    const val CHANNEL_BUDGET_OVERRUN = "budget_overrun"

    fun ensureAllChannels(context: Context) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val nm = context.getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager
            ?: return

        val channels = listOf(
            NotificationChannel(
                CHANNEL_TIMER_DONE,
                "Focus & Nudge Alerts",
                NotificationManager.IMPORTANCE_HIGH
            ).apply {
                description = "Focus timer completion and attention nudges."
            },
            NotificationChannel(
                CHANNEL_PRE_EXHAUSTION,
                "Pre-Exhaustion Warnings",
                NotificationManager.IMPORTANCE_HIGH
            ).apply {
                description = "Alerts 5 minutes before a category budget runs out."
            },
            NotificationChannel(
                CHANNEL_HABIT_PREVENTION,
                "Habit Prevention Alerts",
                NotificationManager.IMPORTANCE_HIGH
            ).apply {
                description = "Predictive alerts before habitual distraction windows."
            },
            NotificationChannel(
                CHANNEL_COACH,
                "Completion Coach",
                NotificationManager.IMPORTANCE_DEFAULT
            ).apply {
                description = "Supportive pacing check-ins for Deep Work and Learning."
            },
            NotificationChannel(
                CHANNEL_MONITOR_FGS,
                "Active Usage Monitor",
                NotificationManager.IMPORTANCE_LOW
            ).apply {
                description = "Low-priority status notification while tracking active app burn rate."
                setShowBadge(false)
            },
            NotificationChannel(
                CHANNEL_BUDGET_OVERRUN,
                "Budget Overrun Alerts",
                NotificationManager.IMPORTANCE_HIGH
            ).apply {
                description = "High-priority alerts when a category budget is overdrawn."
                enableVibration(true)
            }
        )

        for (ch in channels) {
            nm.createNotificationChannel(ch)
        }
    }
}
