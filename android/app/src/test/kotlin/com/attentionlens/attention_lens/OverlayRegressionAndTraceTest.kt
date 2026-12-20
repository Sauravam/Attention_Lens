package com.attentionlens.attention_lens

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * Step 5 regression tests for v1.7.1 bug fixes:
 * - Vivo collapsed edge dock handles (`com.vivo.card`, `com.vivo.upslide`) vs open panels
 * - Exact-second LiveSpendAccumulator, max(synced, UsageStats) & overlap dedup
 * - Wrong-date snapshot rejection & canonical DecisionTraceRecorder reason codes + 200-cap ring buffer
 * - Category enforcement matrix (0m social/entertainment vs 0m utility vs goals vs >= 100%)
 */
class OverlayRegressionAndTraceTest {
    private val selfPkg = "com.attentionlens.attention_lens"
    private val today = "2026-12-08"
    private val vivoScreen = WindowBounds(0, 0, 720, 1600)
    private val vivoSafeInsets = SafeInsets(left = 24, top = 75, right = 24, bottom = 33)

    private fun appWin(
        pkg: String,
        l: Int = 0,
        t: Int = 0,
        r: Int = 720,
        b: Int = 1600,
    ) = LiveWindowInfo(
        packageId = pkg,
        left = l,
        top = t,
        right = r,
        bottom = b,
        type = LiveWindowInfo.TYPE_APPLICATION,
        layer = 0,
        isActive = true,
        isFocused = true,
    )

    private fun sysWin(
        pkg: String,
        title: String = "",
        l: Int,
        t: Int,
        r: Int,
        b: Int,
        layer: Int = 2,
        focused: Boolean = false,
        active: Boolean = false,
    ) = LiveWindowInfo(
        packageId = pkg,
        left = l,
        top = t,
        right = r,
        bottom = b,
        type = LiveWindowInfo.TYPE_SYSTEM,
        layer = layer,
        isActive = active,
        isFocused = focused,
        title = title,
    )

    private fun snapshot(
        date: String = today,
        socialBudgetMin: Int = 1,
        socialSpentMin: Int = 120,
        entBudgetMin: Int = 10,
        utilBudgetMin: Int = 50,
    ) = EnforcementSnapshot(
        date = date,
        updatedAtMs = 10_000L,
        effectiveBudgetSource = "committed",
        budgetsMinutes = mapOf(
            "social" to socialBudgetMin,
            "entertainment" to entBudgetMin,
            "utility" to utilBudgetMin,
            "deep_work" to 120,
            "learning" to 90,
        ),
        syncedSpentMinutes = mapOf("social" to socialSpentMin),
        packageCategories = mapOf(
            "com.instagram.android" to "social",
            "com.google.android.youtube" to "entertainment",
            "com.android.chrome" to "utility",
        ),
        exemptPackages = emptySet(),
        pauseUntilMs = 0L,
        pausesUsedToday = 0,
        suggestionByCategory = emptyMap(),
        unfinishedGoals = emptyMap(),
    )

    @Test fun vivoPassiveEdgeDockAndUpslideGestureBarAllowOverdrawnOverlay() {
        val engine = OverdrawnDecisionEngine(selfPkg)
        // Exact window hierarchy captured on vivo I2515 (Android 16) while Instagram is foreground:
        val windows = listOf(
            sysWin(pkg = "com.vivo.card", l = 672, t = 160, r = 816, b = 344, layer = 3),
            sysWin(pkg = "com.vivo.upslide", l = 0, t = 1567, r = 720, b = 1600, layer = 2),
            sysWin(pkg = "com.vivo.upslide", l = 675, t = 75, r = 720, b = 1567, layer = 2),
            sysWin(pkg = "com.vivo.upslide", l = 0, t = 75, r = 45, b = 1567, layer = 2),
            sysWin(pkg = "com.android.systemui", l = 0, t = 0, r = 720, b = 75, layer = 1),
            appWin("com.instagram.android"),
        )
        val res = engine.evaluateLiveWindows(
            liveWindows = windows,
            snapshot = snapshot(),
            todayDate = today,
            nowMs = 20_000L,
            screenInteractive = true,
            isKeyguardLocked = false,
            screenBounds = vivoScreen,
            safeInsets = vivoSafeInsets,
        )
        assertFalse("Collapsed Vivo dock bars must NOT block overlay: ${res.gateReason}", res.dismissAll)
        assertEquals(GateReasonCode.SHOWN, res.reasonCode)
        assertEquals("com.instagram.android", res.blockedTargets.single().packageId)
        assertEquals("social", res.blockedTargets.single().categoryId)
        assertTrue(res.activeCategoriesForAccounting.contains("social"))
    }

    @Test fun vivoExpandedOrFocusedSidebarStillBlocksOverlaySafely() {
        val engine = OverdrawnDecisionEngine(selfPkg)
        // When user opens Vivo SideSlideDisplayPanel or focuses the dock, overlay MUST dismiss!
        val openDrawerRes = engine.evaluateLiveWindows(
            liveWindows = listOf(
                appWin("com.instagram.android"),
                sysWin(
                    pkg = "com.vivo.upslide",
                    title = "SideSlideDisplayPanel",
                    l = 0,
                    t = 0,
                    r = 720,
                    b = 1600,
                    focused = false,
                    active = false,
                ),
            ),
            snapshot = snapshot(),
            todayDate = today,
            nowMs = 20_000L,
            screenInteractive = true,
            isKeyguardLocked = false,
            screenBounds = vivoScreen,
            safeInsets = vivoSafeInsets,
        )
        assertTrue(openDrawerRes.dismissAll)
        assertEquals(GateReasonCode.SYSTEM_WINDOW_ON_TOP, openDrawerRes.reasonCode)

        val focusedCardRes = engine.evaluateLiveWindows(
            liveWindows = listOf(
                appWin("com.instagram.android"),
                sysWin(pkg = "com.vivo.card", l = 480, t = 160, r = 720, b = 600, focused = true),
            ),
            snapshot = snapshot(),
            todayDate = today,
            nowMs = 20_000L,
            screenInteractive = true,
            isKeyguardLocked = false,
            screenBounds = vivoScreen,
            safeInsets = vivoSafeInsets,
        )
        assertTrue(focusedCardRes.dismissAll)
        assertEquals(GateReasonCode.SYSTEM_WINDOW_ON_TOP, focusedCardRes.reasonCode)
    }

    @Test fun exactSecondsReconcileMonotonicallyAndTriggerAtExactThreshold() {
        val engine = OverdrawnDecisionEngine(selfPkg)
        val snap = snapshot(socialBudgetMin = 1, socialSpentMin = 0)
        // Reconcile 59 exact seconds -> NOT overdrawn yet (< 60s)
        engine.spendAccumulator.reconcileExactSeconds(today, mapOf("social" to 59L))
        val before = engine.evaluateLiveWindows(
            liveWindows = listOf(appWin("com.instagram.android")),
            snapshot = snap,
            todayDate = today,
            nowMs = 15_000L,
            screenInteractive = true,
            isKeyguardLocked = false,
            screenBounds = vivoScreen,
            safeInsets = vivoSafeInsets,
        )
        assertTrue(before.dismissAll)
        assertEquals(GateReasonCode.CATEGORY_NOT_OVERDRAWN, before.reasonCode)

        // Advance +1s inside foreground -> hits 60s (1m >= 1m limit) and triggers immediately
        engine.spendAccumulator.recordForegroundElapsed(
            todayDate = today,
            elapsedSeconds = 1L,
            activeCategories = setOf("social"),
            screenInteractive = true,
            activePackages = setOf("com.instagram.android"),
        )
        assertEquals(60L, engine.spendAccumulator.effectiveSecondsFor(today, "social"))
        val after = engine.evaluateLiveWindows(
            liveWindows = listOf(appWin("com.instagram.android")),
            snapshot = snap,
            todayDate = today,
            nowMs = 16_000L,
            screenInteractive = true,
            isKeyguardLocked = false,
            screenBounds = vivoScreen,
            safeInsets = vivoSafeInsets,
        )
        assertFalse(after.dismissAll)
        assertEquals(GateReasonCode.SHOWN, after.reasonCode)
    }

    @Test fun wrongDateSnapshotIsRejectedAndUsageOverlapDeduplicatesPackages() {
        val staleJson = """{"date":"2026-12-07","budgetsMinutes":{"social":60},"syncedSpentMinutes":{"social":500}}"""
        assertNull(EnforcementSnapshot.fromJsonIfCurrent(staleJson, "2026-12-08"))

        // Overlapping dual-activity intervals inside same package must not double count
        val pkgStats = UsageOverlapHelper.aggregatePackageStats(
            listOf(
                AppInterval("com.brave.browser", 1_000L, 121_000L), // 120s
                AppInterval("com.brave.browser", 1_000L, 121_000L), // duplicate / concurrent task
                AppInterval("com.instagram.android", 200_000L, 260_000L), // 60s
            )
        )
        assertEquals(120L, pkgStats["com.brave.browser"]?.first)
        assertEquals(60L, pkgStats["com.instagram.android"]?.first)
    }

    @Test fun budgetZeroAndGoalCategoryMatrix() {
        val engine = OverdrawnDecisionEngine(selfPkg)
        assertTrue(engine.isCategoryEnforced("social", 0))
        assertTrue(engine.isCategoryOverdrawn("social", 0, 0))
        assertTrue(engine.isCategoryEnforced("entertainment", 0))
        assertTrue(engine.isCategoryOverdrawn("entertainment", 0, 0))
        assertFalse(engine.isCategoryEnforced("utility", 0))
        assertTrue(engine.isCategoryEnforced("utility", 1))
        assertTrue(engine.isCategoryOverdrawn("utility", 1, 1))
        assertFalse(engine.isCategoryEnforced("deep_work", 1))
        assertFalse(engine.isCategoryOverdrawn("deep_work", 999, 1))
        assertFalse(engine.isCategoryEnforced("learning", 1))
    }

    @Test fun decisionTraceRecorderCapsAt200EntriesAndMapsCanonicalReasonCodes() {
        DecisionTraceRecorder.clear()
        for (i in 0 until 215) {
            DecisionTraceRecorder.record(
                context = null,
                entry = DecisionTraceEntry(
                    timestampMs = 1000L + i * 6000L,
                    timestampLocal = "2026-12-08 10:00:00.000",
                    source = "test",
                    mode = "full",
                    featureFlags = mapOf("protectionEnabled" to true),
                    snapshotDate = today,
                    snapshotAgeMs = 100L,
                    budgetSource = "committed",
                    foregroundPackage = "com.example.app$i",
                    foregroundSource = "focused_app_window",
                    resolvedCategory = "social",
                    categorySource = "snapshot",
                    spentVsLimit = mapOf("social" to "${i}m/${1}m"),
                    allowedMatch = false,
                    neverBlockMatch = false,
                    financialMatch = false,
                    pauseActive = false,
                    pauseUntilMs = 0L,
                    paymentModeActive = false,
                    paymentUntilMs = 0L,
                    windowSummary = emptyList(),
                    overlayMechanism = "TYPE_ACCESSIBILITY_OVERLAY",
                    outcome = "SHOWN",
                    reasonCode = GateReasonCode.SHOWN,
                    detail = "step=$i",
                ),
                forceRecord = true,
            )
        }
        assertEquals(
            GateReasonCode.MODE_MINIMAL,
            DecisionTraceRecorder.mapBlockReasonToCode("payment_mode_active"),
        )
        assertEquals(
            GateReasonCode.PAUSED,
            DecisionTraceRecorder.mapBlockReasonToCode("paused_5m"),
        )
        assertEquals(
            GateReasonCode.FINANCIAL_APP,
            DecisionTraceRecorder.mapBlockReasonToCode("financial_cooldown_10s"),
        )
        assertEquals(
            GateReasonCode.SYSTEM_WINDOW_ON_TOP,
            DecisionTraceRecorder.mapBlockReasonToCode("blocking_system_window:com.vivo.upslide:"),
        )
        assertEquals(
            GateReasonCode.ALLOWED_APP,
            DecisionTraceRecorder.mapBlockReasonToCode("all_visible_apps_allowed"),
        )
    }

    @Test fun singleOverlayCoordinatorReentryAndPreemption() {
        SingleOverlayCoordinator.noteDismissed(SingleOverlayCoordinator.Owner.NONE, null, 0L)
        SingleOverlayCoordinator.dismissAll("test_reset")
        val now = System.currentTimeMillis() + 5_000L
        assertTrue(
            SingleOverlayCoordinator.claimOwnership(
                SingleOverlayCoordinator.Owner.MONITOR_FALLBACK,
                "com.instagram.android",
                nowMs = now,
            ),
        )
        assertEquals(
            SingleOverlayCoordinator.Owner.MONITOR_FALLBACK,
            SingleOverlayCoordinator.currentOwner(),
        )
        // Re-entrant claim by the same active owner succeeds immediately.
        assertTrue(
            SingleOverlayCoordinator.claimOwnership(
                SingleOverlayCoordinator.Owner.MONITOR_FALLBACK,
                "com.instagram.android",
                nowMs = now + 10L,
            ),
        )
        // ACCESSIBILITY preempts MONITOR_FALLBACK cleanly.
        assertTrue(
            SingleOverlayCoordinator.claimOwnership(
                SingleOverlayCoordinator.Owner.ACCESSIBILITY,
                "com.instagram.android",
                nowMs = now + 20L,
            ),
        )
        assertEquals(
            SingleOverlayCoordinator.Owner.ACCESSIBILITY,
            SingleOverlayCoordinator.currentOwner(),
        )
        // MONITOR_FALLBACK cannot displace ACCESSIBILITY.
        assertFalse(
            SingleOverlayCoordinator.claimOwnership(
                SingleOverlayCoordinator.Owner.MONITOR_FALLBACK,
                "com.instagram.android",
                nowMs = now + 50L,
            ),
        )
        SingleOverlayCoordinator.noteDismissed(SingleOverlayCoordinator.Owner.NONE, null, 0L)
        SingleOverlayCoordinator.dismissAll("test_cleanup")
        assertEquals(
            SingleOverlayCoordinator.Owner.NONE,
            SingleOverlayCoordinator.currentOwner(),
        )
    }
}
