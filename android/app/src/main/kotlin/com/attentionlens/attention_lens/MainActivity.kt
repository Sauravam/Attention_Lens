package com.attentionlens.attention_lens

import android.app.AppOpsManager
import android.app.NotificationManager
import android.app.usage.UsageStatsManager
import android.content.Context
import android.content.Intent
import android.os.Build
import android.provider.Settings
import androidx.core.app.NotificationCompat
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {

    private val CHANNEL = "com.attentionlens/usage_stats"
    private val TIMER_CHANNEL = "com.attentionlens/timer"

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        // ── Usage stats channel ──────────────────────────────────────────────
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            CHANNEL
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "getAppUsage" -> {
                    val startTime = call.argument<Long>("startTime") ?: 0L
                    val endTime = call.argument<Long>("endTime") ?: System.currentTimeMillis()
                    result.success(getAppUsage(startTime, endTime))
                }
                "getHourlyBuckets" -> {
                    result.success(getHourlyBuckets())
                }
                "hasUsagePermission" -> {
                    result.success(hasUsageStatsPermission())
                }
                "openUsageSettings" -> {
                    try {
                        val intent = Intent(Settings.ACTION_USAGE_ACCESS_SETTINGS)
                        intent.flags = Intent.FLAG_ACTIVITY_NEW_TASK
                        startActivity(intent)
                        result.success(null)
                    } catch (e: Exception) {
                        result.error("SETTINGS_ERROR", e.message, null)
                    }
                }
                "bringToForeground" -> {
                    try {
                        val intent = packageManager.getLaunchIntentForPackage(packageName)
                        if (intent != null) {
                            intent.flags = Intent.FLAG_ACTIVITY_NEW_TASK or
                                    Intent.FLAG_ACTIVITY_REORDER_TO_FRONT
                            startActivity(intent)
                        }
                        result.success(null)
                    } catch (e: Exception) {
                        result.error("LAUNCH_ERROR", e.message, null)
                    }
                }
                else -> result.notImplemented()
            }
        }

        // ── Timer completion channel ─────────────────────────────────────────
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            TIMER_CHANNEL
        ).setMethodCallHandler { call, result ->
            if (call.method == "showTimerDone") {
                val category = call.argument<String>("category") ?: "Focus"
                val minutes = call.argument<Int>("minutes") ?: 0
                showTimerCompletionNotification(category, minutes)
                result.success(null)
            } else {
                result.notImplemented()
            }
        }
    }

    private fun hasUsageStatsPermission(): Boolean {
        val appOps = getSystemService(Context.APP_OPS_SERVICE) as AppOpsManager
        val mode = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            appOps.unsafeCheckOpNoThrow(
                AppOpsManager.OPSTR_GET_USAGE_STATS,
                android.os.Process.myUid(),
                packageName
            )
        } else {
            @Suppress("DEPRECATION")
            appOps.checkOpNoThrow(
                AppOpsManager.OPSTR_GET_USAGE_STATS,
                android.os.Process.myUid(),
                packageName
            )
        }
        return mode == AppOpsManager.MODE_ALLOWED
    }

    private fun getAppUsage(startTime: Long, endTime: Long): List<Map<String, Any>> {
        if (!hasUsageStatsPermission()) return emptyList()
        val usm = getSystemService(Context.USAGE_STATS_SERVICE) as? UsageStatsManager
            ?: return emptyList()

        val stats = usm.queryUsageStats(
            UsageStatsManager.INTERVAL_DAILY, startTime, endTime
        ) ?: return emptyList()

        return stats
            .filter { it.totalTimeInForeground > 60000 } // at least 1 minute
            .map { stat ->
                mapOf(
                    "packageName" to stat.packageName,
                    "durationMinutes" to (stat.totalTimeInForeground / 60000).toInt(),
                    "lastTimeUsed" to stat.lastTimeUsed // real epoch-ms of last session
                )
            }
    }

    private fun getHourlyBuckets(): List<Int> {
        val buckets = MutableList(24) { 0 }
        if (!hasUsageStatsPermission()) return buckets

        val usm = getSystemService(Context.USAGE_STATS_SERVICE) as? UsageStatsManager
            ?: return buckets

        val now = System.currentTimeMillis()
        val calendar = java.util.Calendar.getInstance()
        val currentHour = calendar.get(java.util.Calendar.HOUR_OF_DAY)

        for (h in 0 until currentHour) {
            calendar.set(java.util.Calendar.HOUR_OF_DAY, h)
            calendar.set(java.util.Calendar.MINUTE, 0)
            calendar.set(java.util.Calendar.SECOND, 0)
            val start = calendar.timeInMillis
            val end = start + 3_600_000L

            val stats = usm.queryUsageStats(
                UsageStatsManager.INTERVAL_BEST, start, end
            ) ?: continue

            val total = stats.sumOf { it.totalTimeInForeground / 60000L }
            buckets[h] = total.toInt()
        }
        return buckets
    }

    private fun showTimerCompletionNotification(category: String, minutes: Int) {
        try {
            val nm = getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager
                ?: return
            // Reuse the nudge channel created by flutter_local_notifications
            val channelId = "nudge_channel"
            val notification = NotificationCompat.Builder(this, channelId)
                .setSmallIcon(android.R.drawable.ic_dialog_info)
                .setContentTitle("Focus Session Complete 🎉")
                .setContentText("Great job! You completed $minutes min of $category.")
                .setPriority(NotificationCompat.PRIORITY_HIGH)
                .setAutoCancel(true)
                .build()
            nm.notify(9001, notification)
        } catch (_: Exception) {
            // Best-effort — ignore if channel not created yet
        }
    }
}
