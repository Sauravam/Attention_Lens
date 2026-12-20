package com.attentionlens.attention_lens

import android.app.AppOpsManager
import android.app.KeyguardManager
import android.app.usage.UsageStatsManager
import android.content.Context
import android.content.Intent
import android.content.SharedPreferences
import android.content.pm.PackageManager
import android.os.Build
import android.os.PowerManager
import org.json.JSONArray
import org.json.JSONObject
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale

/**
 * SharedPreferences bridge backing [OverdrawnDecisionEngine]:
 * - Reads `native_enforcement_snapshot_v1` written by Flutter (discarding stale dates).
 * - Falls back to committed/draft budget & correction keys if no snapshot exists yet.
 * - Persists live foreground seconds per local date so usage survives process kills & reboots.
 * - Appends overlay show/dismiss telemetry (`overdrawn_overlay`) for SQLite logging & v2 export.
 */
data class SnapshotLoadMeta(
    val snapshot: EnforcementSnapshot,
    val snapshotMissing: Boolean,
    val isStale: Boolean,
    val rawSnapshotDate: String?,
    val snapshotAgeMs: Long,
)

object NativeSnapshotStore {
    private const val PREFS_NAME = "FlutterSharedPreferences"
    private const val KEY_SNAPSHOT_JSON = "flutter.native_enforcement_snapshot_v1"
    private const val KEY_ALLOWED_RULES_JSON = "flutter.allowed_rules_snapshot_v1"
    private const val KEY_LIVE_SECONDS_PREFIX = "flutter.native_live_seconds_"
    private const val KEY_LIVE_PKG_SECONDS_PREFIX = "flutter.native_live_pkg_seconds_"
    private const val KEY_HEARTBEAT_MS = "flutter.native_last_heartbeat_ms"
    private const val KEY_PENDING_EVENTS = "flutter.pending_pause_events_json"
    private const val KEY_EXEMPT_LIST = "flutter.enforcement_exempt_packages_v1"
    private const val KEY_COOLDOWN_TARGET = "flutter.protection_cooldown_target_feature"
    private const val KEY_COOLDOWN_UNTIL_MS = "flutter.protection_cooldown_until_ms"
    private const val KEY_PENDING_PROTECTION_EVENTS = "flutter.native_pending_protection_events_json"
    private const val KEY_MIGRATION_V171_DONE = "flutter.migration_v171_protection_done"
    private const val KEY_RESYNC_NEEDED = "flutter.native_snapshot_resync_needed"
    private const val KEY_MISSED_REASON = "flutter.native_missed_enforcement_reason"
    private const val KEY_MISSED_TS = "flutter.native_missed_enforcement_ts"
    private const val KEY_USER_DISABLED_PROTECTION = "flutter.user_disabled_protection_explicitly"

    private const val LAUNCHER_CACHE_TTL_MS = 5 * 60 * 1000L

    @Volatile
    private var cachedRawSnapshotJson: String? = null
    @Volatile
    private var cachedSnapshotDate: String? = null
    @Volatile
    private var cachedParsedSnapshot: EnforcementSnapshot? = null
    @Volatile
    private var cachedLauncherPkg: String? = null
    @Volatile
    private var cachedLauncherTsMs: Long = 0L

    fun todayDateKey(nowMs: Long = System.currentTimeMillis()): String =
        SimpleDateFormat("yyyy-MM-dd", Locale.US).format(Date(nowMs))

    fun prefs(context: Context): SharedPreferences =
        context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)

    fun getOverlayBackgroundStyle(context: Context): OverlayBackgroundStyle {
        val raw = prefs(context).getString("flutter.overlay_background_style", null)
        return OverlayBackgroundStyle.fromPref(raw)
    }

    fun isPauseAudioOnOverlayEnabled(context: Context): Boolean =
        prefs(context).getBoolean("flutter.overlay_pause_audio_enabled", true)

    fun saveSnapshotJson(context: Context, json: String) {
        val now = System.currentTimeMillis()
        cachedRawSnapshotJson = null
        cachedParsedSnapshot = null
        prefs(context).edit()
            .putString(KEY_SNAPSHOT_JSON, json)
            .putLong(KEY_HEARTBEAT_MS, now)
            .apply()
    }

    fun saveAllowlist(context: Context, packages: List<String>) {
        cachedRawSnapshotJson = null
        cachedParsedSnapshot = null
        prefs(context).edit()
            .putString(KEY_EXEMPT_LIST, JSONArray(packages).toString())
            .putLong(KEY_HEARTBEAT_MS, System.currentTimeMillis())
            .apply()
    }

    fun getLastHeartbeatMs(context: Context): Long =
        prefs(context).getLong(KEY_HEARTBEAT_MS, 0L)

    fun touchHeartbeat(context: Context, nowMs: Long = System.currentTimeMillis()) {
        prefs(context).edit().putLong(KEY_HEARTBEAT_MS, nowMs).apply()
    }

    fun isScreenInteractive(context: Context): Boolean {
        val pm = context.getSystemService(Context.POWER_SERVICE) as? PowerManager
        return pm?.isInteractive ?: true
    }

    fun isKeyguardLocked(context: Context): Boolean {
        val km = context.getSystemService(Context.KEYGUARD_SERVICE) as? KeyguardManager
        return km?.isKeyguardLocked ?: false
    }

    fun resolveDefaultLauncherPackage(context: Context): String? {
        val now = System.currentTimeMillis()
        val cached = cachedLauncherPkg
        if (now - cachedLauncherTsMs < LAUNCHER_CACHE_TTL_MS && cached != null) {
            return cached
        }
        return try {
            val homeIntent = Intent(Intent.ACTION_MAIN).apply {
                addCategory(Intent.CATEGORY_HOME)
            }
            val info = context.packageManager.resolveActivity(
                homeIntent,
                PackageManager.MATCH_DEFAULT_ONLY
            )
            val resolved = info?.activityInfo?.packageName
            if (resolved != null) {
                cachedLauncherPkg = resolved
                cachedLauncherTsMs = now
            }
            resolved
        } catch (_: Exception) {
            cachedLauncherPkg
        }
    }

    fun getPauseState(context: Context, nowMs: Long = System.currentTimeMillis()): Pair<Int, Long> {
        val p = prefs(context)
        val today = todayDateKey(nowMs)
        val used = p.getLong("flutter.pause_count_$today", 0L).toInt()
        val until = p.getLong("flutter.pause_until_ts", 0L)
        return used to until
    }

    fun activate5MinPause(
        context: Context,
        categoryId: String,
        packageId: String,
        overspendMinutes: Int,
        nowMs: Long = System.currentTimeMillis(),
    ): Boolean {
        val p = prefs(context)
        val today = todayDateKey(nowMs)
        val countKey = "flutter.pause_count_$today"
        val used = p.getLong(countKey, 0L).toInt()
        if (used >= OverdrawnDecisionEngine.MAX_PAUSES_PER_DAY) return false

        val until = nowMs + OverdrawnDecisionEngine.PAUSE_DURATION_MS
        p.edit()
            .putLong(countKey, (used + 1).toLong())
            .putLong("flutter.pause_until_ts", until)
            .apply()

        appendOverlayEvent(
            context = context,
            trigger = "block_overlay_escape",
            categoryId = categoryId,
            packageId = packageId,
            overspendMinutes = overspendMinutes,
            shownAtMs = nowMs,
            durationSeconds = 0,
            userAction = "paused_5m",
            reasoningText = "Paused protection for 5 minutes from Block Overdrawn overlay.",
        )
        return true
    }

    fun loadEffectiveSnapshot(
        context: Context,
        nowMs: Long = System.currentTimeMillis(),
    ): EnforcementSnapshot = loadEffectiveSnapshotWithMeta(context, nowMs).snapshot

    fun loadEffectiveSnapshotWithMeta(
        context: Context,
        nowMs: Long = System.currentTimeMillis(),
    ): SnapshotLoadMeta {
        OverdrawnDecisionEngine.ensureCuratedCatalogLoaded(context)
        applyExpiredCooldownIfNeeded(context, nowMs)
        val p = prefs(context)
        val today = todayDateKey(nowMs)
        val (pausesUsed, pauseUntilMs) = getPauseState(context, nowMs)
        val osRoleExempt = loadOsRoleExemptPackages(p)
        val liveFocusActive = isFocusTimerLiveActive(p, nowMs)
        val fallbackAllowedRules = loadFallbackAllowedRules(p)
        val protectionMasterEnabled = p.getBoolean("flutter.protection_master_enabled", true)
        val contentDetectionEnabled = !p.getBoolean("flutter.content_detection_paused", false)
        val liveTrackingEnabled = p.getBoolean("flutter.notif_fg_monitor_enabled", true)

        // 1. Prefer unified snapshot from Flutter if its date matches today (in-memory JSON cache).
        val rawSnapshot = p.getString(KEY_SNAPSHOT_JSON, null)
        val parsedAnyDate = EnforcementSnapshot.fromJson(rawSnapshot)
        val rawDate = parsedAnyDate?.date
        val rawUpdatedAtMs = parsedAnyDate?.updatedAtMs ?: 0L
        val ageMs = if (rawUpdatedAtMs > 0L) (nowMs - rawUpdatedAtMs).coerceAtLeast(0L) else -1L
        val fresh = if (rawSnapshot != null &&
            rawSnapshot == cachedRawSnapshotJson &&
            today == cachedSnapshotDate &&
            cachedParsedSnapshot != null
        ) {
            cachedParsedSnapshot
        } else {
            val parsed = if (parsedAnyDate != null && parsedAnyDate.isForDate(today)) parsedAnyDate else null
            cachedRawSnapshotJson = rawSnapshot
            cachedSnapshotDate = today
            cachedParsedSnapshot = parsed
            parsed
        }
        if (fresh != null) {
            if (p.getBoolean(KEY_RESYNC_NEEDED, false)) {
                p.edit().putBoolean(KEY_RESYNC_NEEDED, false).apply()
            }
            val effectiveRules = if (fresh.allowedRules.isNotEmpty()) {
                fresh.allowedRules
            } else {
                fallbackAllowedRules
            }
            val effectiveFocus = if (p.contains("flutter.focus_timer_running")) {
                liveFocusActive
            } else {
                fresh.focusTimerActive
            }
            val eff = fresh.copy(
                pauseUntilMs = maxOf(fresh.pauseUntilMs, pauseUntilMs),
                pausesUsedToday = maxOf(fresh.pausesUsedToday, pausesUsed),
                exemptPackages = fresh.exemptPackages + loadUserAllowlist(p),
                allowedRules = effectiveRules,
                focusTimerActive = effectiveFocus,
                osRoleExemptPackages = osRoleExempt,
                protectionEnabled = protectionMasterEnabled,
                contentDetectionEnabled = contentDetectionEnabled,
                liveTrackingEnabled = liveTrackingEnabled,
            )
            return SnapshotLoadMeta(
                snapshot = eff,
                snapshotMissing = false,
                isStale = false,
                rawSnapshotDate = rawDate,
                snapshotAgeMs = ageMs,
            )
        }

        // 2. Snapshot missing or stale (wrong date) — reconstruct safely from effective
        //    budgets + package map + persisted allowed rules (honoring midnight activation!),
        //    NEVER trusting yesterday's spentMinutes.
        val uid = p.getString("flutter.active_budget_uid", null)?.takeIf { it.isNotEmpty() }
        val (budgets, budgetSource) = loadEffectiveBudgetsFallback(p, uid, today)
        val pkgMap = loadPackageMap(p)
        val allowlist = loadUserAllowlist(p)
        val excludedPkgs = fallbackAllowedRules
            .filter { it.excludeFromBudget && nowMs >= it.effectiveFromMs }
            .map { it.packageId }
            .toSet()

        val fallback = EnforcementSnapshot(
            date = today,
            updatedAtMs = 0L,
            effectiveBudgetSource = budgetSource,
            budgetsMinutes = budgets,
            syncedSpentMinutes = emptyMap(),
            packageCategories = pkgMap,
            exemptPackages = allowlist,
            pauseUntilMs = pauseUntilMs,
            pausesUsedToday = pausesUsed,
            suggestionByCategory = emptyMap(),
            unfinishedGoals = emptyMap(),
            allowedRules = fallbackAllowedRules,
            syncedPackageMinutes = emptyMap(),
            focusTimerActive = liveFocusActive,
            excludeFromBudgetPackages = excludedPkgs,
            osRoleExemptPackages = osRoleExempt,
            protectionEnabled = protectionMasterEnabled,
            contentDetectionEnabled = contentDetectionEnabled,
            liveTrackingEnabled = liveTrackingEnabled,
        )
        val staleWrongDate = !rawSnapshot.isNullOrBlank() && parsedAnyDate != null && !parsedAnyDate.isForDate(today)
        if (staleWrongDate && !p.getBoolean(KEY_RESYNC_NEEDED, false)) {
            p.edit().putBoolean(KEY_RESYNC_NEEDED, true).apply()
        }
        return SnapshotLoadMeta(
            snapshot = fallback,
            snapshotMissing = rawSnapshot.isNullOrBlank(),
            isStale = staleWrongDate,
            rawSnapshotDate = rawDate,
            snapshotAgeMs = ageMs,
        )
    }

    /**
     * One-shot idempotent upgrade migration for v1.7.1:
     * - Clears stale/expired pause or payment timers left over from older versions.
     * - Restores master protection & live tracking flags unless explicitly disabled
     *   by the user after cooldown, and realigns operating mode when Accessibility is active.
     */
    fun migrateUpgradeIfNeeded(
        context: Context,
        nowMs: Long = System.currentTimeMillis(),
    ) {
        val p = prefs(context)
        val alreadyMigrated = p.getBoolean(KEY_MIGRATION_V171_DONE, false)
        val pauseUntil = readLongPref(p, "flutter.pause_until_ts")
        val payUntil = readLongPref(p, "flutter.payment_mode_until_ms")
        val editor = p.edit()
        var dirty = false

        if (pauseUntil > 0L && nowMs >= pauseUntil) {
            editor.putLong("flutter.pause_until_ts", 0L)
            dirty = true
        }
        if (payUntil > 0L && nowMs >= payUntil) {
            PaymentModeManager.getStatus(context, nowMs)
        }

        if (!alreadyMigrated) {
            editor.putBoolean(KEY_MIGRATION_V171_DONE, true)
            val explicitOff = p.getBoolean(KEY_USER_DISABLED_PROTECTION, false)
            val pendingCooldownTarget = p.getString(KEY_COOLDOWN_TARGET, null)?.trim()
            if (!explicitOff && pendingCooldownTarget.isNullOrEmpty()) {
                if (!p.getBoolean("flutter.protection_master_enabled", true)) {
                    editor.putBoolean("flutter.protection_master_enabled", true)
                }
                if (!p.getBoolean("flutter.notif_fg_monitor_enabled", true)) {
                    editor.putBoolean("flutter.notif_fg_monitor_enabled", true)
                }
            }
            val currentMode = ProtectionMode.normalize(p.getString("flutter.protection_mode", null))
            val accEnabled = AttentionAccessibilityService.isServiceEnabled(context)
            if (accEnabled && currentMode != ProtectionMode.PAYMENT_SAFE) {
                editor.putString("flutter.protection_mode", ProtectionMode.FULL)
                editor.putString("flutter.pre_payment_protection_mode", ProtectionMode.FULL)
            } else if (p.getString("flutter.protection_mode", null).isNullOrBlank()) {
                editor.putString(
                    "flutter.protection_mode",
                    if (accEnabled) ProtectionMode.FULL else ProtectionMode.BASIC,
                )
            }
            editor.putBoolean(KEY_RESYNC_NEEDED, true)
            dirty = true
        }
        if (dirty) editor.apply()
    }

    fun isResyncRequested(context: Context): Boolean =
        prefs(context).getBoolean(KEY_RESYNC_NEEDED, false)

    fun recordMissedEnforcement(
        context: Context,
        reason: String,
        packageId: String?,
        nowMs: Long = System.currentTimeMillis(),
    ) {
        prefs(context).edit()
            .putString(KEY_MISSED_REASON, if (packageId.isNullOrBlank()) reason else "$reason ($packageId)")
            .putLong(KEY_MISSED_TS, nowMs)
            .apply()
    }

    fun clearMissedEnforcement(context: Context) {
        val p = prefs(context)
        if (p.contains(KEY_MISSED_REASON) || p.contains(KEY_MISSED_TS)) {
            p.edit().remove(KEY_MISSED_REASON).remove(KEY_MISSED_TS).apply()
        }
    }

    fun getMissedEnforcement(context: Context, nowMs: Long = System.currentTimeMillis()): Pair<String?, Long> {
        val p = prefs(context)
        val ts = readLongPref(p, KEY_MISSED_TS)
        if (ts <= 0L || nowMs - ts > 120_000L) return null to 0L
        return p.getString(KEY_MISSED_REASON, null) to ts
    }

    fun reconcileWithUsageStatsIfAllowed(
        context: Context,
        snapshot: EnforcementSnapshot,
        accumulator: LiveSpendAccumulator,
        nowMs: Long = System.currentTimeMillis(),
    ): Boolean {
        val appOps = context.getSystemService(Context.APP_OPS_SERVICE) as? AppOpsManager ?: return false
        val mode = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            @Suppress("DEPRECATION")
            appOps.unsafeCheckOpNoThrow(
                AppOpsManager.OPSTR_GET_USAGE_STATS,
                android.os.Process.myUid(),
                context.packageName,
            )
        } else {
            @Suppress("DEPRECATION")
            appOps.checkOpNoThrow(
                AppOpsManager.OPSTR_GET_USAGE_STATS,
                android.os.Process.myUid(),
                context.packageName,
            )
        }
        if (mode != AppOpsManager.MODE_ALLOWED) return false
        val usm = context.getSystemService(Context.USAGE_STATS_SERVICE) as? UsageStatsManager
            ?: return false

        val cal = java.util.Calendar.getInstance().apply {
            timeInMillis = nowMs
            set(java.util.Calendar.HOUR_OF_DAY, 0)
            set(java.util.Calendar.MINUTE, 0)
            set(java.util.Calendar.SECOND, 0)
            set(java.util.Calendar.MILLISECOND, 0)
        }
        val intervals = UsageOverlapHelper.extractAppIntervals(usm, cal.timeInMillis, nowMs)
        if (intervals.isEmpty()) return false

        val today = todayDateKey(nowMs)
        val catSecs = UsageOverlapHelper.aggregateCategorySeconds(intervals) { pkg ->
            ActiveWindowRegistry.activeContentCategoryFor(pkg)
                ?: snapshot.packageCategories[pkg]
                ?: OverdrawnDecisionEngine.fallbackCategoryForPackage(pkg)
        }
        val pkgStats = UsageOverlapHelper.aggregatePackageStats(intervals)
        val pkgSecs = pkgStats.mapValues { (_, v) -> v.first }

        val p = prefs(context)
        val simUntilMs = if (DebugStateDumpReceiver.isDebuggableBuild(context)) {
            readLongPref(p, "flutter.debug_sim_social_override_until_ms")
        } else {
            0L
        }
        val simActive = simUntilMs > nowMs
        accumulator.reconcileExactSeconds(
            today,
            if (simActive) catSecs.filterKeys { it != "social" } else catSecs,
        )
        accumulator.reconcilePackageExactSeconds(
            today,
            if (simActive) pkgSecs.filterKeys { it != "com.instagram.android" } else pkgSecs,
        )
        return true
    }

    /**
     * Checks if a pending 10-minute anti-bypass cool-down has elapsed while the
     * app was suspended, killed, or rebooted, and atomically applies the OFF
     * state + records a pending protection event for Flutter DB sync.
     */
    fun applyExpiredCooldownIfNeeded(
        context: Context,
        nowMs: Long = System.currentTimeMillis(),
    ): String? {
        val p = prefs(context)
        val target = p.getString(KEY_COOLDOWN_TARGET, null)?.trim()?.takeIf { it.isNotEmpty() }
            ?: return null
        val untilMs = readLongPref(p, KEY_COOLDOWN_UNTIL_MS)
        if (untilMs <= 0L || nowMs < untilMs) return null

        val editor = p.edit()
        when (target) {
            "protection_enabled" -> editor.putBoolean("flutter.protection_master_enabled", false)
            "content_detection" -> editor.putBoolean("flutter.content_detection_paused", true)
            "live_tracking" -> editor.putBoolean("flutter.notif_fg_monitor_enabled", false)
        }
        editor.remove(KEY_COOLDOWN_TARGET)
        editor.remove(KEY_COOLDOWN_UNTIL_MS)
        editor.apply()

        appendPendingProtectionEvent(
            context = context,
            feature = target,
            fromState = "on",
            toState = "off",
            source = "cooldown_applied",
            note = "10m cool-down completed",
            tsMs = nowMs,
        )
        return target
    }

    fun appendPendingProtectionEvent(
        context: Context,
        feature: String,
        fromState: String,
        toState: String,
        source: String,
        note: String? = null,
        tsMs: Long = System.currentTimeMillis(),
    ) {
        val p = prefs(context)
        val existingRaw = p.getString(KEY_PENDING_PROTECTION_EVENTS, null)
        val arr = if (!existingRaw.isNullOrBlank()) {
            try {
                JSONArray(existingRaw)
            } catch (_: Exception) {
                JSONArray()
            }
        } else {
            JSONArray()
        }
        arr.put(
            JSONObject().apply {
                put("id", "pe_${tsMs}_${feature}")
                put("tsMs", tsMs)
                put("date", todayDateKey(tsMs))
                put("feature", feature)
                put("fromState", fromState)
                put("toState", toState)
                put("source", source)
                if (!note.isNullOrBlank()) put("note", note)
            }
        )
        p.edit().putString(KEY_PENDING_PROTECTION_EVENTS, arr.toString()).apply()
    }

    private fun readLongPref(p: SharedPreferences, key: String): Long = try {
        p.getLong(key, 0L)
    } catch (_: ClassCastException) {
        p.getInt(key, 0).toLong()
    }

    fun restorePersistedLiveSeconds(
        context: Context,
        accumulator: LiveSpendAccumulator,
        nowMs: Long = System.currentTimeMillis(),
    ) {
        val p = prefs(context)
        val today = todayDateKey(nowMs)
        p.getString("$KEY_LIVE_SECONDS_PREFIX$today", null)?.let { raw ->
            try {
                val obj = JSONObject(raw)
                val secs = mutableMapOf<String, Long>()
                for (k in obj.keys()) {
                    val v = obj.optLong(k, 0L)
                    if (v > 0L) secs[k] = v
                }
                if (secs.isNotEmpty()) {
                    accumulator.reconcileExactSeconds(today, secs)
                }
            } catch (_: Exception) {}
        }
        p.getString("$KEY_LIVE_PKG_SECONDS_PREFIX$today", null)?.let { raw ->
            try {
                val obj = JSONObject(raw)
                val pkgSecs = mutableMapOf<String, Long>()
                for (k in obj.keys()) {
                    val v = obj.optLong(k, 0L)
                    if (v > 0L) pkgSecs[k] = v
                }
                if (pkgSecs.isNotEmpty()) {
                    accumulator.reconcilePackageExactSeconds(today, pkgSecs)
                }
            } catch (_: Exception) {}
        }
    }

    fun persistLiveSeconds(
        context: Context,
        accumulator: LiveSpendAccumulator,
        nowMs: Long = System.currentTimeMillis(),
    ) {
        val today = todayDateKey(nowMs)
        val secs = accumulator.effectiveSecondsMap(today)
        val obj = JSONObject()
        for ((cat, s) in secs) {
            obj.put(cat, s.coerceAtLeast(0L))
        }
        val pkgObj = JSONObject()
        for ((pkg, s) in accumulator.effectivePackageSecondsMap(today)) {
            pkgObj.put(pkg, s.coerceAtLeast(0L))
        }
        prefs(context).edit()
            .putString("$KEY_LIVE_SECONDS_PREFIX$today", obj.toString())
            .putString("$KEY_LIVE_PKG_SECONDS_PREFIX$today", pkgObj.toString())
            .apply()
    }

    fun appendOverlayEvent(
        context: Context,
        trigger: String,
        categoryId: String,
        packageId: String,
        overspendMinutes: Int,
        shownAtMs: Long,
        durationSeconds: Int,
        userAction: String,
        reasoningText: String? = null,
    ) {
        val p = prefs(context)
        val raw = p.getString(KEY_PENDING_EVENTS, "[]") ?: "[]"
        val arr = try {
            JSONArray(raw)
        } catch (_: Exception) {
            JSONArray()
        }
        val iso = SimpleDateFormat("yyyy-MM-dd'T'HH:mm:ss.SSS'Z'", Locale.US).apply {
            timeZone = java.util.TimeZone.getTimeZone("UTC")
        }.format(Date(shownAtMs))

        arr.put(
            JSONObject().apply {
                put("id", "${trigger}_${shownAtMs}_${categoryId}_${packageId.hashCode()}")
                put("trigger", trigger)
                put("categoryId", categoryId)
                put("packageId", packageId)
                put("overspendMinutes", overspendMinutes)
                put("durationSeconds", durationSeconds)
                put("severity", "hard")
                put("deliveredAt", iso)
                put("userAction", userAction)
                if (!reasoningText.isNullOrBlank()) {
                    put("reasoningText", reasoningText)
                }
            }
        )
        // Bound queue safely if offline for a very long period
        val capped = if (arr.length() > 150) {
            JSONArray().apply {
                for (i in (arr.length() - 150) until arr.length()) {
                    put(arr.get(i))
                }
            }
        } else {
            arr
        }
        p.edit().putString(KEY_PENDING_EVENTS, capped.toString()).apply()
    }

    private fun loadEffectiveBudgetsFallback(
        p: SharedPreferences,
        uid: String?,
        today: String,
    ): Pair<Map<String, Int>, String> {
        fun scoped(base: String) = if (uid != null) "${base}_$uid" else base
        val committedDate = p.getString(scoped("flutter.budget_committed_date"), null)?.trim()
        val isCommittedToday = committedDate == today
        val raw = if (isCommittedToday) {
            p.getString(scoped("flutter.budget_committed_allocations_v1"), null)
                ?: p.getString("flutter.budget_committed_allocations_v1", null)
        } else {
            p.getString(scoped("flutter.budget_allocations_v1"), null)
                ?: p.getString("flutter.budget_allocations_v1", null)
        }
        val source = if (isCommittedToday) "committed" else if (raw != null) "draft" else "default"
        val defaults = mutableMapOf(
            "deep_work" to 120,
            "social" to 60,
            "learning" to 90,
            "entertainment" to 45,
            "utility" to 45,
        )
        if (!raw.isNullOrBlank()) {
            try {
                val obj = JSONObject(raw)
                for (k in obj.keys()) defaults[k] = obj.optInt(k, defaults[k] ?: 60).coerceAtLeast(0)
            } catch (_: Exception) {}
        }
        return defaults to source
    }

    private fun loadPackageMap(p: SharedPreferences): Map<String, String> {
        val raw = p.getString("flutter.pkg_category_map_json", null) ?: return emptyMap()
        return try {
            val obj = JSONObject(raw)
            buildMap {
                for (k in obj.keys()) put(k, obj.optString(k, "utility"))
            }
        } catch (_: Exception) {
            emptyMap()
        }
    }

    private fun loadUserAllowlist(p: SharedPreferences): Set<String> {
        val raw = p.getString(KEY_EXEMPT_LIST, null) ?: return emptySet()
        return try {
            val arr = JSONArray(raw)
            buildSet {
                for (i in 0 until arr.length()) {
                    val pkg = arr.optString(i, "").trim()
                    if (pkg.isNotEmpty()) add(pkg)
                }
            }
        } catch (_: Exception) {
            emptySet()
        }
    }

    private fun loadFallbackAllowedRules(p: SharedPreferences): List<AllowedRuleSnapshot> {
        val raw = p.getString(KEY_ALLOWED_RULES_JSON, null) ?: return emptyList()
        return try {
            EnforcementSnapshot.parseAllowedRulesJsonArray(JSONArray(raw))
        } catch (_: Exception) {
            emptyList()
        }
    }

    private fun loadOsRoleExemptPackages(p: SharedPreferences): Set<String> {
        val out = mutableSetOf<String>()
        for (key in listOf("flutter.os_role_dialer", "flutter.os_role_sms", "flutter.os_role_launcher")) {
            val raw = p.getString(key, null) ?: continue
            raw.split(',').forEach { part ->
                val clean = part.trim()
                if (clean.isNotEmpty()) out.add(clean)
            }
        }
        return out
    }

    private fun isFocusTimerLiveActive(p: SharedPreferences, nowMs: Long): Boolean {
        if (!p.getBoolean("flutter.focus_timer_running", false)) return false
        val endTs = try {
            p.getLong("flutter.focus_timer_end_ts", 0L)
        } catch (_: ClassCastException) {
            p.getInt("flutter.focus_timer_end_ts", 0).toLong()
        }
        return endTs <= 0L || endTs > nowMs
    }
}
