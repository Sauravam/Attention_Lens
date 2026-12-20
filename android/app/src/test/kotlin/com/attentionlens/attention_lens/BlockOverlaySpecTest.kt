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
        spent: Int = 213,
        budget: Int = 35,
        overspent: Int = 178,
        unfinishedDw: Int = 120,
        unfinishedLearn: Int = 90,
        suggestion: String = "",
        equivalent: String = NativeEquivalentActivity.forMinutes(overspent),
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
        windowBounds = WindowBounds(0, 75, 720, 1600),
    )

    @Test
    fun cardWidthEqualsMinOfWindowMinus32DpOr420DpAcrossFormFactors() {
        // 320dp phone @ 2.0 density (640px) -> 640 - 64 = 576px (288dp)
        assertEquals(576, BlockOverlaySpec.computeCardWidthPx(640, 2.0f))

        // 360dp phone @ 2.0 density (720px) -> 720 - 64 = 656px (328dp)
        assertEquals(656, BlockOverlaySpec.computeCardWidthPx(720, 2.0f))

        // 411dp phone @ 2.625 density (1079px) -> 1079 - 84 = 995px (379dp)
        assertEquals(995, BlockOverlaySpec.computeCardWidthPx(1079, 2.625f))

        // 800dp tablet @ 2.0 density (1600px) -> capped at 420dp = 840px
        assertEquals(840, BlockOverlaySpec.computeCardWidthPx(1600, 2.0f))

        // Landscape wide phone (800dp wide) -> capped cleanly at 420dp = 840px
        assertEquals(840, BlockOverlaySpec.computeCardWidthPx(1600, 2.0f))
    }

    @Test
    fun copyUsesSingleSummaryLineWithoutRepeatingLimitThreeTimes() {
        val model = BlockOverlaySpec.buildRenderModel(
            snapshot = sampleDecision(
                spent = 213,
                budget = 35,
                overspent = 178,
                suggestion = "Evening Social spike (210m vs 35m). Close chats now and take a screen-free walk.",
            ),
            usedPauses = 1,
            fontScale = 1.0f,
        )
        assertEquals("SOCIAL \u2022 BUDGET OVERDRAWN", model.badgeText)
        assertEquals("Budget Overdrawn", model.titleText)
        assertEquals("213 min used \u00b7 35 min limit \u00b7 178 min over", model.summaryLine)
        assertEquals("Close chats now and take a screen-free walk.", model.suggestionText)
        assertEquals("Hold to pause 5 min (1/2 left)", model.pauseButtonText)
        assertEquals(1, model.pauseMaxLines)

        // Limit "35" appears at most once in summary + suggestion combined (never 3x).
        val allText = "${model.summaryLine} ${model.suggestionText}"
        assertEquals(1, Regex("""\b35\b""").findAll(allText).count())
        // Stale "210" must NEVER appear alongside "213".
        assertFalse(allText.contains("210"))
    }

    @Test
    fun zeroBudgetSummaryAndDisabledPauseCopyFormatCleanly() {
        val model = BlockOverlaySpec.buildRenderModel(
            snapshot = sampleDecision(spent = 4, budget = 0, overspent = 4, unfinishedDw = 0, unfinishedLearn = 0),
            usedPauses = 2,
            fontScale = 1.0f,
        )
        assertEquals("4 min used \u00b7 0 min limit \u00b7 4 min over", model.summaryLine)
        assertEquals("No pauses left today (0/2)", model.pauseButtonText)
        assertFalse(model.pauseEnabled)
        assertNull(model.goalsLine)
        assertTrue(model.focusButtons.isEmpty())
    }

    @Test
    fun snapshotConsistencyReconcilesAllNumbersInsideRenderedText() {
        val d = sampleDecision(
            spent = 213,
            budget = 35,
            overspent = 178,
            unfinishedDw = 95,
            unfinishedLearn = 45,
            suggestion = "You're 210m over your 35m Social budget. Switch to 25m of 120m of Deep Work right now.",
        )
        val model = BlockOverlaySpec.buildRenderModel(d, usedPauses = 1)
        val combined = model.allRenderedText().joinToString("\n")

        // Stale numbers (210, 120) must NOT remain anywhere in rendered overlay copy.
        assertFalse("Conflicting stale spent/over number survived: $combined", Regex("""\b210\b""").containsMatchIn(combined))
        assertFalse("Conflicting stale Deep Work number survived: $combined", Regex("""\b120\b""").containsMatchIn(combined))
        // Clean phrase removes redundant "25m of 120m of Deep Work".
        assertFalse(model.suggestionText.contains("120m of Deep Work"))
        assertTrue(model.summaryLine.contains("213 min used"))
        assertTrue(model.summaryLine.contains("35 min limit"))
        assertTrue(model.summaryLine.contains("178 min over"))
        assertEquals(NativeEquivalentActivity.forMinutes(178), model.equivalentActivity)
        val goals = model.goalsLine
        assertNotNull(goals)
        assertTrue(goals!!.contains("Deep Work 95m left"))
        assertTrue(goals.contains("Learning 45m left"))

        // Parameterized template also populates directly from snapshot.
        val parameterized = BlockOverlaySpec.buildRenderModel(
            snapshot = sampleDecision(
                spent = 88,
                budget = 40,
                overspent = 48,
                unfinishedDw = 60,
                unfinishedLearn = 0,
                suggestion = "With {spent} used ({overspent} over your {budget} limit), switch to {unfinishedTarget}.",
            ),
            usedPauses = 0,
        )
        assertTrue(parameterized.suggestionText.contains("88m"))
        assertTrue(parameterized.suggestionText.contains("48m"))
        assertTrue(parameterized.suggestionText.contains("40m"))
        assertTrue(parameterized.suggestionText.contains("60m of Deep Work"))
    }

    @Test
    fun focusButtonsShowOnlyGoalsWithTimeLeft() {
        val both = BlockOverlaySpec.selectFocusButtons(sampleDecision(unfinishedDw = 120, unfinishedLearn = 90))
        assertEquals(2, both.size)
        assertEquals("Start 25-min Deep Work", both[0].label)
        assertEquals("Start 25-min Learning", both[1].label)

        val dwOnly = BlockOverlaySpec.selectFocusButtons(sampleDecision(unfinishedDw = 45, unfinishedLearn = 0))
        assertEquals(1, dwOnly.size)
        assertEquals("Deep Work", dwOnly[0].categoryName)

        val learnOnly = BlockOverlaySpec.selectFocusButtons(sampleDecision(unfinishedDw = 0, unfinishedLearn = 60))
        assertEquals(1, learnOnly.size)
        assertEquals("Learning", learnOnly[0].categoryName)

        val noGoals = BlockOverlaySpec.selectFocusButtons(sampleDecision(unfinishedDw = 0, unfinishedLearn = 0))
        assertTrue(noGoals.isEmpty())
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
    fun scrimStylesProduceLightDimDefaultNoDimTransparentAndDark() {
        assertEquals(OverlayBackgroundStyle.LIGHT_DIM, OverlayBackgroundStyle.fromPref(null))
        assertEquals(OverlayBackgroundStyle.LIGHT_DIM, OverlayBackgroundStyle.fromPref("light_dim"))
        assertEquals(OverlayBackgroundStyle.NO_DIM, OverlayBackgroundStyle.fromPref("no_dim"))
        assertEquals(OverlayBackgroundStyle.DARK, OverlayBackgroundStyle.fromPref("dark"))

        val lightDimAlpha = (BlockOverlaySpec.scrimColorFor(OverlayBackgroundStyle.LIGHT_DIM) ushr 24) and 0xFF
        val noDimAlpha = (BlockOverlaySpec.scrimColorFor(OverlayBackgroundStyle.NO_DIM) ushr 24) and 0xFF
        val darkAlpha = (BlockOverlaySpec.scrimColorFor(OverlayBackgroundStyle.DARK) ushr 24) and 0xFF

        assertTrue("Light dim ~35% (89/255)", lightDimAlpha in 75..105)
        assertEquals(0, noDimAlpha)
        assertTrue("Dark >= 75%", darkAlpha >= 190)
    }

    @Test
    fun lightAndDarkPalettesMeetWcagContrastMinimumsAndSpacingSpec() {
        assertTrue(BlockOverlaySpec.MIN_TOUCH_TARGET_DP >= 48)
        assertTrue(BlockOverlaySpec.FADE_IN_DURATION_MS in 120L..150L)
        assertEquals(20f, BlockOverlaySpec.CARD_PADDING_DP)
        assertEquals(12f, BlockOverlaySpec.CARD_BLOCK_GAP_DP)
        assertEquals(8f, BlockOverlaySpec.CARD_INNER_V_PADDING_DP)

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
