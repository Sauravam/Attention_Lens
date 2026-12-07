package com.attentionlens.attention_lens

import android.content.Context
import android.content.Intent
import android.content.res.Configuration
import android.graphics.Color
import android.graphics.PixelFormat
import android.graphics.Point
import android.graphics.Typeface
import android.graphics.drawable.GradientDrawable
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.provider.Settings
import android.text.TextUtils
import android.view.Gravity
import android.view.KeyEvent
import android.view.MotionEvent
import android.view.View
import android.view.ViewGroup
import android.view.WindowInsets
import android.view.WindowManager
import android.widget.Button
import android.widget.FrameLayout
import android.widget.LinearLayout
import android.widget.ScrollView
import android.widget.TextView
import androidx.core.graphics.Insets
import androidx.core.view.ViewCompat
import androidx.core.view.WindowInsetsCompat
import kotlin.math.max

/**
 * Native Kotlin Neubrutalist overlay renderer (`v1.7`):
 * - Primary path: `TYPE_ACCESSIBILITY_OVERLAY` (requires only Accessibility Service)
 * - Fallback path: `TYPE_APPLICATION_OVERLAY` (when `Settings.canDrawOverlays` is granted)
 * - Coordinates via [SingleOverlayCoordinator] so strictly ONE overlay path ever attaches
 * - Always bounded inside [BlockedWindowDecision.windowBounds] / safe display insets
 *   (status bar, nav bar, cutouts & gesture edges remain untouched and interactive)
 */
class BlockOverlayManager(
    private val context: Context,
    private val useAccessibilityOverlay: Boolean = true,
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

    private inner class OverlayRootLayout(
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
    }

    private class ReusableOverlayHolder(
        val windowKey: String,
        val isDark: Boolean,
        val isSplitOrPartial: Boolean,
        val usableWidthPx: Int,
        val viewportHeightPx: Int,
        val root: FrameLayout,
        val scroll: ScrollView,
        val badgeView: TextView,
        val titleView: TextView,
        val usageLineView: TextView,
        val overdrawnLineView: TextView,
        val eqHeaderView: TextView,
        val eqActivityView: TextView,
        val suggestionView: TextView,
        val goalsView: TextView,
        val homeBtn: Button,
        val focusButtonsContainer: LinearLayout,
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
    ) {
        runOnMain {
            // Never draw over Attention Lens itself or never-block OS/financial apps.
            val safeTargets = targets.filterNot {
                it.packageId == context.packageName ||
                    NeverBlockCatalog.isNeverBlockPackage(it.packageId) ||
                    FinancialAppsCatalog.isFinancialPackage(it.packageId)
            }
            if (!hasOverlayPermission() || safeTargets.isEmpty()) {
                dismissAllInternal("left_app")
                return@runOnMain
            }

            if (!SingleOverlayCoordinator.claimOwnership(owner, safeTargets.firstOrNull()?.packageId)) {
                dismissAllInternal("superseded")
                return@runOnMain
            }

            val desiredKeys = safeTargets.map { it.windowKey }.toSet()
            val toRemove = activeOverlays.keys.filter { !desiredKeys.contains(it) }
            for (k in toRemove) {
                dismissKeyInternal(k, "left_app")
            }

            for (decision in safeTargets) {
                val (usedPauses, _) = getPauseState(context)
                val dark = isDarkTheme()
                val isSplit = decision.isSplitOrPartial
                val bounds = decision.windowBounds ?: computeSafeFallbackScreenBounds()
                val boundsSig = "${bounds.left},${bounds.top},${bounds.right},${bounds.bottom}|$isSplit"
                val (viewportW, viewportH) = currentViewportSize(bounds)
                val layoutSig = "${decision.windowKey}|${decision.categoryId}|$boundsSig|$usedPauses|$dark|$viewportW|$viewportH"

                val existing = activeOverlays[decision.windowKey]
                if (existing != null && existing.signature == layoutSig) {
                    bindHolderContent(
                        holder = existing,
                        decision = decision,
                        usedPauses = usedPauses,
                        onGoHome = onGoHome,
                        onPaused = onPaused,
                    )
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
                    isSplitOrPartial = isSplit,
                    viewportW = viewportW,
                    viewportH = viewportH,
                    onGoHome = onGoHome,
                    onPaused = onPaused,
                )
            }
        }
    }

    fun dismiss(reason: String = "left_app") {
        runOnMain { dismissAllInternal(reason) }
    }

    fun destroy() {
        SingleOverlayCoordinator.unregister(owner)
        runOnMain {
            dismissAllInternal("service_destroyed")
            parkedReusableHolder = null
        }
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
        SingleOverlayCoordinator.noteDismissed(owner, lastPkg)
    }

    private fun computeSafeFallbackScreenBounds(): WindowBounds {
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            val metrics = wm.currentWindowMetrics
            val b = metrics.bounds
            val ins = metrics.windowInsets.getInsetsIgnoringVisibility(
                WindowInsets.Type.systemBars() or
                    WindowInsets.Type.displayCutout() or
                    WindowInsets.Type.systemGestures()
            )
            SystemWindowSafetyGate.clampBoundsToSafeArea(
                targetBounds = WindowBounds(b.left, b.top, b.right, b.bottom),
                screenBounds = WindowBounds(b.left, b.top, b.right, b.bottom),
                insets = SafeInsets(ins.left, ins.top, ins.right, ins.bottom),
            ) ?: WindowBounds(b.left, b.top, b.right, b.bottom)
        } else {
            val pt = Point()
            @Suppress("DEPRECATION")
            wm.defaultDisplay.getRealSize(pt)
            val dp = context.resources.displayMetrics.density
            val topPad = (28 * dp).toInt()
            val botPad = (48 * dp).toInt()
            WindowBounds(0, topPad, pt.x, max(topPad + 120, pt.y - botPad))
        }
    }

    private fun dismissKeyInternal(key: String, reason: String, logEvent: Boolean = true) {
        val holder = activeOverlays.remove(key) ?: return
        holder.root.animate().cancel()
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
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            val b = wm.currentWindowMetrics.bounds
            b.width() to b.height()
        } else {
            val pt = Point()
            @Suppress("DEPRECATION")
            wm.defaultDisplay.getRealSize(pt)
            pt.x to pt.y
        }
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
                1f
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
        isSplitOrPartial: Boolean,
        viewportW: Int,
        viewportH: Int,
        onGoHome: () -> Unit,
        onPaused: () -> Unit,
    ) {
        val layoutType = when {
            useAccessibilityOverlay ->
                WindowManager.LayoutParams.TYPE_ACCESSIBILITY_OVERLAY
            Build.VERSION.SDK_INT >= Build.VERSION_CODES.O ->
                WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY
            else -> @Suppress("DEPRECATION") WindowManager.LayoutParams.TYPE_SYSTEM_ALERT
        }

        // Always attach within the enforced window's safe inset-trimmed rectangle so status bar,
        // navigation bar, display cutouts, system edge gestures, and floating a11y buttons are
        // never obscured and touches outside bounds pass through cleanly.
        val flags = if (isSplitOrPartial) {
            WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE or
                WindowManager.LayoutParams.FLAG_NOT_TOUCH_MODAL or
                WindowManager.LayoutParams.FLAG_WATCH_OUTSIDE_TOUCH
        } else {
            WindowManager.LayoutParams.FLAG_NOT_TOUCH_MODAL or
                WindowManager.LayoutParams.FLAG_WATCH_OUTSIDE_TOUCH
        }

        val winW = max(1, boundedRect.right - boundedRect.left)
        val winH = max(1, boundedRect.bottom - boundedRect.top)
        val params = WindowManager.LayoutParams(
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
        }

        val dp = context.resources.displayMetrics.density
        val hPad = BlockOverlaySpec.computeHorizontalPaddingPx(viewportW, dp, isSplitOrPartial)
        val usableW = max(1, viewportW - (hPad * 2))

        val parked = parkedReusableHolder
        val holder = if (!isSplitOrPartial &&
            parked != null &&
            parked.isDark == isDark &&
            !parked.isSplitOrPartial &&
            parked.usableWidthPx == usableW &&
            parked.viewportHeightPx == viewportH &&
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
                isSplitOrPartial = isSplitOrPartial,
                usableWidthPx = usableW,
                viewportHeightPx = viewportH,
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
            holder.root.alpha = if (shouldAnimateFadeIn()) 0f else 1f
            wm.addView(holder.root, params)
            if (!isSplitOrPartial) {
                holder.root.requestFocus()
            }
            if (shouldAnimateFadeIn()) {
                holder.root.animate()
                    .alpha(1f)
                    .setDuration(BlockOverlaySpec.FADE_IN_DURATION_MS)
                    .start()
            }
            activeOverlays[decision.windowKey] = holder
        } catch (_: Exception) {
            // Fails safely if window permission or token invalidates concurrently
        }
    }

    private fun createOverlayHolder(
        decision: BlockedWindowDecision,
        layoutSig: String,
        isDark: Boolean,
        isSplitOrPartial: Boolean,
        usableWidthPx: Int,
        viewportHeightPx: Int,
    ): ReusableOverlayHolder {
        val dp = context.resources.displayMetrics.density
        fun Int.dpPx(): Int = (this * dp).toInt()
        val p = BlockOverlaySpec.palette(isDark)

        lateinit var holderRef: ReusableOverlayHolder

        val root = OverlayRootLayout(
            ctx = context,
            interceptBack = !isSplitOrPartial,
            onBackGoHome = { holderRef.onGoHomeAction() },
        ).apply {
            setBackgroundColor(p.scrimColor)
            isClickable = true
            isFocusable = !isSplitOrPartial
            isFocusableInTouchMode = !isSplitOrPartial
            importantForAccessibility = View.IMPORTANT_FOR_ACCESSIBILITY_YES
        }

        val baseHPad = BlockOverlaySpec.computeHorizontalPaddingPx(usableWidthPx, dp, isSplitOrPartial)
        val baseVPad = BlockOverlaySpec.computeVerticalPaddingPx(viewportHeightPx, dp, isSplitOrPartial)
        root.setPadding(baseHPad, baseVPad, baseHPad, baseVPad)

        // Apply safe status bar / navigation bar / display cutout insets without clipping
        ViewCompat.setOnApplyWindowInsetsListener(root) { v, windowInsets ->
            val sys: Insets = windowInsets.getInsets(
                WindowInsetsCompat.Type.systemBars() or WindowInsetsCompat.Type.displayCutout()
            )
            v.setPadding(
                max(baseHPad, sys.left + 8.dpPx()),
                max(baseVPad, sys.top + 8.dpPx()),
                max(baseHPad, sys.right + 8.dpPx()),
                max(baseVPad, sys.bottom + 8.dpPx()),
            )
            windowInsets
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            root.setOnApplyWindowInsetsListener { v, insets ->
                val sys = insets.getInsets(
                    WindowInsets.Type.systemBars() or WindowInsets.Type.displayCutout()
                )
                v.setPadding(
                    max(baseHPad, sys.left + 8.dpPx()),
                    max(baseVPad, sys.top + 8.dpPx()),
                    max(baseHPad, sys.right + 8.dpPx()),
                    max(baseVPad, sys.bottom + 8.dpPx()),
                )
                insets
            }
        }

        val cardWidthPx = BlockOverlaySpec.computeCardWidthPx(usableWidthPx, dp, isSplitOrPartial)

        val scroll = ScrollView(context).apply {
            isFillViewport = false
            isVerticalScrollBarEnabled = true
            overScrollMode = View.OVER_SCROLL_IF_CONTENT_SCROLLS
            layoutParams = FrameLayout.LayoutParams(
                cardWidthPx,
                FrameLayout.LayoutParams.WRAP_CONTENT,
                Gravity.CENTER,
            )
        }

        val cardPad = if (isSplitOrPartial) 14.dpPx() else 20.dpPx()
        val card = LinearLayout(context).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(cardPad, cardPad, cardPad, cardPad)
            background = GradientDrawable().apply {
                setColor(p.cardBackground)
                setStroke(2.dpPx(), p.borderColor)
                cornerRadius = 16 * dp
            }
            isClickable = true // Prevent tap inside card from reaching scrim
            layoutParams = FrameLayout.LayoutParams(
                FrameLayout.LayoutParams.MATCH_PARENT,
                FrameLayout.LayoutParams.WRAP_CONTENT,
            )
        }

        // 1. Category pill (wraps safely at >= 1.5 fontScale & 320dp; never clipped)
        val badgeView = TextView(context).apply {
            textSize = 12f
            typeface = boldTypeface
            setTextColor(p.badgeText)
            gravity = Gravity.CENTER
            maxLines = 2
            ellipsize = TextUtils.TruncateAt.END
            setPadding(14.dpPx(), 7.dpPx(), 14.dpPx(), 7.dpPx())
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

        // 2. Headline
        val titleView = TextView(context).apply {
            text = "Budget Overdrawn"
            textSize = if (isSplitOrPartial) 19f else 22f
            typeface = boldTypeface
            setTextColor(p.textPrimary)
            gravity = Gravity.CENTER
            layoutParams = LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT,
                LinearLayout.LayoutParams.WRAP_CONTENT,
            ).apply {
                topMargin = 12.dpPx()
            }
        }

        // 3. Usage / Overdrawn summary alert panel
        val alertBox = LinearLayout(context).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(14.dpPx(), 12.dpPx(), 14.dpPx(), 12.dpPx())
            background = GradientDrawable().apply {
                setColor(p.alertSurface)
                setStroke((1.5f * dp).toInt().coerceAtLeast(1), p.alertText)
                cornerRadius = 10 * dp
            }
            layoutParams = LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT,
                LinearLayout.LayoutParams.WRAP_CONTENT,
            ).apply {
                topMargin = 12.dpPx()
            }
        }

        val usageLineView = TextView(context).apply {
            textSize = 14f
            typeface = boldTypeface
            setTextColor(p.alertText)
            gravity = Gravity.CENTER
        }

        val overdrawnLineView = TextView(context).apply {
            textSize = 14f
            typeface = mediumTypeface
            setTextColor(p.alertText)
            gravity = Gravity.CENTER
            setLineSpacing(2f * dp, 1.15f)
            layoutParams = LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT,
                LinearLayout.LayoutParams.WRAP_CONTENT,
            ).apply {
                topMargin = 4.dpPx()
            }
        }

        alertBox.addView(usageLineView)
        alertBox.addView(overdrawnLineView)

        // 4. Alternative + Actionable Suggestion card
        val infoBox = LinearLayout(context).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(14.dpPx(), 12.dpPx(), 14.dpPx(), 12.dpPx())
            background = GradientDrawable().apply {
                setColor(p.subSurfaceBackground)
                setStroke((1.5f * dp).toInt().coerceAtLeast(1), p.dividerColor)
                cornerRadius = 10 * dp
            }
            layoutParams = LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT,
                LinearLayout.LayoutParams.WRAP_CONTENT,
            ).apply {
                topMargin = 12.dpPx()
            }
        }

        val eqHeaderView = TextView(context).apply {
            text = "In that time, you could have:"
            textSize = 13f
            typeface = mediumTypeface
            setTextColor(p.textSecondary)
            gravity = Gravity.CENTER
        }

        val eqActivityView = TextView(context).apply {
            textSize = 15f
            typeface = boldTypeface
            setTextColor(p.textPrimary)
            gravity = Gravity.CENTER
            layoutParams = LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT,
                LinearLayout.LayoutParams.WRAP_CONTENT,
            ).apply {
                topMargin = 2.dpPx()
            }
        }

        val divider = View(context).apply {
            setBackgroundColor(p.dividerColor)
            layoutParams = LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT,
                max(1, 1.dpPx()),
            ).apply {
                topMargin = 10.dpPx()
                bottomMargin = 10.dpPx()
            }
        }

        val suggestionView = TextView(context).apply {
            textSize = 14f
            typeface = regularTypeface
            setTextColor(p.textPrimary)
            gravity = Gravity.CENTER
            setLineSpacing(2f * dp, 1.2f)
        }

        infoBox.addView(eqHeaderView)
        infoBox.addView(eqActivityView)
        infoBox.addView(divider)
        infoBox.addView(suggestionView)

        // 5. Today's Goals chip (hidden when both Deep Work & Learning goals are complete / 0m)
        val goalsView = TextView(context).apply {
            textSize = 13f
            typeface = boldTypeface
            setTextColor(p.goalsText)
            gravity = Gravity.CENTER
            setPadding(12.dpPx(), 8.dpPx(), 12.dpPx(), 8.dpPx())
            background = GradientDrawable().apply {
                setColor(p.goalsSurface)
                setStroke((1.5f * dp).toInt().coerceAtLeast(1), p.goalsBorder)
                cornerRadius = 8 * dp
            }
            layoutParams = LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT,
                LinearLayout.LayoutParams.WRAP_CONTENT,
            ).apply {
                topMargin = 10.dpPx()
            }
        }

        // 6. Primary CTA: Go Home (minHeight >= 48dp -> 50dp)
        val homeBtn = Button(context).apply {
            text = "Go Home"
            textSize = 15f
            typeface = boldTypeface
            setTextColor(p.primaryBtnText)
            setPadding(16.dpPx(), 10.dpPx(), 16.dpPx(), 10.dpPx())
            background = GradientDrawable().apply {
                setColor(p.primaryBtnBackground)
                setStroke(2.dpPx(), p.borderColor)
                cornerRadius = 10 * dp
            }
            isAllCaps = false
            minHeight = 50.dpPx()
            minimumHeight = 50.dpPx()
            contentDescription = "Go Home. Leaves the overdrawn app and returns to the home screen."
            layoutParams = LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT,
                LinearLayout.LayoutParams.WRAP_CONTENT,
            ).apply {
                topMargin = 14.dpPx()
            }
            setOnClickListener { holderRef.onGoHomeAction() }
        }

        // 7. Secondary Focus Action container (populated dynamically for Deep Work &/or Learning)
        val focusButtonsContainer = LinearLayout(context).apply {
            orientation = LinearLayout.VERTICAL
            layoutParams = LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT,
                LinearLayout.LayoutParams.WRAP_CONTENT,
            )
        }

        // 8. Tertiary Capped Pause Hold Button (integrated fill progress inside one 48dp frame — no grey bar!)
        val pauseContainer = FrameLayout(context).apply {
            minimumHeight = 48.dpPx()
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
                topMargin = 10.dpPx()
            }
        }

        val pauseFillView = View(context).apply {
            setBackgroundColor(p.pauseBtnFill)
            layoutParams = FrameLayout.LayoutParams(
                0,
                FrameLayout.LayoutParams.MATCH_PARENT,
                Gravity.START,
            )
        }

        val pauseLabelView = TextView(context).apply {
            textSize = 13f
            typeface = boldTypeface
            setTextColor(p.pauseBtnText)
            gravity = Gravity.CENTER
            minHeight = 48.dpPx()
            setPadding(14.dpPx(), 10.dpPx(), 14.dpPx(), 10.dpPx())
            layoutParams = FrameLayout.LayoutParams(
                FrameLayout.LayoutParams.MATCH_PARENT,
                FrameLayout.LayoutParams.WRAP_CONTENT,
                Gravity.CENTER,
            )
        }

        pauseContainer.addView(pauseFillView)
        pauseContainer.addView(pauseLabelView)

        card.addView(badgeView)
        card.addView(titleView)
        card.addView(alertBox)
        card.addView(infoBox)
        card.addView(goalsView)
        card.addView(homeBtn)
        card.addView(focusButtonsContainer)
        card.addView(pauseContainer)

        scroll.addView(card)
        root.addView(scroll)

        holderRef = ReusableOverlayHolder(
            windowKey = decision.windowKey,
            isDark = isDark,
            isSplitOrPartial = isSplitOrPartial,
            usableWidthPx = usableWidthPx,
            viewportHeightPx = viewportHeightPx,
            root = root,
            scroll = scroll,
            badgeView = badgeView,
            titleView = titleView,
            usageLineView = usageLineView,
            overdrawnLineView = overdrawnLineView,
            eqHeaderView = eqHeaderView,
            eqActivityView = eqActivityView,
            suggestionView = suggestionView,
            goalsView = goalsView,
            homeBtn = homeBtn,
            focusButtonsContainer = focusButtonsContainer,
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
        fun Int.dpPx(): Int = (this * dp).toInt()
        val p = BlockOverlaySpec.palette(holder.isDark)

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

        val summary = BlockOverlaySpec.buildSummaryCopy(decision)
        holder.root.contentDescription =
            "Budget Overdrawn screen for ${decision.categoryName}. ${summary.overdrawnLine} Choose Go Home, Start Focus, or Hold to Pause."
        holder.badgeView.text = summary.badgeText
        holder.titleView.text = summary.titleText
        holder.usageLineView.text = summary.usageLine
        holder.overdrawnLineView.text = summary.overdrawnLine
        holder.eqActivityView.text = decision.equivalentActivity
        holder.suggestionView.text = BlockOverlaySpec.sanitizeOverdrawnSuggestion(decision.suggestion, decision)

        val goalsLine = BlockOverlaySpec.buildGoalsLine(decision)
        if (goalsLine != null) {
            holder.goalsView.text = goalsLine
            holder.goalsView.visibility = View.VISIBLE
        } else {
            holder.goalsView.visibility = View.GONE
        }

        // Populate Focus buttons dynamically (shows both Deep Work & Learning when both unfinished)
        holder.focusButtonsContainer.removeAllViews()
        val focusSpecs = BlockOverlaySpec.selectFocusButtons(decision)
        for (spec in focusSpecs) {
            val btn = Button(context).apply {
                text = spec.label
                textSize = 14f
                typeface = boldTypeface
                setTextColor(p.secondaryBtnText)
                setPadding(16.dpPx(), 10.dpPx(), 16.dpPx(), 10.dpPx())
                background = GradientDrawable().apply {
                    setColor(p.secondaryBtnBackground)
                    setStroke(2.dpPx(), p.secondaryBtnBorder)
                    cornerRadius = 10 * dp
                }
                isAllCaps = false
                minHeight = 48.dpPx()
                minimumHeight = 48.dpPx()
                contentDescription = "${spec.label} Focus Timer session."
                layoutParams = LinearLayout.LayoutParams(
                    LinearLayout.LayoutParams.MATCH_PARENT,
                    LinearLayout.LayoutParams.WRAP_CONTENT,
                ).apply {
                    topMargin = 10.dpPx()
                }
                setOnClickListener { holder.onStartFocusAction(spec.categoryName) }
            }
            holder.focusButtonsContainer.addView(btn)
        }

        // Bind hold-to-pause progress button without any extra bar beneath
        val leftPauses = (MAX_PAUSES_PER_DAY - usedPauses).coerceAtLeast(0)
        holder.pauseFillView.layoutParams = (holder.pauseFillView.layoutParams as FrameLayout.LayoutParams).apply {
            width = 0
        }
        holder.pauseFillView.requestLayout()

        if (leftPauses > 0) {
            holder.pauseContainer.isEnabled = true
            holder.pauseContainer.alpha = 1f
            holder.pauseLabelView.setTextColor(p.pauseBtnText)
            holder.pauseLabelView.text =
                "Hold 1.5s: Pause protection 5 min ($leftPauses/$MAX_PAUSES_PER_DAY left)"
            holder.pauseContainer.contentDescription =
                "Hold to pause protection for 5 minutes. $leftPauses pauses remaining today."

            var holdStart = 0L
            var triggered = false
            val tickRunnable = object : Runnable {
                override fun run() {
                    val elapsed = System.currentTimeMillis() - holdStart
                    val pct = (elapsed.toFloat() / HOLD_DURATION_MS.toFloat()).coerceIn(0f, 1f)
                    val totalW = holder.pauseContainer.width.coerceAtLeast(1)
                    holder.pauseFillView.layoutParams =
                        (holder.pauseFillView.layoutParams as FrameLayout.LayoutParams).apply {
                            width = (totalW * pct).toInt()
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
            holder.pauseLabelView.text =
                "Pause limit reached (0/$MAX_PAUSES_PER_DAY left today)"
            holder.pauseContainer.contentDescription =
                "Daily pause limit reached. Zero pauses remaining today."
        }
    }
}
