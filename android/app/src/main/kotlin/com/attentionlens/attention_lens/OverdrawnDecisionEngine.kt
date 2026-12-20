package com.attentionlens.attention_lens

import android.content.Context
import org.json.JSONArray
import org.json.JSONObject
import java.util.Locale
import java.util.concurrent.ConcurrentHashMap
import kotlin.math.max
import kotlin.math.min

data class VisibleWindowInfo(
    val packageId: String,
    val left: Int,
    val top: Int,
    val right: Int,
    val bottom: Int,
)

data class WindowBounds(
    val left: Int,
    val top: Int,
    val right: Int,
    val bottom: Int,
)

data class AllowedRuleSnapshot(
    val packageId: String,
    val mode: String = "always", // "always" | "focus_only" | "daily_allowance"
    val effectiveFromMs: Long = 0L,
    val dailyAllowanceMinutes: Int? = null,
    val focusOnly: Boolean = false,
    val excludeFromBudget: Boolean = false,
)

data class EnforcementSnapshot(
    val date: String,
    val updatedAtMs: Long,
    val effectiveBudgetSource: String, // "committed" | "draft" | "default"
    val budgetsMinutes: Map<String, Int>,
    val syncedSpentMinutes: Map<String, Int>,
    val packageCategories: Map<String, String>,
    val exemptPackages: Set<String>,
    val pauseUntilMs: Long,
    val pausesUsedToday: Int,
    val suggestionByCategory: Map<String, String>,
    val unfinishedGoals: Map<String, Int>,
    val allowedRules: List<AllowedRuleSnapshot> = emptyList(),
    val syncedPackageMinutes: Map<String, Int> = emptyMap(),
    val focusTimerActive: Boolean = false,
    val excludeFromBudgetPackages: Set<String> = emptySet(),
    val osRoleExemptPackages: Set<String> = emptySet(),
    val protectionEnabled: Boolean = true,
    val contentDetectionEnabled: Boolean = true,
    val liveTrackingEnabled: Boolean = true,
) {
    fun isForDate(todayDate: String): Boolean = date == todayDate

    companion object {
        fun fromJsonIfCurrent(rawJson: String?, todayDate: String): EnforcementSnapshot? {
            if (rawJson.isNullOrBlank()) return null
            val parsed = fromJson(rawJson) ?: return null
            return if (parsed.isForDate(todayDate)) parsed else null
        }

        fun fromJson(rawJson: String?): EnforcementSnapshot? {
            if (rawJson.isNullOrBlank()) return null
            return try {
                val obj = JSONObject(rawJson)
                val date = obj.optString("date", "").trim()
                if (date.isEmpty()) return null

                val budgets = mutableMapOf<String, Int>()
                obj.optJSONObject("budgetsMinutes")?.let { b ->
                    for (k in b.keys()) budgets[k] = b.optInt(k, 0).coerceAtLeast(0)
                }

                val spent = mutableMapOf<String, Int>()
                obj.optJSONObject("syncedSpentMinutes")?.let { s ->
                    for (k in s.keys()) spent[k] = s.optInt(k, 0).coerceAtLeast(0)
                }

                val pkgMap = mutableMapOf<String, String>()
                obj.optJSONObject("packageCategories")?.let { p ->
                    for (k in p.keys()) {
                        val v = p.optString(k, "").trim()
                        if (v.isNotEmpty()) pkgMap[k] = v
                    }
                }

                val exempt = mutableSetOf<String>()
                obj.optJSONArray("exemptPackages")?.let { arr ->
                    for (i in 0 until arr.length()) {
                        val pkg = arr.optString(i, "").trim()
                        if (pkg.isNotEmpty()) exempt.add(pkg)
                    }
                }

                val suggestions = mutableMapOf<String, String>()
                obj.optJSONObject("suggestionByCategory")?.let { s ->
                    for (k in s.keys()) {
                        val v = s.optString(k, "").trim()
                        if (v.isNotEmpty()) suggestions[k] = v
                    }
                }

                val goals = mutableMapOf<String, Int>()
                obj.optJSONObject("unfinishedGoals")?.let { g ->
                    for (k in g.keys()) goals[k] = g.optInt(k, 0).coerceAtLeast(0)
                }

                val allowedRules = parseAllowedRulesJsonArray(obj.optJSONArray("allowedRules"))

                val pkgMinutes = mutableMapOf<String, Int>()
                obj.optJSONObject("syncedPackageMinutes")?.let { pm ->
                    for (k in pm.keys()) pkgMinutes[k] = pm.optInt(k, 0).coerceAtLeast(0)
                }

                val excluded = mutableSetOf<String>()
                obj.optJSONArray("excludeFromBudgetPackages")?.let { arr ->
                    for (i in 0 until arr.length()) {
                        val pkg = arr.optString(i, "").trim()
                        if (pkg.isNotEmpty()) excluded.add(pkg)
                    }
                }

                EnforcementSnapshot(
                    date = date,
                    updatedAtMs = obj.optLong("updatedAtMs", 0L),
                    effectiveBudgetSource = obj.optString("effectiveBudgetSource", "draft"),
                    budgetsMinutes = budgets,
                    syncedSpentMinutes = spent,
                    packageCategories = pkgMap,
                    exemptPackages = exempt,
                    pauseUntilMs = obj.optLong("pauseUntilMs", 0L),
                    pausesUsedToday = obj.optInt("pausesUsedToday", 0).coerceAtLeast(0),
                    suggestionByCategory = suggestions,
                    unfinishedGoals = goals,
                    allowedRules = allowedRules,
                    syncedPackageMinutes = pkgMinutes,
                    focusTimerActive = obj.optBoolean("focusTimerActive", false),
                    excludeFromBudgetPackages = excluded,
                    protectionEnabled = obj.optBoolean("protectionEnabled", true),
                    contentDetectionEnabled = obj.optBoolean("contentDetectionEnabled", true),
                    liveTrackingEnabled = obj.optBoolean("liveTrackingEnabled", true),
                )
            } catch (_: Exception) {
                null
            }
        }

        fun parseAllowedRulesJsonArray(arr: JSONArray?): List<AllowedRuleSnapshot> {
            if (arr == null) return emptyList()
            val out = ArrayList<AllowedRuleSnapshot>(arr.length())
            for (i in 0 until arr.length()) {
                val r = arr.optJSONObject(i) ?: continue
                val pkg = r.optString("packageId", "").trim()
                if (pkg.isEmpty()) continue
                val limit = if (r.has("dailyAllowanceMinutes") && !r.isNull("dailyAllowanceMinutes")) {
                    r.optInt("dailyAllowanceMinutes", 0).takeIf { it > 0 }
                } else {
                    null
                }
                val mode = r.optString("mode", "always").trim().ifEmpty { "always" }
                val focusOnly = r.optBoolean("focusOnly", mode == "focus_only")
                out.add(
                    AllowedRuleSnapshot(
                        packageId = pkg,
                        mode = if (focusOnly && mode == "always") "focus_only" else mode,
                        effectiveFromMs = r.optLong("effectiveFromMs", 0L),
                        dailyAllowanceMinutes = limit,
                        focusOnly = focusOnly,
                        excludeFromBudget = r.optBoolean("excludeFromBudget", false),
                    )
                )
            }
            return out
        }
    }
}

data class BlockedWindowDecision(
    val windowKey: String,
    val packageId: String,
    val categoryId: String,
    val categoryName: String,
    val spentMinutes: Int,
    val budgetMinutes: Int,
    val overspentMinutes: Int,
    val equivalentActivity: String,
    val suggestion: String,
    val unfinishedDeepWorkMinutes: Int,
    val unfinishedLearningMinutes: Int,
    val windowBounds: WindowBounds?,
    val isSplitOrPartial: Boolean = false,
)

data class OverlayEvaluationResult(
    val dismissAll: Boolean,
    val waitRecheckDelayMs: Long?,
    val blockedTargets: List<BlockedWindowDecision>,
    val activeCategoriesForAccounting: Set<String>,
    val activePackagesForAccounting: Set<String> = emptySet(),
    val gateReason: String? = null,
    val reasonCode: String = if (blockedTargets.isNotEmpty()) "SHOWN" else "CATEGORY_NOT_OVERDRAWN",
    val foregroundPackage: String? = null,
    val foregroundSource: String = "none",
    val resolvedCategory: String? = null,
    val categorySource: String = "none",
    val allowedMatch: Boolean = false,
    val neverBlockMatch: Boolean = false,
    val financialMatch: Boolean = false,
    val matchDetail: String? = null,
)

object NativeEquivalentActivity {
    private val table = listOf(
        60 to "Finished a book chapter 📖",
        45 to "Done a full yoga session 🧘",
        30 to "Read 15 pages 📚",
        20 to "Done a HIIT workout 💪",
        15 to "Walked 1km 🚶",
        10 to "Done 30 push-ups 💪",
        5 to "Meditated 5 minutes 🧘",
        0 to "Taken 3 deep breaths 🌬️",
    )

    fun forMinutes(overspendMinutes: Int): String {
        for ((threshold, label) in table) {
            if (overspendMinutes >= threshold) return label
        }
        return table.last().second
    }
}

/**
 * Pure-Kotlin live usage accumulator bounded per local calendar date.
 * Eliminates UsageStatsManager multi-minute reporting lag by ticking foreground
 * seconds and merging monotonically with synced totals within the same day.
 */
class LiveSpendAccumulator {
    private var currentDate: String = ""
    private val liveSecondsByCategory = mutableMapOf<String, Long>()
    private val liveSecondsByPackage = mutableMapOf<String, Long>()

    fun ensureDate(todayDate: String) {
        if (currentDate != todayDate) {
            currentDate = todayDate
            liveSecondsByCategory.clear()
            liveSecondsByPackage.clear()
        }
    }

    fun reconcileSyncedMinutes(todayDate: String, syncedMinutes: Map<String, Int>) {
        ensureDate(todayDate)
        for ((cat, mins) in syncedMinutes) {
            val clampedSec = mins.coerceAtLeast(0) * 60L
            val existing = liveSecondsByCategory[cat] ?: 0L
            liveSecondsByCategory[cat] = max(existing, clampedSec)
        }
    }

    fun reconcileExactSeconds(todayDate: String, exactSeconds: Map<String, Long>) {
        ensureDate(todayDate)
        for ((cat, sec) in exactSeconds) {
            val clamped = sec.coerceAtLeast(0L)
            val existing = liveSecondsByCategory[cat] ?: 0L
            liveSecondsByCategory[cat] = max(existing, clamped)
        }
    }

    fun reconcileSyncedPackageMinutes(todayDate: String, syncedPackageMinutes: Map<String, Int>) {
        ensureDate(todayDate)
        for ((pkg, mins) in syncedPackageMinutes) {
            val clampedSec = mins.coerceAtLeast(0) * 60L
            val existing = liveSecondsByPackage[pkg] ?: 0L
            liveSecondsByPackage[pkg] = max(existing, clampedSec)
        }
    }

    fun reconcilePackageExactSeconds(todayDate: String, exactSeconds: Map<String, Long>) {
        ensureDate(todayDate)
        for ((pkg, sec) in exactSeconds) {
            val clamped = sec.coerceAtLeast(0L)
            val existing = liveSecondsByPackage[pkg] ?: 0L
            liveSecondsByPackage[pkg] = max(existing, clamped)
        }
    }

    /** Debug-build-only helper used by Overlay Doctor to simulate near-limit live crossing. */
    fun forceExactCategorySecondsForDebug(todayDate: String, cat: String, seconds: Long) {
        ensureDate(todayDate)
        liveSecondsByCategory[cat] = seconds.coerceAtLeast(0L)
    }

    /** Debug-build-only helper used by Overlay Doctor to clear per-package spend in tests. */
    fun forceExactPackageSecondsForDebug(todayDate: String, pkg: String, seconds: Long) {
        ensureDate(todayDate)
        liveSecondsByPackage[pkg] = seconds.coerceAtLeast(0L)
    }

    /**
     * Add [elapsedSeconds] once per distinct active non-excluded category and per
     * visible non-core-system package (supporting daily allowance tracking).
     */
    fun recordForegroundElapsed(
        todayDate: String,
        elapsedSeconds: Long,
        activeCategories: Set<String>,
        screenInteractive: Boolean,
        activePackages: Set<String> = emptySet(),
    ) {
        ensureDate(todayDate)
        if (!screenInteractive || elapsedSeconds <= 0L) return
        for (cat in activeCategories) {
            val prev = liveSecondsByCategory[cat] ?: 0L
            liveSecondsByCategory[cat] = prev + elapsedSeconds
        }
        for (pkg in activePackages) {
            val prev = liveSecondsByPackage[pkg] ?: 0L
            liveSecondsByPackage[pkg] = prev + elapsedSeconds
        }
    }

    fun effectiveMinutesMap(todayDate: String): Map<String, Int> {
        ensureDate(todayDate)
        return liveSecondsByCategory.mapValues { (_, sec) -> (sec / 60L).toInt() }
    }

    fun effectiveSecondsMap(todayDate: String): Map<String, Long> {
        ensureDate(todayDate)
        return HashMap(liveSecondsByCategory)
    }

    fun effectiveMinutesFor(todayDate: String, categoryId: String): Int {
        ensureDate(todayDate)
        return ((liveSecondsByCategory[categoryId] ?: 0L) / 60L).toInt()
    }

    fun effectiveSecondsFor(todayDate: String, categoryId: String): Long {
        ensureDate(todayDate)
        return liveSecondsByCategory[categoryId] ?: 0L
    }

    fun effectivePackageMinutesMap(todayDate: String): Map<String, Int> {
        ensureDate(todayDate)
        return liveSecondsByPackage.mapValues { (_, sec) -> (sec / 60L).toInt() }
    }

    fun effectivePackageSecondsMap(todayDate: String): Map<String, Long> {
        ensureDate(todayDate)
        return HashMap(liveSecondsByPackage)
    }

    fun effectivePackageMinutesFor(todayDate: String, packageId: String): Int {
        ensureDate(todayDate)
        return ((liveSecondsByPackage[packageId] ?: 0L) / 60L).toInt()
    }
}

/**
 * Pure-Kotlin decision engine for "Budget Overdrawn" enforcement.
 * Zero Android Context/UI dependencies so every rule runs under JVM JUnit tests.
 */
class OverdrawnDecisionEngine(
    private val selfPackageName: String = "com.attentionlens.attention_lens",
) {
    companion object {
        const val CONTENT_GRACE_WINDOW_MS = 2000L
        const val MAX_PAUSES_PER_DAY = 2
        const val PAUSE_DURATION_MS = 5 * 60 * 1000L
        const val STALE_SNAPSHOT_MS = 10 * 60 * 1000L

        /**
         * Single constant controlling which categories can ever trigger an
         * overdrawn overlay.
         * - "social" & "entertainment": always enforced (`budget == 0` counts as overdrawn immediately).
         * - "utility": enforced only when the user set a positive budget (`budget > 0`).
         * - "deep_work" & "learning": goal-type categories — never covered.
         */
        @JvmField
        val overdrawnEnforcedCategories: Set<String> = setOf(
            "social",
            "entertainment",
            "utility",
        )

        val categoryDisplayNames: Map<String, String> = mapOf(
            "deep_work" to "Deep Work",
            "social" to "Social",
            "learning" to "Learning",
            "entertainment" to "Entertainment",
            "utility" to "Utility",
        )

        val contentCapablePackages: Set<String> = setOf(
            "com.google.android.youtube",
            "app.revanced.android.youtube",
            "com.vanced.android.youtube",
            "com.google.android.apps.youtube.music",
            "com.spotify.music",
            "com.reddit.frontpage",
            "com.android.chrome",
            "com.chrome.beta",
            "com.chrome.dev",
            "org.mozilla.firefox",
            "org.mozilla.firefox_beta",
            "org.mozilla.fenix",
            "com.brave.browser",
            "com.microsoft.emmx",
            "com.sec.android.app.sbrowser",
            "com.opera.browser",
            "com.opera.mini.native",
            "com.opera.gx",
            "com.duckduckgo.mobile.android",
            "com.vivaldi.browser",
            "com.kiwibrowser.browser",
            "com.mi.globalbrowser",
            "com.android.browser",
        )

        val contentGraceWindowPackages: Set<String> =
            contentCapablePackages - setOf(
                "com.spotify.music",
                "com.google.android.apps.youtube.music",
                "com.reddit.frontpage",
            )

        private val builtInExemptPrefixes: List<String> = listOf(
            "com.android.systemui",
            "com.android.settings",
            "com.samsung.android.settings",
            "com.android.dialer",
            "com.google.android.dialer",
            "com.samsung.android.dialer",
            "com.vivo.dialer",
            "com.coloros.dialer",
            "com.oplus.dialer",
            "com.oneplus.dialer",
            "com.motorola.dialer",
            "com.android.incallui",
            "com.samsung.android.incallui",
            "com.android.server.telecom",
            "com.android.phone",
            "com.android.emergency",
            "com.google.android.apps.safetyhub",
            "com.samsung.android.safetyassistance",
            "com.oneplus.safety",
            "com.motorola.safetyhub",
            "com.android.permissioncontroller",
            "com.google.android.permissioncontroller",
            "com.samsung.android.permissioncontroller",
            "com.android.packageinstaller",
            "com.google.android.packageinstaller",
            "com.android.intentresolver",
            "com.android.documentsui",
            "com.google.android.documentsui",
            "com.android.providers.downloads.ui",
            "com.google.android.inputmethod",
            "com.samsung.android.honeyboard",
            "com.touchtype.swiftkey",
            "com.android.launcher",
            "com.sec.android.app.launcher",
            "com.google.android.apps.nexuslauncher",
            "com.miui.home",
            "com.mi.android.globallauncher",
            "com.bbk.launcher2",
            "com.vivo.launcher",
            "com.oppo.launcher",
            "com.oplus.launcher",
            "com.oneplus.launcher",
            "com.huawei.android.launcher",
            "com.motorola.launcher3",
            // Contacts & Carrier SMS essentials
            "com.google.android.contacts",
            "com.android.contacts",
            "com.samsung.android.app.contacts",
            "com.samsung.android.contacts",
            "com.miui.contacts",
            "com.coloros.contacts",
            "com.oplus.contacts",
            "com.oneplus.contacts",
            "com.vivo.contacts",
            "com.google.android.apps.messaging",
            "com.android.messaging",
            "com.android.mms",
            "com.samsung.android.messaging",
            "com.miui.mms",
            "com.coloros.mms",
            "com.oplus.mms",
            "com.oneplus.mms",
            "com.vivo.message",
            // Clock / Alarm, Camera, Calculator
            "com.google.android.deskclock",
            "com.android.deskclock",
            "com.sec.android.app.clockpackage",
            "com.coloros.alarmclock",
            "com.oplus.alarmclock",
            "com.oneplus.deskclock",
            "com.vivo.alarmclock",
            "com.google.android.googlecamera",
            "com.android.camera",
            "com.sec.android.app.camera",
            "com.miui.camera",
            "com.oppo.camera",
            "com.oplus.camera",
            "com.oneplus.camera",
            "com.vivo.camera",
            "com.google.android.calculator",
            "com.android.calculator2",
            "com.sec.android.app.popupcalculator",
            "com.miui.calculator",
            "com.coloros.calculator",
            "com.oneplus.calculator",
            "com.android.bbkcalculator",
            // Maps / Navigation
            "com.google.android.apps.maps",
            "com.waze",
            "net.osmand",
            "app.organicmaps",
            "com.here.app.maps",
            "com.mapmyindia.mmi",
            // UPI & core banking apps
            "com.google.android.apps.nbu.paisa.user",
            "com.phonepe.app",
            "net.one97.paytm",
            "in.org.npci.upiapp",
            "com.dreamplug.androidapp",
            "com.csam.icici.bank.imobile",
            "com.sbi.lotusintouch",
            "com.axis.mobile",
            "com.snapwork.hdfc",
            "com.hdfcbank.payzapp",
            "com.kotak.bank.mobile",
        )

        private val fallbackSuggestions = mapOf(
            "social" to listOf(
                "Trade the next 15 minutes of feeds for a 25-min Learning sprint.",
                "Put the phone down for 5 minutes and reset your focus with water or a walk.",
                "Switch to an unfinished Deep Work block instead of endless scrolling.",
            ),
            "entertainment" to listOf(
                "Your Entertainment wallet is empty for today. Pivot to a 25-min Learning session.",
                "Step away from playback and finish one small priority task today.",
                "Save the rest of your queue for tomorrow and protect tonight's downtime.",
            ),
            "utility" to listOf(
                "Utility budget limit reached. Head Home or start a focused 25-min timer.",
                "Pause passive app checking and switch back to your planned goals.",
            ),
        )

        @Volatile
        private var curatedCatalog: Map<String, String> = emptyMap()
        @Volatile
        private var curatedLoaded: Boolean = false

        fun ensureCuratedCatalogLoaded(context: Context) {
            if (curatedLoaded) return
            synchronized(this) {
                if (curatedLoaded) return
                curatedLoaded = true
                try {
                    val raw = context.assets
                        .open("flutter_assets/assets/app_category_db.json")
                        .bufferedReader()
                        .use { it.readText() }
                    val root = JSONObject(raw)
                    val appsObj = root.optJSONObject("apps") ?: return
                    val parsed = HashMap<String, String>(appsObj.length())
                    for (k in appsObj.keys()) {
                        val v = appsObj.optString(k, "").trim()
                        if (v.isNotEmpty()) parsed[k.lowercase(Locale.US)] = v
                    }
                    curatedCatalog = parsed
                } catch (_: Exception) {
                    // Graceful fallback when running outside Flutter assets (e.g. unit tests)
                }
            }
        }

        fun lookupCurated(packageId: String): String? =
            curatedCatalog[packageId.trim().lowercase(Locale.US)]

        /**
         * Resolves known non-utility category prefixes explicitly. Unknown/uncategorized
         * packages return null here so enforcement NEVER invents a default category to
         * cover unknown apps or OS panels.
         */
        fun explicitKnownCategory(packageId: String): String? {
            curatedCatalog[packageId.trim().lowercase(Locale.US)]?.let { return it }
            val lower = packageId.lowercase(Locale.US)
            return when {
                lower.startsWith("com.instagram") ||
                    lower.startsWith("com.facebook") ||
                    lower.startsWith("com.twitter") ||
                    lower.startsWith("com.zhiliaoapp") ||
                    lower.startsWith("com.ss.android.ugc") ||
                    lower.startsWith("com.whatsapp") ||
                    lower.startsWith("com.telegram") ||
                    lower.startsWith("org.telegram") ||
                    lower.startsWith("com.snapchat") ||
                    lower.startsWith("com.pinterest") ||
                    lower.startsWith("com.linkedin") ||
                    lower.startsWith("com.reddit") ||
                    lower.startsWith("com.quora") ||
                    lower.startsWith("com.tinder") ||
                    lower.startsWith("com.bumble") ||
                    lower.startsWith("co.hinge") ||
                    lower.startsWith("in.mohalla") ||
                    lower.startsWith("com.discord") -> "social"

                lower.startsWith("com.google.android.youtube") ||
                    lower.startsWith("com.netflix") ||
                    lower.startsWith("com.spotify") ||
                    lower.startsWith("in.startv.hotstar") ||
                    lower.startsWith("com.hotstar") ||
                    lower.startsWith("com.jio.media") ||
                    lower.startsWith("com.jio.jioplay") ||
                    lower.startsWith("com.sonyliv") ||
                    lower.startsWith("com.graymatrix.did") ||
                    lower.startsWith("com.amazon.avod") ||
                    lower.startsWith("com.dream11") ||
                    lower.startsWith("com.pubg") ||
                    lower.startsWith("com.dts.freefire") ||
                    lower.startsWith("com.supercell") ||
                    lower.startsWith("com.roblox") ||
                    lower.startsWith("com.cricbuzz") ||
                    lower.startsWith("com.audible") ||
                    lower.startsWith("com.bt.bms") ||
                    lower.startsWith("tv.twitch") -> "entertainment"

                lower.startsWith("com.duolingo") ||
                    lower.startsWith("org.coursera") ||
                    lower.startsWith("com.coursera") ||
                    lower.startsWith("com.udemy") ||
                    lower.startsWith("org.khanacademy") ||
                    lower.startsWith("com.unacademy") ||
                    lower.startsWith("xyz.penpencil.physicswala") ||
                    lower.startsWith("com.byjus") ||
                    lower.startsWith("com.vedantu") ||
                    lower.startsWith("com.amazon.kindle") -> "learning"

                lower.startsWith("notion.id") ||
                    lower.startsWith("md.obsidian") ||
                    lower.startsWith("com.notion") ||
                    lower.startsWith("com.slack") ||
                    lower.startsWith("us.zoom") ||
                    lower.startsWith("com.openai.chatgpt") ||
                    lower.startsWith("com.anthropic.claude") ||
                    lower.startsWith("ai.perplexity") ||
                    lower.startsWith("com.todoist") ||
                    lower.startsWith("com.github") ||
                    lower.startsWith("com.microsoft.teams") ||
                    lower.startsWith("com.microsoft.office") -> "deep_work"

                else -> null
            }
        }

        /** Analytics/UsageStats fallback category (never used for enforcement gating). */
        fun fallbackCategoryForPackage(packageId: String): String =
            explicitKnownCategory(packageId) ?: "utility"
    }

    val spendAccumulator = LiveSpendAccumulator()
    private val contentPendingSinceMs = mutableMapOf<String, Long>()
    private var suggestionCursor = 0

    fun isCoreSystemEssential(
        packageId: String,
        dynamicLauncherPackage: String? = null,
        osRoleExemptPackages: Set<String> = emptySet(),
        financialPackages: Set<String> = emptySet(),
    ): Boolean {
        val pkg = packageId.trim()
        if (pkg.isEmpty()) return true
        if (pkg == selfPackageName) return true
        if (!dynamicLauncherPackage.isNullOrEmpty() && pkg == dynamicLauncherPackage) return true
        if (osRoleExemptPackages.contains(pkg)) return true
        if (NeverBlockCatalog.isNeverBlockPackage(pkg)) return true
        if (FinancialAppsCatalog.isFinancialPackage(pkg, financialPackages)) return true
        val lower = pkg.lowercase(Locale.US)
        if (lower == "android" ||
            lower.contains("dialer") ||
            lower.contains("telecom") ||
            lower.contains("incallui") ||
            lower.contains("emergency") ||
            lower.contains("inputmethod") ||
            lower.contains("keyguard") ||
            lower.contains("permissioncontroller") ||
            lower.contains("packageinstaller") ||
            lower.contains("biometric") ||
            lower.contains("autofill") ||
            lower.contains("credential") ||
            lower.contains("accessibility") ||
            lower.contains("deskclock") ||
            lower.contains("alarmclock") ||
            lower.contains("calculator") ||
            lower.contains("upiapp") ||
            lower.contains("mobilebanking")
        ) {
            return true
        }
        return builtInExemptPrefixes.any { lower.startsWith(it) }
    }

    fun isExemptPackage(
        packageId: String,
        userAllowlist: Set<String> = emptySet(),
        dynamicLauncherPackage: String? = null,
        osRoleExemptPackages: Set<String> = emptySet(),
    ): Boolean {
        if (isCoreSystemEssential(packageId, dynamicLauncherPackage, osRoleExemptPackages)) {
            return true
        }
        return userAllowlist.contains(packageId.trim())
    }

    private fun findMatchingAllowedRule(
        pkg: String,
        snapshot: EnforcementSnapshot,
    ): AllowedRuleSnapshot? {
        val exact = snapshot.allowedRules.firstOrNull { it.packageId == pkg }
        if (exact != null) return exact
        return snapshot.allowedRules.firstOrNull {
            InstalledAppDeduplicator.basePackageFromKey(it.packageId) == pkg
        }
    }

    /**
     * Checks rich per-app allowlist semantics (`effectiveFromMs`, `focusOnly`,
     * `dailyAllowanceMinutes`) cleanly in addition to legacy `exemptPackages`.
     */
    fun isPackageAllowedNow(
        pkg: String,
        snapshot: EnforcementSnapshot,
        todayDate: String,
        nowMs: Long,
        dynamicLauncherPackage: String? = null,
    ): Boolean {
        if (isCoreSystemEssential(pkg, dynamicLauncherPackage, snapshot.osRoleExemptPackages)) {
            return true
        }
        val rule = findMatchingAllowedRule(pkg, snapshot)
        if (rule != null) {
            if (nowMs < rule.effectiveFromMs) return false
            return when {
                rule.focusOnly || rule.mode == "focus_only" -> snapshot.focusTimerActive
                rule.mode == "daily_allowance" -> {
                    val limit = rule.dailyAllowanceMinutes ?: 0
                    if (limit <= 0) false else {
                        val spent = max(
                            snapshot.syncedPackageMinutes[pkg] ?: 0,
                            spendAccumulator.effectivePackageMinutesFor(todayDate, pkg),
                        )
                        spent < limit
                    }
                }
                else -> true
            }
        }
        return snapshot.exemptPackages.contains(pkg)
    }

    private fun isExcludedFromBudgetNow(
        pkg: String,
        snapshot: EnforcementSnapshot,
        nowMs: Long,
    ): Boolean {
        val rule = findMatchingAllowedRule(pkg, snapshot)
        if (rule != null && rule.excludeFromBudget && nowMs >= rule.effectiveFromMs) {
            return true
        }
        return snapshot.excludeFromBudgetPackages.contains(pkg)
    }

    /**
     * Whether [categoryId] is governed by overdrawn enforcement given [budgetMinutes].
     * - Social/Entertainment: enforced whenever budgetMinutes >= 0 (`0` = immediately overdrawn).
     * - Utility: enforced only when the user gave it a positive budget (`budgetMinutes > 0`).
     * - Deep Work / Learning: goal categories — never overdrawn-blocked.
     */
    fun isCategoryEnforced(categoryId: String, budgetMinutes: Int?): Boolean {
        if (!overdrawnEnforcedCategories.contains(categoryId)) return false
        if (budgetMinutes == null || budgetMinutes < 0) return false
        if (categoryId == "utility") return budgetMinutes > 0
        return true
    }

    fun isCategoryOverdrawn(
        categoryId: String,
        spentMinutes: Int,
        budgetMinutes: Int?,
    ): Boolean {
        if (!isCategoryEnforced(categoryId, budgetMinutes)) return false
        val limit = budgetMinutes!!
        if (limit == 0) return true
        return spentMinutes >= limit
    }

    fun evaluate(
        visibleWindows: List<VisibleWindowInfo>,
        snapshot: EnforcementSnapshot,
        todayDate: String,
        nowMs: Long,
        screenInteractive: Boolean,
        isKeyguardLocked: Boolean,
        dynamicLauncherPackage: String? = null,
        contentCategoryResolver: (String) -> String? = { null },
        screenBounds: WindowBounds? = null,
    ): OverlayEvaluationResult {
        val live = visibleWindows.mapIndexed { idx, w ->
            LiveWindowInfo(
                packageId = w.packageId,
                left = w.left,
                top = w.top,
                right = w.right,
                bottom = w.bottom,
                type = LiveWindowInfo.TYPE_APPLICATION,
                layer = idx,
                isActive = true,
                isFocused = idx == 0,
            )
        }
        return evaluateLiveWindows(
            liveWindows = live,
            snapshot = snapshot,
            todayDate = todayDate,
            nowMs = nowMs,
            screenInteractive = screenInteractive,
            isKeyguardLocked = isKeyguardLocked,
            safetySignals = RuntimeSafetySignals(
                roleExemptPackages = snapshot.osRoleExemptPackages,
                dynamicLauncherPackage = dynamicLauncherPackage,
            ),
            contentCategoryResolver = contentCategoryResolver,
            screenBounds = screenBounds,
        )
    }

    /**
     * Positive enforcement gate backed by live `getWindows()` hierarchy,
     * safe display insets, runtime platform/role/a11y/financial signals, and
     * Payment-mode isolation (`v1.7`).
     */
    fun evaluateLiveWindows(
        liveWindows: List<LiveWindowInfo>,
        snapshot: EnforcementSnapshot,
        todayDate: String,
        nowMs: Long,
        screenInteractive: Boolean,
        isKeyguardLocked: Boolean,
        safetySignals: RuntimeSafetySignals = RuntimeSafetySignals(
            roleExemptPackages = snapshot.osRoleExemptPackages,
        ),
        contentCategoryResolver: (String) -> String? = { null },
        browserSurfaceTextForPkg: (String) -> String? = { null },
        isSensitiveTextFocused: Boolean = false,
        screenBounds: WindowBounds? = null,
        safeInsets: SafeInsets = SafeInsets(),
        imeTopPx: Int? = null,
    ): OverlayEvaluationResult {
        spendAccumulator.ensureDate(todayDate)
        if (snapshot.isForDate(todayDate)) {
            spendAccumulator.reconcileSyncedMinutes(todayDate, snapshot.syncedSpentMinutes)
            spendAccumulator.reconcileSyncedPackageMinutes(todayDate, snapshot.syncedPackageMinutes)
        }

        val currentPkgs = liveWindows.mapNotNull {
            it.packageId.takeIf { p -> p.isNotBlank() }
        }.toSet()
        contentPendingSinceMs.keys.retainAll(currentPkgs)

        val diagWin = liveWindows.firstOrNull {
            it.type == LiveWindowInfo.TYPE_APPLICATION && it.isFocused
        } ?: liveWindows.firstOrNull {
            it.type == LiveWindowInfo.TYPE_APPLICATION && it.isActive
        } ?: liveWindows.firstOrNull {
            it.type == LiveWindowInfo.TYPE_APPLICATION
        } ?: liveWindows.firstOrNull { it.isFocused }
            ?: liveWindows.firstOrNull()
        val diagFgPkg = diagWin?.packageId?.takeIf { it.isNotBlank() }
        val diagFgSource = when {
            diagWin == null -> "none"
            diagWin.type == LiveWindowInfo.TYPE_APPLICATION && diagWin.isFocused -> "focused_app_window"
            diagWin.type == LiveWindowInfo.TYPE_APPLICATION && diagWin.isActive -> "active_app_window"
            diagWin.type == LiveWindowInfo.TYPE_APPLICATION -> "app_window"
            diagWin.isFocused -> "focused_non_app_window"
            else -> "first_window"
        }

        val gate = SystemWindowSafetyGate.evaluate(
            liveWindows = liveWindows,
            selfPackageName = selfPackageName,
            screenInteractive = screenInteractive,
            isKeyguardLocked = isKeyguardLocked,
            nowMs = nowMs,
            screenBounds = screenBounds,
            signals = safetySignals,
            snapshotExemptPackages = snapshot.exemptPackages,
            osRoleExemptPackages = snapshot.osRoleExemptPackages,
            isSensitiveTextFocused = isSensitiveTextFocused,
            browserSurfaceTextForPkg = browserSurfaceTextForPkg,
        )
        if (!gate.allowEvaluation) {
            val r = gate.blockReason
            val mappedCode = DecisionTraceRecorder.mapBlockReasonToCode(r, GateReasonCode.SYSTEM_WINDOW_ON_TOP)
            return OverlayEvaluationResult(
                dismissAll = true,
                waitRecheckDelayMs = null,
                blockedTargets = emptyList(),
                activeCategoriesForAccounting = emptySet(),
                activePackagesForAccounting = emptySet(),
                gateReason = r,
                reasonCode = mappedCode,
                foregroundPackage = diagFgPkg,
                foregroundSource = diagFgSource,
                allowedMatch = r?.startsWith("protected_app_on_top:allowed") == true,
                neverBlockMatch = r?.startsWith("protected_app_on_top:never_block") == true,
                financialMatch = r == "financial_cooldown_10s" ||
                    r?.startsWith("protected_app_on_top:financial") == true ||
                    r?.startsWith("browser_auth_or_payment_surface") == true,
                matchDetail = r,
            )
        }

        val dynLauncher = safetySignals.dynamicLauncherPackage
        val nonCoreWindows = gate.eligibleAppWindows.filterNot {
            isCoreSystemEssential(
                it.packageId,
                dynLauncher,
                snapshot.osRoleExemptPackages,
                safetySignals.financialPackages,
            )
        }
        if (nonCoreWindows.isEmpty()) {
            val isFin = diagFgPkg != null &&
                FinancialAppsCatalog.isFinancialPackage(diagFgPkg, safetySignals.financialPackages)
            return OverlayEvaluationResult(
                dismissAll = true,
                waitRecheckDelayMs = null,
                blockedTargets = emptyList(),
                activeCategoriesForAccounting = emptySet(),
                activePackagesForAccounting = emptySet(),
                gateReason = "only_core_system_windows",
                reasonCode = if (isFin) GateReasonCode.FINANCIAL_APP else GateReasonCode.NEVER_BLOCK,
                foregroundPackage = diagFgPkg,
                foregroundSource = diagFgSource,
                neverBlockMatch = !isFin && diagFgPkg != null,
                financialMatch = isFin,
                matchDetail = "only_core_system_windows:${diagFgPkg ?: "none"}",
            )
        }

        val accountingPackages = nonCoreWindows.map { it.packageId }.toSet()
        val accountingCategories = mutableSetOf<String>()
        val targetDiagPkg = nonCoreWindows.firstOrNull { it.isFocused }?.packageId
            ?: nonCoreWindows.firstOrNull()?.packageId
            ?: diagFgPkg

        if (!snapshot.protectionEnabled || nowMs < snapshot.pauseUntilMs) {
            val disabled = !snapshot.protectionEnabled
            return OverlayEvaluationResult(
                dismissAll = true,
                waitRecheckDelayMs = null,
                blockedTargets = emptyList(),
                activeCategoriesForAccounting = accountingCategories,
                activePackagesForAccounting = accountingPackages,
                gateReason = if (disabled) "protection_disabled" else "paused_5m",
                reasonCode = if (disabled) GateReasonCode.PROTECTION_FLAG_OFF else GateReasonCode.PAUSED,
                foregroundPackage = targetDiagPkg,
                foregroundSource = diagFgSource,
                matchDetail = if (disabled) "protectionEnabled=false" else "pauseUntilMs=${snapshot.pauseUntilMs}",
            )
        }

        val blockableWindows = nonCoreWindows.filterNot {
            isPackageAllowedNow(
                pkg = it.packageId,
                snapshot = snapshot,
                todayDate = todayDate,
                nowMs = nowMs,
                dynamicLauncherPackage = dynLauncher,
            )
        }

        // Allowed non-core apps still count toward category spend unless excluded.
        for (win in nonCoreWindows) {
            if (isPackageAllowedNow(win.packageId, snapshot, todayDate, nowMs, dynLauncher) &&
                !isExcludedFromBudgetNow(win.packageId, snapshot, nowMs)
            ) {
                val cat = snapshot.packageCategories[win.packageId]
                    ?: lookupCurated(win.packageId)
                    ?: explicitKnownCategory(win.packageId)
                    ?: fallbackCategoryForPackage(win.packageId)
                accountingCategories.add(cat)
            }
        }

        if (blockableWindows.isEmpty()) {
            return OverlayEvaluationResult(
                dismissAll = true,
                waitRecheckDelayMs = null,
                blockedTargets = emptyList(),
                activeCategoriesForAccounting = accountingCategories,
                activePackagesForAccounting = accountingPackages,
                gateReason = "all_visible_apps_allowed",
                reasonCode = GateReasonCode.ALLOWED_APP,
                foregroundPackage = targetDiagPkg,
                foregroundSource = diagFgSource,
                allowedMatch = true,
                matchDetail = "allowed_rule_or_exempt:$targetDiagPkg",
            )
        }

        val isMultiWindow = blockableWindows.size >= 2
        val blocked = ArrayList<BlockedWindowDecision>()
        var minWaitRemaining: Long? = null
        var lastResolvedCategory: String? = null
        var lastCategorySource = "none"
        var sawPendingContent = false
        var sawUnknownPackage = false
        var lastNotOverdrawnDetail: String? = null

        for (win in blockableWindows) {
            val pkg = win.packageId
            val isContentCapable = snapshot.contentDetectionEnabled && contentCapablePackages.contains(pkg)
            val resolvedCategory: String?
            val resolvedSource: String

            if (isContentCapable) {
                val activeContent = contentCategoryResolver(pkg)
                if (!activeContent.isNullOrEmpty()) {
                    contentPendingSinceMs.remove(pkg)
                    resolvedCategory = activeContent
                    resolvedSource = "content_session"
                } else if (contentGraceWindowPackages.contains(pkg)) {
                    val startedAt = contentPendingSinceMs.getOrPut(pkg) { nowMs }
                    val elapsed = nowMs - startedAt
                    if (elapsed < CONTENT_GRACE_WINDOW_MS) {
                        val remain = CONTENT_GRACE_WINDOW_MS - elapsed
                        minWaitRemaining = min(minWaitRemaining ?: Long.MAX_VALUE, remain)
                        resolvedCategory = null
                        resolvedSource = "content_pending"
                        sawPendingContent = true
                    } else {
                        val fromSnap = snapshot.packageCategories[pkg]
                        val fromCur = if (fromSnap == null) lookupCurated(pkg) else null
                        val fromExp = if (fromSnap == null && fromCur == null) explicitKnownCategory(pkg) else null
                        resolvedCategory = fromSnap ?: fromCur ?: fromExp
                        resolvedSource = when {
                            fromSnap != null -> "snapshot"
                            fromCur != null -> "curated"
                            fromExp != null -> "explicit_rule"
                            else -> "unknown"
                        }
                    }
                } else {
                    val fromSnap = snapshot.packageCategories[pkg]
                    val fromCur = if (fromSnap == null) lookupCurated(pkg) else null
                    val fromExp = if (fromSnap == null && fromCur == null) explicitKnownCategory(pkg) else null
                    resolvedCategory = fromSnap ?: fromCur ?: fromExp
                    resolvedSource = when {
                        fromSnap != null -> "snapshot"
                        fromCur != null -> "curated"
                        fromExp != null -> "explicit_rule"
                        else -> "unknown"
                    }
                }
            } else {
                contentPendingSinceMs.remove(pkg)
                val fromSnap = snapshot.packageCategories[pkg]
                val fromCur = if (fromSnap == null) lookupCurated(pkg) else null
                val fromExp = if (fromSnap == null && fromCur == null) explicitKnownCategory(pkg) else null
                resolvedCategory = fromSnap ?: fromCur ?: fromExp
                resolvedSource = when {
                    fromSnap != null -> "snapshot"
                    fromCur != null -> "curated"
                    fromExp != null -> "explicit_rule"
                    else -> "unknown"
                }
            }

            if (resolvedCategory == null) {
                lastCategorySource = resolvedSource
                if (!sawPendingContent) sawUnknownPackage = true
                continue
            }
            lastResolvedCategory = resolvedCategory
            lastCategorySource = resolvedSource
            if (!isExcludedFromBudgetNow(pkg, snapshot, nowMs)) {
                accountingCategories.add(resolvedCategory)
            }

            val budget = snapshot.budgetsMinutes[resolvedCategory]
            val spent = spendAccumulator.effectiveMinutesFor(todayDate, resolvedCategory)

            if (isCategoryOverdrawn(resolvedCategory, spent, budget)) {
                val limit = budget ?: 0
                val over = max(0, spent - limit)
                val catName = categoryDisplayNames[resolvedCategory] ?: resolvedCategory
                val eqText = NativeEquivalentActivity.forMinutes(over)
                val suggestion = pickSuggestion(resolvedCategory, snapshot.suggestionByCategory)
                val isSplitOrPartial = isWindowSplitOrPartial(win, isMultiWindow, screenBounds)
                val boundedBounds = resolveBoundedOverlayBounds(
                    win = win,
                    isSplitOrPartial = isSplitOrPartial,
                    screenBounds = screenBounds,
                    safeInsets = safeInsets,
                    imeTopPx = imeTopPx,
                )
                blocked.add(
                    BlockedWindowDecision(
                        windowKey = if (isSplitOrPartial) "$pkg#${win.left},${win.top}" else pkg,
                        packageId = pkg,
                        categoryId = resolvedCategory,
                        categoryName = catName,
                        spentMinutes = spent,
                        budgetMinutes = limit,
                        overspentMinutes = over,
                        equivalentActivity = eqText,
                        suggestion = suggestion,
                        unfinishedDeepWorkMinutes = snapshot.unfinishedGoals["deep_work"] ?: 0,
                        unfinishedLearningMinutes = snapshot.unfinishedGoals["learning"] ?: 0,
                        windowBounds = boundedBounds,
                        isSplitOrPartial = isSplitOrPartial,
                    )
                )
            } else {
                lastNotOverdrawnDetail = "$resolvedCategory:${spent}m/${budget ?: "unset"}m"
            }
        }

        val finalReasonCode = when {
            blocked.isNotEmpty() -> GateReasonCode.SHOWN
            sawPendingContent -> GateReasonCode.CONTENT_PENDING
            lastResolvedCategory == null && sawUnknownPackage -> GateReasonCode.UNKNOWN_PACKAGE
            else -> GateReasonCode.CATEGORY_NOT_OVERDRAWN
        }
        val finalGateReason = when {
            blocked.isNotEmpty() -> null
            sawPendingContent -> "content_category_pending"
            lastResolvedCategory == null && sawUnknownPackage -> "unknown_package_category"
            else -> "within_budget_or_uncategorized"
        }

        return OverlayEvaluationResult(
            dismissAll = blocked.isEmpty(),
            waitRecheckDelayMs = minWaitRemaining,
            blockedTargets = blocked,
            activeCategoriesForAccounting = accountingCategories,
            activePackagesForAccounting = accountingPackages,
            gateReason = finalGateReason,
            reasonCode = finalReasonCode,
            foregroundPackage = blocked.firstOrNull()?.packageId ?: blockableWindows.firstOrNull()?.packageId ?: targetDiagPkg,
            foregroundSource = diagFgSource,
            resolvedCategory = blocked.firstOrNull()?.categoryId ?: lastResolvedCategory,
            categorySource = lastCategorySource,
            matchDetail = if (blocked.isNotEmpty()) {
                val b = blocked.first()
                "${b.categoryId}:${b.spentMinutes}m/${b.budgetMinutes}m"
            } else {
                lastNotOverdrawnDetail ?: finalGateReason
            },
        )
    }

    private fun isWindowSplitOrPartial(
        win: LiveWindowInfo,
        isMultiWindow: Boolean,
        screenBounds: WindowBounds?,
    ): Boolean {
        if (win.right <= win.left || win.bottom <= win.top) return false
        if (win.inPictureInPictureMode || isMultiWindow) return true
        if (screenBounds != null && screenBounds.right > screenBounds.left && screenBounds.bottom > screenBounds.top) {
            val winArea = (win.right - win.left).toLong() * (win.bottom - win.top).toLong()
            val scrArea = (screenBounds.right - screenBounds.left).toLong() * (screenBounds.bottom - screenBounds.top).toLong()
            if (scrArea > 0L && winArea * 100L < scrArea * 85L) {
                return true
            }
        }
        return false
    }

    private fun resolveBoundedOverlayBounds(
        win: LiveWindowInfo,
        isSplitOrPartial: Boolean,
        screenBounds: WindowBounds?,
        safeInsets: SafeInsets,
        imeTopPx: Int?,
    ): WindowBounds? {
        val rawWinBounds = if (win.right > win.left && win.bottom > win.top) {
            WindowBounds(win.left, win.top, win.right, win.bottom)
        } else {
            null
        }
        if (screenBounds != null && screenBounds.right > screenBounds.left && screenBounds.bottom > screenBounds.top) {
            return SystemWindowSafetyGate.clampBoundsToSafeArea(
                targetBounds = rawWinBounds ?: screenBounds,
                screenBounds = screenBounds,
                insets = safeInsets,
                imeTopPx = imeTopPx,
            )
        }
        return if (isSplitOrPartial) rawWinBounds else null
    }

    private fun pickSuggestion(categoryId: String, synced: Map<String, String>): String {
        val fromDart = synced[categoryId]
        if (!fromDart.isNullOrBlank()) return fromDart
        val pool = fallbackSuggestions[categoryId] ?: fallbackSuggestions["social"]!!
        val idx = suggestionCursor++ % pool.size
        return pool[idx]
    }

    fun resetContentPending() {
        contentPendingSinceMs.clear()
    }
}
