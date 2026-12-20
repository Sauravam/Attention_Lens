package com.attentionlens.attention_lens

import android.accessibilityservice.AccessibilityService
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.graphics.Insets
import android.graphics.Point
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.provider.Settings
import android.text.InputType
import android.content.pm.ApplicationInfo
import android.util.Log
import android.view.WindowInsets
import android.view.WindowManager
import android.view.accessibility.AccessibilityEvent
import android.view.accessibility.AccessibilityNodeInfo
import android.view.accessibility.AccessibilityWindowInfo
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicBoolean
import kotlin.math.max

/**
 * Primary native enforcement & content engine (`v1.7`):
 * - Driven strictly by live `getWindows()` hierarchy via [SystemWindowSafetyGate] + [OverdrawnDecisionEngine].
 * - Never relies on cached historical foreground packages or negative deny-lists.
 * - Periodic ~500ms live gate re-verification while any overlay is shown (`<= 2.5s` stale self-dismiss).
 * - Immediate fail-safe cleanup on `onUnbind`, `onInterrupt`, `onDestroy`, screen off, Payment mode,
 *   financial/UPI 10s cool-down, system windows, OEM sidebars, Credential Manager, and OAuth flows.
 */
class AttentionAccessibilityService : AccessibilityService() {

    companion object {
        private const val DEBOUNCE_WINDOW_MS = 150L
        private const val CONTENT_SCAN_THROTTLE_MS = 1000L
        private const val LIVE_TICK_INTERVAL_MS = 2500L
        private const val OVERLAY_VERIFY_INTERVAL_MS = 500L
        private const val MAX_OVERLAY_UNVERIFIED_MS = 2500L
        private const val USAGE_RECONCILE_INTERVAL_TICKS = 12 // ~30s @ 2.5s tick

        @Volatile
        var instance: AttentionAccessibilityService? = null
            private set

        @Volatile
        var eventSink: ((Map<String, Any?>) -> Unit)? = null

        @Volatile
        var latestVisibleWindows: List<VisibleWindowInfo> = emptyList()
            private set

        @Volatile
        var lastSafetyGateReason: String? = null
            private set

        @Volatile
        var lastFinancialEventPackage: String? = null
            private set

        @Volatile
        var lastFinancialEventAtMs: Long = 0L
            private set

        fun isServiceEnabled(context: Context): Boolean {
            if (instance != null) return true
            val expected = "${context.packageName}/${AttentionAccessibilityService::class.java.name}"
            val enabled = Settings.Secure.getString(
                context.contentResolver,
                Settings.Secure.ENABLED_ACCESSIBILITY_SERVICES
            ) ?: return false
            return enabled.split(':').any { it.equals(expected, ignoreCase = true) }
        }

        fun requestReevaluate() {
            instance?.scheduleImmediateEvaluation()
        }

        fun requestDisableForPaymentMode() {
            val svc = instance ?: run {
                SingleOverlayCoordinator.dismissAll("payment_mode")
                return
            }
            svc.disableForPaymentMode()
        }
    }

    private val handler = Handler(Looper.getMainLooper())
    private val decisionExecutor = Executors.newSingleThreadExecutor()
    private val isDestroyed = AtomicBoolean(false)
    private lateinit var overlayManager: BlockOverlayManager
    private lateinit var fallbackOverlayManager: BlockOverlayManager
    private lateinit var engine: OverdrawnDecisionEngine
    private var liveTickCount = 0

    @Volatile
    private var screenInteractive = true
    private var lastContentScanMs = 0L
    private var lastContentSignature = ""
    private var lastContentEmitMs = 0L
    private var lastForegroundContentPkg: String? = null
    @Volatile
    private var lastTickAtMs = 0L
    @Volatile
    private var lastOverlayVerifiedAtMs = 0L
    @Volatile
    private var sensitiveFieldFocusedPkg: String? = null
    @Volatile
    private var activeAccountingCategories: Set<String> = emptySet()
    @Volatile
    private var activeAccountingPackages: Set<String> = emptySet()

    private val screenReceiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) {
            when (intent.action) {
                Intent.ACTION_SCREEN_OFF,
                Intent.ACTION_USER_BACKGROUND -> {
                    screenInteractive = false
                    dismissImmediately("screen_or_user_switch")
                    OverlayAudioFocusCoordinator.release()
                }
                Intent.ACTION_PACKAGE_ADDED,
                Intent.ACTION_PACKAGE_CHANGED,
                Intent.ACTION_PACKAGE_REMOVED -> {
                    RuntimeSafetyResolver.invalidate()
                }
                Intent.ACTION_SCREEN_ON,
                Intent.ACTION_USER_PRESENT,
                Intent.ACTION_TIME_CHANGED,
                Intent.ACTION_TIMEZONE_CHANGED,
                Intent.ACTION_DATE_CHANGED -> {
                    screenInteractive = NativeSnapshotStore.isScreenInteractive(this@AttentionAccessibilityService)
                    lastTickAtMs = System.currentTimeMillis()
                    scheduleImmediateEvaluation()
                    ensureLiveTickerRunning()
                }
            }
        }
    }

    private val debouncedEvalRunnable = Runnable {
        evaluateAndRender(allowOverlayShow = true)
    }

    private val contentGraceRunnable = Runnable {
        evaluateAndRender(allowOverlayShow = true)
    }

    private val overlayVerifyRunnable = object : Runnable {
        override fun run() {
            if (isDestroyed.get() || !screenInteractive) {
                SingleOverlayCoordinator.dismissAll("verify_inactive")
                traceEarlyDecision(
                    source = "accessibility_verify",
                    foregroundPackage = null,
                    foregroundSource = "none",
                    reasonCode = GateReasonCode.SCREEN_OFF_OR_LOCKED,
                    detail = "verify_inactive:destroyed=${isDestroyed.get()}:interactive=$screenInteractive",
                    liveWindows = emptyList(),
                )
                return
            }
            if (!overlayManager.isShowing()) return
            val now = System.currentTimeMillis()
            if (lastOverlayVerifiedAtMs > 0L && now - lastOverlayVerifiedAtMs > MAX_OVERLAY_UNVERIFIED_MS) {
                dismissImmediately("stale_gate_timeout")
                traceEarlyDecision(
                    source = "accessibility_verify",
                    foregroundPackage = ActiveWindowRegistry.latestActivePackage,
                    foregroundSource = "registry",
                    reasonCode = GateReasonCode.GATE_VERIFY_FAILED,
                    detail = "stale_gate_timeout:${now - lastOverlayVerifiedAtMs}ms",
                    liveWindows = collectLiveWindows(),
                )
                return
            }
            evaluateAndRender(allowOverlayShow = true)
            handler.postDelayed(this, OVERLAY_VERIFY_INTERVAL_MS)
        }
    }

    private val liveTickRunnable = object : Runnable {
        override fun run() {
            val interactive = NativeSnapshotStore.isScreenInteractive(this@AttentionAccessibilityService)
            screenInteractive = interactive
            if (!interactive || isDestroyed.get()) return

            val liveWindows = collectLiveWindows()
            latestVisibleWindows = toVisibleWindows(liveWindows)
            val now = System.currentTimeMillis()
            val locked = NativeSnapshotStore.isKeyguardLocked(this@AttentionAccessibilityService)
            val deltaSec = if (lastTickAtMs > 0L) {
                ((now - lastTickAtMs) / 1000L).coerceIn(1L, 15L)
            } else {
                LIVE_TICK_INTERVAL_MS / 1000L
            }
            lastTickAtMs = now

            if (liveWindows.isNotEmpty() &&
                !locked &&
                !BlockOverlayManager.isPausedNow(this@AttentionAccessibilityService)
            ) {
                val catsSnapshot = activeAccountingCategories
                val pkgsSnapshot = activeAccountingPackages
                decisionExecutor.execute {
                    if (isDestroyed.get()) return@execute
                    val today = NativeSnapshotStore.todayDateKey(now)
                    liveTickCount++
                    if (liveTickCount % USAGE_RECONCILE_INTERVAL_TICKS == 1) {
                        val snap = NativeSnapshotStore.loadEffectiveSnapshot(
                            this@AttentionAccessibilityService,
                            now,
                        )
                        NativeSnapshotStore.reconcileWithUsageStatsIfAllowed(
                            this@AttentionAccessibilityService,
                            snap,
                            engine.spendAccumulator,
                            now,
                        )
                    }
                    engine.spendAccumulator.recordForegroundElapsed(
                        todayDate = today,
                        elapsedSeconds = deltaSec,
                        activeCategories = catsSnapshot,
                        screenInteractive = true,
                        activePackages = pkgsSnapshot,
                    )
                    NativeSnapshotStore.persistLiveSeconds(
                        this@AttentionAccessibilityService,
                        engine.spendAccumulator,
                        now,
                    )
                    NativeSnapshotStore.touchHeartbeat(this@AttentionAccessibilityService, now)
                    runDecisionSync(
                        liveWindows = liveWindows,
                        allowOverlayShow = true,
                    )
                }
            } else {
                evaluateAsync(
                    liveWindows = liveWindows,
                    allowOverlayShow = true,
                )
            }
            handler.postDelayed(this, LIVE_TICK_INTERVAL_MS)
        }
    }

    override fun onServiceConnected() {
        super.onServiceConnected()
        instance = this
        isDestroyed.set(false)
        DebugStateDumpReceiver.ensureRegistered(this)
        NeverBlockCatalog.ensureLoaded(this)
        FinancialAppsCatalog.ensureLoaded(this)
        engine = OverdrawnDecisionEngine(packageName)
        overlayManager = BlockOverlayManager(this, useAccessibilityOverlay = true)
        fallbackOverlayManager = BlockOverlayManager(this, useAccessibilityOverlay = false)

        val now = System.currentTimeMillis()
        NativeSnapshotStore.migrateUpgradeIfNeeded(this, now)
        NativeSnapshotStore.restorePersistedLiveSeconds(this, engine.spendAccumulator, now)
        val initialSnap = NativeSnapshotStore.loadEffectiveSnapshot(this, now)
        NativeSnapshotStore.reconcileWithUsageStatsIfAllowed(this, initialSnap, engine.spendAccumulator, now)
        NativeSnapshotStore.touchHeartbeat(this, now)

        screenInteractive = NativeSnapshotStore.isScreenInteractive(this)
        lastTickAtMs = now

        val filter = IntentFilter().apply {
            addAction(Intent.ACTION_SCREEN_OFF)
            addAction(Intent.ACTION_SCREEN_ON)
            addAction(Intent.ACTION_USER_PRESENT)
            addAction(Intent.ACTION_USER_BACKGROUND)
            addAction(Intent.ACTION_TIME_CHANGED)
            addAction(Intent.ACTION_TIMEZONE_CHANGED)
            addAction(Intent.ACTION_DATE_CHANGED)
        }
        registerReceiver(screenReceiver, filter)
        PaymentModeManager.requestTileRefresh(this)
        ensureLiveTickerRunning()
        scheduleImmediateEvaluation()
    }

    override fun onUnbind(intent: Intent?): Boolean {
        isDestroyed.set(true)
        dismissImmediately("service_unbound")
        if (::overlayManager.isInitialized) {
            overlayManager.destroy()
        }
        if (::fallbackOverlayManager.isInitialized) {
            fallbackOverlayManager.destroy()
        }
        instance = null
        latestVisibleWindows = emptyList()
        OverlayAudioFocusCoordinator.release()
        PaymentModeManager.requestTileRefresh(this)
        return super.onUnbind(intent)
    }

    override fun onDestroy() {
        isDestroyed.set(true)
        lastForegroundContentPkg?.let {
            emitContentLifecycleEvent("service_disabled", it)
            lastForegroundContentPkg = null
        }
        handler.removeCallbacksAndMessages(null)
        decisionExecutor.shutdownNow()
        try {
            unregisterReceiver(screenReceiver)
        } catch (_: Exception) {}
        if (::overlayManager.isInitialized) {
            overlayManager.destroy()
        }
        if (::fallbackOverlayManager.isInitialized) {
            fallbackOverlayManager.destroy()
        } else {
            SingleOverlayCoordinator.dismissAll("service_destroyed")
        }
        instance = null
        latestVisibleWindows = emptyList()
        ActiveWindowRegistry.clear()
        OverlayAudioFocusCoordinator.release()
        PaymentModeManager.requestTileRefresh(this)
        super.onDestroy()
    }

    override fun onInterrupt() {
        dismissImmediately("service_interrupted")
        OverlayAudioFocusCoordinator.release()
        lastForegroundContentPkg?.let {
            emitContentLifecycleEvent("service_disabled", it)
            lastForegroundContentPkg = null
        }
    }

    private fun disableForPaymentMode() {
        handler.post {
            dismissImmediately("payment_mode")
            if (::overlayManager.isInitialized) {
                overlayManager.destroy()
            }
            try {
                disableSelf()
            } catch (_: Exception) {}
        }
    }

    private fun dismissImmediately(reason: String) {
        handler.removeCallbacks(debouncedEvalRunnable)
        handler.removeCallbacks(contentGraceRunnable)
        handler.removeCallbacks(overlayVerifyRunnable)
        ActiveWindowRegistry.clear()
        sensitiveFieldFocusedPkg = null
        activeAccountingCategories = emptySet()
        activeAccountingPackages = emptySet()
        lastOverlayVerifiedAtMs = 0L
        if (::overlayManager.isInitialized) {
            overlayManager.dismiss(reason)
        } else {
            SingleOverlayCoordinator.dismissAll(reason)
        }
    }

    override fun onAccessibilityEvent(event: AccessibilityEvent?) {
        if (event == null || !screenInteractive || isDestroyed.get()) return
        val pkg = event.packageName?.toString()
        if (pkg == packageName) {
            val liveWins = collectLiveWindows()
            val selfAppVisible = liveWins.any {
                it.type == LiveWindowInfo.TYPE_APPLICATION &&
                    it.packageId == packageName &&
                    (it.isFocused || it.isActive)
            }
            val anyOverlayShowing = (::overlayManager.isInitialized && overlayManager.isShowing()) ||
                (::fallbackOverlayManager.isInitialized && fallbackOverlayManager.isShowing())
            // Events emitted by Attention Lens's own overlay windows (TYPE_ACCESSIBILITY_OVERLAY /
            // TYPE_APPLICATION_OVERLAY) arrive with packageName == self; never let them self-dismiss!
            if (selfAppVisible || !anyOverlayShowing) {
                dismissImmediately("self_app_active")
            }
            return
        }

        val now = System.currentTimeMillis()
        val prefs = NativeSnapshotStore.prefs(this)
        val masterProtectionEnabled = prefs.getBoolean("flutter.protection_master_enabled", true)
        val modeStatus = PaymentModeManager.getStatus(this, now)
        if (!masterProtectionEnabled || modeStatus.isPaymentModeActive) {
            lastForegroundContentPkg?.let {
                emitContentLifecycleEvent("protection_off", it)
                lastForegroundContentPkg = null
            }
            dismissImmediately(if (modeStatus.isPaymentModeActive) "payment_mode" else "protection_off")
            traceEarlyDecision(
                source = "accessibility_event",
                foregroundPackage = pkg,
                foregroundSource = "accessibility_event",
                reasonCode = if (modeStatus.isPaymentModeActive) GateReasonCode.MODE_MINIMAL else GateReasonCode.PROTECTION_FLAG_OFF,
                detail = if (modeStatus.isPaymentModeActive) "payment_mode_active" else "protection_master_enabled=false",
                liveWindows = emptyList(),
            )
            return
        }

        // Check password/OTP focus changes without leaving lingering node references.
        if (event.eventType == AccessibilityEvent.TYPE_VIEW_FOCUSED) {
            val signals = RuntimeSafetyResolver.collectSignals(
                context = this,
                visiblePackageIds = listOfNotNull(pkg),
                nowMs = now,
            )
            if (!pkg.isNullOrEmpty() &&
                !FinancialAppsCatalog.isFinancialPackage(pkg, signals.financialPackages)
            ) {
                val src = event.source
                try {
                    if (src != null && isSensitiveNode(src)) {
                        sensitiveFieldFocusedPkg = pkg
                        dismissImmediately("sensitive_input_focused")
                        return
                    } else if (sensitiveFieldFocusedPkg == pkg) {
                        sensitiveFieldFocusedPkg = null
                    }
                } finally {
                    safeRecycle(src)
                }
            }
        }

        val isWindowTransition = event.eventType == AccessibilityEvent.TYPE_WINDOW_STATE_CHANGED ||
            event.eventType == AccessibilityEvent.TYPE_WINDOWS_CHANGED

        // Collect live window hierarchy (type, layer, focus, bounds, title) BEFORE acting.
        val liveWindows = collectLiveWindows()
        latestVisibleWindows = toVisibleWindows(liveWindows)

        val visiblePkgs = liveWindows.mapNotNull { it.packageId.takeIf { p -> p.isNotBlank() } }
        val signals = RuntimeSafetyResolver.collectSignals(
            context = this,
            visiblePackageIds = visiblePkgs,
            nowMs = now,
        )

        // Banking / UPI financial detection: ZERO node reads + instant 10s quiet/cooldown window.
        val visibleFinancialPkg = liveWindows.firstOrNull { w ->
            w.type == LiveWindowInfo.TYPE_APPLICATION &&
                w.packageId.isNotBlank() &&
                FinancialAppsCatalog.isFinancialPackage(w.packageId, signals.financialPackages)
        }?.packageId ?: pkg?.takeIf { FinancialAppsCatalog.isFinancialPackage(it, signals.financialPackages) }

        if (visibleFinancialPkg != null) {
            lastFinancialEventPackage = visibleFinancialPkg
            lastFinancialEventAtMs = now
            RuntimeSafetyResolver.noteFinancialAppForeground(visibleFinancialPkg, now)
            ActiveWindowRegistry.setActiveContentCategory(visibleFinancialPkg, null)
            lastForegroundContentPkg = null
            dismissImmediately("financial_app:$visibleFinancialPkg")
            traceEarlyDecision(
                source = "accessibility_event",
                foregroundPackage = visibleFinancialPkg,
                foregroundSource = "focused_app_window",
                reasonCode = GateReasonCode.FINANCIAL_APP,
                detail = "financial_app:$visibleFinancialPkg",
                liveWindows = liveWindows,
                financialMatch = true,
            )
            return
        }

        // Fast-path skip high-frequency scroll/content events when non-content app and no overlay active.
        if (!isWindowTransition &&
            !overlayManager.isShowing() &&
            !pkg.isNullOrEmpty() &&
            !OverdrawnDecisionEngine.contentCapablePackages.contains(pkg) &&
            activeAccountingCategories.isNotEmpty()
        ) {
            return
        }

        val appPkgList = liveWindows.filter { it.type == LiveWindowInfo.TYPE_APPLICATION }
        if (sensitiveFieldFocusedPkg != null &&
            appPkgList.none { it.packageId == sensitiveFieldFocusedPkg }
        ) {
            sensitiveFieldFocusedPkg = null
        }

        val focusedApp = appPkgList.firstOrNull { it.isFocused } ?: appPkgList.firstOrNull { it.isActive }
        val focusedPkg = focusedApp?.packageId
        if (!focusedPkg.isNullOrEmpty() &&
            !NeverBlockCatalog.isNeverBlockPackage(focusedPkg) &&
            !FinancialAppsCatalog.isFinancialPackage(focusedPkg, signals.financialPackages)
        ) {
            ActiveWindowRegistry.latestActivePackage = focusedPkg
        } else {
            ActiveWindowRegistry.latestActivePackage = null
        }

        val prevContentPkg = lastForegroundContentPkg
        if (prevContentPkg != null && appPkgList.none { it.packageId == prevContentPkg }) {
            emitContentLifecycleEvent("app_switch", prevContentPkg)
            ActiveWindowRegistry.setActiveContentCategory(prevContentPkg, null)
            ActiveWindowRegistry.setBrowserSurfaceHint(prevContentPkg, null)
            lastForegroundContentPkg = null
            lastContentSignature = ""
        }

        // Content inspection (<= 1/sec) strictly for monitorable non-financial YouTube/browser windows.
        val contentPaused = prefs.getBoolean("flutter.content_detection_paused", false)
        if (!contentPaused &&
            !signals.isInFinancialCooldown(now) &&
            now - lastContentScanMs >= CONTENT_SCAN_THROTTLE_MS &&
            appPkgList.any { OverdrawnDecisionEngine.contentCapablePackages.contains(it.packageId) }
        ) {
            lastContentScanMs = now
            inspectContentForVisibleWindows(appPkgList, pkg)
        } else if (contentPaused) {
            if (lastForegroundContentPkg != null) {
                emitContentLifecycleEvent("protection_off", lastForegroundContentPkg!!)
                lastForegroundContentPkg = null
            }
            ActiveWindowRegistry.clear()
        }

        val preGate = SystemWindowSafetyGate.evaluate(
            liveWindows = liveWindows,
            selfPackageName = packageName,
            screenInteractive = screenInteractive,
            isKeyguardLocked = NativeSnapshotStore.isKeyguardLocked(this),
            nowMs = now,
            screenBounds = readScreenBounds(),
            signals = signals,
            snapshotExemptPackages = NativeSnapshotStore.loadEffectiveSnapshot(this, now).exemptPackages,
            isSensitiveTextFocused = sensitiveFieldFocusedPkg != null,
            browserSurfaceTextForPkg = { p -> ActiveWindowRegistry.browserSurfaceHintFor(p) },
        )
        if (!preGate.allowEvaluation) {
            lastSafetyGateReason = preGate.blockReason
            dismissImmediately(preGate.blockReason ?: "safety_gate_blocked")
            traceEarlyDecision(
                source = "accessibility_event_pregate",
                foregroundPackage = focusedPkg ?: pkg,
                foregroundSource = if (focusedPkg != null) "focused_app_window" else "accessibility_event",
                reasonCode = DecisionTraceRecorder.mapBlockReasonToCode(
                    preGate.blockReason,
                    GateReasonCode.SYSTEM_WINDOW_ON_TOP,
                ),
                detail = preGate.blockReason ?: "safety_gate_blocked",
                liveWindows = liveWindows,
                allowedMatch = preGate.blockReason?.startsWith("protected_app_on_top:allowed") == true,
                neverBlockMatch = preGate.blockReason?.startsWith("protected_app_on_top:never_block") == true,
                financialMatch = preGate.blockReason == "financial_cooldown_10s" ||
                    preGate.blockReason?.startsWith("protected_app_on_top:financial") == true,
            )
            return
        }

        if (isWindowTransition) {
            handler.removeCallbacks(debouncedEvalRunnable)
            handler.postDelayed(debouncedEvalRunnable, DEBOUNCE_WINDOW_MS)
        } else if (overlayManager.isShowing() || activeAccountingCategories.isEmpty()) {
            handler.removeCallbacks(debouncedEvalRunnable)
            handler.postDelayed(debouncedEvalRunnable, DEBOUNCE_WINDOW_MS)
        }
    }

    private fun ensureLiveTickerRunning() {
        handler.removeCallbacks(liveTickRunnable)
        if (screenInteractive) {
            handler.postDelayed(liveTickRunnable, LIVE_TICK_INTERVAL_MS)
        }
    }

    private fun scheduleImmediateEvaluation() {
        handler.removeCallbacks(debouncedEvalRunnable)
        handler.post { evaluateAndRender(allowOverlayShow = true) }
    }

    private fun evaluateAndRender(allowOverlayShow: Boolean) {
        if (isDestroyed.get()) return
        val liveWindows = collectLiveWindows()
        latestVisibleWindows = toVisibleWindows(liveWindows)
        if (liveWindows.isEmpty()) {
            dismissImmediately("no_live_windows")
            return
        }
        evaluateAsync(liveWindows, allowOverlayShow)
    }

    private fun evaluateAsync(
        liveWindows: List<LiveWindowInfo>,
        allowOverlayShow: Boolean,
    ) {
        if (isDestroyed.get()) return
        decisionExecutor.execute {
            if (isDestroyed.get()) return@execute
            runDecisionSync(liveWindows, allowOverlayShow)
        }
    }

    private fun runDecisionSync(
        liveWindows: List<LiveWindowInfo>,
        allowOverlayShow: Boolean,
    ) {
        val now = System.currentTimeMillis()
        val today = NativeSnapshotStore.todayDateKey(now)
        val interactive = NativeSnapshotStore.isScreenInteractive(this)
        val keyguardLocked = NativeSnapshotStore.isKeyguardLocked(this)
        screenInteractive = interactive

        val visiblePkgs = liveWindows.mapNotNull { it.packageId.takeIf { p -> p.isNotBlank() } }
        val imeBottom = liveWindows.firstOrNull {
            it.type == LiveWindowInfo.TYPE_INPUT_METHOD && it.height > 0
        }?.top
        val signals = RuntimeSafetyResolver.collectSignals(
            context = this,
            visiblePackageIds = visiblePkgs,
            nowMs = now,
        )

        // Track financial cooldown whenever a bank/UPI window is currently foreground.
        val financialWin = liveWindows.firstOrNull { w ->
            w.type == LiveWindowInfo.TYPE_APPLICATION &&
                w.packageId.isNotBlank() &&
                FinancialAppsCatalog.isFinancialPackage(w.packageId, signals.financialPackages)
        }
        if (financialWin != null) {
            lastFinancialEventPackage = financialWin.packageId
            lastFinancialEventAtMs = now
            RuntimeSafetyResolver.noteFinancialAppForeground(financialWin.packageId, now)
        }

        val meta = NativeSnapshotStore.loadEffectiveSnapshotWithMeta(this, now)
        val snapshot = meta.snapshot
        val screenBounds = readScreenBounds()
        val safeInsets = readSafeInsets()

        val result = engine.evaluateLiveWindows(
            liveWindows = liveWindows,
            snapshot = snapshot,
            todayDate = today,
            nowMs = now,
            screenInteractive = interactive,
            isKeyguardLocked = keyguardLocked,
            safetySignals = signals,
            contentCategoryResolver = { pkg -> ActiveWindowRegistry.activeContentCategoryFor(pkg) },
            browserSurfaceTextForPkg = { pkg -> ActiveWindowRegistry.browserSurfaceHintFor(pkg) },
            isSensitiveTextFocused = sensitiveFieldFocusedPkg != null,
            screenBounds = screenBounds,
            safeInsets = safeInsets,
            imeTopPx = imeBottom,
        )

        lastSafetyGateReason = result.gateReason
        activeAccountingCategories = result.activeCategoriesForAccounting
        activeAccountingPackages = result.activePackagesForAccounting

        val payStatus = PaymentModeManager.getStatus(this, now)
        val accSetting = isServiceEnabled(this)
        val featureFlags = mapOf(
            "protectionEnabled" to snapshot.protectionEnabled,
            "contentDetectionEnabled" to snapshot.contentDetectionEnabled,
            "liveTrackingEnabled" to snapshot.liveTrackingEnabled,
            "accessibilityEnabled" to accSetting,
            "overlayGranted" to android.provider.Settings.canDrawOverlays(this),
            "usageGranted" to hasUsagePermissionQuick(),
        )
        val spentSummary = DecisionTraceRecorder.buildSpentVsLimitSummary(
            snapshot = snapshot,
            accumulator = engine.spendAccumulator,
            todayDate = today,
        )
        val winSummary = DecisionTraceRecorder.summarizeWindows(liveWindows)
        val pauseActive = now < snapshot.pauseUntilMs
        val snapNote = buildString {
            append(result.matchDetail ?: result.gateReason ?: "evaluated")
            if (meta.snapshotMissing) append(" [snapshot_missing]")
            if (meta.isStale) append(" [snapshot_wrong_date:${meta.rawSnapshotDate}]")
        }

        handler.post {
            if (isDestroyed.get()) return@post
            handler.removeCallbacks(contentGraceRunnable)
            val graceDelay = result.waitRecheckDelayMs
            if (graceDelay != null && graceDelay > 0L) {
                handler.postDelayed(contentGraceRunnable, graceDelay + 50L)
            }

            if (result.dismissAll || !allowOverlayShow) {
                handler.removeCallbacks(overlayVerifyRunnable)
                lastOverlayVerifiedAtMs = 0L
                overlayManager.dismiss(result.gateReason ?: "left_app")
                if (::fallbackOverlayManager.isInitialized) {
                    fallbackOverlayManager.dismiss(result.gateReason ?: "left_app")
                }
                DecisionTraceRecorder.recordSimple(
                    context = this,
                    source = "accessibility_eval",
                    mode = payStatus.protectionMode,
                    featureFlags = featureFlags,
                    snapshotDate = meta.rawSnapshotDate ?: today,
                    snapshotAgeMs = meta.snapshotAgeMs,
                    budgetSource = snapshot.effectiveBudgetSource,
                    foregroundPackage = result.foregroundPackage,
                    foregroundSource = result.foregroundSource,
                    resolvedCategory = result.resolvedCategory,
                    categorySource = result.categorySource,
                    spentVsLimit = spentSummary,
                    allowedMatch = result.allowedMatch,
                    neverBlockMatch = result.neverBlockMatch,
                    financialMatch = result.financialMatch,
                    pauseActive = pauseActive,
                    pauseUntilMs = snapshot.pauseUntilMs,
                    paymentModeActive = payStatus.isPaymentModeActive,
                    paymentUntilMs = payStatus.untilMs,
                    windowSummary = winSummary,
                    overlayMechanism = "NONE",
                    outcome = "NOT_SHOWN",
                    reasonCode = if (!allowOverlayShow && !result.dismissAll) {
                        GateReasonCode.RATE_LIMITED
                    } else {
                        result.reasonCode
                    },
                    detail = snapNote,
                    nowMs = now,
                )
                return@post
            }

            lastOverlayVerifiedAtMs = System.currentTimeMillis()
            overlayManager.showTargets(
                targets = result.blockedTargets,
                onGoHome = { performGlobalAction(GLOBAL_ACTION_HOME) },
                onPaused = { scheduleImmediateEvaluation() },
                onRenderResult = { targetPkg, ok, mech, err ->
                    val isSuperseded = err == "SUPERSEDED_BY_OTHER_OWNER"
                    if (ok) {
                        NativeSnapshotStore.clearMissedEnforcement(this)
                    } else if (!isSuperseded &&
                        ::fallbackOverlayManager.isInitialized &&
                        fallbackOverlayManager.hasOverlayPermission()
                    ) {
                        fallbackOverlayManager.showTargets(
                            targets = result.blockedTargets,
                            onGoHome = { performGlobalAction(GLOBAL_ACTION_HOME) },
                            onPaused = { scheduleImmediateEvaluation() },
                        )
                    } else if (!isSuperseded) {
                        NativeSnapshotStore.recordMissedEnforcement(
                            context = this,
                            reason = "Overlay window blocked ($mech: ${err ?: "addView failed"})",
                            packageId = targetPkg,
                        )
                    }
                    DecisionTraceRecorder.recordSimple(
                        context = this,
                        source = "accessibility_eval",
                        mode = payStatus.protectionMode,
                        featureFlags = featureFlags,
                        snapshotDate = meta.rawSnapshotDate ?: today,
                        snapshotAgeMs = meta.snapshotAgeMs,
                        budgetSource = snapshot.effectiveBudgetSource,
                        foregroundPackage = targetPkg,
                        foregroundSource = result.foregroundSource,
                        resolvedCategory = result.resolvedCategory,
                        categorySource = result.categorySource,
                        spentVsLimit = spentSummary,
                        allowedMatch = false,
                        neverBlockMatch = false,
                        financialMatch = false,
                        pauseActive = pauseActive,
                        pauseUntilMs = snapshot.pauseUntilMs,
                        paymentModeActive = payStatus.isPaymentModeActive,
                        paymentUntilMs = payStatus.untilMs,
                        windowSummary = winSummary,
                        overlayMechanism = if (isSuperseded) "NONE" else mech,
                        outcome = if (ok) "SHOWN" else if (isSuperseded) "NOT_SHOWN" else "ADDVIEW_FAILED",
                        reasonCode = if (ok) GateReasonCode.SHOWN else if (isSuperseded) GateReasonCode.RATE_LIMITED else GateReasonCode.ADDVIEW_FAILED,
                        detail = err ?: snapNote,
                        nowMs = System.currentTimeMillis(),
                    )
                },
            )
            handler.removeCallbacks(overlayVerifyRunnable)
            handler.postDelayed(overlayVerifyRunnable, OVERLAY_VERIFY_INTERVAL_MS)
        }
    }

    fun getEngineForDiagnostics(): OverdrawnDecisionEngine? =
        if (::engine.isInitialized) engine else null

    fun testOverlayCard(
        onResult: (success: Boolean, mechanism: String, errorDetail: String?) -> Unit,
    ) {
        if (!::overlayManager.isInitialized) {
            onResult(false, "TYPE_ACCESSIBILITY_OVERLAY", "SERVICE_NOT_INITIALIZED")
            return
        }
        overlayManager.showTestOverlayCard { ok, mech, err ->
            if (!ok && ::fallbackOverlayManager.isInitialized && fallbackOverlayManager.hasOverlayPermission()) {
                fallbackOverlayManager.showTestOverlayCard(onResult)
            } else {
                onResult(ok, mech, err)
            }
        }
    }

    private fun hasUsagePermissionQuick(): Boolean {
        return try {
            val appOps = getSystemService(Context.APP_OPS_SERVICE) as android.app.AppOpsManager
            val mode = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                appOps.unsafeCheckOpNoThrow(
                    android.app.AppOpsManager.OPSTR_GET_USAGE_STATS,
                    android.os.Process.myUid(),
                    packageName,
                )
            } else {
                @Suppress("DEPRECATION")
                appOps.checkOpNoThrow(
                    android.app.AppOpsManager.OPSTR_GET_USAGE_STATS,
                    android.os.Process.myUid(),
                    packageName,
                )
            }
            mode == android.app.AppOpsManager.MODE_ALLOWED
        } catch (_: Exception) {
            false
        }
    }

    private fun traceEarlyDecision(
        source: String,
        foregroundPackage: String?,
        foregroundSource: String,
        reasonCode: String,
        detail: String,
        liveWindows: List<LiveWindowInfo>,
        allowedMatch: Boolean = false,
        neverBlockMatch: Boolean = false,
        financialMatch: Boolean = false,
    ) {
        val now = System.currentTimeMillis()
        val today = NativeSnapshotStore.todayDateKey(now)
        val meta = NativeSnapshotStore.loadEffectiveSnapshotWithMeta(this, now)
        val snap = meta.snapshot
        val payStatus = PaymentModeManager.getStatus(this, now)
        val acc = getEngineForDiagnostics()?.spendAccumulator ?: LiveSpendAccumulator()
        val spentSummary = DecisionTraceRecorder.buildSpentVsLimitSummary(snap, acc, today)
        DecisionTraceRecorder.recordSimple(
            context = this,
            source = source,
            mode = payStatus.protectionMode,
            featureFlags = mapOf(
                "protectionEnabled" to snap.protectionEnabled,
                "contentDetectionEnabled" to snap.contentDetectionEnabled,
                "liveTrackingEnabled" to snap.liveTrackingEnabled,
                "accessibilityEnabled" to isServiceEnabled(this),
                "overlayGranted" to android.provider.Settings.canDrawOverlays(this),
                "usageGranted" to hasUsagePermissionQuick(),
            ),
            snapshotDate = meta.rawSnapshotDate ?: today,
            snapshotAgeMs = meta.snapshotAgeMs,
            budgetSource = snap.effectiveBudgetSource,
            foregroundPackage = foregroundPackage,
            foregroundSource = foregroundSource,
            resolvedCategory = foregroundPackage?.let { snap.packageCategories[it] },
            categorySource = if (foregroundPackage != null && snap.packageCategories.containsKey(foregroundPackage)) {
                "snapshot"
            } else {
                "none"
            },
            spentVsLimit = spentSummary,
            allowedMatch = allowedMatch,
            neverBlockMatch = neverBlockMatch,
            financialMatch = financialMatch,
            pauseActive = now < snap.pauseUntilMs,
            pauseUntilMs = snap.pauseUntilMs,
            paymentModeActive = payStatus.isPaymentModeActive,
            paymentUntilMs = payStatus.untilMs,
            windowSummary = DecisionTraceRecorder.summarizeWindows(liveWindows),
            overlayMechanism = "NONE",
            outcome = "NOT_SHOWN",
            reasonCode = reasonCode,
            detail = detail,
            nowMs = now,
        )
    }

    private fun readScreenBounds(): WindowBounds =
        OverlayInsetsHelper.readScreenBounds(this)

    private fun readSafeInsets(): SafeInsets =
        OverlayInsetsHelper.readOverlayExclusionInsets(this)

    private fun toVisibleWindows(live: List<LiveWindowInfo>): List<VisibleWindowInfo> {
        return live.filter { it.type == LiveWindowInfo.TYPE_APPLICATION && it.packageId.isNotBlank() }
            .map { VisibleWindowInfo(it.packageId, it.left, it.top, it.right, it.bottom) }
    }

    private fun collectLiveWindows(): List<LiveWindowInfo> {
        try {
            val winList = windows
            if (!winList.isNullOrEmpty()) {
                val out = ArrayList<LiveWindowInfo>(winList.size)
                val rect = android.graphics.Rect()
                for (w in winList) {
                    val root = w.root
                    val pkg = root?.packageName?.toString() ?: ""
                    safeRecycle(root)

                    w.getBoundsInScreen(rect)
                    val title = w.title?.toString() ?: ""
                    val isPip = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                        w.isInPictureInPictureMode
                    } else {
                        false
                    }
                    out.add(
                        LiveWindowInfo(
                            packageId = pkg,
                            left = rect.left,
                            top = rect.top,
                            right = rect.right,
                            bottom = rect.bottom,
                            type = w.type,
                            layer = w.layer,
                            isActive = w.isActive,
                            isFocused = w.isFocused,
                            isAccessibilityFocused = w.isAccessibilityFocused,
                            inPictureInPictureMode = isPip,
                            title = title,
                            windowId = w.id,
                        )
                    )
                }
                return out
            }
        } catch (_: Exception) {}
        return emptyList()
    }

    private fun safeRecycle(node: AccessibilityNodeInfo?, except: AccessibilityNodeInfo? = null) {
        if (node == null || node === except) return
        try {
            @Suppress("DEPRECATION")
            node.recycle()
        } catch (_: Exception) {}
    }

    private fun inspectContentForVisibleWindows(
        visibleWindows: List<LiveWindowInfo>,
        eventPkg: String?,
    ) {
        val targetPkg = visibleWindows.firstOrNull {
            OverdrawnDecisionEngine.contentCapablePackages.contains(it.packageId)
        }?.packageId ?: eventPkg ?: return

        if (FinancialAppsCatalog.isFinancialPackage(targetPkg) ||
            NeverBlockCatalog.isNeverBlockPackage(targetPkg)
        ) {
            return
        }
        if (!OverdrawnDecisionEngine.contentCapablePackages.contains(targetPkg)) return
        val root = findRootForPackage(targetPkg)
        if (root == null) {
            if (isDebuggableApp()) {
                Log.d("AttentionContent", "inspect miss: root=null pkg=$targetPkg")
            }
            return
        }
        lastForegroundContentPkg = targetPkg
        try {
            when (targetPkg) {
                "com.google.android.youtube",
                "app.revanced.android.youtube",
                "com.vanced.android.youtube" -> extractYouTubeContent(targetPkg, root)
                "com.google.android.apps.youtube.music",
                "com.spotify.music",
                "com.reddit.frontpage" -> extractMediaOrSocialContent(targetPkg, root)
                else -> extractBrowserContent(targetPkg, root)
            }
        } finally {
            safeRecycle(root)
        }
    }

    private fun findRootForPackage(pkg: String): AccessibilityNodeInfo? {
        try {
            for (w in windows.orEmpty()) {
                val r = w.root ?: continue
                if (r.packageName?.toString() == pkg) return r
                safeRecycle(r)
            }
        } catch (_: Exception) {}
        val active = rootInActiveWindow
        if (active?.packageName?.toString() == pkg) return active
        safeRecycle(active)
        return null
    }

    private fun extractYouTubeContent(pkg: String, root: AccessibilityNodeInfo) {
        var title: String? = null
        var fallbackCandidateTitle: String? = null
        var channel: String? = null
        var isShorts = false
        var isLive = false
        var hasPlaylist = false
        var categoryChip: String? = null
        var durationSeconds: Int? = null

        val stack = ArrayDeque<AccessibilityNodeInfo>()
        stack.add(root)
        var visited = 0
        try {
            while (stack.isNotEmpty() && visited < 220) {
                val node = stack.removeFirst()
                visited++
                try {
                    if (isSensitiveNode(node)) continue

                    val viewId = node.viewIdResourceName?.lowercase() ?: ""
                    val text = node.text?.toString()?.trim()
                    val desc = node.contentDescription?.toString()?.trim()

                    if (viewId.contains("reel_player") ||
                        viewId.contains("reel_recycler") ||
                        viewId.contains("shorts_player") ||
                        viewId.contains("reel_watch") ||
                        viewId.contains("reel_time_bar")
                    ) {
                        isShorts = true
                    }

                    if (viewId.contains("live_badge") || text.equals("LIVE", ignoreCase = true)) {
                        isLive = true
                    }
                    if (viewId.contains("playlist") || viewId.contains("set_bar")) {
                        hasPlaylist = true
                    }

                    if (durationSeconds == null && !text.isNullOrEmpty() && text.length <= 12 &&
                        (viewId.contains("duration") || viewId.contains("time_bar") || viewId.contains("progress"))
                    ) {
                        durationSeconds = NativeContentRules.parseDurationSeconds(text)
                    }

                    if (!text.isNullOrEmpty() && text.length in 3..180) {
                        if (viewId.contains("video_title") ||
                            viewId.contains("player_video_title_view") ||
                            (title == null && viewId.endsWith(":id/title"))
                        ) {
                            title = text
                        } else if (viewId.contains("channel_name") ||
                            viewId.contains("owner_name") ||
                            viewId.contains("owner_text") ||
                            viewId.endsWith(":id/author")
                        ) {
                            channel = text
                        } else if (node.isSelected &&
                            categoryChip == null &&
                            (viewId.contains("chip") || viewId.contains("tab")) &&
                            text.length in 3..32
                        ) {
                            categoryChip = text
                        } else if (fallbackCandidateTitle == null &&
                            text.length >= 16 &&
                            text.contains(' ') &&
                            !text.startsWith("http")
                        ) {
                            fallbackCandidateTitle = text
                        }
                    }
                    if (isShorts && desc?.contains("Shorts", ignoreCase = true) == true) {
                        isShorts = true
                    }

                    for (i in 0 until node.childCount) {
                        node.getChild(i)?.let { stack.add(it) }
                    }
                } finally {
                    safeRecycle(node, except = root)
                }
            }
        } finally {
            while (stack.isNotEmpty()) {
                safeRecycle(stack.removeFirst(), except = root)
            }
        }

        val finalTitle = title ?: fallbackCandidateTitle
        if (finalTitle == null && !isShorts) {
            if (isDebuggableApp()) {
                Log.d("AttentionContent", "yt extract fallback empty: visited=$visited pkg=$pkg")
            }
            return
        }

        val prevCategory = ActiveWindowRegistry.activeContentCategoryFor(pkg)
        val nativeRes = NativeContentRules.classifyNative(
            context = this,
            title = finalTitle,
            channel = channel,
            domain = null,
            isShorts = isShorts,
            categoryChip = categoryChip,
            durationSeconds = durationSeconds,
            isLive = isLive,
            hasPlaylist = hasPlaylist,
        )
        ActiveWindowRegistry.setActiveContentCategory(pkg, nativeRes?.category)
        if (nativeRes?.category != prevCategory) {
            scheduleImmediateEvaluation()
        }

        emitContentSignalDebounced(
            packageId = pkg,
            source = "youtube_app",
            title = finalTitle,
            channel = channel,
            domain = null,
            urlPath = if (isShorts) "/shorts" else null,
            categoryChip = categoryChip,
            durationSeconds = durationSeconds,
            isShorts = isShorts,
            isLive = isLive,
            hasPlaylist = hasPlaylist,
        )
    }

    private fun extractMediaOrSocialContent(pkg: String, root: AccessibilityNodeInfo) {
        var title: String? = null
        var secondary: String? = null
        val stack = ArrayDeque<AccessibilityNodeInfo>()
        stack.add(root)
        var visited = 0
        try {
            while (stack.isNotEmpty() && visited < 150) {
                val node = stack.removeFirst()
                visited++
                try {
                    if (isSensitiveNode(node)) continue
                    val viewId = node.viewIdResourceName?.lowercase() ?: ""
                    val text = node.text?.toString()?.trim()
                    if (!text.isNullOrEmpty() && text.length in 3..160 && !text.startsWith("http")) {
                        if (title == null && (viewId.contains("title") || viewId.contains("track_name") || viewId.contains("post_title"))) {
                            title = text
                        } else if (secondary == null && (viewId.contains("subtitle") || viewId.contains("artist") || viewId.contains("subreddit"))) {
                            secondary = text
                        }
                    }
                    for (i in 0 until node.childCount) {
                        node.getChild(i)?.let { stack.add(it) }
                    }
                } finally {
                    safeRecycle(node, except = root)
                }
            }
        } finally {
            while (stack.isNotEmpty()) {
                safeRecycle(stack.removeFirst(), except = root)
            }
        }
        if (title == null && secondary == null) return
        val source = when {
            pkg == "com.reddit.frontpage" -> "reddit"
            pkg == "com.google.android.apps.youtube.music" -> "youtube_music"
            else -> "podcast"
        }
        val nativeRes = NativeContentRules.classifyNative(
            context = this,
            title = title,
            channel = secondary,
            domain = null,
            isShorts = false,
        )
        ActiveWindowRegistry.setActiveContentCategory(pkg, nativeRes?.category)
        emitContentSignalDebounced(
            packageId = pkg,
            source = source,
            title = title,
            channel = secondary,
            domain = null,
            isShorts = false,
        )
    }

    private fun extractBrowserContent(pkg: String, root: AccessibilityNodeInfo) {
        var urlText: String? = null
        var pageTitle: String? = null
        var isPrivate = false

        val stack = ArrayDeque<AccessibilityNodeInfo>()
        stack.add(root)
        var visited = 0
        try {
            while (stack.isNotEmpty() && visited < 220) {
                val node = stack.removeFirst()
                visited++
                try {
                    val viewId = node.viewIdResourceName?.lowercase() ?: ""
                    val text = node.text?.toString()?.trim() ?: ""
                    val desc = node.contentDescription?.toString()?.trim() ?: ""
                    val combinedMeta = "$viewId $text $desc".lowercase()

                    if (combinedMeta.contains("incognito") ||
                        combinedMeta.contains("private browsing") ||
                        combinedMeta.contains("private tab") ||
                        combinedMeta.contains("inprivate") ||
                        combinedMeta.contains("secret mode")
                    ) {
                        isPrivate = true
                        break
                    }

                    if (isSensitiveNode(node)) continue

                    if (urlText == null &&
                        (viewId.contains("url_bar") ||
                            viewId.contains("location_bar") ||
                            viewId.contains("address_bar") ||
                            viewId.contains("omnibox") ||
                            viewId.contains("search_src_text") ||
                            viewId.contains("mozac_browser_toolbar_url_view")) &&
                        text.isNotEmpty()
                    ) {
                        urlText = text
                    }

                    if (pageTitle == null &&
                        (viewId.contains("title") || viewId.contains("page_title")) &&
                        text.length in 3..160 &&
                        !text.contains("http")
                    ) {
                        pageTitle = text
                    }

                    if (pageTitle == null &&
                        node.className?.toString()?.contains("WebView") == true &&
                        desc.length in 3..160
                    ) {
                        pageTitle = desc
                    }

                    for (i in 0 until node.childCount) {
                        node.getChild(i)?.let { stack.add(it) }
                    }
                } finally {
                    safeRecycle(node, except = root)
                }
            }
        } finally {
            while (stack.isNotEmpty()) {
                safeRecycle(stack.removeFirst(), except = root)
            }
        }

        if (isPrivate) {
            ActiveWindowRegistry.setActiveContentCategory(pkg, null)
            return
        }

        val domain = NativeContentRules.extractDomain(urlText)
        if (domain == null && pageTitle == null) {
            if (isDebuggableApp()) {
                Log.d("AttentionContent", "browser extract fallback empty: visited=$visited pkg=$pkg")
            }
            return
        }

        val urlPath = NativeContentRules.extractUrlPath(urlText)
        val searchQuery = NativeContentRules.extractSearchQuery(urlText)
        ActiveWindowRegistry.setBrowserSurfaceHint(
            pkg,
            listOfNotNull(domain, urlPath, pageTitle).joinToString(" "),
        )
        val isYtInBrowser = domain != null &&
            (domain == "youtube.com" || domain == "youtu.be" || domain.endsWith(".youtube.com"))
        val isShorts = isYtInBrowser && (urlPath?.startsWith("/shorts") == true)

        val prevCategory = ActiveWindowRegistry.activeContentCategoryFor(pkg)
        val nativeRes = NativeContentRules.classifyNative(
            context = this,
            title = pageTitle,
            channel = null,
            domain = domain,
            isShorts = isShorts,
            urlPath = urlPath,
            searchQuery = searchQuery,
        )
        ActiveWindowRegistry.setActiveContentCategory(pkg, nativeRes?.category)
        if (nativeRes?.category != prevCategory) {
            scheduleImmediateEvaluation()
        }

        emitContentSignalDebounced(
            packageId = pkg,
            source = "browser",
            title = pageTitle,
            channel = null,
            domain = domain,
            urlPath = urlPath,
            searchQuery = searchQuery,
            isShorts = isShorts,
        )
    }

    private fun isDebuggableApp(): Boolean =
        (applicationInfo.flags and ApplicationInfo.FLAG_DEBUGGABLE) != 0

    private fun isSensitiveNode(node: AccessibilityNodeInfo): Boolean {
        if (node.isPassword) return true
        val inputType = node.inputType
        val variation = inputType and InputType.TYPE_MASK_VARIATION
        if (variation == InputType.TYPE_TEXT_VARIATION_PASSWORD ||
            variation == InputType.TYPE_TEXT_VARIATION_WEB_PASSWORD ||
            variation == InputType.TYPE_TEXT_VARIATION_VISIBLE_PASSWORD ||
            variation == InputType.TYPE_NUMBER_VARIATION_PASSWORD
        ) {
            return true
        }
        val id = node.viewIdResourceName?.lowercase() ?: ""
        val hint = if (android.os.Build.VERSION.SDK_INT >= android.os.Build.VERSION_CODES.O) {
            node.hintText?.toString()?.lowercase() ?: ""
        } else {
            ""
        }
        val combined = "$id $hint"
        return combined.contains("password") ||
            combined.contains("passwd") ||
            combined.contains("cvv") ||
            combined.contains("card_number") ||
            combined.contains("credit_card") ||
            combined.contains("otp") ||
            combined.contains("pin_code")
    }

    private fun emitContentSignalDebounced(
        packageId: String,
        source: String,
        title: String?,
        channel: String?,
        domain: String?,
        urlPath: String? = null,
        searchQuery: String? = null,
        categoryChip: String? = null,
        durationSeconds: Int? = null,
        isShorts: Boolean,
        isLive: Boolean = false,
        hasPlaylist: Boolean = false,
    ) {
        val sig = "$packageId|$source|$domain|$urlPath|$isShorts|$isLive|$title|$channel|$searchQuery"
        val now = System.currentTimeMillis()
        if (sig == lastContentSignature && now - lastContentEmitMs < 1500L) return
        lastContentSignature = sig
        lastContentEmitMs = now

        eventSink?.invoke(
            mapOf(
                "type" to "content_signal",
                "signalType" to "content_signal",
                "packageId" to packageId,
                "source" to source,
                "title" to title,
                "channel" to channel,
                "domain" to domain,
                "urlPath" to urlPath,
                "searchQuery" to searchQuery,
                "categoryChip" to categoryChip,
                "durationSeconds" to durationSeconds,
                "isShorts" to isShorts,
                "isLive" to isLive,
                "hasPlaylist" to hasPlaylist,
                "timestampMs" to now,
            )
        )
    }

    private fun emitContentLifecycleEvent(signalType: String, packageId: String) {
        eventSink?.invoke(
            mapOf(
                "type" to "content_signal",
                "signalType" to signalType,
                "packageId" to packageId,
                "source" to "lifecycle",
                "timestampMs" to System.currentTimeMillis(),
            )
        )
    }
}
