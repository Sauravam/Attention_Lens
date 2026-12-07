package com.attentionlens.attention_lens

import android.accessibilityservice.AccessibilityService
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.graphics.Point
import android.os.Handler
import android.os.Looper
import android.provider.Settings
import android.text.InputType
import android.content.pm.ApplicationInfo
import android.util.Log
import android.view.WindowManager
import android.view.accessibility.AccessibilityEvent
import android.view.accessibility.AccessibilityNodeInfo
import android.view.accessibility.AccessibilityWindowInfo
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicBoolean

/**
 * Primary native enforcement & content engine (`v1.3`):
 * - Uses [OverdrawnDecisionEngine] for sub-200ms decisions with zero Dart calls.
 * - Renders natively via `TYPE_ACCESSIBILITY_OVERLAY` (no `SYSTEM_ALERT_WINDOW` needed).
 * - Ticks live foreground seconds every 5s while screen is interactive & unlocked.
 * - Supports notifications/recents/split-screen/PiP window bounds & 2s content wait.
 */
class AttentionAccessibilityService : AccessibilityService() {

    companion object {
        private const val DEBOUNCE_WINDOW_MS = 280L
        private const val CONTENT_SCAN_THROTTLE_MS = 1000L
        private const val LIVE_TICK_INTERVAL_MS = 5000L

        @Volatile
        var instance: AttentionAccessibilityService? = null
            private set

        @Volatile
        var eventSink: ((Map<String, Any?>) -> Unit)? = null

        @Volatile
        var latestVisibleWindows: List<VisibleWindowInfo> = emptyList()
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
    }

    private val handler = Handler(Looper.getMainLooper())
    private val decisionExecutor = Executors.newSingleThreadExecutor()
    private val isDestroyed = AtomicBoolean(false)
    private lateinit var overlayManager: BlockOverlayManager
    private lateinit var engine: OverdrawnDecisionEngine

    @Volatile
    private var screenInteractive = true
    private var lastContentScanMs = 0L
    private var lastContentSignature = ""
    private var lastContentEmitMs = 0L
    private var lastForegroundContentPkg: String? = null
    @Volatile
    private var lastTickAtMs = 0L
    @Volatile
    private var activeAccountingCategories: Set<String> = emptySet()
    @Volatile
    private var activeAccountingPackages: Set<String> = emptySet()

    private val screenReceiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) {
            when (intent.action) {
                Intent.ACTION_SCREEN_OFF -> {
                    screenInteractive = false
                    handler.removeCallbacks(debouncedEvalRunnable)
                    handler.removeCallbacks(liveTickRunnable)
                    handler.removeCallbacks(contentGraceRunnable)
                    lastForegroundContentPkg?.let {
                        emitContentLifecycleEvent("screen_off", it)
                        lastForegroundContentPkg = null
                    }
                    ActiveWindowRegistry.clear()
                    overlayManager.dismiss("left_app")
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

    private val liveTickRunnable = object : Runnable {
        override fun run() {
            val interactive = NativeSnapshotStore.isScreenInteractive(this@AttentionAccessibilityService)
            screenInteractive = interactive
            if (!interactive || isDestroyed.get()) return

            val (visibleWindows, hasProtectedDialogOnTop) = collectVisibleAppWindows()
            latestVisibleWindows = visibleWindows
            val now = System.currentTimeMillis()
            val locked = NativeSnapshotStore.isKeyguardLocked(this@AttentionAccessibilityService)
            val deltaSec = if (lastTickAtMs > 0L) {
                ((now - lastTickAtMs) / 1000L).coerceIn(1L, 15L)
            } else {
                LIVE_TICK_INTERVAL_MS / 1000L
            }
            lastTickAtMs = now

            if (!hasProtectedDialogOnTop && visibleWindows.isNotEmpty() &&
                !locked && !BlockOverlayManager.isPausedNow(this@AttentionAccessibilityService)
            ) {
                val catsSnapshot = activeAccountingCategories
                val pkgsSnapshot = activeAccountingPackages
                decisionExecutor.execute {
                    if (isDestroyed.get()) return@execute
                    val today = NativeSnapshotStore.todayDateKey(now)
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
                        visibleWindows = visibleWindows,
                        hasProtectedDialogOnTop = false,
                        allowOverlayShow = true,
                    )
                }
            } else {
                evaluateAsync(
                    visibleWindows = visibleWindows,
                    hasProtectedDialogOnTop = hasProtectedDialogOnTop,
                    allowOverlayShow = true,
                )
            }
            handler.postDelayed(this, LIVE_TICK_INTERVAL_MS)
        }
    }

    override fun onServiceConnected() {
        super.onServiceConnected()
        instance = this
        engine = OverdrawnDecisionEngine(packageName)
        overlayManager = BlockOverlayManager(this, useAccessibilityOverlay = true)

        val now = System.currentTimeMillis()
        NativeSnapshotStore.restorePersistedLiveSeconds(this, engine.spendAccumulator, now)
        NativeSnapshotStore.touchHeartbeat(this, now)

        screenInteractive = NativeSnapshotStore.isScreenInteractive(this)
        lastTickAtMs = now

        val filter = IntentFilter().apply {
            addAction(Intent.ACTION_SCREEN_OFF)
            addAction(Intent.ACTION_SCREEN_ON)
            addAction(Intent.ACTION_USER_PRESENT)
            addAction(Intent.ACTION_TIME_CHANGED)
            addAction(Intent.ACTION_TIMEZONE_CHANGED)
            addAction(Intent.ACTION_DATE_CHANGED)
        }
        registerReceiver(screenReceiver, filter)
        ensureLiveTickerRunning()
        scheduleImmediateEvaluation()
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
        overlayManager.dismiss("left_app")
        instance = null
        latestVisibleWindows = emptyList()
        ActiveWindowRegistry.clear()
        super.onDestroy()
    }

    override fun onInterrupt() {
        lastForegroundContentPkg?.let {
            emitContentLifecycleEvent("service_disabled", it)
            lastForegroundContentPkg = null
        }
        ActiveWindowRegistry.clear()
        overlayManager.dismiss("left_app")
    }

    override fun onAccessibilityEvent(event: AccessibilityEvent?) {
        if (event == null || !screenInteractive || isDestroyed.get()) return
        val pkg = event.packageName?.toString()
        if (pkg == packageName) return

        val prefs = NativeSnapshotStore.prefs(this)
        val masterProtectionEnabled = prefs.getBoolean("flutter.protection_master_enabled", true)
        if (!masterProtectionEnabled) {
            lastForegroundContentPkg?.let {
                emitContentLifecycleEvent("protection_off", it)
                lastForegroundContentPkg = null
            }
            ActiveWindowRegistry.clear()
            handler.removeCallbacks(debouncedEvalRunnable)
            overlayManager.dismiss("left_app")
            return
        }

        val isWindowTransition = event.eventType == AccessibilityEvent.TYPE_WINDOW_STATE_CHANGED ||
            event.eventType == AccessibilityEvent.TYPE_WINDOWS_CHANGED

        // Fast-path skip high-frequency scroll/content events for non-content apps
        // when no overlay or pending grace window needs immediate attention.
        if (!isWindowTransition &&
            !overlayManager.isShowing() &&
            !pkg.isNullOrEmpty() &&
            !OverdrawnDecisionEngine.contentCapablePackages.contains(pkg) &&
            activeAccountingCategories.isNotEmpty()
        ) {
            return
        }

        val now = System.currentTimeMillis()
        val (visibleWindows, hasProtectedDialogOnTop) = collectVisibleAppWindows()
        latestVisibleWindows = visibleWindows

        val launcherPkg = NativeSnapshotStore.resolveDefaultLauncherPackage(this)
        val allowlist = NativeSnapshotStore.loadEffectiveSnapshot(this, now).exemptPackages
        if (!pkg.isNullOrEmpty() && !engine.isExemptPackage(pkg, allowlist, launcherPkg)) {
            ActiveWindowRegistry.latestActivePackage = pkg
        }

        val prevContentPkg = lastForegroundContentPkg
        if (prevContentPkg != null && visibleWindows.none { it.packageId == prevContentPkg }) {
            emitContentLifecycleEvent("app_switch", prevContentPkg)
            ActiveWindowRegistry.setActiveContentCategory(prevContentPkg, null)
            lastForegroundContentPkg = null
            lastContentSignature = ""
        }

        // #9: Extract privacy-filtered content metadata cleanly (<= 1/sec) ONLY when YouTube/browser visible
        val contentPaused = prefs.getBoolean("flutter.content_detection_paused", false)
        if (!contentPaused &&
            now - lastContentScanMs >= CONTENT_SCAN_THROTTLE_MS &&
            visibleWindows.any { OverdrawnDecisionEngine.contentCapablePackages.contains(it.packageId) }
        ) {
            lastContentScanMs = now
            inspectContentForVisibleWindows(visibleWindows, pkg)
        } else if (contentPaused) {
            if (lastForegroundContentPkg != null) {
                emitContentLifecycleEvent("protection_off", lastForegroundContentPkg!!)
                lastForegroundContentPkg = null
            }
            ActiveWindowRegistry.clear()
        }

        // Fast safety dismiss if home/lockscreen/exempt/runtime permission dialog appears
        if (hasProtectedDialogOnTop || visibleWindows.isEmpty()) {
            handler.removeCallbacks(debouncedEvalRunnable)
            overlayManager.dismiss("left_app")
            activeAccountingCategories = emptySet()
            activeAccountingPackages = emptySet()
            return
        }

        if (isWindowTransition) {
            handler.removeCallbacks(debouncedEvalRunnable)
            handler.postDelayed(debouncedEvalRunnable, DEBOUNCE_WINDOW_MS)
        } else {
            // Content changes inside YouTube/browsers re-evaluate cleanly if overlay/pending active
            if (overlayManager.isShowing() || activeAccountingCategories.isEmpty()) {
                scheduleImmediateEvaluation()
            }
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
        val (visibleWindows, hasProtectedDialogOnTop) = collectVisibleAppWindows()
        latestVisibleWindows = visibleWindows

        if (hasProtectedDialogOnTop) {
            activeAccountingCategories = emptySet()
            activeAccountingPackages = emptySet()
            overlayManager.dismiss("left_app")
            return
        }

        evaluateAsync(visibleWindows, hasProtectedDialogOnTop, allowOverlayShow)
    }

    private fun evaluateAsync(
        visibleWindows: List<VisibleWindowInfo>,
        hasProtectedDialogOnTop: Boolean,
        allowOverlayShow: Boolean,
    ) {
        if (isDestroyed.get()) return
        decisionExecutor.execute {
            if (isDestroyed.get()) return@execute
            runDecisionSync(visibleWindows, hasProtectedDialogOnTop, allowOverlayShow)
        }
    }

    private fun runDecisionSync(
        visibleWindows: List<VisibleWindowInfo>,
        hasProtectedDialogOnTop: Boolean,
        allowOverlayShow: Boolean,
    ) {
        if (hasProtectedDialogOnTop) {
            activeAccountingCategories = emptySet()
            activeAccountingPackages = emptySet()
            handler.post { overlayManager.dismiss("left_app") }
            return
        }
        val now = System.currentTimeMillis()
        val today = NativeSnapshotStore.todayDateKey(now)
        val interactive = NativeSnapshotStore.isScreenInteractive(this)
        val keyguardLocked = NativeSnapshotStore.isKeyguardLocked(this)
        screenInteractive = interactive

        val snapshot = NativeSnapshotStore.loadEffectiveSnapshot(this, now)
        val launcherPkg = NativeSnapshotStore.resolveDefaultLauncherPackage(this)
        val screenBounds = readScreenBounds()

        val result = engine.evaluate(
            visibleWindows = visibleWindows,
            snapshot = snapshot,
            todayDate = today,
            nowMs = now,
            screenInteractive = interactive,
            isKeyguardLocked = keyguardLocked,
            dynamicLauncherPackage = launcherPkg,
            contentCategoryResolver = { pkg -> ActiveWindowRegistry.activeContentCategoryFor(pkg) },
            screenBounds = screenBounds,
        )

        activeAccountingCategories = result.activeCategoriesForAccounting
        activeAccountingPackages = result.activePackagesForAccounting

        handler.post {
            if (isDestroyed.get()) return@post
            handler.removeCallbacks(contentGraceRunnable)
            val graceDelay = result.waitRecheckDelayMs
            if (graceDelay != null && graceDelay > 0L) {
                handler.postDelayed(contentGraceRunnable, graceDelay + 50L)
            }

            if (result.dismissAll || !allowOverlayShow) {
                overlayManager.dismiss("left_app")
                return@post
            }

            overlayManager.showTargets(
                targets = result.blockedTargets,
                onGoHome = { performGlobalAction(GLOBAL_ACTION_HOME) },
                onPaused = { scheduleImmediateEvaluation() },
            )
        }
    }

    private fun readScreenBounds(): WindowBounds {
        val wm = getSystemService(Context.WINDOW_SERVICE) as WindowManager
        return if (android.os.Build.VERSION.SDK_INT >= android.os.Build.VERSION_CODES.R) {
            val b = wm.currentWindowMetrics.bounds
            WindowBounds(b.left, b.top, b.right, b.bottom)
        } else {
            val pt = Point()
            @Suppress("DEPRECATION")
            wm.defaultDisplay.getRealSize(pt)
            WindowBounds(0, 0, pt.x, pt.y)
        }
    }

    private fun collectVisibleAppWindows(): Pair<List<VisibleWindowInfo>, Boolean> {
        val out = ArrayList<VisibleWindowInfo>()
        var hasProtectedDialog = false
        try {
            val winList = windows
            if (!winList.isNullOrEmpty()) {
                for (w in winList) {
                    val root = w.root
                    val pkg = root?.packageName?.toString()
                    root?.recycle()
                    if (pkg.isNullOrEmpty()) continue

                    val lower = pkg.lowercase()
                    if (lower.contains("permissioncontroller") ||
                        lower.contains("packageinstaller") ||
                        lower.contains("keyguard")
                    ) {
                        hasProtectedDialog = true
                    }

                    if (w.type != AccessibilityWindowInfo.TYPE_APPLICATION) continue
                    val rect = android.graphics.Rect()
                    w.getBoundsInScreen(rect)
                    if (rect.width() <= 0 || rect.height() <= 0) continue

                    if (out.none { it.packageId == pkg }) {
                        out.add(
                            VisibleWindowInfo(
                                packageId = pkg,
                                left = rect.left,
                                top = rect.top,
                                right = rect.right,
                                bottom = rect.bottom,
                            )
                        )
                    }
                }
            }
        } catch (_: Exception) {}

        if (out.isEmpty()) {
            val active = rootInActiveWindow
            try {
                val activePkg = active?.packageName?.toString()
                if (!activePkg.isNullOrEmpty()) {
                    val lower = activePkg.lowercase()
                    if (lower.contains("permissioncontroller") ||
                        lower.contains("packageinstaller") ||
                        lower.contains("keyguard")
                    ) {
                        hasProtectedDialog = true
                    }
                    val rect = android.graphics.Rect()
                    active.getBoundsInScreen(rect)
                    out.add(
                        VisibleWindowInfo(
                            packageId = activePkg,
                            left = rect.left,
                            top = rect.top,
                            right = rect.right,
                            bottom = rect.bottom,
                        )
                    )
                }
            } finally {
                safeRecycle(active)
            }
        }
        return out to hasProtectedDialog
    }

    private fun safeRecycle(node: AccessibilityNodeInfo?, except: AccessibilityNodeInfo? = null) {
        if (node == null || node === except) return
        try {
            @Suppress("DEPRECATION")
            node.recycle()
        } catch (_: Exception) {}
    }

    private fun inspectContentForVisibleWindows(
        visibleWindows: List<VisibleWindowInfo>,
        eventPkg: String?,
    ) {
        val targetPkg = visibleWindows.firstOrNull {
            OverdrawnDecisionEngine.contentCapablePackages.contains(it.packageId)
        }?.packageId ?: eventPkg ?: return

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
