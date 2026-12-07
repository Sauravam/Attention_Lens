package com.attentionlens.attention_lens

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class OverdrawnDecisionEngineTest {

    private val today = "2026-12-02"
    private val yesterday = "2026-12-01"
    private val screenBounds = WindowBounds(0, 0, 1080, 2400)

    private fun makeSnapshot(
        date: String = today,
        budgets: Map<String, Int> = mapOf(
            "deep_work" to 120,
            "social" to 60,
            "learning" to 90,
            "entertainment" to 45,
            "utility" to 0,
        ),
        spent: Map<String, Int> = emptyMap(),
        pkgMap: Map<String, String> = mapOf(
            "com.instagram.android" to "social",
            "com.google.android.youtube" to "entertainment",
            "com.custom.errand" to "utility",
        ),
        exempt: Set<String> = emptySet(),
        pauseUntilMs: Long = 0L,
        pausesUsedToday: Int = 0,
        suggestions: Map<String, String> = mapOf(
            "social" to "Trade social time for a 25-min Deep Work sprint.",
        ),
        unfinishedGoals: Map<String, Int> = mapOf(
            "deep_work" to 80,
            "learning" to 45,
        ),
    ) = EnforcementSnapshot(
        date = date,
        updatedAtMs = 1_000_000L,
        effectiveBudgetSource = "committed",
        budgetsMinutes = budgets,
        syncedSpentMinutes = spent,
        packageCategories = pkgMap,
        exemptPackages = exempt,
        pauseUntilMs = pauseUntilMs,
        pausesUsedToday = pausesUsedToday,
        suggestionByCategory = suggestions,
        unfinishedGoals = unfinishedGoals,
    )

    private fun win(
        pkg: String,
        l: Int = 0,
        t: Int = 0,
        r: Int = 1080,
        b: Int = 2400,
    ) = VisibleWindowInfo(pkg, l, t, r, b)

    @Test
    fun enforcedCategoriesContainsLimitCategoriesOnly() {
        assertEquals(
            setOf("social", "entertainment", "utility"),
            OverdrawnDecisionEngine.overdrawnEnforcedCategories
        )
        val engine = OverdrawnDecisionEngine()
        assertFalse(engine.isCategoryEnforced("deep_work", 120))
        assertFalse(engine.isCategoryEnforced("learning", 90))
        assertTrue(engine.isCategoryEnforced("social", 0))
        assertTrue(engine.isCategoryEnforced("entertainment", 0))
        assertFalse(engine.isCategoryEnforced("utility", 0))
        assertTrue(engine.isCategoryEnforced("utility", 15))
    }

    @Test
    fun exactEqualityAndZeroMinuteBudgetsCountAsOverdrawn() {
        val engine = OverdrawnDecisionEngine()
        // Social budget 60, spent 60 => overdrawn (spent >= limit)
        assertTrue(engine.isCategoryOverdrawn("social", spentMinutes = 60, budgetMinutes = 60))
        // Social budget 60, spent 59 => allowed
        assertFalse(engine.isCategoryOverdrawn("social", spentMinutes = 59, budgetMinutes = 60))
        // 0m budget for social/entertainment counts as overdrawn immediately at 0m spent
        assertTrue(engine.isCategoryOverdrawn("social", spentMinutes = 0, budgetMinutes = 0))
        assertTrue(engine.isCategoryOverdrawn("entertainment", spentMinutes = 0, budgetMinutes = 0))
        // Utility 0m is NOT overdrawn even at high spend (user gave no budget)
        assertFalse(engine.isCategoryOverdrawn("utility", spentMinutes = 120, budgetMinutes = 0))
        // Utility 15m IS overdrawn at >= 15m
        assertTrue(engine.isCategoryOverdrawn("utility", spentMinutes = 15, budgetMinutes = 15))
        // Goal categories never overdrawn
        assertFalse(engine.isCategoryOverdrawn("deep_work", spentMinutes = 600, budgetMinutes = 120))
        assertFalse(engine.isCategoryOverdrawn("learning", spentMinutes = 500, budgetMinutes = 90))
    }

    @Test
    fun customUserCorrectedAppBlockedWhenCategoryOverdrawn() {
        val engine = OverdrawnDecisionEngine()
        val snap = makeSnapshot(
            budgets = mapOf(
                "social" to 10,
                "entertainment" to 30,
                "utility" to 15,
                "deep_work" to 120,
                "learning" to 60,
            ),
            spent = mapOf("social" to 10, "utility" to 15),
            pkgMap = mapOf(
                "org.example.obscureapp" to "social",
                "com.custom.errand" to "utility",
            ),
        )

        val socialRes = engine.evaluate(
            visibleWindows = listOf(win("org.example.obscureapp")),
            snapshot = snap,
            todayDate = today,
            nowMs = 1_001_000L,
            screenInteractive = true,
            isKeyguardLocked = false,
            screenBounds = screenBounds,
        )
        assertFalse(socialRes.dismissAll)
        assertEquals(1, socialRes.blockedTargets.size)
        assertEquals("org.example.obscureapp", socialRes.blockedTargets.first().packageId)
        assertEquals("social", socialRes.blockedTargets.first().categoryId)
        assertEquals(
            "Trade social time for a 25-min Deep Work sprint.",
            socialRes.blockedTargets.first().suggestion
        )

        val utilityRes = engine.evaluate(
            visibleWindows = listOf(win("com.custom.errand")),
            snapshot = snap,
            todayDate = today,
            nowMs = 1_002_000L,
            screenInteractive = true,
            isKeyguardLocked = false,
            screenBounds = screenBounds,
        )
        assertFalse(utilityRes.dismissAll)
        assertEquals("utility", utilityRes.blockedTargets.first().categoryId)
    }

    @Test
    fun zeroMinuteBudgetImmediateBlockOnLaunch() {
        val engine = OverdrawnDecisionEngine()
        val snap = makeSnapshot(
            budgets = mapOf("social" to 0, "entertainment" to 30, "utility" to 0),
            spent = mapOf("social" to 0),
        )
        val res = engine.evaluate(
            visibleWindows = listOf(win("com.instagram.android")),
            snapshot = snap,
            todayDate = today,
            nowMs = 5_000L,
            screenInteractive = true,
            isKeyguardLocked = false,
            screenBounds = screenBounds,
        )
        assertFalse(res.dismissAll)
        assertEquals(1, res.blockedTargets.size)
        assertEquals(0, res.blockedTargets.first().budgetMinutes)
        assertEquals(0, res.blockedTargets.first().spentMinutes)
    }

    @Test
    fun builtInExemptPackagesAndUserAllowlistAreNeverBlocked() {
        val engine = OverdrawnDecisionEngine()
        val snap = makeSnapshot(
            budgets = mapOf("social" to 0, "entertainment" to 0, "utility" to 1),
            spent = mapOf("social" to 90, "entertainment" to 90, "utility" to 90),
            exempt = setOf("com.instagram.android"),
        )

        val exemptPkgs = listOf(
            "android",
            "com.attentionlens.attention_lens",
            "com.android.systemui",
            "com.google.android.permissioncontroller",
            "com.android.documentsui",
            "com.google.android.documentsui",
            "com.sec.android.app.launcher",
            "com.google.android.dialer",
            "com.android.incallui",
            "com.android.emergency",
            "com.android.settings",
            "com.google.android.inputmethod.latin",
            "com.google.android.gms.autofill",
            "com.instagram.android", // user allowlist
        )
        for (pkg in exemptPkgs) {
            val res = engine.evaluate(
                visibleWindows = listOf(win(pkg)),
                snapshot = snap,
                todayDate = today,
                nowMs = 10_000L,
                screenInteractive = true,
                isKeyguardLocked = false,
                dynamicLauncherPackage = "com.custom.home",
                screenBounds = screenBounds,
            )
            assertTrue("Expected $pkg to be exempt", res.dismissAll)
            assertTrue(res.blockedTargets.isEmpty())
        }

        // Fullscreen Attention Lens ignores floating popups layered above it,
        // while a true split-screen sibling pane (< 80% screen) still blocks normally.
        val floatingOverSelf = engine.evaluate(
            visibleWindows = listOf(
                win("com.attentionlens.attention_lens", 0, 0, 1080, 2400),
                win("com.example.floating", 28, 983, 1052, 1489),
            ),
            snapshot = snap.copy(
                budgetsMinutes = mapOf("utility" to 15),
                syncedSpentMinutes = mapOf("utility" to 30),
            ),
            todayDate = today,
            nowMs = 10_000L,
            screenInteractive = true,
            isKeyguardLocked = false,
            screenBounds = screenBounds,
        )
        assertTrue(floatingOverSelf.dismissAll)

        val splitNextToSelf = engine.evaluate(
            visibleWindows = listOf(
                win("com.attentionlens.attention_lens", 0, 0, 1080, 1180),
                win("com.example.distracting", 0, 1220, 1080, 2400),
            ),
            snapshot = snap.copy(
                budgetsMinutes = mapOf("social" to 0),
                packageCategories = mapOf("com.example.distracting" to "social"),
            ),
            todayDate = today,
            nowMs = 10_000L,
            screenInteractive = true,
            isKeyguardLocked = false,
            screenBounds = screenBounds,
        )
        assertFalse(splitNextToSelf.dismissAll)
        assertEquals(1, splitNextToSelf.blockedTargets.size)

        // Dynamic launcher from PackageManager must also be exempt
        val dynRes = engine.evaluate(
            visibleWindows = listOf(win("com.custom.home")),
            snapshot = snap,
            todayDate = today,
            nowMs = 10_000L,
            screenInteractive = true,
            isKeyguardLocked = false,
            dynamicLauncherPackage = "com.custom.home",
            screenBounds = screenBounds,
        )
        assertTrue(dynRes.dismissAll)
    }

    @Test
    fun keyguardLockedOrScreenOffAlwaysDismissesOverlays() {
        val engine = OverdrawnDecisionEngine()
        val snap = makeSnapshot(budgets = mapOf("social" to 0))
        val lockedRes = engine.evaluate(
            visibleWindows = listOf(win("com.instagram.android")),
            snapshot = snap,
            todayDate = today,
            nowMs = 10_000L,
            screenInteractive = true,
            isKeyguardLocked = true,
        )
        assertTrue(lockedRes.dismissAll)

        val screenOffRes = engine.evaluate(
            visibleWindows = listOf(win("com.instagram.android")),
            snapshot = snap,
            todayDate = today,
            nowMs = 10_000L,
            screenInteractive = false,
            isKeyguardLocked = false,
        )
        assertTrue(screenOffRes.dismissAll)
    }

    @Test
    fun youtubeAndBrowserContentRespect2sGraceAndAllowLearningDuringEntertainmentOverrun() {
        val engine = OverdrawnDecisionEngine()
        val snap = makeSnapshot(
            budgets = mapOf("entertainment" to 0, "learning" to 60),
            spent = mapOf("entertainment" to 30, "learning" to 200),
        )

        // Frame 1 (t = 10_000): content unresolved -> waits up to 2000ms without flashing false positive
        val t0 = engine.evaluate(
            visibleWindows = listOf(win("com.google.android.youtube")),
            snapshot = snap,
            todayDate = today,
            nowMs = 10_000L,
            screenInteractive = true,
            isKeyguardLocked = false,
            contentCategoryResolver = { null },
            screenBounds = screenBounds,
        )
        assertTrue(t0.dismissAll)
        assertEquals(2000L, t0.waitRecheckDelayMs)

        // Frame 2 (t = 11_000): classified as learning lecture -> ALLOWED even with entertainment & learning > limit
        val t1 = engine.evaluate(
            visibleWindows = listOf(win("com.google.android.youtube")),
            snapshot = snap,
            todayDate = today,
            nowMs = 11_000L,
            screenInteractive = true,
            isKeyguardLocked = false,
            contentCategoryResolver = { "learning" },
            screenBounds = screenBounds,
        )
        assertTrue(t1.dismissAll)
        assertTrue(t1.blockedTargets.isEmpty())

        // Leaving & returning unresolved for > 2s -> falls back to entertainment app category and BLOCKS
        engine.resetContentPending()
        val f0 = engine.evaluate(
            visibleWindows = listOf(win("com.google.android.youtube")),
            snapshot = snap,
            todayDate = today,
            nowMs = 20_000L,
            screenInteractive = true,
            isKeyguardLocked = false,
            contentCategoryResolver = { null },
            screenBounds = screenBounds,
        )
        assertTrue(f0.dismissAll)
        val fTimeout = engine.evaluate(
            visibleWindows = listOf(win("com.google.android.youtube")),
            snapshot = snap,
            todayDate = today,
            nowMs = 22_050L,
            screenInteractive = true,
            isKeyguardLocked = false,
            contentCategoryResolver = { null },
            screenBounds = screenBounds,
        )
        assertFalse(fTimeout.dismissAll)
        assertEquals("entertainment", fTimeout.blockedTargets.first().categoryId)
    }

    @Test
    fun pauseProtectsFor5MinutesThenReblocksAfterExpiry() {
        val engine = OverdrawnDecisionEngine()
        val pauseUntil = 50_000L
        val snap = makeSnapshot(
            budgets = mapOf("social" to 0),
            pauseUntilMs = pauseUntil,
            pausesUsedToday = 1,
        )

        val duringPause = engine.evaluate(
            visibleWindows = listOf(win("com.instagram.android")),
            snapshot = snap,
            todayDate = today,
            nowMs = 49_999L,
            screenInteractive = true,
            isKeyguardLocked = false,
        )
        assertTrue(duringPause.dismissAll)

        val afterExpiry = engine.evaluate(
            visibleWindows = listOf(win("com.instagram.android")),
            snapshot = snap,
            todayDate = today,
            nowMs = 50_000L,
            screenInteractive = true,
            isKeyguardLocked = false,
        )
        assertFalse(afterExpiry.dismissAll)
        assertEquals(1, afterExpiry.blockedTargets.size)
    }

    @Test
    fun splitScreenCoversOnlyOverdrawnPaneAndDeduplicatesAccounting() {
        val engine = OverdrawnDecisionEngine()
        val snap = makeSnapshot(
            budgets = mapOf("social" to 10, "deep_work" to 60),
            spent = mapOf("social" to 15),
            pkgMap = mapOf(
                "com.instagram.android" to "social",
                "com.whatsapp" to "social",
                "com.notion" to "deep_work",
            ),
        )
        val topPane = win("com.instagram.android", 0, 0, 1080, 1200)
        val bottomPane = win("com.notion", 0, 1200, 1080, 2400)

        val res = engine.evaluate(
            visibleWindows = listOf(topPane, bottomPane),
            snapshot = snap,
            todayDate = today,
            nowMs = 10_000L,
            screenInteractive = true,
            isKeyguardLocked = false,
            screenBounds = screenBounds,
        )
        assertFalse(res.dismissAll)
        assertEquals(1, res.blockedTargets.size)
        val target = res.blockedTargets.first()
        assertEquals("com.instagram.android", target.packageId)
        assertEquals(WindowBounds(0, 0, 1080, 1200), target.windowBounds)

        // Split-screen two social apps: accounts elapsed seconds once per category, returns two per-pane overlays
        val topSocial = win("com.instagram.android", 0, 0, 1080, 1200)
        val botSocial = win("com.whatsapp", 0, 1200, 1080, 2400)
        val dualRes = engine.evaluate(
            visibleWindows = listOf(topSocial, botSocial),
            snapshot = snap,
            todayDate = today,
            nowMs = 11_000L,
            screenInteractive = true,
            isKeyguardLocked = false,
            screenBounds = screenBounds,
        )
        assertEquals(2, dualRes.blockedTargets.size)
        assertEquals(setOf("social"), dualRes.activeCategoriesForAccounting)
        engine.spendAccumulator.recordForegroundElapsed(
            today,
            elapsedSeconds = 60L,
            activeCategories = dualRes.activeCategoriesForAccounting,
            screenInteractive = true,
        )
        assertEquals(16, engine.spendAccumulator.effectiveMinutesFor(today, "social"))
    }

    @Test
    fun midSessionLiveTickerCrossesLimitWithoutWaitingForUsageStats() {
        val engine = OverdrawnDecisionEngine()
        val snap = makeSnapshot(
            budgets = mapOf("social" to 1),
            spent = mapOf("social" to 0),
        )

        // Initially 0m -> not overdrawn
        val t0 = engine.evaluate(
            visibleWindows = listOf(win("com.instagram.android")),
            snapshot = snap,
            todayDate = today,
            nowMs = 10_000L,
            screenInteractive = true,
            isKeyguardLocked = false,
        )
        assertTrue(t0.dismissAll)

        // Tick 55s -> still 0 whole minutes -> not overdrawn
        engine.spendAccumulator.recordForegroundElapsed(today, 55L, setOf("social"), true)
        val t55 = engine.evaluate(
            visibleWindows = listOf(win("com.instagram.android")),
            snapshot = snap,
            todayDate = today,
            nowMs = 65_000L,
            screenInteractive = true,
            isKeyguardLocked = false,
        )
        assertTrue(t55.dismissAll)

        // Tick 5s more -> reaches 60s (1m == 1m budget) -> blocks immediately!
        engine.spendAccumulator.recordForegroundElapsed(today, 5L, setOf("social"), true)
        val t60 = engine.evaluate(
            visibleWindows = listOf(win("com.instagram.android")),
            snapshot = snap,
            todayDate = today,
            nowMs = 70_000L,
            screenInteractive = true,
            isKeyguardLocked = false,
        )
        assertFalse(t60.dismissAll)
        assertEquals(1, t60.blockedTargets.first().spentMinutes)
    }

    @Test
    fun midnightRolloverClearsLiveSpendAndDiscardsStaleJsonSnapshot() {
        val staleJson = """
            {
              "date": "$yesterday",
              "updatedAtMs": 1000,
              "effectiveBudgetSource": "committed",
              "budgetsMinutes": {"social": 60},
              "syncedSpentMinutes": {"social": 90},
              "packageCategories": {"com.instagram.android": "social"},
              "exemptPackages": [],
              "pauseUntilMs": 0,
              "pausesUsedToday": 0
            }
        """.trimIndent()
        assertNull(EnforcementSnapshot.fromJsonIfCurrent(staleJson, today))
        assertNotNull(EnforcementSnapshot.fromJsonIfCurrent(staleJson, yesterday))

        val engine = OverdrawnDecisionEngine()
        engine.spendAccumulator.recordForegroundElapsed(yesterday, 5400L, setOf("social"), true)
        assertEquals(90, engine.spendAccumulator.effectiveMinutesFor(yesterday, "social"))

        // Evaluate on new day -> accumulator resets to 0 for `today`
        val snapToday = makeSnapshot(date = today, budgets = mapOf("social" to 60), spent = emptyMap())
        val resToday = engine.evaluate(
            visibleWindows = listOf(win("com.instagram.android")),
            snapshot = snapToday,
            todayDate = today,
            nowMs = 1_000_000L,
            screenInteractive = true,
            isKeyguardLocked = false,
        )
        assertTrue(resToday.dismissAll)
        assertEquals(0, engine.spendAccumulator.effectiveMinutesFor(today, "social"))
    }

    @Test
    fun snapshotFromJsonParsesAllFields() {
        val raw = """
            {
              "date": "$today",
              "updatedAtMs": 123456789,
              "effectiveBudgetSource": "draft",
              "budgetsMinutes": {"social": 1, "utility": 20},
              "syncedSpentMinutes": {"social": 2},
              "packageCategories": {"com.reddit.frontpage": "entertainment"},
              "exemptPackages": ["com.whatsapp"],
              "pauseUntilMs": 999999,
              "pausesUsedToday": 1,
              "suggestionByCategory": {"social": "Close feed now."},
              "unfinishedGoals": {"deep_work": 45, "learning": 30}
            }
        """.trimIndent()
        val parsed = EnforcementSnapshot.fromJsonIfCurrent(raw, today)
        assertNotNull(parsed)
        parsed!!
        assertEquals("draft", parsed.effectiveBudgetSource)
        assertEquals(1, parsed.budgetsMinutes["social"])
        assertEquals(20, parsed.budgetsMinutes["utility"])
        assertEquals(2, parsed.syncedSpentMinutes["social"])
        assertEquals("entertainment", parsed.packageCategories["com.reddit.frontpage"])
        assertTrue(parsed.exemptPackages.contains("com.whatsapp"))
        assertEquals(999999L, parsed.pauseUntilMs)
        assertEquals(1, parsed.pausesUsedToday)
        assertEquals("Close feed now.", parsed.suggestionByCategory["social"])
        assertEquals(45, parsed.unfinishedGoals["deep_work"])
        assertEquals(30, parsed.unfinishedGoals["learning"])
    }

    @Test
    fun equivalentActivityTableMatchesFlutterMapping() {
        assertEquals("Taken 3 deep breaths 🌬️", NativeEquivalentActivity.forMinutes(0))
        assertEquals("Meditated 5 minutes 🧘", NativeEquivalentActivity.forMinutes(5))
        assertEquals("Walked 1km 🚶", NativeEquivalentActivity.forMinutes(15))
        assertEquals("Finished a book chapter 📖", NativeEquivalentActivity.forMinutes(65))
    }

    @Test
    fun allowedRuleRespectsEffectiveFromCooldownAndMidnight() {
        val engine = OverdrawnDecisionEngine()
        val futureMs = 1_500_000L
        val snap = makeSnapshot(
            budgets = mapOf("social" to 10),
            spent = mapOf("social" to 25),
            pkgMap = mapOf("com.instagram.android" to "social"),
        ).copy(
            allowedRules = listOf(
                AllowedRuleSnapshot(
                    packageId = "com.instagram.android",
                    mode = "always",
                    effectiveFromMs = futureMs,
                    excludeFromBudget = false,
                )
            )
        )

        // Before cooldown/midnight expires -> STILL blocked
        val before = engine.evaluate(
            visibleWindows = listOf(win("com.instagram.android")),
            snapshot = snap,
            todayDate = today,
            nowMs = futureMs - 1L,
            screenInteractive = true,
            isKeyguardLocked = false,
        )
        assertFalse(before.dismissAll)
        assertEquals(1, before.blockedTargets.size)

        // Exactly at effectiveFromMs -> NOW exempt
        val atDeadline = engine.evaluate(
            visibleWindows = listOf(win("com.instagram.android")),
            snapshot = snap,
            todayDate = today,
            nowMs = futureMs,
            screenInteractive = true,
            isKeyguardLocked = false,
        )
        assertTrue(atDeadline.dismissAll)
        assertTrue(atDeadline.blockedTargets.isEmpty())
        assertTrue(atDeadline.activeCategoriesForAccounting.contains("social"))
    }

    @Test
    fun dailyAllowanceModeExemptsUntilLimitAndBlocksOnceReached() {
        val engine = OverdrawnDecisionEngine()
        val snap = makeSnapshot(
            budgets = mapOf("social" to 0),
            spent = mapOf("social" to 30),
            pkgMap = mapOf("com.instagram.android" to "social"),
        ).copy(
            syncedPackageMinutes = mapOf("com.instagram.android" to 14),
            allowedRules = listOf(
                AllowedRuleSnapshot(
                    packageId = "com.instagram.android",
                    mode = "daily_allowance",
                    dailyAllowanceMinutes = 15,
                    excludeFromBudget = true,
                )
            ),
        )

        // 14m < 15m allowance -> allowed cleanly, and excluded from budget accounting
        val underLimit = engine.evaluate(
            visibleWindows = listOf(win("com.instagram.android")),
            snapshot = snap,
            todayDate = today,
            nowMs = 100_000L,
            screenInteractive = true,
            isKeyguardLocked = false,
        )
        assertTrue(underLimit.dismissAll)
        assertFalse(underLimit.activeCategoriesForAccounting.contains("social"))
        assertTrue(underLimit.activePackagesForAccounting.contains("com.instagram.android"))

        // Live elapsed ticks 60s -> reaches 15m == 15m allowance -> blocks cleanly!
        engine.spendAccumulator.recordForegroundElapsed(
            todayDate = today,
            elapsedSeconds = 60L,
            activeCategories = underLimit.activeCategoriesForAccounting,
            screenInteractive = true,
            activePackages = underLimit.activePackagesForAccounting,
        )
        val atLimit = engine.evaluate(
            visibleWindows = listOf(win("com.instagram.android")),
            snapshot = snap,
            todayDate = today,
            nowMs = 160_000L,
            screenInteractive = true,
            isKeyguardLocked = false,
        )
        assertFalse(atLimit.dismissAll)
        assertEquals("com.instagram.android", atLimit.blockedTargets.first().packageId)
    }

    @Test
    fun focusOnlyModeFollowsFocusTimerAndOsRolesAreExempt() {
        val engine = OverdrawnDecisionEngine()
        val baseSnap = makeSnapshot(
            budgets = mapOf("entertainment" to 0),
            spent = mapOf("entertainment" to 10),
            pkgMap = mapOf("com.spotify.music" to "entertainment"),
        ).copy(
            allowedRules = listOf(
                AllowedRuleSnapshot(
                    packageId = "com.spotify.music",
                    mode = "focus_only",
                    focusOnly = true,
                )
            ),
            osRoleExemptPackages = setOf("com.custom.dialer", "com.custom.sms"),
        )

        // Focus timer OFF -> blocked
        val inactiveRes = engine.evaluate(
            visibleWindows = listOf(win("com.spotify.music")),
            snapshot = baseSnap.copy(focusTimerActive = false),
            todayDate = today,
            nowMs = 200_000L,
            screenInteractive = true,
            isKeyguardLocked = false,
        )
        assertFalse(inactiveRes.dismissAll)

        // Focus timer ON -> allowed immediately
        val activeRes = engine.evaluate(
            visibleWindows = listOf(win("com.spotify.music")),
            snapshot = baseSnap.copy(focusTimerActive = true),
            todayDate = today,
            nowMs = 200_000L,
            screenInteractive = true,
            isKeyguardLocked = false,
        )
        assertTrue(activeRes.dismissAll)

        // Custom OS role dialer/SMS always exempt natively
        val roleRes = engine.evaluate(
            visibleWindows = listOf(win("com.custom.sms")),
            snapshot = baseSnap,
            todayDate = today,
            nowMs = 200_000L,
            screenInteractive = true,
            isKeyguardLocked = false,
        )
        assertTrue(roleRes.dismissAll)
    }

    @Test
    fun masterProtectionOffAndContentDetectionOffAreRespectedImmediately() {
        val engine = OverdrawnDecisionEngine()
        val snap = makeSnapshot(
            budgets = mapOf("entertainment" to 30, "learning" to 60),
            spent = mapOf("entertainment" to 45, "learning" to 0),
            pkgMap = mapOf(
                "com.google.android.youtube" to "entertainment",
                "com.vivaldi.browser" to "utility",
            ),
        )

        // Master protection OFF -> immediately dismisses even when overdrawn
        val protOffRes = engine.evaluate(
            visibleWindows = listOf(win("com.google.android.youtube")),
            snapshot = snap.copy(protectionEnabled = false),
            todayDate = today,
            nowMs = 300_000L,
            screenInteractive = true,
            isKeyguardLocked = false,
            contentCategoryResolver = { "entertainment" },
        )
        assertTrue(protOffRes.dismissAll)

        // Content detection OFF -> ignores resolver ("learning") and uses app-level entertainment -> blocked
        val contentOffRes = engine.evaluate(
            visibleWindows = listOf(win("com.google.android.youtube")),
            snapshot = snap.copy(contentDetectionEnabled = false),
            todayDate = today,
            nowMs = 300_000L,
            screenInteractive = true,
            isKeyguardLocked = false,
            contentCategoryResolver = { "learning" },
        )
        assertFalse(contentOffRes.dismissAll)
        assertEquals("com.google.android.youtube", contentOffRes.blockedTargets.first().packageId)

        // Extended browsers (Vivaldi/Kiwi/Mi Browser) included in contentCapablePackages
        assertTrue(OverdrawnDecisionEngine.contentCapablePackages.contains("com.vivaldi.browser"))
        assertTrue(OverdrawnDecisionEngine.contentCapablePackages.contains("com.kiwibrowser.browser"))
        assertTrue(OverdrawnDecisionEngine.contentCapablePackages.contains("com.mi.globalbrowser"))
    }
}
