package com.attentionlens.attention_lens

import android.content.Context
import android.content.Intent
import android.content.res.Configuration
import android.graphics.PixelFormat
import android.graphics.Typeface
import android.graphics.drawable.GradientDrawable
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.provider.Settings
import android.util.TypedValue
import android.view.Gravity
import android.view.KeyEvent
import android.view.MotionEvent
import android.view.View
import android.view.ViewGroup
import android.view.WindowManager
import android.widget.Button
import android.widget.FrameLayout
import android.widget.LinearLayout
import android.widget.ScrollView
import android.widget.TextView
import androidx.core.widget.TextViewCompat
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt

/**
 * Native Kotlin Neubrutalist overlay renderer (`v1.7.2`):
 * - Covers the enforced app window edge-to-edge (status bar & 3-button nav bar remain free;
 *   in gesture navigation the bottom strip is visually covered cleanly).
 * - Renders Light dim (35% black default) / No dim / Dark scrim on a single view, consuming
 *   100% of touches inside covered bounds across edges and corners.
 * - Coordinates transient audio focus via [OverlayAudioFocusCoordinator] and releases cleanly
 *   on every dismiss/teardown path.
 * - Keeps buttons pinned at the bottom of a vertically/horizontally centered compact card while
 *   only the content region scrolls if fontScale or narrow viewports require it.
 */
class BlockOverlayManager(
    private val context: Context,
    private val useAccessibilityOverlay: Boolean = true,
    private val audioFocusBackend: AudioFocusBackend = AndroidAudioFocusBackend(context),
) {
    private val owner = if (useAccessibilityOverlay) {
        SingleOverlayCoordinator.Owner.ACCESSIBILITY
    } else {
        SingleOverlayCoordinator.Owner.MONITOR_FALLBACK
    }

    init {
        SingleOverlayCoordinator.register(owner, this)
    }

    companion object {
        const val MAX_PAUSES_PER_DAY = OverdrawnDecisionEngine.MAX_PAUSES_PER_DAY
        private const val HOLD_DURATION_MS = 1500L

        fun getPauseState(context: Context): Pair<Int, Long> =
            NativeSnapshotStore.getPauseState(context)

        fun isPausedNow(context: Context): Boolean {
            val (_, until) = NativeSnapshotStore.getPauseState(context)
            return System.currentTimeMillis() < until
        }

        fun activate5MinPause(
            context: Context,
            categoryId: String,
            overspendMinutes: Int,
            packageId: String = "",
        ): Boolean = NativeSnapshotStore.activate5MinPause(
            context = context,
            categoryId = categoryId,
            packageId = packageId,
            overspendMinutes = overspendMinutes,
        )
    }

    /**
     * Root scrim container that covers the enforced app window edge-to-edge and consumes
     * every touch/scroll/swipe that misses the inner card, even in `NO_DIM` mode.
     */
    internal class OverlayRootLayout(
        ctx: Context,
        private val interceptBack: Boolean,
        private val onBackGoHome: () -> Unit,
    ) : FrameLayout(ctx) {
        override fun dispatchKeyEvent(event: KeyEvent): Boolean {
            if (interceptBack &&
                event.keyCode == KeyEvent.KEYCODE_BACK &&
                event.action == KeyEvent.ACTION_UP
            ) {
                onBackGoHome()
                return true
            }
            return super.dispatchKeyEvent(event)
        }

        override fun onTouchEvent(event: MotionEvent): Boolean = true
    }

    /**
     * Vertical LinearLayout that caps card height to `maxHeightPx`, keeps pinned action
     * buttons visible at all font scales, and bounds the top ScrollView cleanly so only
     * card content scrolls when vertical space is tight.
     */
    internal class BoundedCardLayout(
        ctx: Context,
        var maxHeightPx: Int,
        private val buttonsTopMarginPx: Int,
    ) : LinearLayout(ctx) {
        init {
            orientation = VERTICAL
        }

        override fun onMeasure(widthMeasureSpec: Int, heightMeasureSpec: Int) {
            if (childCount < 2) {
                super.onMeasure(widthMeasureSpec, heightMeasureSpec)
                return
            }
            val availH = min(
                if (MeasureSpec.getMode(heightMeasureSpec) == MeasureSpec.UNSPECIFIED) {
                    maxHeightPx
                } else {
                    MeasureSpec.getSize(heightMeasureSpec)
                },
                maxHeightPx,
            ).coerceAtLeast(1)

            val padV = paddingTop + paddingBottom
            val padH = paddingLeft + paddingRight
            val outerW = MeasureSpec.getSize(widthMeasureSpec)
            val innerW = max(1, outerW - padH)
            val childWSpec = MeasureSpec.makeMeasureSpec(innerW, MeasureSpec.EXACTLY)

            val contentView = getChildAt(0)
            val buttonsView = getChildAt(1)

            // 1. Always measure pinned buttons first so CTAs never clip or scroll off.
            buttonsView.measure(
                childWSpec,
                MeasureSpec.makeMeasureSpec(availH, MeasureSpec.AT_MOST),
            )
            val buttonsH = if (buttonsView.visibility == View.GONE) 0 else buttonsView.measuredHeight
            val gapH = if (buttonsView.visibility == View.GONE) 0 else buttonsTopMarginPx

            val remainingForContent = max(1, availH - padV - buttonsH - gapH)
            contentView.measure(
                childWSpec,
                MeasureSpec.makeMeasureSpec(remainingForContent, MeasureSpec.AT_MOST),
            )

            val desiredH = min(
                availH,
                padV + contentView.measuredHeight + gapH + buttonsH,
            ).coerceAtLeast(1)
            setMeasuredDimension(outerW, desiredH)
        }
    }

    internal class ReusableOverlayHolder(
        val windowKey: String,
        val isDark: Boolean,
        val bgStyle: OverlayBackgroundStyle,
        val isSplitOrPartial: Boolean,
        val cardWidthPx: Int,
        val maxCardHeightPx: Int,
        val fontScale: Float,
        val root: OverlayRootLayout,
        val card: BoundedCardLayout,
        val contentScroll: ScrollView,
        val badgeView: TextView,
        val titleView: TextView,
        val summaryLineView: TextView,
        val eqHeaderView: TextView,
        val eqActivityView: TextView,
        val suggestionView: TextView,
        val goalsView: TextView,
        val buttonsColumn: LinearLayout,
        val homeBtn: Button,
        val focusRow: LinearLayout,
        val pauseContainer: FrameLayout,
        val pauseFillView: View,
        val pauseLabelView: TextView,
        var decision: BlockedWindowDecision,
        var shownAtMs: Long,
        var signature: String,
        var onGoHomeAction: () -> Unit = {},
        var onStartFocusAction: (String) -> Unit = {},
        var onPauseSuccessAction: () -> Unit = {},
    )

    private val wm = context.getSystemService(Context.WINDOW_SERVICE) as WindowManager
    private val handler = Handler(Looper.getMainLooper())
    private val activeOverlays = LinkedHashMap<String, ReusableOverlayHolder>()
    private var parkedReusableHolder: ReusableOverlayHolder? = null

    private val regularTypeface: Typeface by lazy {
        loadFont("flutter_assets/assets/fonts/SpaceGrotesk-Regular.ttf", Typeface.SANS_SERIF)
    }
    private val mediumTypeface: Typeface by lazy {
        loadFont("flutter_assets/assets/fonts/SpaceGrotesk-Medium.ttf", Typeface.SANS_SERIF)
    }
    private val boldTypeface: Typeface by lazy {
        loadFont("flutter_assets/assets/fonts/SpaceGrotesk-Bold.ttf", Typeface.DEFAULT_BOLD)
    }

    private fun loadFont(assetPath: String, fallback: Typeface): Typeface {
        return try {
            Typeface.createFromAsset(context.assets, assetPath)
        } catch (_: Exception) {
            fallback
        }
    }

    fun isShowing(): Boolean = activeOverlays.isNotEmpty()

    fun hasOverlayPermission(): Boolean {
        if (useAccessibilityOverlay) return true
        return Settings.canDrawOverlays(context)
    }

    fun showTargets(
        targets: List<BlockedWindowDecision>,
        onGoHome: () -> Unit,
        onPaused: () -> Unit = {},
        onRenderResult: ((packageId: String, success: Boolean, mechanism: String, errorDetail: String?) -> Unit)? = null,
    ) {
        val mechName = mechanismName()
        runOnMain {
            // Never draw over Attention Lens itself or never-block OS/financial apps.
            val safeTargets = targets.filterNot {
                it.packageId == context.packageName ||
                    NeverBlockCatalog.isNeverBlockPackage(it.packageId) ||
                    FinancialAppsCatalog.isFinancialPackage(it.packageId)
            }
            if (!hasOverlayPermission() || safeTargets.isEmpty()) {
                val err = if (!hasOverlayPermission()) "NO_OVERLAY_PERMISSION" else "TARGETS_FILTERED_BY_NEVER_BLOCK"
                targets.firstOrNull()?.let { onRenderResult?.invoke(it.packageId, false, mechName, err) }
                dismissAllInternal("left_app")
                return@runOnMain
            }

            if (!SingleOverlayCoordinator.claimOwnership(owner, safeTargets.firstOrNull()?.packageId)) {
                safeTargets.firstOrNull()?.let { onRenderResult?.invoke(it.packageId, false, mechName, "SUPERSEDED_BY_OTHER_OWNER") }
                if (activeOverlays.isNotEmpty()) {
                    dismissAllInternal("superseded")
                }
                return@runOnMain
            }

            val desiredKeys = safeTargets.map { it.windowKey }.toSet()
            val toRemove = activeOverlays.keys.filter { !desiredKeys.contains(it) }
            for (k in toRemove) {
                dismissKeyInternal(k, "left_app")
            }

            val screenBounds = OverlayInsetsHelper.readScreenBounds(context)
            val bgStyle = NativeSnapshotStore.getOverlayBackgroundStyle(context)
            val pauseAudio = NativeSnapshotStore.isPauseAudioOnOverlayEnabled(context)

            for (decision in safeTargets) {
                val (usedPauses, _) = getPauseState(context)
                val dark = isDarkTheme()
                val isSplit = decision.isSplitOrPartial
                val bounds = decision.windowBounds ?: computeSafeFallbackScreenBounds()
                val boundsSig = "${bounds.left},${bounds.top},${bounds.right},${bounds.bottom}|$isSplit"
                val (viewportW, viewportH) = currentViewportSize(bounds)
                val fontScale = context.resources.configuration.fontScale.coerceIn(0.85f, 2.0f)
                val cutoutPadH = OverlayInsetsHelper.readHorizontalCutoutInset(context, bounds, screenBounds)
                val layoutSig =
                    "${decision.windowKey}|${decision.categoryId}|$boundsSig|$usedPauses|$dark|${bgStyle.prefValue}|$fontScale|$cutoutPadH|$viewportW|$viewportH"

                val existing = activeOverlays[decision.windowKey]
                if (existing != null && existing.signature == layoutSig) {
                    existing.root.animate().cancel()
                    existing.root.visibility = View.VISIBLE
                    existing.root.alpha = 1f
                    bindHolderContent(
                        holder = existing,
                        decision = decision,
                        usedPauses = usedPauses,
                        onGoHome = onGoHome,
                        onPaused = onPaused,
                    )
                    OverlayAudioFocusCoordinator.acquireIfEnabled(audioFocusBackend, pauseAudio)
                    onRenderResult?.invoke(decision.packageId, true, mechName, "rebound_existing")
                    continue
                }

                if (existing != null) {
                    dismissKeyInternal(decision.windowKey, "left_app", logEvent = false)
                }

                addOrReuseOverlayWindow(
                    decision = decision,
                    boundedRect = bounds,
                    layoutSig = layoutSig,
                    usedPauses = usedPauses,
                    isDark = dark,
                    bgStyle = bgStyle,
                    pauseAudio = pauseAudio,
                    isSplitOrPartial = isSplit,
                    viewportW = viewportW,
                    viewportH = viewportH,
                    cutoutHorizontalInsetPx = cutoutPadH,
                    fontScale = fontScale,
                    onGoHome = onGoHome,
                    onPaused = onPaused,
                    onRenderResult = onRenderResult,
                )
            }
        }
    }

    fun dismiss(reason: String = "left_app") {
        runOnMain { dismissAllInternal(reason) }
    }

    fun destroy() {
        SingleOverlayCoordinator.unregister(owner, this)
        runOnMain {
            dismissAllInternal("service_destroyed")
            parkedReusableHolder = null
            if (!SingleOverlayCoordinator.isAnyOverlayShowing()) {
                OverlayAudioFocusCoordinator.release(audioFocusBackend)
            }
        }
    }

    /**
     * Renders a clean 3-second test card bypassing the safety gate for Overlay Doctor
     * ("Test overlay now") so window bounds & OEM rendering can be verified directly.
     */
    fun showTestOverlayCard(
        onResult: (success: Boolean, mechanism: String, errorDetail: String?) -> Unit,
    ) {
        val mechName = mechanismName()
        if (!hasOverlayPermission()) {
            onResult(false, mechName, "NO_OVERLAY_PERMISSION")
            return
        }
        runOnMain {
            val safeRect = computeSafeFallbackScreenBounds()
            val screenBounds = OverlayInsetsHelper.readScreenBounds(context)
            val params = buildWindowLayoutParams(
                boundedRect = safeRect,
                isSplitOrPartial = true,
            )
            val dp = context.resources.displayMetrics.density
            val isDark = isDarkTheme()
            val bgStyle = NativeSnapshotStore.getOverlayBackgroundStyle(context)
            val p = BlockOverlaySpec.palette(isDark, bgStyle)
            val winW = max(1, safeRect.right - safeRect.left)
            val cutoutPad = OverlayInsetsHelper.readHorizontalCutoutInset(context, safeRect, screenBounds)
            val cardW = BlockOverlaySpec.computeCardWidthPx(winW, dp, cutoutPad)

            val container = OverlayRootLayout(
                ctx = context,
                interceptBack = false,
                onBackGoHome = {},
            ).apply {
                setBackgroundColor(p.scrimColor)
                setPadding(0, 0, 0, 0)
            }

            val card = LinearLayout(context).apply {
                orientation = LinearLayout.VERTICAL
                setPadding((20 * dp).toInt(), (20 * dp).toInt(), (20 * dp).toInt(), (20 * dp).toInt())
                isClickable = true
                background = GradientDrawable().apply {
                    setColor(p.cardBackground)
                    setStroke((2 * dp).toInt(), p.borderColor)
                    cornerRadius = 16 * dp
                }
            }
            val title = TextView(context).apply {
                text = "Overlay Test Successful ($mechName)"
                setTextSize(TypedValue.COMPLEX_UNIT_SP, 16f)
                typeface = boldTypeface
                includeFontPadding = false
                setTextColor(p.textPrimary)
                gravity = Gravity.CENTER
            }
            val body = TextView(context).apply {
                text = "Edge-to-edge bounds active ($bgStyle). Dismissing in 3 seconds."
                setTextSize(TypedValue.COMPLEX_UNIT_SP, 13f)
                typeface = regularTypeface
                includeFontPadding = false
                setTextColor(p.textSecondary)
                gravity = Gravity.CENTER
                setPadding(0, (12 * dp).toInt(), 0, (12 * dp).toInt())
            }
            val dismissBtn = Button(context).apply {
                text = "Dismiss Now"
                setTextSize(TypedValue.COMPLEX_UNIT_SP, 14f)
                typeface = boldTypeface
                includeFontPadding = false
                setTextColor(p.primaryBtnText)
                isAllCaps = false
                minHeight = (48 * dp).toInt()
                minimumHeight = (48 * dp).toInt()
                background = GradientDrawable().apply {
                    setColor(p.primaryBtnBackground)
                    setStroke((2 * dp).toInt(), p.borderColor)
                    cornerRadius = 10 * dp
                }
            }
            card.addView(title)
            card.addView(body)
            card.addView(dismissBtn)
            container.addView(
                card,
                FrameLayout.LayoutParams(
                    cardW,
                    FrameLayout.LayoutParams.WRAP_CONTENT,
                    Gravity.CENTER,
                ),
            )
            fun removeTestView() {
                try {
                    if (container.parent != null) {
                        wm.removeViewImmediate(container)
                    }
                } catch (_: Exception) {}
            }
            dismissBtn.setOnClickListener { removeTestView() }
            try {
                wm.addView(container, params)
                handler.postDelayed({ removeTestView() }, 3000L)
                onResult(true, mechName, null)
            } catch (e: Exception) {
                onResult(false, mechName, "${e.javaClass.simpleName}: ${e.message}")
            }
        }
    }

    /** Builds WindowManager.LayoutParams covering exact screen bounds with zero double-insets. */
    internal fun buildWindowLayoutParams(
        boundedRect: WindowBounds,
        isSplitOrPartial: Boolean,
    ): WindowManager.LayoutParams {
        val layoutType = when {
            useAccessibilityOverlay ->
                WindowManager.LayoutParams.TYPE_ACCESSIBILITY_OVERLAY
            Build.VERSION.SDK_INT >= Build.VERSION_CODES.O ->
                WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY
            else -> @Suppress("DEPRECATION") WindowManager.LayoutParams.TYPE_SYSTEM_ALERT
        }

        var flags = WindowManager.LayoutParams.FLAG_NOT_TOUCH_MODAL or
            WindowManager.LayoutParams.FLAG_WATCH_OUTSIDE_TOUCH or
            WindowManager.LayoutParams.FLAG_LAYOUT_IN_SCREEN
        if (isSplitOrPartial) {
            flags = flags or WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE
        }

        val winW = max(1, boundedRect.right - boundedRect.left)
        val winH = max(1, boundedRect.bottom - boundedRect.top)
        return WindowManager.LayoutParams(
            winW,
            winH,
            boundedRect.left,
            boundedRect.top,
            layoutType,
            flags,
            PixelFormat.TRANSLUCENT,
        ).apply {
            gravity = Gravity.TOP or Gravity.START
            softInputMode = WindowManager.LayoutParams.SOFT_INPUT_STATE_ALWAYS_HIDDEN
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                fitInsetsTypes = 0
                layoutInDisplayCutoutMode =
                    WindowManager.LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_ALWAYS
            } else if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                layoutInDisplayCutoutMode =
                    WindowManager.LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_SHORT_EDGES
            }
        }
    }

    /** Creates and populates an overlay view holder for unit/layout verification or live display. */
    internal fun buildBoundHolderForTest(
        decision: BlockedWindowDecision,
        usedPauses: Int = 0,
        isDark: Boolean = false,
        bgStyle: OverlayBackgroundStyle = OverlayBackgroundStyle.LIGHT_DIM,
        viewportWidthPx: Int,
        viewportHeightPx: Int,
        cutoutHorizontalInsetPx: Int = 0,
        fontScale: Float = context.resources.configuration.fontScale,
    ): ReusableOverlayHolder {
        val holder = createOverlayHolder(
            decision = decision,
            layoutSig = "test",
            isDark = isDark,
            bgStyle = bgStyle,
            isSplitOrPartial = decision.isSplitOrPartial,
            viewportWidthPx = viewportWidthPx,
            viewportHeightPx = viewportHeightPx,
            cutoutHorizontalInsetPx = cutoutHorizontalInsetPx,
            fontScale = fontScale,
        )
        bindHolderContent(
            holder = holder,
            decision = decision,
            usedPauses = usedPauses,
            onGoHome = {},
            onPaused = {},
        )
        return holder
    }

    private fun mechanismName(): String = when {
        useAccessibilityOverlay -> "TYPE_ACCESSIBILITY_OVERLAY"
        Build.VERSION.SDK_INT >= Build.VERSION_CODES.O -> "TYPE_APPLICATION_OVERLAY"
        else -> "TYPE_SYSTEM_ALERT"
    }

    private fun runOnMain(block: () -> Unit) {
        if (Looper.myLooper() == Looper.getMainLooper()) {
            block()
        } else {
            handler.post(block)
        }
    }

    private fun dismissAllInternal(reason: String) {
        val lastPkg = activeOverlays.values.firstOrNull()?.decision?.packageId
        val keys = activeOverlays.keys.toList()
        for (k in keys) {
            dismissKeyInternal(k, reason)
        }
        if (keys.isNotEmpty() || SingleOverlayCoordinator.currentOwner() == owner) {
            SingleOverlayCoordinator.noteDismissed(owner, lastPkg)
        }
        if (!SingleOverlayCoordinator.isAnyOverlayShowing()) {
            OverlayAudioFocusCoordinator.release(audioFocusBackend)
        }
    }

    internal fun computeSafeFallbackScreenBounds(): WindowBounds {
        val screenBounds = OverlayInsetsHelper.readScreenBounds(context)
        val insets = OverlayInsetsHelper.readOverlayExclusionInsets(context)
        return SystemWindowSafetyGate.clampBoundsToSafeArea(
            targetBounds = screenBounds,
            screenBounds = screenBounds,
            insets = insets,
        ) ?: screenBounds
    }

    private fun dismissKeyInternal(key: String, reason: String, logEvent: Boolean = true) {
        val holder = activeOverlays.remove(key) ?: return
        holder.root.animate().cancel()
        holder.root.alpha = 1f
        try {
            wm.removeViewImmediate(holder.root)
        } catch (_: Exception) {
            try {
                wm.removeView(holder.root)
            } catch (_: Exception) {}
        }

        // Park clean view hierarchy for instant view reuse on next open
        if (!holder.isSplitOrPartial && parkedReusableHolder == null) {
            parkedReusableHolder = holder
        }

        if (activeOverlays.isEmpty() && !SingleOverlayCoordinator.isAnyOverlayShowing()) {
            OverlayAudioFocusCoordinator.release(audioFocusBackend)
        }

        if (logEvent) {
            val durSec = ((System.currentTimeMillis() - holder.shownAtMs) / 1000L)
                .toInt()
                .coerceAtLeast(1)
            val d = holder.decision
            NativeSnapshotStore.appendOverlayEvent(
                context = context,
                trigger = "overdrawn_overlay",
                categoryId = d.categoryId,
                packageId = d.packageId,
                overspendMinutes = d.overspentMinutes,
                shownAtMs = holder.shownAtMs,
                durationSeconds = durSec,
                userAction = reason,
                reasoningText = "Budget Overdrawn (${d.spentMinutes}m / ${d.budgetMinutes}m) over ${d.packageId}.",
            )
        }
    }

    private fun currentViewportSize(bounds: WindowBounds?): Pair<Int, Int> {
        if (bounds != null && bounds.right > bounds.left && bounds.bottom > bounds.top) {
            return (bounds.right - bounds.left) to (bounds.bottom - bounds.top)
        }
        val b = OverlayInsetsHelper.readScreenBounds(context)
        return (b.right - b.left) to (b.bottom - b.top)
    }

    private fun isDarkTheme(): Boolean {
        val mode = NativeSnapshotStore.prefs(context)
            .getString("flutter.attention_lens_theme_mode", null)
        if (mode == "dark") return true
        if (mode == "light") return false
        val mask = context.resources.configuration.uiMode and Configuration.UI_MODE_NIGHT_MASK
        return mask == Configuration.UI_MODE_NIGHT_YES
    }

    private fun shouldAnimateFadeIn(): Boolean {
        return try {
            Settings.Global.getFloat(
                context.contentResolver,
                Settings.Global.ANIMATOR_DURATION_SCALE,
                1f,
            ) > 0f
        } catch (_: Exception) {
            true
        }
    }

    private fun addOrReuseOverlayWindow(
        decision: BlockedWindowDecision,
        boundedRect: WindowBounds,
        layoutSig: String,
        usedPauses: Int,
        isDark: Boolean,
        bgStyle: OverlayBackgroundStyle,
        pauseAudio: Boolean,
        isSplitOrPartial: Boolean,
        viewportW: Int,
        viewportH: Int,
        cutoutHorizontalInsetPx: Int,
        fontScale: Float,
        onGoHome: () -> Unit,
        onPaused: () -> Unit,
        onRenderResult: ((packageId: String, success: Boolean, mechanism: String, errorDetail: String?) -> Unit)? = null,
    ) {
        val mechName = mechanismName()
        val params = buildWindowLayoutParams(boundedRect, isSplitOrPartial)
        val dp = context.resources.displayMetrics.density
        val cardW = BlockOverlaySpec.computeCardWidthPx(viewportW, dp, cutoutHorizontalInsetPx)
        val maxCardH = BlockOverlaySpec.computeMaxCardHeightPx(viewportH, dp)

        val parked = parkedReusableHolder
        val holder = if (!isSplitOrPartial &&
            parked != null &&
            parked.isDark == isDark &&
            parked.bgStyle == bgStyle &&
            !parked.isSplitOrPartial &&
            parked.cardWidthPx == cardW &&
            parked.maxCardHeightPx == maxCardH &&
            parked.fontScale == fontScale &&
            parked.root.parent == null
        ) {
            parkedReusableHolder = null
            parked.signature = layoutSig
            parked.shownAtMs = System.currentTimeMillis()
            parked
        } else {
            createOverlayHolder(
                decision = decision,
                layoutSig = layoutSig,
                isDark = isDark,
                bgStyle = bgStyle,
                isSplitOrPartial = isSplitOrPartial,
                viewportWidthPx = viewportW,
                viewportHeightPx = viewportH,
                cutoutHorizontalInsetPx = cutoutHorizontalInsetPx,
                fontScale = fontScale,
            )
        }

        bindHolderContent(
            holder = holder,
            decision = decision,
            usedPauses = usedPauses,
            onGoHome = onGoHome,
            onPaused = onPaused,
        )

        try {
            holder.root.animate().cancel()
            val animateFade = shouldAnimateFadeIn()
            holder.root.visibility = View.VISIBLE
            holder.root.alpha = if (animateFade) 0f else 1f
            wm.addView(holder.root, params)
            if (animateFade) {
                holder.root.animate()
                    .alpha(1f)
                    .setDuration(BlockOverlaySpec.FADE_IN_DURATION_MS)
                    .start()
            }
            if (!isSplitOrPartial) {
                holder.root.requestFocus()
            }
            activeOverlays[decision.windowKey] = holder
            OverlayAudioFocusCoordinator.acquireIfEnabled(audioFocusBackend, pauseAudio)
            onRenderResult?.invoke(decision.packageId, true, mechName, null)
        } catch (e: Exception) {
            holder.root.animate().cancel()
            holder.root.alpha = 1f
            if (activeOverlays.isEmpty() && !SingleOverlayCoordinator.isAnyOverlayShowing()) {
                OverlayAudioFocusCoordinator.release(audioFocusBackend)
            }
            onRenderResult?.invoke(
                decision.packageId,
                false,
                mechName,
                "${e.javaClass.simpleName}: ${e.message}",
            )
        }
    }

    private fun createOverlayHolder(
        decision: BlockedWindowDecision,
        layoutSig: String,
        isDark: Boolean,
        bgStyle: OverlayBackgroundStyle,
        isSplitOrPartial: Boolean,
        viewportWidthPx: Int,
        viewportHeightPx: Int,
        cutoutHorizontalInsetPx: Int,
        fontScale: Float,
    ): ReusableOverlayHolder {
        val dp = context.resources.displayMetrics.density
        val scaledDensity = dp * fontScale.coerceIn(0.85f, 2.0f)
        fun Float.dpPx(): Int = (this * dp).roundToInt()
        fun Int.dpPx(): Int = (this * dp).roundToInt()
        fun Float.spLinePx(): Int = (this * scaledDensity).roundToInt()

        val p = BlockOverlaySpec.palette(isDark, bgStyle)
        lateinit var holderRef: ReusableOverlayHolder

        val root = OverlayRootLayout(
            ctx = context,
            interceptBack = !isSplitOrPartial,
            onBackGoHome = { holderRef.onGoHomeAction() },
        ).apply {
            setBackgroundColor(p.scrimColor)
            setPadding(0, 0, 0, 0)
            isClickable = true
            isFocusable = !isSplitOrPartial
            isFocusableInTouchMode = !isSplitOrPartial
            importantForAccessibility = View.IMPORTANT_FOR_ACCESSIBILITY_YES
        }

        val cardWidthPx = BlockOverlaySpec.computeCardWidthPx(
            viewportWidthPx,
            dp,
            cutoutHorizontalInsetPx,
        )
        val maxCardHeightPx = BlockOverlaySpec.computeMaxCardHeightPx(viewportHeightPx, dp)
        val blockGap = BlockOverlaySpec.CARD_BLOCK_GAP_DP.dpPx() // 12dp
        val cardPad = BlockOverlaySpec.CARD_PADDING_DP.dpPx() // 20dp
        val innerH = BlockOverlaySpec.CARD_INNER_H_PADDING_DP.dpPx() // 12dp
        val innerV = BlockOverlaySpec.CARD_INNER_V_PADDING_DP.dpPx() // 8dp

        val card = BoundedCardLayout(
            ctx = context,
            maxHeightPx = maxCardHeightPx,
            buttonsTopMarginPx = blockGap,
        ).apply {
            setPadding(cardPad, cardPad, cardPad, cardPad)
            background = GradientDrawable().apply {
                setColor(p.cardBackground)
                setStroke(2.dpPx(), p.borderColor)
                cornerRadius = 16 * dp
            }
            isClickable = true
            layoutParams = FrameLayout.LayoutParams(
                cardWidthPx,
                FrameLayout.LayoutParams.WRAP_CONTENT,
                Gravity.CENTER,
            )
        }

        val contentScroll = ScrollView(context).apply {
            isFillViewport = false
            isVerticalScrollBarEnabled = true
            overScrollMode = View.OVER_SCROLL_IF_CONTENT_SCROLLS
            layoutParams = LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT,
                LinearLayout.LayoutParams.WRAP_CONTENT,
            )
        }

        val contentColumn = LinearLayout(context).apply {
            orientation = LinearLayout.VERTICAL
            layoutParams = FrameLayout.LayoutParams(
                FrameLayout.LayoutParams.MATCH_PARENT,
                FrameLayout.LayoutParams.WRAP_CONTENT,
            )
        }

        // 1. Category chip
        val badgeView = TextView(context).apply {
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 11f)
            typeface = boldTypeface
            includeFontPadding = false
            TextViewCompat.setLineHeight(this, (11f * BlockOverlaySpec.LINE_HEIGHT_BODY_MULT).spLinePx())
            setTextColor(p.badgeText)
            gravity = Gravity.CENTER
            maxLines = 2
            setPadding(innerH, 4.dpPx(), innerH, 4.dpPx())
            background = GradientDrawable().apply {
                setColor(p.badgeBackground)
                setStroke((1.5f * dp).toInt().coerceAtLeast(1), p.borderColor)
                cornerRadius = 999f
            }
            layoutParams = LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.WRAP_CONTENT,
                LinearLayout.LayoutParams.WRAP_CONTENT,
            ).apply {
                gravity = Gravity.CENTER_HORIZONTAL
            }
        }

        // 2. Title ("Budget Overdrawn") with ~1.15 line height
        val titleView = TextView(context).apply {
            text = "Budget Overdrawn"
            setTextSize(TypedValue.COMPLEX_UNIT_SP, BlockOverlaySpec.TITLE_TEXT_SP)
            typeface = boldTypeface
            includeFontPadding = false
            TextViewCompat.setLineHeight(
                this,
                (BlockOverlaySpec.TITLE_TEXT_SP * BlockOverlaySpec.LINE_HEIGHT_TITLE_MULT).spLinePx(),
            )
            setTextColor(p.textPrimary)
            gravity = Gravity.CENTER
            layoutParams = LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT,
                LinearLayout.LayoutParams.WRAP_CONTENT,
            ).apply {
                topMargin = blockGap
            }
        }

        // 3. Single summary line ("213 min used · 35 min limit · 178 min over")
        val alertBox = LinearLayout(context).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(innerH, innerV, innerH, innerV)
            background = GradientDrawable().apply {
                setColor(p.alertSurface)
                setStroke((1.5f * dp).toInt().coerceAtLeast(1), p.alertText)
                cornerRadius = 10 * dp
            }
            layoutParams = LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT,
                LinearLayout.LayoutParams.WRAP_CONTENT,
            ).apply {
                topMargin = blockGap
            }
        }

        val summaryLineView = TextView(context).apply {
            setTextSize(TypedValue.COMPLEX_UNIT_SP, BlockOverlaySpec.BODY_TEXT_SP)
            typeface = boldTypeface
            includeFontPadding = false
            TextViewCompat.setLineHeight(
                this,
                (BlockOverlaySpec.BODY_TEXT_SP * BlockOverlaySpec.LINE_HEIGHT_BODY_MULT).spLinePx(),
            )
            setTextColor(p.alertText)
            gravity = Gravity.CENTER
        }
        alertBox.addView(summaryLineView)

        // 4. Equivalent-activity + 1 suggestion sentence block (consistent 8dp inside)
        val infoBox = LinearLayout(context).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(innerH, innerV, innerH, innerV)
            background = GradientDrawable().apply {
                setColor(p.subSurfaceBackground)
                setStroke((1.5f * dp).toInt().coerceAtLeast(1), p.dividerColor)
                cornerRadius = 10 * dp
            }
            layoutParams = LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT,
                LinearLayout.LayoutParams.WRAP_CONTENT,
            ).apply {
                topMargin = blockGap
            }
        }

        val eqHeaderView = TextView(context).apply {
            text = "In that time, you could have:"
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 12f)
            typeface = mediumTypeface
            includeFontPadding = false
            TextViewCompat.setLineHeight(this, (12f * BlockOverlaySpec.LINE_HEIGHT_BODY_MULT).spLinePx())
            setTextColor(p.textSecondary)
            gravity = Gravity.CENTER
        }

        val eqActivityView = TextView(context).apply {
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 14f)
            typeface = boldTypeface
            includeFontPadding = false
            TextViewCompat.setLineHeight(this, (14f * BlockOverlaySpec.LINE_HEIGHT_BODY_MULT).spLinePx())
            setTextColor(p.textPrimary)
            gravity = Gravity.CENTER
            layoutParams = LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT,
                LinearLayout.LayoutParams.WRAP_CONTENT,
            ).apply {
                topMargin = 4.dpPx()
            }
        }

        val divider = View(context).apply {
            setBackgroundColor(p.dividerColor)
            layoutParams = LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT,
                max(1, 1.dpPx()),
            ).apply {
                topMargin = innerV
                bottomMargin = innerV
            }
        }

        val suggestionView = TextView(context).apply {
            setTextSize(TypedValue.COMPLEX_UNIT_SP, BlockOverlaySpec.BODY_TEXT_SP)
            typeface = regularTypeface
            includeFontPadding = false
            TextViewCompat.setLineHeight(
                this,
                (BlockOverlaySpec.BODY_TEXT_SP * BlockOverlaySpec.LINE_HEIGHT_BODY_MULT).spLinePx(),
            )
            setTextColor(p.textPrimary)
            gravity = Gravity.CENTER
        }

        infoBox.addView(eqHeaderView)
        infoBox.addView(eqActivityView)
        infoBox.addView(divider)
        infoBox.addView(suggestionView)

        // 5. Optional Today's Goals chip
        val goalsView = TextView(context).apply {
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 12f)
            typeface = boldTypeface
            includeFontPadding = false
            TextViewCompat.setLineHeight(this, (12f * BlockOverlaySpec.LINE_HEIGHT_BODY_MULT).spLinePx())
            setTextColor(p.goalsText)
            gravity = Gravity.CENTER
            setPadding(innerH, innerV, innerH, innerV)
            background = GradientDrawable().apply {
                setColor(p.goalsSurface)
                setStroke((1.5f * dp).toInt().coerceAtLeast(1), p.goalsBorder)
                cornerRadius = 8 * dp
            }
            layoutParams = LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT,
                LinearLayout.LayoutParams.WRAP_CONTENT,
            ).apply {
                topMargin = blockGap
            }
        }

        contentColumn.addView(badgeView)
        contentColumn.addView(titleView)
        contentColumn.addView(alertBox)
        contentColumn.addView(infoBox)
        contentColumn.addView(goalsView)
        contentScroll.addView(contentColumn)

        // 6. Pinned Buttons Column (stays visible even if content scrolls at 1.3x+ fontScale)
        val buttonsColumn = LinearLayout(context).apply {
            orientation = LinearLayout.VERTICAL
            layoutParams = LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT,
                LinearLayout.LayoutParams.WRAP_CONTENT,
            ).apply {
                topMargin = blockGap
            }
        }

        val homeBtn = Button(context).apply {
            text = "Go Home"
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 15f)
            typeface = boldTypeface
            includeFontPadding = false
            TextViewCompat.setLineHeight(this, (15f * 1.15f).spLinePx())
            setTextColor(p.primaryBtnText)
            setPadding(innerH, innerV, innerH, innerV)
            background = GradientDrawable().apply {
                setColor(p.primaryBtnBackground)
                setStroke(2.dpPx(), p.borderColor)
                cornerRadius = 10 * dp
            }
            isAllCaps = false
            minHeight = BlockOverlaySpec.MIN_TOUCH_TARGET_DP.dpPx()
            minimumHeight = BlockOverlaySpec.MIN_TOUCH_TARGET_DP.dpPx()
            stateListAnimator = null
            contentDescription = "Go Home. Leaves the overdrawn app and returns to the home screen."
            layoutParams = LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT,
                LinearLayout.LayoutParams.WRAP_CONTENT,
            )
            setOnClickListener { holderRef.onGoHomeAction() }
        }

        val focusRow = object : LinearLayout(context) {
            override fun onMeasure(widthMeasureSpec: Int, heightMeasureSpec: Int) {
                super.onMeasure(widthMeasureSpec, heightMeasureSpec)
                if (childCount == 2) {
                    val c0 = getChildAt(0)
                    val c1 = getChildAt(1)
                    val maxH = max(c0.measuredHeight, c1.measuredHeight)
                    if (c0.measuredHeight != maxH || c1.measuredHeight != maxH) {
                        val hSpec = MeasureSpec.makeMeasureSpec(maxH, MeasureSpec.EXACTLY)
                        if (c0.measuredHeight != maxH) {
                            c0.measure(MeasureSpec.makeMeasureSpec(c0.measuredWidth, MeasureSpec.EXACTLY), hSpec)
                        }
                        if (c1.measuredHeight != maxH) {
                            c1.measure(MeasureSpec.makeMeasureSpec(c1.measuredWidth, MeasureSpec.EXACTLY), hSpec)
                        }
                        setMeasuredDimension(measuredWidth, max(measuredHeight, paddingTop + paddingBottom + maxH))
                    }
                }
            }
        }.apply {
            orientation = LinearLayout.HORIZONTAL
            isBaselineAligned = false
            layoutParams = LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT,
                LinearLayout.LayoutParams.WRAP_CONTENT,
            ).apply {
                topMargin = innerV
            }
        }

        val pauseContainer = FrameLayout(context).apply {
            minimumHeight = BlockOverlaySpec.MIN_TOUCH_TARGET_DP.dpPx()
            clipToOutline = true
            background = GradientDrawable().apply {
                setColor(p.pauseBtnBackground)
                setStroke((1.5f * dp).toInt().coerceAtLeast(1), p.pauseBtnBorder)
                cornerRadius = 10 * dp
            }
            layoutParams = LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT,
                LinearLayout.LayoutParams.WRAP_CONTENT,
            ).apply {
                topMargin = innerV
            }
        }

        val pauseFillView = View(context).apply {
            setBackgroundColor(p.pauseBtnFill)
            layoutParams = FrameLayout.LayoutParams(
                0,
                0,
                Gravity.START,
            )
        }

        val pauseLabelView = TextView(context).apply {
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 13f)
            typeface = boldTypeface
            includeFontPadding = false
            TextViewCompat.setLineHeight(this, (13f * 1.2f).spLinePx())
            setTextColor(p.pauseBtnText)
            gravity = Gravity.CENTER
            minHeight = BlockOverlaySpec.MIN_TOUCH_TARGET_DP.dpPx()
            setPadding(8.dpPx(), innerV, 8.dpPx(), innerV)
            layoutParams = FrameLayout.LayoutParams(
                FrameLayout.LayoutParams.MATCH_PARENT,
                FrameLayout.LayoutParams.WRAP_CONTENT,
                Gravity.CENTER,
            )
        }

        pauseContainer.addView(pauseFillView)
        pauseContainer.addView(pauseLabelView)

        buttonsColumn.addView(homeBtn)
        buttonsColumn.addView(focusRow)
        buttonsColumn.addView(pauseContainer)

        card.addView(contentScroll)
        card.addView(buttonsColumn)
        root.addView(card)

        holderRef = ReusableOverlayHolder(
            windowKey = decision.windowKey,
            isDark = isDark,
            bgStyle = bgStyle,
            isSplitOrPartial = isSplitOrPartial,
            cardWidthPx = cardWidthPx,
            maxCardHeightPx = maxCardHeightPx,
            fontScale = fontScale,
            root = root,
            card = card,
            contentScroll = contentScroll,
            badgeView = badgeView,
            titleView = titleView,
            summaryLineView = summaryLineView,
            eqHeaderView = eqHeaderView,
            eqActivityView = eqActivityView,
            suggestionView = suggestionView,
            goalsView = goalsView,
            buttonsColumn = buttonsColumn,
            homeBtn = homeBtn,
            focusRow = focusRow,
            pauseContainer = pauseContainer,
            pauseFillView = pauseFillView,
            pauseLabelView = pauseLabelView,
            decision = decision,
            shownAtMs = System.currentTimeMillis(),
            signature = layoutSig,
        )
        return holderRef
    }

    private fun bindHolderContent(
        holder: ReusableOverlayHolder,
        decision: BlockedWindowDecision,
        usedPauses: Int,
        onGoHome: () -> Unit,
        onPaused: () -> Unit,
    ) {
        val dp = context.resources.displayMetrics.density
        val scaledDensity = dp * holder.fontScale.coerceIn(0.85f, 2.0f)
        fun Int.dpPx(): Int = (this * dp).roundToInt()
        fun Float.spLinePx(): Int = (this * scaledDensity).roundToInt()
        val p = BlockOverlaySpec.palette(holder.isDark, holder.bgStyle)
        val model = BlockOverlaySpec.buildRenderModel(
            snapshot = decision,
            usedPauses = usedPauses,
            maxPausesPerDay = MAX_PAUSES_PER_DAY,
            fontScale = holder.fontScale,
        )

        holder.decision = decision
        holder.onGoHomeAction = {
            dismissKeyInternal(decision.windowKey, "went_home")
            onGoHome()
        }
        holder.onStartFocusAction = { focusCatName ->
            dismissKeyInternal(decision.windowKey, "started_focus")
            val intent = Intent(context, MainActivity::class.java).apply {
                flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP
                putExtra("deep_link_route", "/timer")
                putExtra("focus_category", focusCatName)
                putExtra("focus_minutes", 25)
            }
            context.startActivity(intent)
        }
        holder.onPauseSuccessAction = {
            dismissAllInternal("paused")
            onPaused()
        }

        holder.root.contentDescription =
            "Budget Overdrawn screen for ${decision.categoryName}. ${model.summaryLine}. App underneath is not usable."
        holder.badgeView.text = model.badgeText
        holder.titleView.text = model.titleText
        holder.summaryLineView.text = model.summaryLine
        holder.eqHeaderView.text = model.equivalentLabel
        holder.eqActivityView.text = model.equivalentActivity
        holder.suggestionView.text = model.suggestionText

        if (model.goalsLine != null) {
            holder.goalsView.text = model.goalsLine
            holder.goalsView.visibility = View.VISIBLE
        } else {
            holder.goalsView.visibility = View.GONE
        }

        // Populate Focus CTA row: side-by-side when both goals remain, full-width when 1, hidden when 0.
        holder.focusRow.removeAllViews()
        val focusSpecs = model.focusButtons
        if (focusSpecs.isEmpty()) {
            holder.focusRow.visibility = View.GONE
        } else {
            holder.focusRow.visibility = View.VISIBLE
            val sideBySide = focusSpecs.size == 2
            for (idx in focusSpecs.indices) {
                val spec = focusSpecs[idx]
                val btn = Button(context).apply {
                    text = spec.label
                    setTextSize(TypedValue.COMPLEX_UNIT_SP, 13f)
                    typeface = boldTypeface
                    includeFontPadding = false
                    TextViewCompat.setLineHeight(this, (13f * 1.2f).spLinePx())
                    setTextColor(p.secondaryBtnText)
                    val hPad = if (sideBySide) 8.dpPx() else 12.dpPx()
                    setPadding(hPad, 8.dpPx(), hPad, 8.dpPx())
                    background = GradientDrawable().apply {
                        setColor(p.secondaryBtnBackground)
                        setStroke(2.dpPx(), p.secondaryBtnBorder)
                        cornerRadius = 10 * dp
                    }
                    isAllCaps = false
                    minHeight = BlockOverlaySpec.MIN_TOUCH_TARGET_DP.dpPx()
                    minimumHeight = BlockOverlaySpec.MIN_TOUCH_TARGET_DP.dpPx()
                    stateListAnimator = null
                    gravity = Gravity.CENTER
                    contentDescription = "${spec.label} Focus Timer session."
                    layoutParams = if (sideBySide) {
                        LinearLayout.LayoutParams(
                            0,
                            LinearLayout.LayoutParams.WRAP_CONTENT,
                            1f,
                        ).apply {
                            if (idx == 0) marginEnd = 8.dpPx()
                        }
                    } else {
                        LinearLayout.LayoutParams(
                            LinearLayout.LayoutParams.MATCH_PARENT,
                            LinearLayout.LayoutParams.WRAP_CONTENT,
                        )
                    }
                    setOnClickListener { holder.onStartFocusAction(spec.categoryName) }
                }
                holder.focusRow.addView(btn)
            }
        }

        // Pause hold-progress button: guaranteed single line at fontScale 1.0, wraps safely at >= 1.3.
        holder.pauseLabelView.maxLines = model.pauseMaxLines
        holder.pauseLabelView.ellipsize = null
        holder.pauseFillView.layoutParams =
            (holder.pauseFillView.layoutParams as FrameLayout.LayoutParams).apply {
                width = 0
                height = 0
            }
        holder.pauseFillView.requestLayout()

        if (model.pauseEnabled) {
            holder.pauseContainer.isEnabled = true
            holder.pauseContainer.alpha = 1f
            holder.pauseLabelView.setTextColor(p.pauseBtnText)
            holder.pauseLabelView.text = model.pauseButtonText
            holder.pauseContainer.contentDescription =
                "Hold to pause protection for 5 minutes. ${model.pauseRemaining} pauses remaining today."

            var holdStart = 0L
            var triggered = false
            val tickRunnable = object : Runnable {
                override fun run() {
                    val elapsed = System.currentTimeMillis() - holdStart
                    val pct = (elapsed.toFloat() / HOLD_DURATION_MS.toFloat()).coerceIn(0f, 1f)
                    val totalW = holder.pauseContainer.width.coerceAtLeast(1)
                    val totalH = holder.pauseContainer.height.coerceAtLeast(1)
                    holder.pauseFillView.layoutParams =
                        (holder.pauseFillView.layoutParams as FrameLayout.LayoutParams).apply {
                            width = (totalW * pct).toInt()
                            height = totalH
                        }
                    holder.pauseFillView.requestLayout()

                    if (elapsed >= HOLD_DURATION_MS && !triggered) {
                        triggered = true
                        val ok = NativeSnapshotStore.activate5MinPause(
                            context = context,
                            categoryId = holder.decision.categoryId,
                            packageId = holder.decision.packageId,
                            overspendMinutes = holder.decision.overspentMinutes,
                        )
                        if (ok) {
                            holder.onPauseSuccessAction()
                        }
                    } else if (!triggered) {
                        handler.postDelayed(this, 30L)
                    }
                }
            }

            holder.pauseContainer.setOnTouchListener { v, ev ->
                when (ev.action) {
                    MotionEvent.ACTION_DOWN -> {
                        holdStart = System.currentTimeMillis()
                        triggered = false
                        handler.removeCallbacks(tickRunnable)
                        handler.post(tickRunnable)
                        true
                    }
                    MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> {
                        handler.removeCallbacks(tickRunnable)
                        if (ev.action == MotionEvent.ACTION_UP) {
                            v.performClick()
                        }
                        if (!triggered) {
                            holder.pauseFillView.layoutParams =
                                (holder.pauseFillView.layoutParams as FrameLayout.LayoutParams).apply {
                                    width = 0
                                }
                            holder.pauseFillView.requestLayout()
                        }
                        true
                    }
                    else -> false
                }
            }
        } else {
            holder.pauseContainer.isEnabled = false
            holder.pauseContainer.alpha = 0.65f
            holder.pauseContainer.setOnTouchListener(null)
            holder.pauseLabelView.setTextColor(p.pauseDisabledText)
            holder.pauseLabelView.text = model.pauseButtonText
            holder.pauseContainer.contentDescription =
                "Daily pause limit reached. Zero pauses remaining today."
        }
    }
}
