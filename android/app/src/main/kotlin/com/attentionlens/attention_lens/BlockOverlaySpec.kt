package com.attentionlens.attention_lens

import java.util.Locale
import kotlin.math.max
import kotlin.math.min
import kotlin.math.pow
import kotlin.math.roundToInt

data class OverlaySummaryCopy(
    val badgeText: String,
    val titleText: String,
    val usageLine: String,
    val overdrawnLine: String,
)

data class FocusActionSpec(
    val label: String,
    val categoryName: String,
    val remainingMinutes: Int,
)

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
 * Pure-Kotlin layout, copy, button, and WCAG contrast specification for
 * [BlockOverlayManager], designed to be unit-tested in JVM JUnit across
 * 320dp, 360dp, 411dp, tablet, split-screen, landscape, and fontScale 1.0–1.5.
 */
object BlockOverlaySpec {
    const val MAX_CARD_WIDTH_DP = 420f
    const val VIEWPORT_WIDTH_FRACTION = 0.92f
    const val MIN_TOUCH_TARGET_DP = 48
    const val FADE_IN_DURATION_MS = 130L

    fun computeCardWidthPx(
        usableWidthPx: Int,
        density: Float,
        isSplitOrPartial: Boolean,
    ): Int {
        if (usableWidthPx <= 0) return 0
        if (isSplitOrPartial) return usableWidthPx
        val maxPx = (MAX_CARD_WIDTH_DP * density).roundToInt()
        val desired = (usableWidthPx * VIEWPORT_WIDTH_FRACTION).roundToInt()
        return min(desired, maxPx).coerceIn(1, usableWidthPx)
    }

    fun computeVerticalPaddingPx(heightPx: Int, density: Float, isSplitOrPartial: Boolean): Int {
        val baseDp = if (isSplitOrPartial || heightPx < (480f * density)) 12f else 20f
        return (baseDp * density).roundToInt()
    }

    fun computeHorizontalPaddingPx(widthPx: Int, density: Float, isSplitOrPartial: Boolean): Int {
        val baseDp = if (isSplitOrPartial || widthPx < (340f * density)) 12f else 16f
        return (baseDp * density).roundToInt()
    }

    fun buildSummaryCopy(d: BlockedWindowDecision): OverlaySummaryCopy {
        val catUpper = d.categoryName.uppercase(Locale.US)
        val badge = "$catUpper \u2022 BUDGET OVERDRAWN"
        val title = "Budget Overdrawn"
        val usageLine = if (d.budgetMinutes <= 0) {
            "${d.spentMinutes} min used today \u2022 0 min limit"
        } else {
            "${d.spentMinutes} min used / ${d.budgetMinutes} min limit"
        }
        val overdrawnLine = when {
            d.budgetMinutes <= 0 ->
                "You've used ${d.spentMinutes} min with a 0 min ${d.categoryName} budget."
            d.overspentMinutes <= 0 ->
                "You've reached your ${d.budgetMinutes} min ${d.categoryName} budget."
            else ->
                "You're ${d.overspentMinutes} min over your ${d.budgetMinutes} min ${d.categoryName} budget."
        }
        return OverlaySummaryCopy(
            badgeText = badge,
            titleText = title,
            usageLine = usageLine,
            overdrawnLine = overdrawnLine,
        )
    }

    fun selectFocusButtons(d: BlockedWindowDecision): List<FocusActionSpec> {
        val hasDw = d.unfinishedDeepWorkMinutes > 0
        val hasLearn = d.unfinishedLearningMinutes > 0
        return when {
            hasDw && hasLearn -> listOf(
                FocusActionSpec("Start 25-min Deep Work", "Deep Work", d.unfinishedDeepWorkMinutes),
                FocusActionSpec("Start 25-min Learning", "Learning", d.unfinishedLearningMinutes),
            )
            hasDw -> listOf(
                FocusActionSpec("Start 25-min Deep Work", "Deep Work", d.unfinishedDeepWorkMinutes),
            )
            hasLearn -> listOf(
                FocusActionSpec("Start 25-min Learning", "Learning", d.unfinishedLearningMinutes),
            )
            else -> listOf(
                FocusActionSpec("Start 25-min Focus Session", "Deep Work", 0),
            )
        }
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

    /** Clean present-tense suggestion — removes stale projection language when already overdrawn. */
    fun sanitizeOverdrawnSuggestion(raw: String, d: BlockedWindowDecision): String {
        val trimmed = raw.trim()
        if (trimmed.isEmpty()) {
            return if (d.unfinishedDeepWorkMinutes > 0) {
                "Close feeds now and start 25 min of Deep Work (${d.unfinishedDeepWorkMinutes}m left today)."
            } else if (d.unfinishedLearningMinutes > 0) {
                "Step away now and start 25 min of Learning (${d.unfinishedLearningMinutes}m left today)."
            } else {
                "Step away from this app and take a short screen-free reset."
            }
        }
        // Normalize any legacy projection phrasing if an older snapshot/string arrives
        if (trimmed.contains("projected", ignoreCase = true) ||
            trimmed.contains("on track for", ignoreCase = true) ||
            trimmed.contains("heading ", ignoreCase = true)
        ) {
            val actionHint = if (d.unfinishedDeepWorkMinutes >= d.unfinishedLearningMinutes && d.unfinishedDeepWorkMinutes > 0) {
                "Start a 25-min Deep Work session instead."
            } else if (d.unfinishedLearningMinutes > 0) {
                "Start a 25-min Learning session instead."
            } else {
                "Swap this screen time for: ${d.equivalentActivity}."
            }
            return "You're ${max(0, d.overspentMinutes)}m over your ${d.budgetMinutes}m ${d.categoryName} budget. $actionHint"
        }
        return trimmed
    }

    fun palette(isDark: Boolean): OverlayPalette {
        return if (isDark) {
            OverlayPalette(
                scrimColor = 0xE609090B.toInt(),          // 90% opaque dark scrim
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
                scrimColor = 0xE009090B.toInt(),          // 88% opaque dark scrim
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
