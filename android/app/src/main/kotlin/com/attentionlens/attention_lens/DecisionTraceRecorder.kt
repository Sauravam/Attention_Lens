package com.attentionlens.attention_lens

import android.content.Context
import android.util.Log
import org.json.JSONArray
import org.json.JSONObject
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import java.util.concurrent.Executors

object GateReasonCode {
    const val SHOWN = "SHOWN"
    const val CATEGORY_NOT_OVERDRAWN = "CATEGORY_NOT_OVERDRAWN"
    const val UNKNOWN_PACKAGE = "UNKNOWN_PACKAGE"
    const val ALLOWED_APP = "ALLOWED_APP"
    const val NEVER_BLOCK = "NEVER_BLOCK"
    const val FINANCIAL_APP = "FINANCIAL_APP"
    const val PAUSED = "PAUSED"
    const val MODE_MINIMAL = "MODE_MINIMAL"
    const val PROTECTION_FLAG_OFF = "PROTECTION_FLAG_OFF"
    const val SNAPSHOT_STALE = "SNAPSHOT_STALE"
    const val SNAPSHOT_MISSING = "SNAPSHOT_MISSING"
    const val SERVICE_NOT_CONNECTED = "SERVICE_NOT_CONNECTED"
    const val NO_OVERLAY_PERMISSION = "NO_OVERLAY_PERMISSION"
    const val SYSTEM_WINDOW_ON_TOP = "SYSTEM_WINDOW_ON_TOP"
    const val GATE_VERIFY_FAILED = "GATE_VERIFY_FAILED"
    const val RATE_LIMITED = "RATE_LIMITED"
    const val ALREADY_CONSUMED = "ALREADY_CONSUMED"
    const val ADDVIEW_FAILED = "ADDVIEW_FAILED"
    const val CONTENT_PENDING = "CONTENT_PENDING"
    const val SCREEN_OFF_OR_LOCKED = "SCREEN_OFF_OR_LOCKED"
}

data class DecisionTraceEntry(
    val timestampMs: Long,
    val timestampLocal: String,
    val source: String,
    val mode: String,
    val featureFlags: Map<String, Boolean>,
    val snapshotDate: String,
    val snapshotAgeMs: Long,
    val budgetSource: String,
    val foregroundPackage: String?,
    val foregroundSource: String,
    val resolvedCategory: String?,
    val categorySource: String,
    val spentVsLimit: Map<String, String>,
    val allowedMatch: Boolean,
    val neverBlockMatch: Boolean,
    val financialMatch: Boolean,
    val pauseActive: Boolean,
    val pauseUntilMs: Long,
    val paymentModeActive: Boolean,
    val paymentUntilMs: Long,
    val windowSummary: List<String>,
    val overlayMechanism: String,
    val outcome: String,
    val reasonCode: String,
    val detail: String,
) {
    fun toJson(): JSONObject = JSONObject().apply {
        put("timestampMs", timestampMs)
        put("timestampLocal", timestampLocal)
        put("source", source)
        put("mode", mode)
        put("featureFlags", JSONObject().apply {
            for ((k, v) in featureFlags) put(k, v)
        })
        put("snapshotDate", snapshotDate)
        put("snapshotAgeMs", snapshotAgeMs)
        put("budgetSource", budgetSource)
        put("foregroundPackage", foregroundPackage ?: JSONObject.NULL)
        put("foregroundSource", foregroundSource)
        put("resolvedCategory", resolvedCategory ?: JSONObject.NULL)
        put("categorySource", categorySource)
        put("spentVsLimit", JSONObject().apply {
            for ((k, v) in spentVsLimit) put(k, v)
        })
        put("allowedMatch", allowedMatch)
        put("neverBlockMatch", neverBlockMatch)
        put("financialMatch", financialMatch)
        put("pauseActive", pauseActive)
        put("pauseUntilMs", pauseUntilMs)
        put("paymentModeActive", paymentModeActive)
        put("paymentUntilMs", paymentUntilMs)
        put("windowSummary", JSONArray().apply {
            for (w in windowSummary) put(w)
        })
        put("overlayMechanism", overlayMechanism)
        put("outcome", outcome)
        put("reasonCode", reasonCode)
        put("detail", detail)
    }

    fun toMap(): Map<String, Any?> = mapOf(
        "timestampMs" to timestampMs,
        "timestampLocal" to timestampLocal,
        "source" to source,
        "mode" to mode,
        "featureFlags" to featureFlags,
        "snapshotDate" to snapshotDate,
        "snapshotAgeMs" to snapshotAgeMs,
        "budgetSource" to budgetSource,
        "foregroundPackage" to foregroundPackage,
        "foregroundSource" to foregroundSource,
        "resolvedCategory" to resolvedCategory,
        "categorySource" to categorySource,
        "spentVsLimit" to spentVsLimit,
        "allowedMatch" to allowedMatch,
        "neverBlockMatch" to neverBlockMatch,
        "financialMatch" to financialMatch,
        "pauseActive" to pauseActive,
        "pauseUntilMs" to pauseUntilMs,
        "paymentModeActive" to paymentModeActive,
        "paymentUntilMs" to paymentUntilMs,
        "windowSummary" to windowSummary,
        "overlayMechanism" to overlayMechanism,
        "outcome" to outcome,
        "reasonCode" to reasonCode,
        "detail" to detail,
    )

    companion object {
        fun fromJson(obj: JSONObject): DecisionTraceEntry {
            val flagsMap = linkedMapOf<String, Boolean>()
            obj.optJSONObject("featureFlags")?.let { f ->
                for (k in f.keys()) flagsMap[k] = f.optBoolean(k, false)
            }
            val spentMap = linkedMapOf<String, String>()
            obj.optJSONObject("spentVsLimit")?.let { s ->
                for (k in s.keys()) spentMap[k] = s.optString(k, "")
            }
            val windowsList = mutableListOf<String>()
            obj.optJSONArray("windowSummary")?.let { arr ->
                for (i in 0 until arr.length()) windowsList.add(arr.optString(i, ""))
            }
            val rawFg = obj.opt("foregroundPackage")
            val fg = if (rawFg == null || rawFg == JSONObject.NULL) null else rawFg.toString()
            val rawCat = obj.opt("resolvedCategory")
            val cat = if (rawCat == null || rawCat == JSONObject.NULL) null else rawCat.toString()

            return DecisionTraceEntry(
                timestampMs = obj.optLong("timestampMs", 0L),
                timestampLocal = obj.optString("timestampLocal", ""),
                source = obj.optString("source", ""),
                mode = obj.optString("mode", ""),
                featureFlags = flagsMap,
                snapshotDate = obj.optString("snapshotDate", ""),
                snapshotAgeMs = obj.optLong("snapshotAgeMs", -1L),
                budgetSource = obj.optString("budgetSource", ""),
                foregroundPackage = fg,
                foregroundSource = obj.optString("foregroundSource", ""),
                resolvedCategory = cat,
                categorySource = obj.optString("categorySource", ""),
                spentVsLimit = spentMap,
                allowedMatch = obj.optBoolean("allowedMatch", false),
                neverBlockMatch = obj.optBoolean("neverBlockMatch", false),
                financialMatch = obj.optBoolean("financialMatch", false),
                pauseActive = obj.optBoolean("pauseActive", false),
                pauseUntilMs = obj.optLong("pauseUntilMs", 0L),
                paymentModeActive = obj.optBoolean("paymentModeActive", false),
                paymentUntilMs = obj.optLong("paymentUntilMs", 0L),
                windowSummary = windowsList,
                overlayMechanism = obj.optString("overlayMechanism", "NONE"),
                outcome = obj.optString("outcome", "NOT_SHOWN"),
                reasonCode = obj.optString("reasonCode", ""),
                detail = obj.optString("detail", ""),
            )
        }
    }
}

/**
 * Thread-safe decision trace logger and persisted 200-entry ring buffer for
 * tag `AttentionLensGate`.
 */
object DecisionTraceRecorder {
    const val TAG = "AttentionLensGate"
    const val MAX_ENTRIES = 200
    private const val TRACE_PREFS = "attention_lens_gate_trace"
    private const val KEY_RING_BUFFER = "ring_buffer_v1"
    private const val KEY_LAST_DECISION = "last_decision_v1"
    private const val PERIODIC_TRACE_MS = 5_000L

    private val lock = Any()
    private val entries = ArrayDeque<DecisionTraceEntry>(MAX_ENTRIES)
    @Volatile
    private var loadedFromDisk = false
    private val lastSigBySource = mutableMapOf<String, String>()
    private val lastLoggedAtBySource = mutableMapOf<String, Long>()
    private val persistExecutor = Executors.newSingleThreadExecutor()

    private fun safeLog(isWarn: Boolean, msg: String) {
        try {
            if (isWarn) Log.w(TAG, msg) else Log.i(TAG, msg)
        } catch (_: Throwable) {
            // Ignored when running inside pure JVM unit tests.
        }
    }

    private fun formatTimeLocal(nowMs: Long): String {
        val sdf = SimpleDateFormat("yyyy-MM-dd HH:mm:ss.SSS", Locale.US)
        return sdf.format(Date(nowMs))
    }

    fun summarizeWindows(windows: List<LiveWindowInfo>): List<String> {
        if (windows.isEmpty()) return emptyList()
        return windows.take(18).map { w ->
            val typeStr = when (w.type) {
                LiveWindowInfo.TYPE_APPLICATION -> "APP(1)"
                LiveWindowInfo.TYPE_INPUT_METHOD -> "IME(2)"
                LiveWindowInfo.TYPE_SYSTEM -> "SYS(3)"
                LiveWindowInfo.TYPE_ACCESSIBILITY_OVERLAY -> "A11Y_OVL(4)"
                LiveWindowInfo.TYPE_SPLIT_SCREEN_DIVIDER -> "SPLIT(5)"
                LiveWindowInfo.TYPE_MAGNIFICATION_OVERLAY -> "MAG(6)"
                else -> "T(${w.type})"
            }
            val f = if (w.isFocused) 1 else 0
            val a = if (w.isActive) 1 else 0
            val t = w.title.replace("\n", " ").take(36)
            "${w.packageId}|$typeStr|l=${w.layer}|f=$f|a=$a|[${w.left},${w.top},${w.right},${w.bottom}]|'$t'"
        }
    }

    fun buildSpentVsLimitSummary(
        snapshot: EnforcementSnapshot,
        accumulator: LiveSpendAccumulator,
        todayDate: String,
    ): Map<String, String> {
        val out = linkedMapOf<String, String>()
        val cats = OverdrawnDecisionEngine.overdrawnEnforcedCategories + setOf("deep_work", "learning")
        for (cat in cats) {
            val budgetMin = snapshot.budgetsMinutes[cat]
            val spentMin = accumulator.effectiveMinutesFor(todayDate, cat)
            val spentSec = accumulator.effectiveSecondsFor(todayDate, cat)
            val limitStr = if (budgetMin != null) "${budgetMin}m(${budgetMin * 60L}s)" else "unset"
            out[cat] = "${spentMin}m(${spentSec}s)/$limitStr"
        }
        return out
    }

    fun mapBlockReasonToCode(
        blockReason: String?,
        defaultIfEmpty: String = GateReasonCode.CATEGORY_NOT_OVERDRAWN,
    ): String {
        val r = blockReason?.trim().orEmpty()
        if (r.isEmpty()) return defaultIfEmpty
        return when {
            r == "screen_off" || r == "keyguard_locked" -> GateReasonCode.SCREEN_OFF_OR_LOCKED
            r == "payment_mode_active" || r == "payment_mode" -> GateReasonCode.MODE_MINIMAL
            r == "financial_cooldown_10s" ||
                r.startsWith("financial_app") ||
                r.startsWith("protected_app_on_top:financial") ||
                r.startsWith("browser_auth_or_payment_surface") -> GateReasonCode.FINANCIAL_APP
            r == "protection_disabled" -> GateReasonCode.PROTECTION_FLAG_OFF
            r == "paused_5m" -> GateReasonCode.PAUSED
            r == "all_visible_apps_allowed" || r.startsWith("protected_app_on_top:allowed") ->
                GateReasonCode.ALLOWED_APP
            r == "only_core_system_windows" || r.startsWith("protected_app_on_top:never_block") ->
                GateReasonCode.NEVER_BLOCK
            r == "content_category_pending" -> GateReasonCode.CONTENT_PENDING
            r == "unknown_package_category" -> GateReasonCode.UNKNOWN_PACKAGE
            r == "within_budget_or_uncategorized" || r.startsWith("within_budget") ->
                GateReasonCode.CATEGORY_NOT_OVERDRAWN
            r == "stale_gate_timeout" || r == "verify_inactive" -> GateReasonCode.GATE_VERIFY_FAILED
            r == "no_live_windows" ||
                r == "ime_focused" ||
                r == "split_divider_active" ||
                r == "sensitive_password_or_otp_field" ||
                r == "self_oauth_grace" ||
                r == "self_partial_split_screen" ||
                r.startsWith("other_accessibility_overlay") ||
                r.startsWith("system_window_blocking") ||
                r.startsWith("blocking_system_window") ||
                r.startsWith("protected_app_on_top") -> GateReasonCode.SYSTEM_WINDOW_ON_TOP
            else -> defaultIfEmpty
        }
    }

    fun ensureLoaded(context: Context) {
        if (loadedFromDisk) return
        synchronized(lock) {
            if (loadedFromDisk) return
            loadedFromDisk = true
            try {
                val p = context.applicationContext.getSharedPreferences(TRACE_PREFS, Context.MODE_PRIVATE)
                val raw = p.getString(KEY_RING_BUFFER, null)
                if (!raw.isNullOrBlank()) {
                    val arr = JSONArray(raw)
                    val start = (arr.length() - MAX_ENTRIES).coerceAtLeast(0)
                    for (i in start until arr.length()) {
                        val obj = arr.optJSONObject(i) ?: continue
                        entries.addLast(DecisionTraceEntry.fromJson(obj))
                    }
                }
            } catch (_: Throwable) {}
        }
    }

    fun record(
        context: Context?,
        entry: DecisionTraceEntry,
        forceRecord: Boolean = false,
    ) {
        if (context != null) {
            ensureLoaded(context)
        }
        val sig = "${entry.source}|${entry.outcome}|${entry.reasonCode}|${entry.foregroundPackage}|${entry.resolvedCategory}|${entry.detail}|${entry.windowSummary.size}"
        var shouldWrite = false
        synchronized(lock) {
            val prevSig = lastSigBySource[entry.source]
            val prevTs = lastLoggedAtBySource[entry.source] ?: 0L
            val isImportant = entry.outcome != "NOT_SHOWN" ||
                entry.reasonCode == GateReasonCode.GATE_VERIFY_FAILED ||
                entry.reasonCode == GateReasonCode.SNAPSHOT_MISSING ||
                entry.reasonCode == GateReasonCode.SNAPSHOT_STALE
            val elapsed = entry.timestampMs - prevTs
            if (forceRecord || isImportant || sig != prevSig || elapsed >= PERIODIC_TRACE_MS) {
                lastSigBySource[entry.source] = sig
                lastLoggedAtBySource[entry.source] = entry.timestampMs
                if (entries.size >= MAX_ENTRIES) {
                    entries.removeFirst()
                }
                entries.addLast(entry)
                shouldWrite = true
            }
        }
        if (!shouldWrite) return

        val logLine = buildString {
            append("outcome=").append(entry.outcome)
            append(" reason=").append(entry.reasonCode)
            append(" src=").append(entry.source)
            append(" mode=").append(entry.mode)
            append(" fg=").append(entry.foregroundPackage ?: "null")
            append("(").append(entry.foregroundSource).append(")")
            append(" cat=").append(entry.resolvedCategory ?: "null")
            append("(").append(entry.categorySource).append(")")
            append(" mech=").append(entry.overlayMechanism)
            append(" snap=").append(entry.snapshotDate)
            append("/age=").append(entry.snapshotAgeMs).append("ms")
            append("/").append(entry.budgetSource)
            append(" allow=").append(entry.allowedMatch)
            append(" neverBlk=").append(entry.neverBlockMatch)
            append(" fin=").append(entry.financialMatch)
            append(" pause=").append(entry.pauseActive)
            append(" payMode=").append(entry.paymentModeActive)
            append(" flags=").append(entry.featureFlags)
            append(" spent=").append(entry.spentVsLimit)
            append(" detail=").append(entry.detail)
            append(" wins=").append(entry.windowSummary.joinToString(" ; "))
        }
        safeLog(entry.outcome == "ADDVIEW_FAILED", logLine)

        if (context != null) {
            val appCtx = context.applicationContext
            val snapshotCopy: List<DecisionTraceEntry>
            synchronized(lock) {
                snapshotCopy = entries.toList()
            }
            persistExecutor.execute {
                try {
                    val arr = JSONArray()
                    for (e in snapshotCopy) arr.put(e.toJson())
                    val p = appCtx.getSharedPreferences(TRACE_PREFS, Context.MODE_PRIVATE)
                    p.edit()
                        .putString(KEY_RING_BUFFER, arr.toString())
                        .putString(KEY_LAST_DECISION, entry.toJson().toString())
                        .apply()
                } catch (_: Throwable) {}
            }
        }
    }

    fun recordSimple(
        context: Context,
        source: String,
        mode: String,
        featureFlags: Map<String, Boolean>,
        snapshotDate: String,
        snapshotAgeMs: Long,
        budgetSource: String,
        foregroundPackage: String?,
        foregroundSource: String,
        resolvedCategory: String?,
        categorySource: String,
        spentVsLimit: Map<String, String>,
        allowedMatch: Boolean,
        neverBlockMatch: Boolean,
        financialMatch: Boolean,
        pauseActive: Boolean,
        pauseUntilMs: Long,
        paymentModeActive: Boolean,
        paymentUntilMs: Long,
        windowSummary: List<String>,
        overlayMechanism: String,
        outcome: String,
        reasonCode: String,
        detail: String,
        nowMs: Long = System.currentTimeMillis(),
        forceRecord: Boolean = false,
    ) {
        record(
            context = context,
            entry = DecisionTraceEntry(
                timestampMs = nowMs,
                timestampLocal = formatTimeLocal(nowMs),
                source = source,
                mode = mode,
                featureFlags = featureFlags,
                snapshotDate = snapshotDate,
                snapshotAgeMs = snapshotAgeMs,
                budgetSource = budgetSource,
                foregroundPackage = foregroundPackage,
                foregroundSource = foregroundSource,
                resolvedCategory = resolvedCategory,
                categorySource = categorySource,
                spentVsLimit = spentVsLimit,
                allowedMatch = allowedMatch,
                neverBlockMatch = neverBlockMatch,
                financialMatch = financialMatch,
                pauseActive = pauseActive,
                pauseUntilMs = pauseUntilMs,
                paymentModeActive = paymentModeActive,
                paymentUntilMs = paymentUntilMs,
                windowSummary = windowSummary,
                overlayMechanism = overlayMechanism,
                outcome = outcome,
                reasonCode = reasonCode,
                detail = detail,
            ),
            forceRecord = forceRecord,
        )
    }

    fun getRecentEntries(context: Context, limit: Int = MAX_ENTRIES): List<DecisionTraceEntry> {
        ensureLoaded(context)
        val capped = limit.coerceIn(1, MAX_ENTRIES)
        synchronized(lock) {
            return entries.toList().asReversed().take(capped)
        }
    }

    fun getRecentMaps(context: Context, limit: Int = MAX_ENTRIES): List<Map<String, Any?>> {
        return getRecentEntries(context, limit).map { it.toMap() }
    }

    fun getLastDecision(context: Context): DecisionTraceEntry? {
        ensureLoaded(context)
        synchronized(lock) {
            return entries.lastOrNull()
        }
    }

    fun clear(context: Context? = null) {
        synchronized(lock) {
            entries.clear()
            lastSigBySource.clear()
            lastLoggedAtBySource.clear()
        }
        if (context != null) {
            try {
                val p = context.applicationContext.getSharedPreferences(TRACE_PREFS, Context.MODE_PRIVATE)
                p.edit().clear().apply()
            } catch (_: Throwable) {}
        }
    }
}
