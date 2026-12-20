package com.attentionlens.attention_lens

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.ApplicationInfo
import android.util.Log
import androidx.core.content.ContextCompat
import org.json.JSONArray
import org.json.JSONObject
import java.io.File

/**
 * Debug-build-only broadcast receiver (`com.attentionlens.attention_lens.DEBUG_DUMP_STATE`)
 * that dumps the active native snapshot, permission/service health, and recent `AttentionLensGate`
 * ring buffer to logcat + `files/overlay_doctor_dump.json` for fast hardware verification.
 */
object DebugStateDumpReceiver {
    const val ACTION_DUMP_STATE = "com.attentionlens.attention_lens.DEBUG_DUMP_STATE"
    private const val DUMP_FILE_NAME = "overlay_doctor_dump.json"

    @Volatile
    private var registered = false

    fun isDebuggableBuild(context: Context): Boolean {
        return (context.applicationInfo.flags and ApplicationInfo.FLAG_DEBUGGABLE) != 0
    }

    @Synchronized
    fun ensureRegistered(context: Context) {
        if (registered || !isDebuggableBuild(context)) return
        val appCtx = context.applicationContext
        val receiver = object : BroadcastReceiver() {
            override fun onReceive(ctx: Context?, intent: Intent?) {
                if (ctx == null || intent?.action != ACTION_DUMP_STATE) return
                val payload = buildDiagnosticJson(ctx, redactPackages = false)
                try {
                    File(ctx.filesDir, DUMP_FILE_NAME).writeText(payload.toString(2))
                } catch (_: Throwable) {}
                val text = payload.toString()
                try {
                    // Chunk long logcat output safely under Android's 4KB line cap.
                    var idx = 0
                    while (idx < text.length) {
                        val end = (idx + 3500).coerceAtMost(text.length)
                        Log.i(DecisionTraceRecorder.TAG, "DEBUG_DUMP[${idx / 3500}]: ${text.substring(idx, end)}")
                        idx = end
                    }
                } catch (_: Throwable) {}
            }
        }
        try {
            ContextCompat.registerReceiver(
                appCtx,
                receiver,
                IntentFilter(ACTION_DUMP_STATE),
                ContextCompat.RECEIVER_EXPORTED,
            )
            registered = true
        } catch (_: Throwable) {}
    }

    fun buildDiagnosticJson(context: Context, redactPackages: Boolean): JSONObject {
        val nowMs = System.currentTimeMillis()
        val p = NativeSnapshotStore.prefs(context)
        val rawSnapshot = p.getString("flutter.native_enforcement_snapshot_v1", null)
        val snapshotMeta = NativeSnapshotStore.loadEffectiveSnapshotWithMeta(context, nowMs)
        val snap = snapshotMeta.snapshot
        val payStatus = PaymentModeManager.getStatus(context, nowMs)
        val (pausesUsed, pauseUntilMs) = BlockOverlayManager.getPauseState(context)
        val entries = DecisionTraceRecorder.getRecentEntries(context, 50)

        val traceArr = JSONArray()
        for (e in entries) {
            val obj = e.toJson()
            if (redactPackages) {
                obj.remove("windowSummary")
            }
            traceArr.put(obj)
        }

        val spentObj = JSONObject()
        val limitObj = JSONObject()
        val pctObj = JSONObject()
        val engine = AttentionAccessibilityService.instance?.getEngineForDiagnostics()
        val acc = engine?.spendAccumulator ?: LiveSpendAccumulator().also {
            NativeSnapshotStore.restorePersistedLiveSeconds(context, it, nowMs)
            it.reconcileSyncedMinutes(NativeSnapshotStore.todayDateKey(nowMs), snap.syncedSpentMinutes)
        }
        val today = NativeSnapshotStore.todayDateKey(nowMs)
        for (cat in listOf("social", "entertainment", "utility", "deep_work", "learning")) {
            val sMin = acc.effectiveMinutesFor(today, cat)
            val sSec = acc.effectiveSecondsFor(today, cat)
            val bMin = snap.budgetsMinutes[cat]
            spentObj.put(cat, JSONObject().apply {
                put("spentMinutes", sMin)
                put("spentSeconds", sSec)
                put("budgetMinutes", bMin ?: JSONObject.NULL)
                put("percentUsed", if (bMin != null && bMin > 0) (sMin * 100) / bMin else if (bMin == 0 && sSec > 0) 999 else 0)
            })
            if (bMin != null) {
                limitObj.put(cat, bMin)
                pctObj.put(cat, if (bMin > 0) (sMin * 100) / bMin else if (sSec > 0) 999 else 0)
            }
        }

        return JSONObject().apply {
            put("generatedAtMs", nowMs)
            put("todayDate", today)
            put("mode", payStatus.protectionMode)
            put("isPaymentModeActive", payStatus.isPaymentModeActive)
            put("paymentUntilMs", payStatus.untilMs)
            put("pauseUntilMs", pauseUntilMs)
            put("pausesUsedToday", pausesUsed)
            put("accessibilityEnabled", AttentionAccessibilityService.isServiceEnabled(context))
            put("accessibilityServiceConnected", AttentionAccessibilityService.instance != null)
            put("monitorServiceRunning", AttentionMonitorService.isRunning)
            put("lastHeartbeatMs", NativeSnapshotStore.getLastHeartbeatMs(context))
            put("snapshotPresent", rawSnapshot != null)
            put("snapshotDate", snapshotMeta.rawSnapshotDate ?: JSONObject.NULL)
            put("snapshotAgeMs", snapshotMeta.snapshotAgeMs)
            put("snapshotStale", snapshotMeta.isStale)
            put("budgetSource", snap.effectiveBudgetSource)
            put("protectionEnabled", snap.protectionEnabled)
            put("contentDetectionEnabled", snap.contentDetectionEnabled)
            put("liveTrackingEnabled", snap.liveTrackingEnabled)
            put("anyOverlayShowing", SingleOverlayCoordinator.isAnyOverlayShowing())
            put("overlayOwner", SingleOverlayCoordinator.currentOwner().name)
            put("lastSafetyGateReason", AttentionAccessibilityService.lastSafetyGateReason ?: JSONObject.NULL)
            put("categoryProgress", spentObj)
            put("traceCount", entries.size)
            put("recentDecisions", traceArr)
        }
    }
}
