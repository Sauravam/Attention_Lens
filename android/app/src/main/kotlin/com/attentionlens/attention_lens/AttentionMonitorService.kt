package com.attentionlens.attention_lens

import android.app.AppOpsManager
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.app.usage.UsageEvents
import android.app.usage.UsageStatsManager
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import androidx.core.app.NotificationCompat
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicBoolean

/**
 * Lightweight foreground monitor service (`foregroundServiceType="specialUse"`):
 * 1. Schedules exact 5-minute pre-exhaustion warnings from live burn rate (~30s cycle).
 * 2. Fallback enforcement when AccessibilityService is disabled:
 *    - Polls `UsageStatsManager.queryEvents` every 2s while screen is interactive & unlocked.
 *    - Ticks live foreground seconds + reconciles UsageStats totals.
 *    - Fallback 1: Draws native `BlockOverlayManager` (`TYPE_APPLICATION_OVERLAY`) when `SYSTEM_ALERT_WINDOW` is granted.
 *    - Fallback 2: Fires MAX-priority full-screen-intent notification if neither Accessibility nor Overlay permission is granted.
 */
class AttentionMonitorService : Service() {
    companion object {
        private const val NOTIFICATION_ID = 7001
        private const val FALLBACK_POLL_MS = 1000L
        private const val ACCESSIBILITY_ACTIVE_POLL_MS = 3000L
        private const val PRE_EXHAUSTION_EVERY_TICKS = 30 // ~30s @ 1s tick
        private const val USAGE_RECONCILE_EVERY_TICKS = 5 // ~5s @ 1s tick
        private const val MISSED_ENFORCEMENT_THRESHOLD_MS = 3000L

        @Volatile
        var isRunning: Boolean = false
            private set

        @Volatile
        private var activeServiceInstance: AttentionMonitorService? = null

        fun startSafely(context: Context) {
            try {
                val intent = Intent(context, AttentionMonitorService::class.java)
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                    context.startForegroundService(intent)
                } else {
                    context.startService(intent)
                }
            } catch (_: Exception) {
                // Android 14/15/16 may restrict FGS starts from background receivers.
            }
        }

        fun stop(context: Context) {
            try {
                context.stopService(Intent(context, AttentionMonitorService::class.java))
            } catch (_: Exception) {}
        }

        fun refreshNotificationIfRunning(context: Context) {
            val svc = activeServiceInstance ?: return
            svc.postUpdatedForegroundNotification()
        }

        fun resetCategoryForDebug(context: Context, category: String, seconds: Long) {
            if (!DebugStateDumpReceiver.isDebuggableBuild(context)) return
            val svc = activeServiceInstance ?: return
            if (!svc::engine.isInitialized) return
            val today = NativeSnapshotStore.todayDateKey()
            svc.engine.spendAccumulator.forceExactCategorySecondsForDebug(today, category, seconds)
            svc.engine.spendAccumulator.forceExactPackageSecondsForDebug(today, "com.instagram.android", seconds)
        }
    }

    private val handler = Handler(Looper.getMainLooper())
    private val monitorExecutor = Executors.newSingleThreadExecutor()
    private val isDestroyed = AtomicBoolean(false)
    private lateinit var engine: OverdrawnDecisionEngine
    private lateinit var fallbackOverlay: BlockOverlayManager

    @Volatile
    private var screenInteractive = true
    private var tickCount = 0
    @Volatile
    private var lastTickAtMs = 0L
    @Volatile
    private var lastFallbackNotifSessionKey: String? = null
    @Volatile
    private var lastConfirmedFgPkg: String? = null
    @Volatile
    private var lastConfirmedFgComponent: String? = null
    @Volatile
    private var lastConfirmedFgAtMs: Long = 0L
    @Volatile
    private var overdrawnNoOverlaySinceMs: Long = 0L
    @Volatile
    private var overdrawnNoOverlayPkg: String? = null

    private val screenReceiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) {
            when (intent.action) {
                Intent.ACTION_SCREEN_OFF,
                Intent.ACTION_USER_BACKGROUND -> {
                    screenInteractive = false
                    handler.removeCallbacks(pollRunnable)
                    fallbackOverlay.dismiss("left_app")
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
                    screenInteractive = NativeSnapshotStore.isScreenInteractive(this@AttentionMonitorService)
                    lastTickAtMs = System.currentTimeMillis()
                    handler.removeCallbacks(pollRunnable)
                    handler.post(pollRunnable)
                }
            }
        }
    }

    private val pollRunnable: Runnable = object : Runnable {
        override fun run() {
            if (isDestroyed.get()) return
            val interactive = NativeSnapshotStore.isScreenInteractive(this@AttentionMonitorService)
            screenInteractive = interactive
            if (!interactive) {
                fallbackOverlay.dismiss("left_app")
                return
            }

            monitorExecutor.execute {
                if (isDestroyed.get()) return@execute
                val nextDelayMs = runMonitorTick()
                handler.post {
                    if (!isDestroyed.get() && screenInteractive) {
                        handler.postDelayed(pollRunnable, nextDelayMs)
                    }
                }
            }
        }
    }

    override fun onCreate() {
        super.onCreate()
        isRunning = true
        activeServiceInstance = this
        NotificationChannelsHelper.ensureAllChannels(this)
        NeverBlockCatalog.ensureLoaded(this)
        FinancialAppsCatalog.ensureLoaded(this)
        engine = OverdrawnDecisionEngine(packageName)
        fallbackOverlay = BlockOverlayManager(this, useAccessibilityOverlay = false)

        val now = System.currentTimeMillis()
        NativeSnapshotStore.migrateUpgradeIfNeeded(this, now)
        NativeSnapshotStore.restorePersistedLiveSeconds(this, engine.spendAccumulator, now)
        val initialSnap = NativeSnapshotStore.loadEffectiveSnapshot(this, now)
        NativeSnapshotStore.reconcileWithUsageStatsIfAllowed(this, initialSnap, engine.spendAccumulator, now)
        NativeSnapshotStore.touchHeartbeat(this, now)

        screenInteractive = NativeSnapshotStore.isScreenInteractive(this)
        lastTickAtMs = now

        val filter = IntentFilter().apply {
            addAction(Intent.ACTION_SCREEN_ON)
            addAction(Intent.ACTION_SCREEN_OFF)
            addAction(Intent.ACTION_USER_PRESENT)
            addAction(Intent.ACTION_USER_BACKGROUND)
            addAction(Intent.ACTION_TIME_CHANGED)
            addAction(Intent.ACTION_TIMEZONE_CHANGED)
            addAction(Intent.ACTION_DATE_CHANGED)
        }
        registerReceiver(screenReceiver, filter)
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        startForeground(NOTIFICATION_ID, buildMonitorNotification())
        handler.removeCallbacks(pollRunnable)
        handler.post(pollRunnable)
        return START_STICKY
    }

    private fun postUpdatedForegroundNotification() {
        try {
            val nm = getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager ?: return
            nm.notify(NOTIFICATION_ID, buildMonitorNotification())
        } catch (_: Exception) {}
    }

    private fun buildMonitorNotification(): android.app.Notification {
        val openIntent = Intent(this, MainActivity::class.java)
        val contentPi = PendingIntent.getActivity(
            this,
            7002,
            openIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )

        val paymentStatus = PaymentModeManager.getStatus(this)
        val togglePayIntent = Intent(this, NotificationActionReceiver::class.java).apply {
            action = NotificationActionReceiver.ACTION_TOGGLE_PAYMENT_MODE
        }
        val togglePayPi = PendingIntent.getBroadcast(
            this,
            7003,
            togglePayIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )

        val pauseIntent = Intent(this, NotificationActionReceiver::class.java).apply {
            action = NotificationActionReceiver.ACTION_QUICK_PAUSE_5M
        }
        val pausePi = PendingIntent.getBroadcast(
            this,
            7004,
            pauseIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )

        val (title, body, payActionLabel) = when {
            paymentStatus.isPaymentModeActive -> Triple(
                "Attention Lens · Payment Mode",
                "Overlays & Accessibility paused for safe banking/UPI.",
                "Resume guard",
            )
            paymentStatus.protectionMode == ProtectionMode.BASIC -> Triple(
                "Attention Lens · Basic Mode",
                "Stats & notifications active (Accessibility off).",
                "Payment mode 15m",
            )
            else -> Triple(
                "Attention Lens Monitor",
                "Protecting active attention budgets.",
                "Payment mode 15m",
            )
        }

        return NotificationCompat.Builder(
            this,
            NotificationChannelsHelper.CHANNEL_MONITOR_FGS
        )
            .setSmallIcon(R.mipmap.ic_launcher)
            .setContentTitle(title)
            .setContentText(body)
            .setOngoing(true)
            .setPriority(NotificationCompat.PRIORITY_LOW)
            .setContentIntent(contentPi)
            .addAction(0, payActionLabel, togglePayPi)
            .addAction(0, "Pause 5m", pausePi)
            .build()
    }

    override fun onDestroy() {
        isDestroyed.set(true)
        isRunning = false
        activeServiceInstance = null
        handler.removeCallbacksAndMessages(null)
        monitorExecutor.shutdownNow()
        fallbackOverlay.destroy()
        OverlayAudioFocusCoordinator.release()
        try {
            unregisterReceiver(screenReceiver)
        } catch (_: Exception) {}
        super.onDestroy()
    }

    override fun onBind(intent: Intent?): IBinder? = null

    private fun runMonitorTick(): Long {
        val now = System.currentTimeMillis()
        val today = NativeSnapshotStore.todayDateKey(now)
        val locked = NativeSnapshotStore.isKeyguardLocked(this)

        val deltaSec = if (lastTickAtMs > 0L) {
            ((now - lastTickAtMs) / 1000L).coerceIn(1L, 15L)
        } else {
            FALLBACK_POLL_MS / 1000L
        }
        lastTickAtMs = now
        tickCount++

        val paymentStatus = PaymentModeManager.getStatus(this, now)
        DebugStateDumpReceiver.ensureRegistered(this)
        val meta = NativeSnapshotStore.loadEffectiveSnapshotWithMeta(this, now)
        val snapshot = meta.snapshot
        val accEnabledSetting = AttentionAccessibilityService.isServiceEnabled(this)
        val accConnected = AttentionAccessibilityService.instance != null
        val usagePerm = hasUsagePermission()
        val overlayPerm = fallbackOverlay.hasOverlayPermission()
        val featureFlagsMap = mapOf(
            "protectionEnabled" to snapshot.protectionEnabled,
            "contentDetectionEnabled" to snapshot.contentDetectionEnabled,
            "liveTrackingEnabled" to snapshot.liveTrackingEnabled,
            "accessibilityEnabled" to accEnabledSetting,
            "accessibilityConnected" to accConnected,
            "overlayGranted" to overlayPerm,
            "usageGranted" to usagePerm,
        )

        if (paymentStatus.isPaymentModeActive) {
            handler.post {
                fallbackOverlay.dismiss("payment_mode")
                SingleOverlayCoordinator.dismissAll("payment_mode")
            }
            DecisionTraceRecorder.recordSimple(
                context = this,
                source = "monitor_fgs",
                mode = paymentStatus.protectionMode,
                featureFlags = featureFlagsMap,
                snapshotDate = meta.rawSnapshotDate ?: today,
                snapshotAgeMs = meta.snapshotAgeMs,
                budgetSource = snapshot.effectiveBudgetSource,
                foregroundPackage = null,
                foregroundSource = "none",
                resolvedCategory = null,
                categorySource = "none",
                spentVsLimit = DecisionTraceRecorder.buildSpentVsLimitSummary(snapshot, engine.spendAccumulator, today),
                allowedMatch = false,
                neverBlockMatch = false,
                financialMatch = false,
                pauseActive = now < snapshot.pauseUntilMs,
                pauseUntilMs = snapshot.pauseUntilMs,
                paymentModeActive = true,
                paymentUntilMs = paymentStatus.untilMs,
                windowSummary = emptyList(),
                overlayMechanism = "NONE",
                outcome = "NOT_SHOWN",
                reasonCode = GateReasonCode.MODE_MINIMAL,
                detail = "payment_mode_active",
                nowMs = now,
            )
            return ACCESSIBILITY_ACTIVE_POLL_MS
        }

        val accessibilityActive = accEnabledSetting && accConnected

        if (accessibilityActive) {
            // Primary path owns overlay rendering; run 3s MISSED_ENFORCEMENT watchdog + 30s UsageStats sync.
            handler.post { fallbackOverlay.dismiss("left_app") }
            if (tickCount % 10 == 1) {
                NativeSnapshotStore.reconcileWithUsageStatsIfAllowed(
                    this,
                    snapshot,
                    engine.spendAccumulator,
                    now,
                )
                NativeSnapshotStore.persistLiveSeconds(this, engine.spendAccumulator, now)
            }
            if (tickCount % 10 == 0) {
                updatePreExhaustionProjection(today, now)
            }
            checkMissedEnforcementWatchdog(
                now = now,
                today = today,
                locked = locked,
                snapshot = snapshot,
                featureFlagsMap = featureFlagsMap,
                meta = meta,
                mode = paymentStatus.protectionMode,
            )
            return ACCESSIBILITY_ACTIVE_POLL_MS
        }

        // If user selected Full Protection and Accessibility is enabled in Settings,
        // but service got unbound/killed by OEM battery restrictions, flag & fall back cleanly.
        if (accEnabledSetting && !accConnected && paymentStatus.protectionMode == ProtectionMode.FULL) {
            NativeSnapshotStore.recordMissedEnforcement(
                context = this,
                reason = "Accessibility Guard stopped responding (OEM battery/autostart may have restricted it)",
                packageId = null,
                nowMs = now,
            )
        }

        // Accessibility is disabled -> FGS runs Fallback 1 (SYSTEM_ALERT_WINDOW) or Fallback 2 (notif)
        if (!usagePerm) {
            handler.post { fallbackOverlay.dismiss("left_app") }
            DecisionTraceRecorder.recordSimple(
                context = this,
                source = "monitor_fgs",
                mode = paymentStatus.protectionMode,
                featureFlags = featureFlagsMap,
                snapshotDate = meta.rawSnapshotDate ?: today,
                snapshotAgeMs = meta.snapshotAgeMs,
                budgetSource = snapshot.effectiveBudgetSource,
                foregroundPackage = null,
                foregroundSource = "none",
                resolvedCategory = null,
                categorySource = "none",
                spentVsLimit = DecisionTraceRecorder.buildSpentVsLimitSummary(snapshot, engine.spendAccumulator, today),
                allowedMatch = false,
                neverBlockMatch = false,
                financialMatch = false,
                pauseActive = now < snapshot.pauseUntilMs,
                pauseUntilMs = snapshot.pauseUntilMs,
                paymentModeActive = false,
                paymentUntilMs = 0L,
                windowSummary = emptyList(),
                overlayMechanism = "NONE",
                outcome = "NOT_SHOWN",
                reasonCode = GateReasonCode.SERVICE_NOT_CONNECTED,
                detail = "usage_stats_permission_missing",
                nowMs = now,
            )
            return FALLBACK_POLL_MS
        }

        val activePkg = detectActivePackageViaUsageEvents(now)
        val signals = RuntimeSafetyResolver.collectSignals(
            context = this,
            visiblePackageIds = listOfNotNull(activePkg),
            nowMs = now,
        )

        if (!activePkg.isNullOrEmpty() &&
            FinancialAppsCatalog.isFinancialPackage(activePkg, signals.financialPackages)
        ) {
            RuntimeSafetyResolver.noteFinancialAppForeground(activePkg, now)
            handler.post {
                fallbackOverlay.dismiss("financial_app_fallback")
                SingleOverlayCoordinator.dismissAll("financial_app_fallback")
            }
            DecisionTraceRecorder.recordSimple(
                context = this,
                source = "monitor_fgs",
                mode = paymentStatus.protectionMode,
                featureFlags = featureFlagsMap,
                snapshotDate = meta.rawSnapshotDate ?: today,
                snapshotAgeMs = meta.snapshotAgeMs,
                budgetSource = snapshot.effectiveBudgetSource,
                foregroundPackage = activePkg,
                foregroundSource = "usage_events",
                resolvedCategory = snapshot.packageCategories[activePkg],
                categorySource = "financial_catalog",
                spentVsLimit = DecisionTraceRecorder.buildSpentVsLimitSummary(snapshot, engine.spendAccumulator, today),
                allowedMatch = false,
                neverBlockMatch = false,
                financialMatch = true,
                pauseActive = now < snapshot.pauseUntilMs,
                pauseUntilMs = snapshot.pauseUntilMs,
                paymentModeActive = false,
                paymentUntilMs = 0L,
                windowSummary = emptyList(),
                overlayMechanism = "NONE",
                outcome = "NOT_SHOWN",
                reasonCode = GateReasonCode.FINANCIAL_APP,
                detail = "financial_app:$activePkg",
                nowMs = now,
            )
            return FALLBACK_POLL_MS
        }

        if (tickCount % USAGE_RECONCILE_EVERY_TICKS == 1) {
            NativeSnapshotStore.reconcileWithUsageStatsIfAllowed(
                this,
                snapshot,
                engine.spendAccumulator,
                now,
            )
        }

        val visible = if (!activePkg.isNullOrEmpty()) {
            listOf(
                LiveWindowInfo(
                    packageId = activePkg,
                    left = 0,
                    top = 0,
                    right = 0,
                    bottom = 0,
                    type = LiveWindowInfo.TYPE_APPLICATION,
                    layer = 0,
                    isActive = true,
                    isFocused = true,
                )
            )
        } else {
            emptyList()
        }

        val screenBounds = OverlayInsetsHelper.readScreenBounds(this)
        val safeInsets = OverlayInsetsHelper.readOverlayExclusionInsets(this)
        val result = engine.evaluateLiveWindows(
            liveWindows = visible,
            snapshot = snapshot,
            todayDate = today,
            nowMs = now,
            screenInteractive = screenInteractive,
            isKeyguardLocked = locked,
            safetySignals = signals,
            contentCategoryResolver = { pkg -> ActiveWindowRegistry.activeContentCategoryFor(pkg) },
            screenBounds = screenBounds,
            safeInsets = safeInsets,
        )

        if (!locked && !BlockOverlayManager.isPausedNow(this)) {
            engine.spendAccumulator.recordForegroundElapsed(
                todayDate = today,
                elapsedSeconds = deltaSec,
                activeCategories = result.activeCategoriesForAccounting,
                screenInteractive = screenInteractive,
                activePackages = result.activePackagesForAccounting,
            )
            NativeSnapshotStore.persistLiveSeconds(this, engine.spendAccumulator, now)
            NativeSnapshotStore.touchHeartbeat(this, now)
        }

        if (tickCount % PRE_EXHAUSTION_EVERY_TICKS == 0) {
            updatePreExhaustionProjection(today, now)
        }

        val spentSummary = DecisionTraceRecorder.buildSpentVsLimitSummary(snapshot, engine.spendAccumulator, today)
        val winSummary = DecisionTraceRecorder.summarizeWindows(visible)

        if (result.dismissAll || signals.isInFinancialCooldown(now)) {
            lastFallbackNotifSessionKey = null
            handler.post { fallbackOverlay.dismiss(result.gateReason ?: "left_app") }
            val effectiveCode = when {
                meta.snapshotMissing && result.blockedTargets.isEmpty() -> result.reasonCode
                signals.isInFinancialCooldown(now) -> GateReasonCode.FINANCIAL_APP
                else -> result.reasonCode
            }
            DecisionTraceRecorder.recordSimple(
                context = this,
                source = "monitor_fgs",
                mode = paymentStatus.protectionMode,
                featureFlags = featureFlagsMap,
                snapshotDate = meta.rawSnapshotDate ?: today,
                snapshotAgeMs = meta.snapshotAgeMs,
                budgetSource = snapshot.effectiveBudgetSource,
                foregroundPackage = result.foregroundPackage ?: activePkg,
                foregroundSource = if (activePkg != null) "usage_events" else "none",
                resolvedCategory = result.resolvedCategory,
                categorySource = result.categorySource,
                spentVsLimit = spentSummary,
                allowedMatch = result.allowedMatch,
                neverBlockMatch = result.neverBlockMatch,
                financialMatch = result.financialMatch || signals.isInFinancialCooldown(now),
                pauseActive = now < snapshot.pauseUntilMs,
                pauseUntilMs = snapshot.pauseUntilMs,
                paymentModeActive = false,
                paymentUntilMs = 0L,
                windowSummary = winSummary,
                overlayMechanism = "NONE",
                outcome = "NOT_SHOWN",
                reasonCode = effectiveCode,
                detail = result.matchDetail ?: result.gateReason ?: "dismissed",
                nowMs = now,
            )
            return FALLBACK_POLL_MS
        }

        handler.post {
            if (isDestroyed.get()) return@post
            if (overlayPerm &&
                paymentStatus.protectionMode != ProtectionMode.PAYMENT_SAFE
            ) {
                fallbackOverlay.showTargets(
                    targets = result.blockedTargets,
                    onGoHome = { sendHomeIntent() },
                    onPaused = { monitorExecutor.execute { runMonitorTick() } },
                    onRenderResult = { targetPkg, ok, mech, err ->
                        if (ok) {
                            overdrawnNoOverlaySinceMs = 0L
                            overdrawnNoOverlayPkg = null
                            NativeSnapshotStore.clearMissedEnforcement(this)
                        } else {
                            NativeSnapshotStore.recordMissedEnforcement(
                                context = this,
                                reason = "Fallback overlay failed ($mech: ${err ?: "addView"})",
                                packageId = targetPkg,
                            )
                        }
                        DecisionTraceRecorder.recordSimple(
                            context = this,
                            source = "monitor_fgs",
                            mode = paymentStatus.protectionMode,
                            featureFlags = featureFlagsMap,
                            snapshotDate = meta.rawSnapshotDate ?: today,
                            snapshotAgeMs = meta.snapshotAgeMs,
                            budgetSource = snapshot.effectiveBudgetSource,
                            foregroundPackage = targetPkg,
                            foregroundSource = "usage_events",
                            resolvedCategory = result.resolvedCategory,
                            categorySource = result.categorySource,
                            spentVsLimit = spentSummary,
                            allowedMatch = result.allowedMatch,
                            neverBlockMatch = result.neverBlockMatch,
                            financialMatch = result.financialMatch,
                            pauseActive = now < snapshot.pauseUntilMs,
                            pauseUntilMs = snapshot.pauseUntilMs,
                            paymentModeActive = false,
                            paymentUntilMs = 0L,
                            windowSummary = winSummary,
                            overlayMechanism = mech,
                            outcome = if (ok) "SHOWN" else "ADDVIEW_FAILED",
                            reasonCode = if (ok) GateReasonCode.SHOWN else GateReasonCode.ADDVIEW_FAILED,
                            detail = err ?: result.matchDetail ?: "shown",
                            nowMs = System.currentTimeMillis(),
                        )
                    },
                )
            } else {
                // Fallback 2: neither Accessibility nor SYSTEM_ALERT_WINDOW overlay active
                fallbackOverlay.dismiss("left_app")
                DecisionTraceRecorder.recordSimple(
                    context = this,
                    source = "monitor_fgs",
                    mode = paymentStatus.protectionMode,
                    featureFlags = featureFlagsMap,
                    snapshotDate = meta.rawSnapshotDate ?: today,
                    snapshotAgeMs = meta.snapshotAgeMs,
                    budgetSource = snapshot.effectiveBudgetSource,
                    foregroundPackage = result.foregroundPackage ?: activePkg,
                    foregroundSource = "usage_events",
                    resolvedCategory = result.resolvedCategory,
                    categorySource = result.categorySource,
                    spentVsLimit = spentSummary,
                    allowedMatch = result.allowedMatch,
                    neverBlockMatch = result.neverBlockMatch,
                    financialMatch = result.financialMatch,
                    pauseActive = now < snapshot.pauseUntilMs,
                    pauseUntilMs = snapshot.pauseUntilMs,
                    paymentModeActive = false,
                    paymentUntilMs = 0L,
                    windowSummary = winSummary,
                    overlayMechanism = "FULL_SCREEN_NOTIFICATION",
                    outcome = "NOT_SHOWN",
                    reasonCode = GateReasonCode.NO_OVERLAY_PERMISSION,
                    detail = "fallback_notification_mode",
                    nowMs = now,
                )
                val prefs = NativeSnapshotStore.prefs(this)
                if (!prefs.getBoolean("flutter.notif_master_enabled", true) ||
                    !prefs.getBoolean("flutter.notif_budget_alerts", true)
                ) {
                    return@post
                }
                val topTarget = result.blockedTargets.firstOrNull() ?: return@post
                val sessionKey = "${topTarget.packageId}|${topTarget.categoryId}|$today"
                if (lastFallbackNotifSessionKey != sessionKey) {
                    lastFallbackNotifSessionKey = sessionKey
                    fireFullScreenFallbackNotification(topTarget)
                }
            }
        }
        return FALLBACK_POLL_MS
    }

    private fun sendHomeIntent() {
        try {
            val home = Intent(Intent.ACTION_MAIN).apply {
                addCategory(Intent.CATEGORY_HOME)
                flags = Intent.FLAG_ACTIVITY_NEW_TASK
            }
            startActivity(home)
        } catch (_: Exception) {}
    }

    private fun fireFullScreenFallbackNotification(decision: BlockedWindowDecision) {
        NotificationChannelsHelper.ensureAllChannels(this)
        val nm = getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager ?: return

        val nudgeIntent = Intent(this, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP
            putExtra("deep_link_route", "/nudge/hard")
            putExtra("overdrawn_category", decision.categoryId)
            putExtra("overdrawn_minutes", decision.overspentMinutes)
            putExtra(
                "overdrawn_event_id",
                "${decision.categoryId}|${decision.packageId}|${NativeSnapshotStore.todayDateKey()}"
            )
        }
        val pi = PendingIntent.getActivity(
            this,
            9201,
            nudgeIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )

        val focusIntent = Intent(this, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP
            putExtra("deep_link_route", "/timer")
            putExtra("focus_category", "Learning")
            putExtra("focus_minutes", 25)
        }
        val focusPi = PendingIntent.getActivity(
            this,
            9202,
            focusIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )

        val body = "${decision.spentMinutes}m used / ${decision.budgetMinutes}m limit. " +
            "${decision.equivalentActivity}. Tap to enable Overlay or start focus."

        val builder = NotificationCompat.Builder(
            this,
            NotificationChannelsHelper.CHANNEL_BUDGET_OVERRUN
        )
            .setSmallIcon(R.mipmap.ic_launcher)
            .setContentTitle("${decision.categoryName} Budget Overdrawn")
            .setContentText(body)
            .setStyle(NotificationCompat.BigTextStyle().bigText(body))
            .setPriority(NotificationCompat.PRIORITY_MAX)
            .setCategory(NotificationCompat.CATEGORY_ALARM)
            .setAutoCancel(true)
            .setContentIntent(pi)
            .setFullScreenIntent(pi, true)
            .addAction(0, "Start 25-min Learning", focusPi)

        nm.notify(decision.categoryId.hashCode() + 9500, builder.build())

        NativeSnapshotStore.appendOverlayEvent(
            context = this,
            trigger = "overdrawn_overlay",
            categoryId = decision.categoryId,
            packageId = decision.packageId,
            overspendMinutes = decision.overspentMinutes,
            shownAtMs = System.currentTimeMillis(),
            durationSeconds = 0,
            userAction = "fallback_notification",
            reasoningText = "Full-screen notification fallback triggered (Accessibility & Overlay disabled).",
        )
    }

    private fun updatePreExhaustionProjection(dateKey: String, nowMs: Long) {
        if (!hasUsagePermission()) return
        if (PaymentModeManager.getStatus(this, nowMs).isPaymentModeActive) return
        if (RuntimeSafetyResolver.isInFinancialCooldown(nowMs)) return
        val prefs = NativeSnapshotStore.prefs(this)
        if (!prefs.getBoolean("flutter.notif_master_enabled", true)) return
        if (!prefs.getBoolean("flutter.notif_budget_alerts", true)) return

        val activePkg = detectActivePackageViaUsageEvents(nowMs) ?: return
        if (FinancialAppsCatalog.isFinancialPackage(activePkg) ||
            NeverBlockCatalog.isNeverBlockPackage(activePkg)
        ) {
            return
        }
        val snapshot = NativeSnapshotStore.loadEffectiveSnapshot(this, nowMs)
        val cat = ActiveWindowRegistry.activeContentCategoryFor(activePkg)
            ?: snapshot.packageCategories[activePkg]
            ?: OverdrawnDecisionEngine.fallbackCategoryForPackage(activePkg)
        if (!OverdrawnDecisionEngine.overdrawnEnforcedCategories.contains(cat)) return

        val allocated = snapshot.budgetsMinutes[cat] ?: return
        if (allocated <= 0) return

        val spent = engine.spendAccumulator.effectiveMinutesFor(dateKey, cat)
        val remaining = allocated - spent
        if (remaining <= 0) return

        if (prefs.getBoolean("flutter.pre_exhaustion_fired_${cat}_$dateKey", false)) return

        val alertDelayMs = ((remaining - 5).coerceAtLeast(0)) * 60_000L
        val triggerAt = nowMs + alertDelayMs
        val nextDay = java.util.Calendar.getInstance().apply {
            set(java.util.Calendar.HOUR_OF_DAY, 0)
            set(java.util.Calendar.MINUTE, 0)
            set(java.util.Calendar.SECOND, 0)
            add(java.util.Calendar.DAY_OF_YEAR, 1)
        }
        if (triggerAt >= nextDay.timeInMillis) return

        val catName = OverdrawnDecisionEngine.categoryDisplayNames[cat] ?: cat
        val minsLeftLabel = if (remaining <= 5) remaining else 5
        val alarmId = when (cat) {
            "social" -> 3101
            "entertainment" -> 3102
            "utility" -> 3103
            else -> 3104
        }
        val prevSched = prefs.getLong("flutter.pre_exhaustion_scheduled_ts_${cat}_$dateKey", 0L)
        if (prevSched == 0L || kotlin.math.abs(prevSched - triggerAt) >= 120_000L) {
            prefs.edit()
                .putLong("flutter.pre_exhaustion_scheduled_ts_${cat}_$dateKey", triggerAt)
                .apply()
            AlarmHelper.scheduleAlarm(
                context = this,
                alarmId = alarmId,
                triggerAtMs = triggerAt,
                alarmType = "pre_exhaustion",
                categoryId = cat,
                title = "$catName: $minsLeftLabel min left",
                body = "$catName: $minsLeftLabel min left. Wrap up or switch to Learning",
                actionLabel = "Start 25-min Learning",
                actionCategory = "Learning",
                actionDurationMin = 25,
                windowKey = null,
                dateKey = dateKey,
            )
        }
    }

    /**
     * Resolves the currently active foreground package from UsageEvents with stateful retention
     * so long >5m sessions on one screen never drop to null and same-package Activity transitions
     * do not cancel each other when the prior activity pauses right after the next resumes.
     */
    private fun detectActivePackageViaUsageEvents(nowMs: Long): String? {
        val accPkg = ActiveWindowRegistry.latestActivePackage
        if (!accPkg.isNullOrEmpty() && AttentionAccessibilityService.instance != null) {
            lastConfirmedFgPkg = accPkg
            lastConfirmedFgAtMs = nowMs
            return accPkg
        }

        val usm = getSystemService(Context.USAGE_STATS_SERVICE) as? UsageStatsManager
            ?: return lastConfirmedFgPkg
        val start = nowMs - 600_000L
        val events = usm.queryEvents(start, nowMs) ?: return lastConfirmedFgPkg
        val event = UsageEvents.Event()
        var latestResumedPkg: String? = null
        var latestResumedComp: String? = null
        var latestResumedMs = 0L
        var clearedBySystemState = false

        while (events.hasNextEvent()) {
            events.getNextEvent(event)
            val pkg = event.packageName
            val comp = if (!pkg.isNullOrEmpty()) "$pkg|${event.className ?: ""}" else null
            when (event.eventType) {
                UsageEvents.Event.ACTIVITY_RESUMED,
                @Suppress("DEPRECATION") UsageEvents.Event.MOVE_TO_FOREGROUND -> {
                    if (!pkg.isNullOrEmpty()) {
                        latestResumedPkg = pkg
                        latestResumedComp = comp
                        latestResumedMs = event.timeStamp
                        clearedBySystemState = false
                    }
                }
                UsageEvents.Event.ACTIVITY_PAUSED,
                @Suppress("DEPRECATION") UsageEvents.Event.MOVE_TO_BACKGROUND -> {
                    // Clear only if the exact same component we tracked paused AFTER resuming,
                    // OR another component wasn't resumed concurrently on the same package.
                    if (comp != null && comp == latestResumedComp && event.timeStamp > latestResumedMs + 50L) {
                        latestResumedPkg = null
                        latestResumedComp = null
                    }
                }
                UsageEvents.Event.SCREEN_NON_INTERACTIVE,
                UsageEvents.Event.KEYGUARD_SHOWN,
                UsageEvents.Event.DEVICE_SHUTDOWN -> {
                    latestResumedPkg = null
                    latestResumedComp = null
                    latestResumedMs = 0L
                    clearedBySystemState = true
                }
            }
        }
        if (clearedBySystemState) {
            lastConfirmedFgPkg = null
            lastConfirmedFgComponent = null
            return null
        }
        if (!latestResumedPkg.isNullOrEmpty()) {
            lastConfirmedFgPkg = latestResumedPkg
            lastConfirmedFgComponent = latestResumedComp
            lastConfirmedFgAtMs = nowMs
            return latestResumedPkg
        }
        // Keep previously confirmed foreground app while user stays inside one screen >10m,
        // so long as screen hasn't turned off or been locked.
        return if (!screenInteractive || NativeSnapshotStore.isKeyguardLocked(this)) {
            lastConfirmedFgPkg = null
            null
        } else {
            lastConfirmedFgPkg
        }
    }

    private fun checkMissedEnforcementWatchdog(
        now: Long,
        today: String,
        locked: Boolean,
        snapshot: EnforcementSnapshot,
        featureFlagsMap: Map<String, Boolean>,
        meta: SnapshotLoadMeta,
        mode: String,
    ) {
        if (!screenInteractive || locked || !snapshot.protectionEnabled || now < snapshot.pauseUntilMs) {
            overdrawnNoOverlaySinceMs = 0L
            overdrawnNoOverlayPkg = null
            return
        }
        if (SingleOverlayCoordinator.isAnyOverlayShowing()) {
            overdrawnNoOverlaySinceMs = 0L
            overdrawnNoOverlayPkg = null
            NativeSnapshotStore.clearMissedEnforcement(this)
            return
        }
        val fgPkg = ActiveWindowRegistry.latestActivePackage ?: detectActivePackageViaUsageEvents(now)
        if (fgPkg.isNullOrBlank()) {
            overdrawnNoOverlaySinceMs = 0L
            return
        }
        val signals = RuntimeSafetyResolver.collectSignals(
            context = this,
            visiblePackageIds = listOf(fgPkg),
            nowMs = now,
        )
        val result = engine.evaluateLiveWindows(
            liveWindows = listOf(
                LiveWindowInfo(
                    packageId = fgPkg,
                    left = 0,
                    top = 0,
                    right = 0,
                    bottom = 0,
                    type = LiveWindowInfo.TYPE_APPLICATION,
                    layer = 0,
                    isActive = true,
                    isFocused = true,
                )
            ),
            snapshot = snapshot,
            todayDate = today,
            nowMs = now,
            screenInteractive = screenInteractive,
            isKeyguardLocked = false,
            safetySignals = signals,
            contentCategoryResolver = { pkg -> ActiveWindowRegistry.activeContentCategoryFor(pkg) },
        )
        val hasGenuineMiss = !result.dismissAll &&
            result.blockedTargets.isNotEmpty() &&
            notSuppressedByIntentionalSafetyGate()
        if (!hasGenuineMiss) {
            overdrawnNoOverlaySinceMs = 0L
            overdrawnNoOverlayPkg = null
            return
        }
        if (overdrawnNoOverlayPkg != fgPkg || overdrawnNoOverlaySinceMs == 0L) {
            overdrawnNoOverlayPkg = fgPkg
            overdrawnNoOverlaySinceMs = now
            return
        }
        val missedMs = now - overdrawnNoOverlaySinceMs
        if (missedMs >= MISSED_ENFORCEMENT_THRESHOLD_MS) {
            DecisionTraceRecorder.recordSimple(
                context = this,
                source = "monitor_watchdog",
                mode = mode,
                featureFlags = featureFlagsMap,
                snapshotDate = meta.rawSnapshotDate ?: today,
                snapshotAgeMs = meta.snapshotAgeMs,
                budgetSource = snapshot.effectiveBudgetSource,
                foregroundPackage = fgPkg,
                foregroundSource = "watchdog",
                resolvedCategory = result.resolvedCategory,
                categorySource = result.categorySource,
                spentVsLimit = DecisionTraceRecorder.buildSpentVsLimitSummary(snapshot, engine.spendAccumulator, today),
                allowedMatch = false,
                neverBlockMatch = false,
                financialMatch = false,
                pauseActive = false,
                pauseUntilMs = snapshot.pauseUntilMs,
                paymentModeActive = false,
                paymentUntilMs = 0L,
                windowSummary = emptyList(),
                overlayMechanism = "NONE",
                outcome = "NOT_SHOWN",
                reasonCode = "MISSED_ENFORCEMENT",
                detail = "stalled_${missedMs}ms lastGate=${AttentionAccessibilityService.lastSafetyGateReason}",
                nowMs = now,
                forceRecord = true,
            )
            NativeSnapshotStore.recordMissedEnforcement(
                context = this,
                reason = "Enforced app $fgPkg unblocked for ${missedMs / 1000}s (last gate: ${AttentionAccessibilityService.lastSafetyGateReason ?: "unknown"})",
                packageId = fgPkg,
                nowMs = now,
            )
            AttentionAccessibilityService.requestReevaluate()
        }
    }

    private fun notSuppressedByIntentionalSafetyGate(): Boolean {
        val reason = AttentionAccessibilityService.lastSafetyGateReason ?: return true
        return !reason.startsWith("financial") &&
            reason != "sensitive_password_or_otp_field" &&
            !reason.startsWith("protected_app_on_top") &&
            !reason.startsWith("blocking_system_window") &&
            !reason.startsWith("system_window_blocking") &&
            !reason.startsWith("other_accessibility_overlay") &&
            reason != "ime_focused" &&
            reason != "split_divider_active" &&
            reason != "self_foreground" &&
            reason != "self_oauth_grace" &&
            reason != "self_partial_split_screen" &&
            reason != "only_core_system_windows" &&
            reason != "all_visible_apps_allowed" &&
            reason != "payment_mode_active" &&
            reason != "paused_5m" &&
            reason != "protection_disabled" &&
            reason != "screen_off" &&
            reason != "keyguard_locked"
    }

    private fun hasUsagePermission(): Boolean {
        val appOps = getSystemService(Context.APP_OPS_SERVICE) as AppOpsManager
        val mode = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            appOps.unsafeCheckOpNoThrow(
                AppOpsManager.OPSTR_GET_USAGE_STATS,
                android.os.Process.myUid(),
                packageName
            )
        } else {
            @Suppress("DEPRECATION")
            appOps.checkOpNoThrow(
                AppOpsManager.OPSTR_GET_USAGE_STATS,
                android.os.Process.myUid(),
                packageName
            )
        }
        return mode == AppOpsManager.MODE_ALLOWED
    }
}
