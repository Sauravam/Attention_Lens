package com.attentionlens.attention_lens

import android.content.Context
import android.content.res.Configuration
import android.os.Build
import android.os.Looper
import android.util.DisplayMetrics
import android.view.MotionEvent
import android.view.View
import android.view.ViewGroup
import android.view.WindowManager
import android.widget.TextView
import androidx.test.core.app.ApplicationProvider
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.Shadows
import org.robolectric.annotation.Config
import kotlin.math.abs

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34])
class OverlayLayoutAndTouchRobolectricTest {

    private class RecordingAudioFocusBackend : AudioFocusBackend {
        var requestCount = 0
        var abandonCount = 0

        override fun requestTransientFocus(): Boolean {
            requestCount++
            return true
        }

        override fun abandonFocus() {
            abandonCount++
        }
    }

    private fun configuredContext(
        widthDp: Int,
        heightDp: Int,
        density: Float,
        fontScale: Float,
    ): Context {
        val base = ApplicationProvider.getApplicationContext<Context>()
        val cfg = Configuration(base.resources.configuration).apply {
            this.fontScale = fontScale
            densityDpi = (density * DisplayMetrics.DENSITY_DEFAULT).toInt()
            screenWidthDp = widthDp
            screenHeightDp = heightDp
        }
        val ctx = base.createConfigurationContext(cfg)
        ctx.resources.displayMetrics.density = density
        @Suppress("DEPRECATION")
        ctx.resources.displayMetrics.scaledDensity = density * fontScale
        return ctx
    }

    private fun makeDecision(
        winW: Int,
        winH: Int,
        catName: String = "Social",
        unfinishedDw: Int = 120,
        unfinishedLearn: Int = 90,
        isSplit: Boolean = false,
    ) = BlockedWindowDecision(
        windowKey = "0|com.instagram.android",
        packageId = "com.instagram.android",
        categoryId = "social",
        categoryName = catName,
        spentMinutes = 213,
        budgetMinutes = 35,
        overspentMinutes = 178,
        equivalentActivity = NativeEquivalentActivity.forMinutes(178),
        suggestion = "Close feeds and start a focused sprint.",
        unfinishedDeepWorkMinutes = unfinishedDw,
        unfinishedLearningMinutes = unfinishedLearn,
        windowBounds = WindowBounds(0, 0, winW, winH),
        isSplitOrPartial = isSplit,
    )

    private fun measureAndLayoutRoot(
        holder: BlockOverlayManager.ReusableOverlayHolder,
        winW: Int,
        winH: Int,
    ) {
        val wSpec = View.MeasureSpec.makeMeasureSpec(winW, View.MeasureSpec.EXACTLY)
        val hSpec = View.MeasureSpec.makeMeasureSpec(winH, View.MeasureSpec.EXACTLY)
        holder.root.measure(wSpec, hSpec)
        holder.root.layout(0, 0, winW, winH)
    }

    private fun assertNoTruncatedText(view: View, label: String) {
        if (view.visibility != View.VISIBLE) return
        if (view is TextView && view.text.isNotEmpty()) {
            val layout = view.layout
            if (layout != null) {
                for (line in 0 until layout.lineCount) {
                    assertEquals(
                        "Truncated text in $label on line $line: '${view.text}'",
                        0,
                        layout.getEllipsisCount(line),
                    )
                }
            }
        }
        if (view is ViewGroup) {
            for (i in 0 until view.childCount) {
                assertNoTruncatedText(view.getChildAt(i), "$label/$i")
            }
        }
    }

    @Test
    fun layoutCentersWithin2PxWithNoTruncationAndOneLinePauseAcrossFormFactorsAndFontScales() {
        data class Case(
            val name: String,
            val widthDp: Int,
            val heightDp: Int,
            val density: Float,
            val fontScale: Float,
            val catName: String = "Social",
            val dw: Int = 120,
            val learn: Int = 90,
        )

        val cases = listOf(
            Case("320dp @ 1.0", 320, 640, 2.0f, 1.0f),
            Case("360x640 @ 1.0", 360, 640, 2.0f, 1.0f),
            Case("411dp @ 1.0", 411, 860, 2.625f, 1.0f),
            Case("Tablet 800dp @ 1.0", 800, 1280, 2.0f, 1.0f),
            Case("Landscape 640x360 @ 1.0", 640, 360, 2.0f, 1.0f),
            Case("360dp @ 1.3", 360, 640, 2.0f, 1.3f),
            Case("360dp @ 1.5", 360, 640, 2.0f, 1.5f),
            Case("320dp @ 1.5 no goals", 320, 580, 2.0f, 1.5f, dw = 0, learn = 0),
            Case("360dp Deep Work only", 360, 640, 2.0f, 1.0f, dw = 45, learn = 0),
            Case("360dp Learning only", 360, 640, 2.0f, 1.0f, dw = 0, learn = 60),
            Case("360dp Long category", 360, 640, 2.0f, 1.0f, catName = "Streaming & Long-Form Media"),
        )

        for (c in cases) {
            val ctx = configuredContext(c.widthDp, c.heightDp, c.density, c.fontScale)
            val winW = (c.widthDp * c.density).toInt()
            val winH = (c.heightDp * c.density).toInt()
            val mgr = BlockOverlayManager(ctx, useAccessibilityOverlay = true, audioFocusBackend = RecordingAudioFocusBackend())
            val decision = makeDecision(winW, winH, catName = c.catName, unfinishedDw = c.dw, unfinishedLearn = c.learn)

            val holder = mgr.buildBoundHolderForTest(
                decision = decision,
                usedPauses = 1,
                isDark = false,
                bgStyle = OverlayBackgroundStyle.LIGHT_DIM,
                viewportWidthPx = winW,
                viewportHeightPx = winH,
                fontScale = c.fontScale,
            )
            measureAndLayoutRoot(holder, winW, winH)

            val card = holder.card
            val expectedCardW = BlockOverlaySpec.computeCardWidthPx(winW, c.density)
            assertEquals("${c.name}: cardWidth", expectedCardW, card.width)

            val topMargin = card.top
            val botMargin = winH - card.bottom
            val leftMargin = card.left
            val rightMargin = winW - card.right
            assertTrue(
                "${c.name}: vertical centering off ($topMargin vs $botMargin)",
                abs(topMargin - botMargin) <= 2,
            )
            assertTrue(
                "${c.name}: horizontal centering off ($leftMargin vs $rightMargin)",
                abs(leftMargin - rightMargin) <= 2,
            )
            assertTrue("${c.name}: card height <= 90%", card.height <= (winH * 0.90f).toInt() + 2)

            // Assert buttons remain completely visible inside card.
            assertTrue("${c.name}: Go Home visible", holder.homeBtn.bottom <= card.height)
            assertTrue("${c.name}: Pause visible", holder.pauseContainer.bottom <= card.height)

            // On 360x640 @ 1.0 with goals, verify it fits WITHOUT needing ScrollView scrolling.
            if (c.name == "360x640 @ 1.0") {
                val innerContent = holder.contentScroll.getChildAt(0)
                assertTrue(
                    "Expected no scrolling at 360x640@1.0: contentH=${innerContent.height}, scrollH=${holder.contentScroll.height}, cardH=${card.height}, btnColH=${holder.buttonsColumn.height}, homeH=${holder.homeBtn.height}, focusH=${holder.focusRow.height}, pauseH=${holder.pauseContainer.height}, winH=$winH, maxCardH=${card.maxHeightPx}",
                    innerContent.height <= holder.contentScroll.height,
                )
            }

            // Pause label must stay strictly on 1 line at fontScale 1.0.
            if (c.fontScale <= 1.0f) {
                assertEquals(
                    "${c.name}: Pause label wrapped (${holder.pauseLabelView.lineCount} lines): '${holder.pauseLabelView.text}'",
                    1,
                    holder.pauseLabelView.lineCount,
                )
            }

            assertNoTruncatedText(card, c.name)
            SingleOverlayCoordinator.unregister(SingleOverlayCoordinator.Owner.ACCESSIBILITY, mgr)
        }
    }

    @Test
    fun windowBoundsMatchAppWindowWithoutGestureStripSubtraction() {
        // Reproduce exact Vivo Android 16 gesture-nav insets:
        // statusBars.top = 75, systemGestures = 45L / 45R / 33B (ignored!), tappable = 0 bottom
        val exclusionGesture = SystemWindowSafetyGate.computeOverlayExclusionInsets(
            statusTop = 75,
            navBottom = 33,
            tappableBottom = 0,
            isGestureNav = true,
        )
        assertEquals(SafeInsets(left = 0, top = 75, right = 0, bottom = 0), exclusionGesture)

        val screen = WindowBounds(0, 0, 720, 1600)
        val appFullscreen = WindowBounds(0, 0, 720, 1600)
        val clamped = SystemWindowSafetyGate.clampBoundsToSafeArea(
            targetBounds = appFullscreen,
            screenBounds = screen,
            insets = exclusionGesture,
        )
        // Edge-to-edge left/right/bottom with status bar free at top!
        assertEquals(WindowBounds(0, 75, 720, 1600), clamped)

        // Check WindowManager.LayoutParams honors exact (0, 75, 720, 1525)
        val ctx = configuredContext(360, 800, 2.0f, 1.0f)
        val mgr = BlockOverlayManager(ctx, useAccessibilityOverlay = true, audioFocusBackend = RecordingAudioFocusBackend())
        val params = mgr.buildWindowLayoutParams(clamped!!, isSplitOrPartial = false)
        assertEquals(0, params.x)
        assertEquals(75, params.y)
        assertEquals(720, params.width)
        assertEquals(1525, params.height)
        assertTrue((params.flags and WindowManager.LayoutParams.FLAG_LAYOUT_IN_SCREEN) != 0)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            assertEquals(0, params.fitInsetsTypes)
        }

        // In 3-button nav, bottom navigation buttons stay free while left/right stay edge-to-edge.
        val exclusionThreeButton = SystemWindowSafetyGate.computeOverlayExclusionInsets(
            statusTop = 75,
            navBottom = 96,
            tappableBottom = 96,
            isGestureNav = false,
        )
        assertEquals(SafeInsets(0, 75, 0, 96), exclusionThreeButton)
        assertEquals(
            WindowBounds(0, 75, 720, 1504),
            SystemWindowSafetyGate.clampBoundsToSafeArea(appFullscreen, screen, exclusionThreeButton),
        )
        SingleOverlayCoordinator.unregister(SingleOverlayCoordinator.Owner.ACCESSIBILITY, mgr)
    }

    @Test
    fun coveredAreaConsumesTouchesAtEdgesAndCornersAcrossAllBackgroundStyles() {
        val winW = 720
        val winH = 1525
        val ctx = configuredContext(360, 800, 2.0f, 1.0f)

        for (style in OverlayBackgroundStyle.values()) {
            val mgr = BlockOverlayManager(ctx, useAccessibilityOverlay = true, audioFocusBackend = RecordingAudioFocusBackend())
            val holder = mgr.buildBoundHolderForTest(
                decision = makeDecision(winW, winH),
                isDark = false,
                bgStyle = style,
                viewportWidthPx = winW,
                viewportHeightPx = winH,
                fontScale = 1.0f,
            )
            measureAndLayoutRoot(holder, winW, winH)

            val points = listOf(
                0f to 0f,                        // top-left corner
                (winW - 1f) to 0f,               // top-right corner
                0f to (winH - 1f),               // bottom-left corner
                (winW - 1f) to (winH - 1f),      // bottom-right corner
                0f to (winH / 2f),               // far left edge
                (winW - 1f) to (winH / 2f),      // far right edge
                (winW / 2f) to (winH - 1f),      // bottom edge
            )
            for ((x, y) in points) {
                val down = MotionEvent.obtain(100L, 100L, MotionEvent.ACTION_DOWN, x, y, 0)
                val up = MotionEvent.obtain(100L, 120L, MotionEvent.ACTION_UP, x, y, 0)
                assertTrue(
                    "Touch DOWN at ($x, $y) not consumed in $style",
                    holder.root.dispatchTouchEvent(down),
                )
                assertTrue(
                    "Touch UP at ($x, $y) not consumed in $style",
                    holder.root.dispatchTouchEvent(up),
                )
                down.recycle()
                up.recycle()
            }
            SingleOverlayCoordinator.unregister(SingleOverlayCoordinator.Owner.ACCESSIBILITY, mgr)
        }
    }

    @Test
    fun audioFocusRequestedOnShowAndAbandonedOnEveryRemovalPath() {
        OverlayAudioFocusCoordinator.release()
        val backend = RecordingAudioFocusBackend()
        val ctx = configuredContext(360, 800, 2.0f, 1.0f)
        NativeSnapshotStore.prefs(ctx).edit()
            .putBoolean("flutter.overlay_pause_audio_enabled", true)
            .commit()

        val mgr = BlockOverlayManager(ctx, useAccessibilityOverlay = true, audioFocusBackend = backend)
        SingleOverlayCoordinator.noteDismissed(SingleOverlayCoordinator.Owner.NONE, null, 0L)
        SingleOverlayCoordinator.dismissAll("test_init")

        val decision = makeDecision(720, 1525).copy(windowBounds = WindowBounds(0, 75, 720, 1600))
        mgr.showTargets(listOf(decision), onGoHome = {})
        Shadows.shadowOf(Looper.getMainLooper()).idle()

        assertTrue(mgr.isShowing())
        assertEquals(1, backend.requestCount)
        assertTrue(OverlayAudioFocusCoordinator.isHoldingFocus())

        // Removal path 1: dismiss("left_app")
        mgr.dismiss("left_app")
        Shadows.shadowOf(Looper.getMainLooper()).idle()
        assertFalse(mgr.isShowing())
        assertEquals(1, backend.abandonCount)
        assertFalse(OverlayAudioFocusCoordinator.isHoldingFocus())

        // Re-show and remove via path 2: destroy() (onUnbind / onDestroy)
        val futureDecision = decision
        SingleOverlayCoordinator.noteDismissed(SingleOverlayCoordinator.Owner.NONE, null, 0L)
        mgr.showTargets(listOf(futureDecision), onGoHome = {})
        Shadows.shadowOf(Looper.getMainLooper()).idle()
        assertEquals(2, backend.requestCount)
        assertTrue(OverlayAudioFocusCoordinator.isHoldingFocus())

        mgr.destroy()
        Shadows.shadowOf(Looper.getMainLooper()).idle()
        assertEquals(2, backend.abandonCount)
        assertFalse(OverlayAudioFocusCoordinator.isHoldingFocus())

        // Disabled setting must NEVER request focus.
        NativeSnapshotStore.prefs(ctx).edit()
            .putBoolean("flutter.overlay_pause_audio_enabled", false)
            .commit()
        val mgr2 = BlockOverlayManager(ctx, useAccessibilityOverlay = true, audioFocusBackend = backend)
        SingleOverlayCoordinator.noteDismissed(SingleOverlayCoordinator.Owner.NONE, null, 0L)
        mgr2.showTargets(listOf(decision), onGoHome = {})
        Shadows.shadowOf(Looper.getMainLooper()).idle()
        assertEquals(2, backend.requestCount)
        mgr2.destroy()
        Shadows.shadowOf(Looper.getMainLooper()).idle()
        OverlayAudioFocusCoordinator.release()
    }
}
