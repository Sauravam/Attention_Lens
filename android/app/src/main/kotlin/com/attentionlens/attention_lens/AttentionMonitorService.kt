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
        private const val FALLBACK_POLL_MS = 2000L
        private const val ACCESSIBILITY_ACTIVE_POLL_MS = 10000L
        private const val PRE_EXHAUSTION_EVERY_TICKS = 15 // ~30s
        private const val USAGE_RECONCILE_EVERY_TICKS = 5 // ~10s

        @Volatile
        var isRunning: Boolean = false
            private set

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
    private var lastDetectedForegroundPkg: String? = null
    @Volatile
    private var lastFallbackNotifSessionKey: String? = null

    private val screenReceiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) {
            when (intent.action) {
                Intent.ACTION_SCREEN_OFF -> {
                    screenInteractive = false
                    handler.removeCallbacks(pollRunnable)
                    fallbackOverlay.dismiss("left_app")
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
        NotificationChannelsHelper.ensureAllChannels(this)
        engine = OverdrawnDecisionEngine(packageName)
        fallbackOverlay = BlockOverlayManager(this, useAccessibilityOverlay = false)

        val now = System.currentTimeMillis()
        NativeSnapshotStore.restorePersistedLiveSeconds(this, engine.spendAccumulator, now)
        NativeSnapshotStore.touchHeartbeat(this, now)

        screenInteractive = NativeSnapshotStore.isScreenInteractive(this)
        lastTickAtMs = now

        val filter = IntentFilter().apply {
            addAction(Intent.ACTION_SCREEN_ON)
            addAction(Intent.ACTION_SCREEN_OFF)
            addAction(Intent.ACTION_USER_PRESENT)
            addAction(Intent.ACTION_TIME_CHANGED)
            addAction(Intent.ACTION_TIMEZONE_CHANGED)
            addAction(Intent.ACTION_DATE_CHANGED)
        }
        registerReceiver(screenReceiver, filter)
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val openIntent = Intent(this, MainActivity::class.java)
        val contentPi = PendingIntent.getActivity(
            this,
            7002,
            openIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )

        val notification = NotificationCompat.Builder(
            this,
            NotificationChannelsHelper.CHANNEL_MONITOR_FGS
        )
            .setSmallIcon(R.mipmap.ic_launcher)
            .setContentTitle("Attention Lens Monitor")
            .setContentText("Protecting active attention budgets")
            .setOngoing(true)
            .setPriority(NotificationCompat.PRIORITY_LOW)
            .setContentIntent(contentPi)
            .build()

        startForeground(NOTIFICATION_ID, notification)
        handler.removeCallbacks(pollRunnable)
        handler.post(pollRunnable)
        return START_STICKY
    }

    override fun onDestroy() {
        isDestroyed.set(true)
        isRunning = false
        handler.removeCallbacksAndMessages(null)
        monitorExecutor.shutdownNow()
        fallbackOverlay.dismiss("left_app")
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

        val accessibilityActive = AttentionAccessibilityService.isServiceEnabled(this) &&
            AttentionAccessibilityService.instance != null

        if (accessibilityActive) {
            // Primary path owns overlay rendering; back off to 10s heartbeat & pre-exhaustion check
            handler.post { fallbackOverlay.dismiss("left_app") }
            if (tickCount % 3 == 0) {
                updatePreExhaustionProjection(today, now)
            }
            return ACCESSIBILITY_ACTIVE_POLL_MS
        }

        // Accessibility is disabled -> FGS runs Fallback 1 (SYSTEM_ALERT_WINDOW) or Fallback 2 (FSI notif)
        if (!hasUsagePermission()) {
            handler.post { fallbackOverlay.dismiss("left_app") }
            return FALLBACK_POLL_MS
        }

        val activePkg = detectActivePackageViaUsageEvents(now)
        val snapshot = NativeSnapshotStore.loadEffectiveSnapshot(this, now)

        if (tickCount % USAGE_RECONCILE_EVERY_TICKS == 1) {
            val usmSpend = computeTodayUsageStatsSpend(snapshot)
            engine.spendAccumulator.reconcileSyncedMinutes(today, usmSpend)
        }

        val launcherPkg = NativeSnapshotStore.resolveDefaultLauncherPackage(this)
        val visible = if (!activePkg.isNullOrEmpty()) {
            listOf(VisibleWindowInfo(activePkg, 0, 0, 0, 0))
        } else {
            emptyList()
        }

        val result = engine.evaluate(
            visibleWindows = visible,
            snapshot = snapshot,
            todayDate = today,
            nowMs = now,
            screenInteractive = screenInteractive,
            isKeyguardLocked = locked,
            dynamicLauncherPackage = launcherPkg,
            contentCategoryResolver = { pkg -> ActiveWindowRegistry.activeContentCategoryFor(pkg) },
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

        if (result.dismissAll) {
            lastFallbackNotifSessionKey = null
            handler.post { fallbackOverlay.dismiss("left_app") }
            return FALLBACK_POLL_MS
        }

        handler.post {
            if (isDestroyed.get()) return@post
            if (fallbackOverlay.hasOverlayPermission()) {
                fallbackOverlay.showTargets(
                    targets = result.blockedTargets,
                    onGoHome = { sendHomeIntent() },
                    onPaused = { monitorExecutor.execute { runMonitorTick() } },
                )
            } else {
                // Fallback 2: neither Accessibility nor SYSTEM_ALERT_WINDOW is available
                fallbackOverlay.dismiss("left_app")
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
        val prefs = NativeSnapshotStore.prefs(this)
        if (!prefs.getBoolean("flutter.notif_master_enabled", true)) return
        if (!prefs.getBoolean("flutter.notif_budget_alerts", true)) return

        val activePkg = detectActivePackageViaUsageEvents(nowMs) ?: return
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

    private fun detectActivePackageViaUsageEvents(nowMs: Long): String? {
        val accPkg = ActiveWindowRegistry.latestActivePackage
        if (!accPkg.isNullOrEmpty() && AttentionAccessibilityService.instance != null) {
            lastDetectedForegroundPkg = accPkg
            return accPkg
        }

        val usm = getSystemService(Context.USAGE_STATS_SERVICE) as? UsageStatsManager
            ?: return lastDetectedForegroundPkg
        val start = nowMs - 180_000L
        val events = usm.queryEvents(start, nowMs) ?: return lastDetectedForegroundPkg
        val event = UsageEvents.Event()
        var latestPkg: String? = null
        while (events.hasNextEvent()) {
            events.getNextEvent(event)
            if (event.eventType == UsageEvents.Event.ACTIVITY_RESUMED ||
                @Suppress("DEPRECATION") (event.eventType == UsageEvents.Event.MOVE_TO_FOREGROUND)
            ) {
                latestPkg = event.packageName
            } else if (event.eventType == UsageEvents.Event.SCREEN_NON_INTERACTIVE) {
                latestPkg = null
            }
        }
        if (latestPkg != null) {
            lastDetectedForegroundPkg = latestPkg
        }
        return lastDetectedForegroundPkg
    }

    private fun computeTodayUsageStatsSpend(snapshot: EnforcementSnapshot): Map<String, Int> {
        val usm = getSystemService(Context.USAGE_STATS_SERVICE) as? UsageStatsManager
            ?: return emptyMap()
        val cal = java.util.Calendar.getInstance().apply {
            set(java.util.Calendar.HOUR_OF_DAY, 0)
            set(java.util.Calendar.MINUTE, 0)
            set(java.util.Calendar.SECOND, 0)
            set(java.util.Calendar.MILLISECOND, 0)
        }
        val intervals = UsageOverlapHelper.extractAppIntervals(usm, cal.timeInMillis, System.currentTimeMillis())
        return UsageOverlapHelper.aggregateCategoryMinutes(intervals) { pkg ->
            ActiveWindowRegistry.activeContentCategoryFor(pkg)
                ?: snapshot.packageCategories[pkg]
                ?: OverdrawnDecisionEngine.fallbackCategoryForPackage(pkg)
        }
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
