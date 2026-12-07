package com.attentionlens.attention_lens

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class BlockOverlaySpecTest {

    private fun sampleDecision(
        categoryId: String = "social",
        categoryName: String = "Social",
        spent: Int = 98,
        budget: Int = 60,
        overspent: Int = 38,
        unfinishedDw: Int = 120,
        unfinishedLearn: Int = 90,
        suggestion: String = "",
        equivalent: String = "Read 15 pages",
    ) = BlockedWindowDecision(
        windowKey = "0|com.instagram.android",
        packageId = "com.instagram.android",
        categoryId = categoryId,
        categoryName = categoryName,
        spentMinutes = spent,
        budgetMinutes = budget,
        overspentMinutes = overspent,
        equivalentActivity = equivalent,
        suggestion = suggestion,
        unfinishedDeepWorkMinutes = unfinishedDw,
        unfinishedLearningMinutes = unfinishedLearn,
        windowBounds = WindowBounds(0, 0, 1080, 2400),
    )

    @Test
    fun cardWidthRespectsMin92PercentAnd420DpCapAcrossFormFactors() {
        // 320dp small phone @ 2.0 density -> 640px usable -> 92% = 589px (< 420dp = 840px)
        val w320 = BlockOverlaySpec.computeCardWidthPx(640, 2.0f, isSplitOrPartial = false)
        assertEquals(589, w320)

        // 360dp phone @ 2.0 density (720px usable) -> 92% = 662px (< 420dp = 840px)
        val w360 = BlockOverlaySpec.computeCardWidthPx(720, 2.0f, isSplitOrPartial = false)
        assertEquals(662, w360)

        // 411dp phone @ 2.625 density -> usable 1079px -> 92% = 993px (< 420dp = 1103px)
        val w411 = BlockOverlaySpec.computeCardWidthPx(1079, 2.625f, isSplitOrPartial = false)
        assertEquals(993, w411)

        // 800dp tablet @ 2.0 density -> usable 1600px -> capped at 420dp = 840px
        val wTablet = BlockOverlaySpec.computeCardWidthPx(1600, 2.0f, isSplitOrPartial = false)
        assertEquals(840, wTablet)

        // Split-screen partial pane -> fills usable pane width
        val wSplit = BlockOverlaySpec.computeCardWidthPx(540, 3.0f, isSplitOrPartial = true)
        assertEquals(540, wSplit)

        // Landscape wide phone (e.g. 800dp wide) -> capped cleanly at 420dp
        val wLandscape = BlockOverlaySpec.computeCardWidthPx(1600, 2.0f, isSplitOrPartial = false)
        assertTrue(wLandscape <= (420f * 2.0f).toInt() + 1)
    }

    @Test
    fun paddingScalesDownForShortAndNarrowAndFontScaledViewports() {
        val normalV = BlockOverlaySpec.computeVerticalPaddingPx(1600, 2.0f, false)
        val shortV = BlockOverlaySpec.computeVerticalPaddingPx(800, 2.0f, false)
        val splitV = BlockOverlaySpec.computeVerticalPaddingPx(1600, 2.0f, true)
        assertEquals(40, normalV)
        assertEquals(24, shortV)
        assertEquals(24, splitV)

        val wideH = BlockOverlaySpec.computeHorizontalPaddingPx(1080, 2.5f, false)
        val narrowH = BlockOverlaySpec.computeHorizontalPaddingPx(640, 2.0f, false)
        assertEquals(40, wideH)
        assertEquals(24, narrowH)
    }

    @Test
    fun copyUsesPresentTenseAndZeroBudgetHandling() {
        val overdrawn = BlockOverlaySpec.buildSummaryCopy(sampleDecision())
        assertEquals("SOCIAL \u2022 BUDGET OVERDRAWN", overdrawn.badgeText)
        assertEquals("Budget Overdrawn", overdrawn.titleText)
        assertEquals("98 min used / 60 min limit", overdrawn.usageLine)
        assertEquals("You're 38 min over your 60 min Social budget.", overdrawn.overdrawnLine)
        assertFalse(overdrawn.overdrawnLine.contains("projected", ignoreCase = true))

        val zeroCap = BlockOverlaySpec.buildSummaryCopy(
            sampleDecision(spent = 4, budget = 0, overspent = 4),
        )
        assertEquals("4 min used today \u2022 0 min limit", zeroCap.usageLine)
        assertEquals("You've used 4 min with a 0 min Social budget.", zeroCap.overdrawnLine)
    }

    @Test
    fun legacyProjectionSuggestionIsNormalizedToPresentTenseAction() {
        val decision = sampleDecision(
            suggestion = "Social is projected 38m over your 60m cap. Redirect 25m into Deep Work.",
        )
        val clean = BlockOverlaySpec.sanitizeOverdrawnSuggestion(decision.suggestion, decision)
        assertFalse(clean.contains("projected", ignoreCase = true))
        assertTrue(clean.contains("38m over your 60m Social budget"))
        assertTrue(clean.contains("Deep Work"))
    }

    @Test
    fun focusButtonsIncludeBothDeepWorkAndLearningWhenBothUnfinished() {
        val both = BlockOverlaySpec.selectFocusButtons(sampleDecision(unfinishedDw = 120, unfinishedLearn = 90))
        assertEquals(2, both.size)
        assertEquals("Start 25-min Deep Work", both[0].label)
        assertEquals("Deep Work", both[0].categoryName)
        assertEquals("Start 25-min Learning", both[1].label)
        assertEquals("Learning", both[1].categoryName)

        val dwOnly = BlockOverlaySpec.selectFocusButtons(sampleDecision(unfinishedDw = 45, unfinishedLearn = 0))
        assertEquals(1, dwOnly.size)
        assertEquals("Deep Work", dwOnly[0].categoryName)

        val learnOnly = BlockOverlaySpec.selectFocusButtons(sampleDecision(unfinishedDw = 0, unfinishedLearn = 60))
        assertEquals(1, learnOnly.size)
        assertEquals("Learning", learnOnly[0].categoryName)

        val noGoals = BlockOverlaySpec.selectFocusButtons(sampleDecision(unfinishedDw = 0, unfinishedLearn = 0))
        assertEquals(1, noGoals.size)
        assertEquals("Start 25-min Focus Session", noGoals[0].label)
    }

    @Test
    fun goalsLineOmitsWhenNoUnfinishedGoalsRemain() {
        assertNull(BlockOverlaySpec.buildGoalsLine(sampleDecision(unfinishedDw = 0, unfinishedLearn = 0)))
        val withBoth = BlockOverlaySpec.buildGoalsLine(sampleDecision(unfinishedDw = 120, unfinishedLearn = 90))
        assertNotNull(withBoth)
        assertTrue(withBoth!!.contains("Deep Work 120m left"))
        assertTrue(withBoth.contains("Learning 90m left"))
    }

    @Test
    fun lightAndDarkPalettesMeetWcagContrastMinimumsAndTouchTargetSpec() {
        assertTrue(BlockOverlaySpec.MIN_TOUCH_TARGET_DP >= 48)
        assertTrue(BlockOverlaySpec.FADE_IN_DURATION_MS in 120L..150L)

        for (isDark in listOf(false, true)) {
            val p = BlockOverlaySpec.palette(isDark)
            assertTrue(
                "primary text contrast ($isDark)",
                BlockOverlaySpec.contrastRatio(p.textPrimary, p.cardBackground) >= 4.5,
            )
            assertTrue(
                "secondary text contrast ($isDark)",
                BlockOverlaySpec.contrastRatio(p.textSecondary, p.cardBackground) >= 4.5,
            )
            assertTrue(
                "badge contrast ($isDark)",
                BlockOverlaySpec.contrastRatio(p.badgeText, p.badgeBackground) >= 4.5,
            )
            assertTrue(
                "alert contrast ($isDark)",
                BlockOverlaySpec.contrastRatio(p.alertText, p.alertSurface) >= 4.5,
            )
            assertTrue(
                "goals contrast ($isDark)",
                BlockOverlaySpec.contrastRatio(p.goalsText, p.goalsSurface) >= 4.5,
            )
            assertTrue(
                "primary CTA contrast ($isDark)",
                BlockOverlaySpec.contrastRatio(p.primaryBtnText, p.primaryBtnBackground) >= 4.5,
            )
            assertTrue(
                "secondary CTA contrast ($isDark)",
                BlockOverlaySpec.contrastRatio(p.secondaryBtnText, p.secondaryBtnBackground) >= 4.5,
            )
            assertTrue(
                "pause text contrast ($isDark)",
                BlockOverlaySpec.contrastRatio(p.pauseBtnText, p.pauseBtnBackground) >= 4.5,
            )
            assertTrue(
                "pause disabled text contrast ($isDark)",
                BlockOverlaySpec.contrastRatio(p.pauseDisabledText, p.pauseBtnBackground) >= 4.5,
            )
        }
    }
}
