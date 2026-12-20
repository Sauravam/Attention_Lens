package com.attentionlens.attention_lens

import java.util.Locale
import kotlin.math.max
import kotlin.math.min
import kotlin.math.pow
import kotlin.math.roundToInt

enum class OverlayBackgroundStyle(val prefValue: String) {
    LIGHT_DIM("light_dim"),
    NO_DIM("no_dim"),
    DARK("dark");

    companion object {
        fun fromPref(raw: String?): OverlayBackgroundStyle = when (raw?.trim()?.lowercase(Locale.US)) {
            "no_dim" -> NO_DIM
            "dark" -> DARK
            else -> LIGHT_DIM
        }
    }
}

data class OverlaySummaryCopy(
    val badgeText: String,
    val titleText: String,
    val summaryLine: String,
)

data class FocusActionSpec(
    val label: String,
    val categoryName: String,
    val remainingMinutes: Int,
)

data class OverlayRenderModel(
    val badgeText: String,
    val titleText: String,
    val summaryLine: String,
    val equivalentLabel: String,
    val equivalentActivity: String,
    val suggestionText: String,
    val goalsLine: String?,
    val focusButtons: List<FocusActionSpec>,
    val pauseRemaining: Int,
    val pauseMaxPerDay: Int,
    val pauseEnabled: Boolean,
    val pauseButtonText: String,
    val pauseMaxLines: Int,
) {
    /** Concatenated rendered copy for full-card numeric consistency verification. */
    fun allRenderedText(): List<String> = buildList {
        add(badgeText)
        add(titleText)
        add(summaryLine)
        add(equivalentLabel)
        add(equivalentActivity)
        add(suggestionText)
        goalsLine?.let { add(it) }
        for (b in focusButtons) add(b.label)
        add(pauseButtonText)
    }
}

data class OverlayPalette(
    val scrimColor: Int,
    val cardBackground: Int,
    val subSurfaceBackground: Int,
    val borderColor: Int,
    val textPrimary: Int,
    val textSecondary: Int,
    val badgeBackground: Int,
    val badgeText: Int,
    val alertSurface: Int,
    val alertText: Int,
    val goalsSurface: Int,
    val goalsBorder: Int,
    val goalsText: Int,
    val primaryBtnBackground: Int,
    val primaryBtnText: Int,
    val secondaryBtnBackground: Int,
    val secondaryBtnText: Int,
    val secondaryBtnBorder: Int,
    val pauseBtnBackground: Int,
    val pauseBtnFill: Int,
    val pauseBtnText: Int,
    val pauseBtnBorder: Int,
    val pauseDisabledText: Int,
    val dividerColor: Int,
)

/**
 * Pure-Kotlin layout, spacing scale, copy, scrim, and WCAG contrast specification
 * for [BlockOverlayManager] (`v1.7.2`), designed to be unit-tested in JVM/Robolectric
 * across 320dp, 360dp, 411dp, tablet, landscape, split-screen, and fontScale 1.0–1.5.
 */
object BlockOverlaySpec {
    // Unified 4 / 8 / 12 / 16 / 20 dp scale
    const val SPACE_XS_DP = 4f
    const val SPACE_SM_DP = 8f
    const val SPACE_MD_DP = 12f
    const val SPACE_LG_DP = 16f
    const val SPACE_XL_DP = 20f

    const val CARD_PADDING_DP = 20f
    const val CARD_BLOCK_GAP_DP = 12f
    const val CARD_INNER_V_PADDING_DP = 8f
    const val CARD_INNER_H_PADDING_DP = 12f
    const val CARD_HORIZONTAL_MARGIN_TOTAL_DP = 32f // 16dp each side
    const val MAX_CARD_WIDTH_DP = 420f
    const val MAX_CARD_HEIGHT_FRACTION = 0.90f
    const val MIN_TOUCH_TARGET_DP = 48
    const val FADE_IN_DURATION_MS = 135L // Within 120–150 ms

    const val TITLE_TEXT_SP = 20f
    const val BODY_TEXT_SP = 13f
    const val LINE_HEIGHT_TITLE_MULT = 1.15f
    const val LINE_HEIGHT_BODY_MULT = 1.28f

    private val duplicateBudgetLeadPatterns = listOf(
        Regex("""^You['’]re\s+\d+m\s+over\s+your\s+\d+m\s+[A-Za-z_ ]+?budget\.\s*""", RegexOption.IGNORE_CASE),
        Regex("""^[A-Za-z_ ]+?\s+is\s+projected\s+\d+m\s+over\s+your\s+\d+m\s+cap\.\s*""", RegexOption.IGNORE_CASE),
        Regex("""^Evening\s+[A-Za-z_ ]+?\s+spike\s*\(\d+m\s*(?:vs|/)\s*\d+m\)\.\s*""", RegexOption.IGNORE_CASE),
        Regex("""^You['’]re\s+on\s+track\s+for\s+\d+m\s+against\s+\d+m\.\s*""", RegexOption.IGNORE_CASE),
        Regex("""^(?:Early|Late|High|Heavy|Weekend|Morning|Midday|Afternoon)\s+[^\n.!?]*\(\s*\d+m\s*(?:vs|/|of|used)?[^\n)]*\)\.\s*""", RegexOption.IGNORE_CASE),
    )

    private val doubleGoalOfRegex = Regex("""\b(\d+m)\s+of\s+\d+m\s+of\s+(Deep\s+Work|Learning)""", RegexOption.IGNORE_CASE)
    private val parensSpentVsLimitRegex = Regex("""\s*\(\s*\d+m\s*(?:vs|/)\s*\d+m(?:\s+limit)?\s*\)""", RegexOption.IGNORE_CASE)
    private val staleGoalMinutesRegex = Regex("""(\d+)m\s+of\s+(Deep\s+Work|Learning)""", RegexOption.IGNORE_CASE)
    private val staleSpentMentionRegex = Regex("""(\d+)\s*m(?:in)?\s+(?:used|spent)""", RegexOption.IGNORE_CASE)
    private val staleLimitMentionRegex = Regex("""(\d+)\s*m(?:in)?\s+(?:limit|cap|budget)""", RegexOption.IGNORE_CASE)
    private val staleOverMentionRegex = Regex("""(\d+)\s*m(?:in)?\s+over""", RegexOption.IGNORE_CASE)

    /** Card width = min(windowWidth - 32dp, 420dp), preserving symmetrical margins. */
    fun computeCardWidthPx(
        windowWidthPx: Int,
        density: Float,
        horizontalCutoutInsetPx: Int = 0,
    ): Int {
        if (windowWidthPx <= 0) return 0
        val margin32 = (CARD_HORIZONTAL_MARGIN_TOTAL_DP * density).roundToInt()
        val cutoutTotal = max(0, horizontalCutoutInsetPx) * 2
        val availableWidth = max(1, windowWidthPx - max(margin32, cutoutTotal))
        val capPx = (MAX_CARD_WIDTH_DP * density).roundToInt()
        return min(availableWidth, capPx).coerceIn(1, windowWidthPx)
    }

    /** Max card height = min(windowHeight - 16dp, 90% of covered height). */
    fun computeMaxCardHeightPx(
        windowHeightPx: Int,
        density: Float,
    ): Int {
        if (windowHeightPx <= 0) return 0
        val fracCap = (windowHeightPx * MAX_CARD_HEIGHT_FRACTION).roundToInt()
        val padCap = windowHeightPx - (SPACE_LG_DP * density).roundToInt()
        return min(fracCap, padCap).coerceIn(1, windowHeightPx)
    }

    /**
     * Single source of truth computing every visible piece of text from [snapshot]
     * at the exact moment of overlay display, preventing header vs suggestion mismatches.
     */
    fun buildRenderModel(
        snapshot: BlockedWindowDecision,
        usedPauses: Int,
        maxPausesPerDay: Int = OverdrawnDecisionEngine.MAX_PAUSES_PER_DAY,
        fontScale: Float = 1.0f,
    ): OverlayRenderModel {
        val summary = buildSummaryCopy(snapshot)
        val eqActivity = NativeEquivalentActivity.forMinutes(max(0, snapshot.overspentMinutes))
        val suggestion = sanitizeOverdrawnSuggestion(snapshot.suggestion, snapshot)
        val goalsLine = buildGoalsLine(snapshot)
        val focusButtons = selectFocusButtons(snapshot)
        val leftPauses = max(0, maxPausesPerDay - max(0, usedPauses))
        val pauseText = if (leftPauses > 0) {
            "Hold to pause 5 min ($leftPauses/$maxPausesPerDay left)"
        } else {
            "No pauses left today (0/$maxPausesPerDay)"
        }
        val pauseMaxLines = if (fontScale <= 1.05f) 1 else 2

        return OverlayRenderModel(
            badgeText = summary.badgeText,
            titleText = summary.titleText,
            summaryLine = summary.summaryLine,
            equivalentLabel = "In that time, you could have:",
            equivalentActivity = eqActivity,
            suggestionText = suggestion,
            goalsLine = goalsLine,
            focusButtons = focusButtons,
            pauseRemaining = leftPauses,
            pauseMaxPerDay = maxPausesPerDay,
            pauseEnabled = leftPauses > 0,
            pauseButtonText = pauseText,
            pauseMaxLines = pauseMaxLines,
        )
    }

    fun buildSummaryCopy(d: BlockedWindowDecision): OverlaySummaryCopy {
        val catUpper = d.categoryName.uppercase(Locale.US)
        val badge = "$catUpper \u2022 BUDGET OVERDRAWN"
        val title = "Budget Overdrawn"
        val spent = max(0, d.spentMinutes)
        val budget = max(0, d.budgetMinutes)
        val over = max(0, spent - budget)
        val summaryLine = "$spent min used \u00b7 $budget min limit \u00b7 $over min over"
        return OverlaySummaryCopy(
            badgeText = badge,
            titleText = title,
            summaryLine = summaryLine,
        )
    }

    /**
     * Deep Work and Learning buttons are each shown only when that goal has remaining time today.
     * When both remain, BlockOverlayManager lays them out side-by-side in one row;
     * when only one remains, it occupies full width; when neither remains, none are shown.
     */
    fun selectFocusButtons(d: BlockedWindowDecision): List<FocusActionSpec> {
        val out = ArrayList<FocusActionSpec>(2)
        if (d.unfinishedDeepWorkMinutes > 0) {
            out.add(FocusActionSpec("Start 25-min Deep Work", "Deep Work", d.unfinishedDeepWorkMinutes))
        }
        if (d.unfinishedLearningMinutes > 0) {
            out.add(FocusActionSpec("Start 25-min Learning", "Learning", d.unfinishedLearningMinutes))
        }
        return out
    }

    fun buildGoalsLine(d: BlockedWindowDecision): String? {
        val parts = ArrayList<String>(2)
        if (d.unfinishedDeepWorkMinutes > 0) {
            parts.add("Deep Work ${d.unfinishedDeepWorkMinutes}m left")
        }
        if (d.unfinishedLearningMinutes > 0) {
            parts.add("Learning ${d.unfinishedLearningMinutes}m left")
        }
        if (parts.isEmpty()) return null
        return "Today's goals: ${parts.joinToString(" \u2022 ")}"
    }

    /**
     * Builds ONE concise, present-tense actionable suggestion sentence guaranteed
     * never to repeat stale or conflicting numbers against [d].
     */
    fun sanitizeOverdrawnSuggestion(raw: String, d: BlockedWindowDecision): String {
        val spent = max(0, d.spentMinutes)
        val budget = max(0, d.budgetMinutes)
        val over = max(0, spent - budget)
        val equiv = NativeEquivalentActivity.forMinutes(over)
        val unfinishedTarget = when {
            d.unfinishedDeepWorkMinutes >= d.unfinishedLearningMinutes && d.unfinishedDeepWorkMinutes > 0 ->
                "${d.unfinishedDeepWorkMinutes}m of Deep Work"
            d.unfinishedLearningMinutes > 0 ->
                "${d.unfinishedLearningMinutes}m of Learning"
            else -> "a 5-min reset"
        }

        // Interpolate dynamic template placeholders strictly from this snapshot.
        var working = raw.trim()
            .replace("{spent}", "${spent}m")
            .replace("{budget}", "${budget}m")
            .replace("{overspent}", "${over}m")
            .replace("{overshoot}", "${over}m")
            .replace("{remaining}", "0m")
            .replace("{unfinishedDW}", "${max(0, d.unfinishedDeepWorkMinutes)}m")
            .replace("{unfinishedLearn}", "${max(0, d.unfinishedLearningMinutes)}m")
            .replace("{unfinishedTarget}", unfinishedTarget)
            .replace("{equiv}", equiv)

        // Strip redundant status / limit lead-in sentences so limit is stated once in the summary line
        // and pre-baked Flutter snapshot counts (e.g. "210m vs 35m") can never disagree with live header spend.
        for (pattern in duplicateBudgetLeadPatterns) {
            working = pattern.replace(working, "").trim()
        }
        working = parensSpentVsLimitRegex.replace(working, "").trim()
        working = doubleGoalOfRegex.replace(working) { m ->
            "${m.groupValues[1]} of ${m.groupValues[2]}"
        }

        // Normalize legacy projection wording if the entire string was a single projection sentence.
        if (working.isEmpty() ||
            working.contains("projected", ignoreCase = true) ||
            working.contains("on track for", ignoreCase = true) ||
            working.contains("Pace heads toward", ignoreCase = true) ||
            working.contains("is heading", ignoreCase = true)
        ) {
            return defaultActionSuggestion(d)
        }

        // Reconcile any explicit live minute figures still present inside the sentence against `d`,
        // while preserving fixed "25m of Deep Work / Learning" focus sprint durations.
        working = staleGoalMinutesRegex.replace(working) { m ->
            val minsParsed = m.groupValues[1].toIntOrNull() ?: 0
            if (minsParsed == 25) return@replace m.value
            val targetCat = m.groupValues[2]
            val mins = if (targetCat.contains("Deep", ignoreCase = true)) {
                d.unfinishedDeepWorkMinutes
            } else {
                d.unfinishedLearningMinutes
            }
            if (mins > 0) "${mins}m of $targetCat" else targetCat
        }
        working = staleSpentMentionRegex.replace(working) { "${spent}m used" }
        working = staleLimitMentionRegex.replace(working) { "${budget}m limit" }
        working = staleOverMentionRegex.replace(working) { "${over}m over" }

        // Ensure strictly ONE crisp sentence.
        working = extractFirstSentence(working)
        if (working.isEmpty()) {
            return defaultActionSuggestion(d)
        }
        return working
    }

    private fun defaultActionSuggestion(d: BlockedWindowDecision): String {
        return when {
            d.unfinishedDeepWorkMinutes > 0 ->
                "Close feeds now and redirect 25 min into Deep Work (${d.unfinishedDeepWorkMinutes}m left today)."
            d.unfinishedLearningMinutes > 0 ->
                "Step away now and redirect 25 min into Learning (${d.unfinishedLearningMinutes}m left today)."
            else ->
                "Close this app now and take a short screen-free reset."
        }
    }

    private fun extractFirstSentence(text: String): String {
        val clean = text.replace(Regex("\\s+"), " ").trim()
        if (clean.isEmpty()) return ""
        val endIdx = clean.indexOfAny(charArrayOf('.', '!', '?'))
        return if (endIdx in 1 until clean.length - 1) {
            clean.substring(0, endIdx + 1).trim()
        } else if (endIdx == -1 && clean.isNotEmpty()) {
            "$clean."
        } else {
            clean
        }
    }

    fun scrimColorFor(style: OverlayBackgroundStyle): Int = when (style) {
        OverlayBackgroundStyle.LIGHT_DIM -> 0x5909090B         // ~35% black dim
        OverlayBackgroundStyle.NO_DIM -> 0x00000000           // Transparent (still consumes touches)
        OverlayBackgroundStyle.DARK -> 0xCC09090B.toInt()     // ~80% dark dim
    }

    fun palette(
        isDark: Boolean,
        backgroundStyle: OverlayBackgroundStyle = OverlayBackgroundStyle.LIGHT_DIM,
    ): OverlayPalette {
        val scrim = scrimColorFor(backgroundStyle)
        return if (isDark) {
            OverlayPalette(
                scrimColor = scrim,
                cardBackground = 0xFF18181B.toInt(),
                subSurfaceBackground = 0xFF232329.toInt(),
                borderColor = 0xFFE4E4E7.toInt(),
                textPrimary = 0xFFFAFAFA.toInt(),
                textSecondary = 0xFFD4D4D8.toInt(),
                badgeBackground = 0xFFFF90E8.toInt(),
                badgeText = 0xFF111111.toInt(),
                alertSurface = 0xFF3B1518.toInt(),
                alertText = 0xFFFCA5A5.toInt(),
                goalsSurface = 0xFF0E2A1B.toInt(),
                goalsBorder = 0xFF22C55E.toInt(),
                goalsText = 0xFF86EFAC.toInt(),
                primaryBtnBackground = 0xFFFF90E8.toInt(),
                primaryBtnText = 0xFF111111.toInt(),
                secondaryBtnBackground = 0xFF27272A.toInt(),
                secondaryBtnText = 0xFFFAFAFA.toInt(),
                secondaryBtnBorder = 0xFFA1A1AA.toInt(),
                pauseBtnBackground = 0xFF1F1F23.toInt(),
                pauseBtnFill = 0xFF4C1D42.toInt(),
                pauseBtnText = 0xFFE4E4E7.toInt(),
                pauseBtnBorder = 0xFF71717A.toInt(),
                pauseDisabledText = 0xFFA1A1AA.toInt(),
                dividerColor = 0xFF3F3F46.toInt(),
            )
        } else {
            OverlayPalette(
                scrimColor = scrim,
                cardBackground = 0xFFF4F4F0.toInt(),
                subSurfaceBackground = 0xFFFFFFFF.toInt(),
                borderColor = 0xFF111111.toInt(),
                textPrimary = 0xFF111827.toInt(),
                textSecondary = 0xFF374151.toInt(),
                badgeBackground = 0xFFFF90E8.toInt(),
                badgeText = 0xFF111111.toInt(),
                alertSurface = 0xFFFEE2E2.toInt(),
                alertText = 0xFF991B1B.toInt(),
                goalsSurface = 0xFFDCFCE7.toInt(),
                goalsBorder = 0xFF15803D.toInt(),
                goalsText = 0xFF14532D.toInt(),
                primaryBtnBackground = 0xFFFF90E8.toInt(),
                primaryBtnText = 0xFF111111.toInt(),
                secondaryBtnBackground = 0xFF111827.toInt(),
                secondaryBtnText = 0xFFFFFFFF.toInt(),
                secondaryBtnBorder = 0xFF111827.toInt(),
                pauseBtnBackground = 0xFFFFFFFF.toInt(),
                pauseBtnFill = 0xFFFCE7F3.toInt(),
                pauseBtnText = 0xFF1F2937.toInt(),
                pauseBtnBorder = 0xFF374151.toInt(),
                pauseDisabledText = 0xFF4B5563.toInt(),
                dividerColor = 0xFFD1D5DB.toInt(),
            )
        }
    }

    /** WCAG 2.1 contrast ratio between opaque ARGB foreground & background colors. */
    fun contrastRatio(fgArgb: Int, bgArgb: Int): Double {
        val l1 = relativeLuminance(fgArgb)
        val l2 = relativeLuminance(bgArgb)
        val hi = max(l1, l2)
        val lo = min(l1, l2)
        return (hi + 0.05) / (lo + 0.05)
    }

    private fun relativeLuminance(argb: Int): Double {
        fun channel(c: Int): Double {
            val srgb = c / 255.0
            return if (srgb <= 0.03928) srgb / 12.92 else ((srgb + 0.055) / 1.055).pow(2.4)
        }
        val r = channel((argb shr 16) and 0xFF)
        val g = channel((argb shr 8) and 0xFF)
        val b = channel(argb and 0xFF)
        return 0.2126 * r + 0.7152 * g + 0.0722 * b
    }
}
