package com.attentionlens.attention_lens

import android.app.AlarmManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.os.Build
import org.json.JSONArray
import org.json.JSONObject

object AlarmHelper {
    private const val PREFS_ALARMS = "attention_lens_alarms"
    private const val KEY_PENDING_ALARMS = "pending_alarms_json"

    fun canScheduleExact(context: Context): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.S) return true
        val am = context.getSystemService(Context.ALARM_SERVICE) as? AlarmManager ?: return false
        return am.canScheduleExactAlarms()
    }

    fun scheduleAlarm(
        context: Context,
        alarmId: Int,
        triggerAtMs: Long,
        alarmType: String,
        categoryId: String,
        title: String,
        body: String,
        actionLabel: String?,
        actionCategory: String?,
        actionDurationMin: Int,
        windowKey: String?,
        dateKey: String,
        persistForBoot: Boolean = true,
    ): Boolean {
        val am = context.getSystemService(Context.ALARM_SERVICE) as? AlarmManager ?: return false

        val intent = Intent(context, ExactAlarmReceiver::class.java).apply {
            putExtra("alarm_id", alarmId)
            putExtra("alarm_type", alarmType)
            putExtra("category_id", categoryId)
            putExtra("title", title)
            putExtra("body", body)
            putExtra("action_label", actionLabel)
            putExtra("action_category", actionCategory)
            putExtra("action_duration_min", actionDurationMin)
            putExtra("window_key", windowKey)
            putExtra("date_key", dateKey)
        }

        val flags = PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        val pendingIntent = PendingIntent.getBroadcast(context, alarmId, intent, flags)

        val exact = canScheduleExact(context)
        try {
            if (exact) {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                    am.setExactAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, triggerAtMs, pendingIntent)
                } else {
                    am.setExact(AlarmManager.RTC_WAKEUP, triggerAtMs, pendingIntent)
                }
            } else {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                    am.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, triggerAtMs, pendingIntent)
                } else {
                    am.set(AlarmManager.RTC_WAKEUP, triggerAtMs, pendingIntent)
                }
            }
        } catch (_: SecurityException) {
            // Fallback to inexact if exact alarm permission was revoked mid-call
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                am.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, triggerAtMs, pendingIntent)
            } else {
                am.set(AlarmManager.RTC_WAKEUP, triggerAtMs, pendingIntent)
            }
        }

        if (persistForBoot) {
            savePendingAlarm(
                context,
                JSONObject().apply {
                    put("alarm_id", alarmId)
                    put("trigger_at_ms", triggerAtMs)
                    put("alarm_type", alarmType)
                    put("category_id", categoryId)
                    put("title", title)
                    put("body", body)
                    put("action_label", actionLabel ?: "")
                    put("action_category", actionCategory ?: "")
                    put("action_duration_min", actionDurationMin)
                    put("window_key", windowKey ?: "")
                    put("date_key", dateKey)
                }
            )
        }
        return exact
    }

    fun cancelAlarm(context: Context, alarmId: Int) {
        val am = context.getSystemService(Context.ALARM_SERVICE) as? AlarmManager ?: return
        val intent = Intent(context, ExactAlarmReceiver::class.java)
        val flags = PendingIntent.FLAG_NO_CREATE or PendingIntent.FLAG_IMMUTABLE
        val pi = PendingIntent.getBroadcast(context, alarmId, intent, flags)
        if (pi != null) {
            am.cancel(pi)
            pi.cancel()
        }
        removePendingAlarm(context, alarmId)
    }

    fun rescheduleAllFromPrefs(context: Context) {
        val prefs = context.getSharedPreferences(PREFS_ALARMS, Context.MODE_PRIVATE)
        val raw = prefs.getString(KEY_PENDING_ALARMS, null) ?: return
        val now = System.currentTimeMillis()
        try {
            val arr = JSONArray(raw)
            val kept = JSONArray()
            for (i in 0 until arr.length()) {
                val obj = arr.getJSONObject(i)
                val triggerAt = obj.optLong("trigger_at_ms", 0L)
                if (triggerAt <= now) continue
                scheduleAlarm(
                    context = context,
                    alarmId = obj.getInt("alarm_id"),
                    triggerAtMs = triggerAt,
                    alarmType = obj.getString("alarm_type"),
                    categoryId = obj.optString("category_id", ""),
                    title = obj.getString("title"),
                    body = obj.getString("body"),
                    actionLabel = obj.optString("action_label").ifEmpty { null },
                    actionCategory = obj.optString("action_category").ifEmpty { null },
                    actionDurationMin = obj.optInt("action_duration_min", 25),
                    windowKey = obj.optString("window_key").ifEmpty { null },
                    dateKey = obj.optString("date_key", ""),
                    persistForBoot = false,
                )
                kept.put(obj)
            }
            prefs.edit().putString(KEY_PENDING_ALARMS, kept.toString()).apply()
        } catch (_: Exception) {
            // Ignore corrupted state
        }
    }

    fun removePendingAlarm(context: Context, alarmId: Int) {
        val prefs = context.getSharedPreferences(PREFS_ALARMS, Context.MODE_PRIVATE)
        val raw = prefs.getString(KEY_PENDING_ALARMS, null) ?: return
        try {
            val arr = JSONArray(raw)
            val kept = JSONArray()
            for (i in 0 until arr.length()) {
                val obj = arr.getJSONObject(i)
                if (obj.optInt("alarm_id", -1) != alarmId) {
                    kept.put(obj)
                }
            }
            prefs.edit().putString(KEY_PENDING_ALARMS, kept.toString()).apply()
        } catch (_: Exception) {}
    }

    private fun savePendingAlarm(context: Context, newObj: JSONObject) {
        val prefs = context.getSharedPreferences(PREFS_ALARMS, Context.MODE_PRIVATE)
        val raw = prefs.getString(KEY_PENDING_ALARMS, null)
        val targetId = newObj.getInt("alarm_id")
        val targetType = newObj.optString("alarm_type", "")
        val targetCat = newObj.optString("category_id", "")
        val kept = JSONArray()
        try {
            if (raw != null) {
                val arr = JSONArray(raw)
                val now = System.currentTimeMillis()
                for (i in 0 until arr.length()) {
                    val obj = arr.getJSONObject(i)
                    val sameId = obj.optInt("alarm_id", -1) == targetId
                    val samePreExhaustionCat = targetType == "pre_exhaustion" &&
                        obj.optString("alarm_type", "") == "pre_exhaustion" &&
                        obj.optString("category_id", "") == targetCat
                    if (!sameId &&
                        !samePreExhaustionCat &&
                        obj.optLong("trigger_at_ms", 0L) > now
                    ) {
                        kept.put(obj)
                    }
                }
            }
        } catch (_: Exception) {}
        kept.put(newObj)
        prefs.edit().putString(KEY_PENDING_ALARMS, kept.toString()).apply()
    }
}
