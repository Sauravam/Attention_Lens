package com.attentionlens.attention_lens

import android.Manifest
import android.app.Activity
import android.app.AppOpsManager
import android.app.NotificationManager
import android.app.usage.UsageStatsManager
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.ApplicationInfo
import android.content.pm.PackageManager
import android.database.ContentObserver
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.os.PowerManager
import android.provider.Settings
import androidx.core.app.ActivityCompat
import androidx.core.app.NotificationCompat
import androidx.core.content.ContextCompat
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel
import org.json.JSONArray
import org.json.JSONObject
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.Executors

class MainActivity : FlutterActivity() {

    private val usageChannelName = "com.attentionlens/usage_stats"
    private val timerChannelName = "com.attentionlens/timer"
    private val alarmsChannelName = "com.attentionlens/alarms"
    private val accessibilityChannelName = "com.attentionlens/accessibility"
    private val accessibilityEventsName = "com.attentionlens/accessibility_events"
    private val permissionEventsName = "com.attentionlens/permission_events"
    private val packageEventsName = "com.attentionlens/package_events"
    private val exportChannelName = "com.attentionlens/export"

    private var alarmsChannel: MethodChannel? = null
    private var permissionEventSink: EventChannel.EventSink? = null
    private var packageEventSink: EventChannel.EventSink? = null
    private var accessibilityObserver: ContentObserver? = null
    private var packageChangeReceiver: BroadcastReceiver? = null
    private val permissionExecutor = Executors.newSingleThreadExecutor()
    private val appInspectorExecutor = Executors.newFixedThreadPool(2)
    private val appLabelCache = ConcurrentHashMap<String, String>()
    private val appOsCategoryCache = ConcurrentHashMap<String, Int>()
    @Volatile private var cachedPermBundle: Map<String, Any>? = null
    @Volatile private var cachedPermBundleAtMs: Long = 0L

    private var pendingDeepLink: Map<String, Any?>? = null
    private var pendingSaveResult: MethodChannel.Result? = null
    private var pendingSaveContent: String? = null
    private var pendingSaveFileName: String? = null
    private var pendingPickResult: MethodChannel.Result? = null

    companion object {
        private const val REQ_WRITE_STORAGE = 4201
        private const val REQ_PICK_JSON_FILE = 4202
        private const val PERM_CACHE_TTL_MS = 500L
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        NativeSnapshotStore.migrateUpgradeIfNeeded(this)
        NotificationChannelsHelper.ensureAllChannels(this)
        captureDeepLink(intent)
        registerPackageChangeReceiver()
    }

    override fun onResume() {
        super.onResume()
        RuntimeSafetyResolver.clearSelfOAuthGrace()
        PaymentModeManager.requestTileRefresh(this)
        cachedPermBundleAtMs = 0L
        emitPermissionChangeEvent()
    }

    override fun onPause() {
        // Explicit OAuth/Settings launches trigger self-OAuth grace via tryStartActivity/markOAuthGrace;
        // do not suppress enforcement globally on normal navigation to Home or other apps.
        super.onPause()
    }

    override fun onDestroy() {
        unregisterAccessibilityObserver()
        unregisterPackageChangeReceiver()
        permissionExecutor.shutdownNow()
        appInspectorExecutor.shutdownNow()
        super.onDestroy()
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        val link = extractDeepLink(intent)
        if (link != null) {
            pendingDeepLink = link
            alarmsChannel?.invokeMethod("onDeepLink", link)
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        DebugStateDumpReceiver.ensureRegistered(this)

        // ── Usage stats channel ──────────────────────────────────────────────
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            usageChannelName
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "getAppUsage" -> {
                    val startTime = call.argument<Long>("startTime") ?: 0L
                    val endTime = call.argument<Long>("endTime") ?: System.currentTimeMillis()
                    permissionExecutor.execute {
                        val usage = getAppUsage(startTime, endTime)
                        runOnUiThread { result.success(usage) }
                    }
                }
                "getAppOsCategories" -> {
                    val packages = call.argument<List<String>>("packages") ?: emptyList()
                    permissionExecutor.execute {
                        val map = HashMap<String, Int>(packages.size)
                        for (pkg in packages) {
                            map[pkg] = resolveAppMeta(pkg).second
                        }
                        runOnUiThread { result.success(map) }
                    }
                }
                "getInstalledLaunchableApps" -> {
                    appInspectorExecutor.execute {
                        val res = InstalledAppInspector.queryAllLaunchableApps(
                            context = this,
                            forceRefresh = false,
                            includeSelf = false,
                            hasUsagePermission = hasUsageStatsPermission(),
                        )
                        val maps = res.apps.map { it.toChannelMap() }
                        runOnUiThread { result.success(maps) }
                    }
                }
                "getDetailedInstalledApps" -> {
                    val forceRefresh = call.argument<Boolean>("forceRefresh") ?: false
                    val includeSelf = call.argument<Boolean>("includeSelf") ?: true
                    appInspectorExecutor.execute {
                        val res = InstalledAppInspector.queryAllLaunchableApps(
                            context = this,
                            forceRefresh = forceRefresh,
                            includeSelf = includeSelf,
                            hasUsagePermission = hasUsageStatsPermission(),
                        )
                        val payload = mapOf(
                            "apps" to res.apps.map { it.toChannelMap() },
                            "roles" to res.roles.toChannelMap(),
                        )
                        runOnUiThread { result.success(payload) }
                    }
                }
                "getAppIconsBatch" -> {
                    val requests = call.argument<List<Map<String, Any?>>>("requests") ?: emptyList()
                    val sizePx = (call.argument<Number>("sizePx"))?.toInt() ?: 96
                    appInspectorExecutor.execute {
                        val icons = HashMap<String, ByteArray>(requests.size)
                        for (req in requests) {
                            val pkg = (req["packageId"] as? String)?.trim() ?: continue
                            if (pkg.isEmpty()) continue
                            val serial = (req["userSerial"] as? Number)?.toLong() ?: 0L
                            val key = (req["appKey"] as? String)?.takeIf { it.isNotEmpty() }
                                ?: InstalledAppDeduplicator.makeAppKey(pkg, serial)
                            val bytes = InstalledAppInspector.loadAppIconPng(
                                context = this,
                                packageId = pkg,
                                userSerial = serial,
                                sizePx = sizePx,
                            )
                            if (bytes != null) {
                                icons[key] = bytes
                            }
                        }
                        runOnUiThread { result.success(icons) }
                    }
                }
                "getOsRoleHolders" -> {
                    appInspectorExecutor.execute {
                        val roles = InstalledAppInspector.resolveRoleHolders(this)
                        runOnUiThread { result.success(roles.toChannelMap()) }
                    }
                }
                "getAppIntervals" -> {
                    val startTime = call.argument<Long>("startTime") ?: 0L
                    val endTime = call.argument<Long>("endTime") ?: System.currentTimeMillis()
                    result.success(getAppIntervals(startTime, endTime))
                }
                "getHourlyBuckets" -> {
                    result.success(getHourlyBuckets())
                }
                "getHourlyAppUsage" -> {
                    val startTime = call.argument<Long>("startTime")
                    val endTime = call.argument<Long>("endTime")
                    result.success(getHourlyAppUsage(startTime, endTime))
                }
                "hasUsagePermission" -> {
                    result.success(hasUsageStatsPermission())
                }
                "openUsageSettings" -> {
                    try {
                        openUsageAccessSettingsSafe()
                        result.success(null)
                    } catch (e: Exception) {
                        result.error("SETTINGS_ERROR", e.message, null)
                    }
                }
                "bringToForeground" -> {
                    try {
                        val intent = packageManager.getLaunchIntentForPackage(packageName)
                        if (intent != null) {
                            intent.flags = Intent.FLAG_ACTIVITY_NEW_TASK or
                                    Intent.FLAG_ACTIVITY_REORDER_TO_FRONT
                            startActivity(intent)
                        }
                        result.success(null)
                    } catch (e: Exception) {
                        result.error("LAUNCH_ERROR", e.message, null)
                    }
                }
                else -> result.notImplemented()
            }
        }

        // ── Timer completion channel ─────────────────────────────────────────
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            timerChannelName
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "showTimerDone" -> {
                    val category = call.argument<String>("category") ?: "Focus"
                    val minutes = call.argument<Int>("minutes") ?: 0
                    showTimerCompletionNotification(category, minutes)
                    AttentionAccessibilityService.requestReevaluate()
                    result.success(null)
                }
                "syncTimerState" -> {
                    AttentionAccessibilityService.requestReevaluate()
                    result.success(true)
                }
                else -> result.notImplemented()
            }
        }

        // ── Alarms, Foreground Monitor & Deep-Link channel ───────────────────
        alarmsChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            alarmsChannelName
        ).also { channel ->
            channel.setMethodCallHandler { call, result ->
                when (call.method) {
                    "canScheduleExactAlarms" -> {
                        result.success(AlarmHelper.canScheduleExact(this))
                    }
                    "openExactAlarmSettings" -> {
                        try {
                            openExactAlarmSettingsSafe()
                            result.success(null)
                        } catch (e: Exception) {
                            result.error("EXACT_ALARM_SETTINGS_ERROR", e.message, null)
                        }
                    }
                    "scheduleAlarm" -> {
                        val alarmId = call.argument<Int>("alarmId") ?: 2001
                        val triggerAtMs = (call.argument<Number>("triggerAtMs"))?.toLong()
                            ?: System.currentTimeMillis()
                        val alarmType = call.argument<String>("alarmType") ?: "coach"
                        val categoryId = call.argument<String>("categoryId") ?: ""
                        val title = call.argument<String>("title") ?: "Attention Lens"
                        val body = call.argument<String>("body") ?: ""
                        val actionLabel = call.argument<String>("actionLabel")
                        val actionCategory = call.argument<String>("actionCategory")
                        val actionDuration = call.argument<Int>("actionDurationMin") ?: 25
                        val windowKey = call.argument<String>("windowKey")
                        val dateKey = call.argument<String>("dateKey") ?: ""

                        val exact = AlarmHelper.scheduleAlarm(
                            context = this,
                            alarmId = alarmId,
                            triggerAtMs = triggerAtMs,
                            alarmType = alarmType,
                            categoryId = categoryId,
                            title = title,
                            body = body,
                            actionLabel = actionLabel,
                            actionCategory = actionCategory,
                            actionDurationMin = actionDuration,
                            windowKey = windowKey,
                            dateKey = dateKey,
                        )
                        result.success(mapOf("scheduled" to true, "exact" to exact))
                    }
                    "cancelAlarm" -> {
                        val alarmId = call.argument<Int>("alarmId") ?: 0
                        AlarmHelper.cancelAlarm(this, alarmId)
                        result.success(null)
                    }
                    "scheduleProtectionCooldown" -> {
                        val feature = call.argument<String>("feature") ?: "protection_enabled"
                        val label = call.argument<String>("featureLabel") ?: "Protection"
                        val triggerAtMs = (call.argument<Number>("triggerAtMs"))?.toLong()
                            ?: (System.currentTimeMillis() + 600_000L)
                        NotificationChannelsHelper.ensureAllChannels(this)
                        val exact = AlarmHelper.scheduleAlarm(
                            context = this,
                            alarmId = NotificationActionReceiver.COOLDOWN_ALARM_ID,
                            triggerAtMs = triggerAtMs,
                            alarmType = "protection_cooldown",
                            categoryId = feature,
                            title = "Protection change applied",
                            body = "$label has been turned off after your 10-minute cool-down.",
                            actionLabel = null,
                            actionCategory = null,
                            actionDurationMin = 0,
                            windowKey = null,
                            dateKey = SimpleDateFormat("yyyy-MM-dd", Locale.US).format(Date(triggerAtMs)),
                            persistForBoot = true,
                        )
                        showProtectionCooldownBannerNotification(label, triggerAtMs)
                        result.success(mapOf("scheduled" to true, "exact" to exact))
                    }
                    "cancelProtectionCooldown" -> {
                        AlarmHelper.cancelAlarm(this, NotificationActionReceiver.COOLDOWN_ALARM_ID)
                        val nm = getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager
                        nm?.cancel(NotificationActionReceiver.COOLDOWN_NOTIFY_ID)
                        result.success(true)
                    }
                    "startMonitorService" -> {
                        AttentionMonitorService.startSafely(this)
                        result.success(true)
                    }
                    "stopMonitorService" -> {
                        AttentionMonitorService.stop(this)
                        result.success(true)
                    }
                    "isMonitorServiceRunning" -> {
                        result.success(AttentionMonitorService.isRunning)
                    }
                    "consumeInitialDeepLink" -> {
                        val link = pendingDeepLink
                        pendingDeepLink = null
                        result.success(link)
                    }
                    else -> result.notImplemented()
                }
            }
        }

        // ── Accessibility enforcement & content channel ──────────────────────
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            accessibilityChannelName
        ).setMethodCallHandler { call, result ->
            val flutterPrefs = getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)
            when (call.method) {
                "isAccessibilityEnabled" -> {
                    result.success(AttentionAccessibilityService.isServiceEnabled(this))
                }
                "openAccessibilitySettings" -> {
                    try {
                        openAccessibilitySettingsSafe()
                        result.success(null)
                    } catch (e: Exception) {
                        result.error("ACCESSIBILITY_SETTINGS_ERROR", e.message, null)
                    }
                }
                "getPermissionBundle" -> {
                    val force = call.argument<Boolean>("forceRefresh") ?: false
                    if (!force) {
                        val cached = cachedPermBundle
                        val age = System.currentTimeMillis() - cachedPermBundleAtMs
                        if (cached != null && age in 0..PERM_CACHE_TTL_MS) {
                            result.success(cached)
                            return@setMethodCallHandler
                        }
                    }
                    permissionExecutor.execute {
                        val fresh = buildPermissionBundle()
                        cachedPermBundle = fresh
                        cachedPermBundleAtMs = System.currentTimeMillis()
                        runOnUiThread { result.success(fresh) }
                    }
                }
                "hasOverlayPermission" -> {
                    result.success(Settings.canDrawOverlays(this))
                }
                "isBatteryOptimizationExempt" -> {
                    result.success(isBatteryOptimizationIgnored())
                }
                "openOverlaySettings" -> {
                    try {
                        openOverlaySettingsSafe()
                        result.success(null)
                    } catch (e: Exception) {
                        result.error("OVERLAY_SETTINGS_ERROR", e.message, null)
                    }
                }
                "openBatteryOptimizationSettings" -> {
                    try {
                        openBatteryOptimizationSettingsSafe()
                        result.success(null)
                    } catch (e: Exception) {
                        result.error("BATTERY_SETTINGS_ERROR", e.message, null)
                    }
                }
                "openAppInfoSettings" -> {
                    try {
                        openAppInfoSettingsSafe()
                        result.success(null)
                    } catch (e: Exception) {
                        result.error("APP_INFO_SETTINGS_ERROR", e.message, null)
                    }
                }
                "openAppNotificationSettings" -> {
                    try {
                        openAppNotificationSettingsSafe()
                        result.success(null)
                    } catch (e: Exception) {
                        result.error("NOTIF_SETTINGS_ERROR", e.message, null)
                    }
                }
                "getForegroundWindows" -> {
                    val windows = AttentionAccessibilityService.latestVisibleWindows.map { w ->
                        mapOf(
                            "packageId" to w.packageId,
                            "left" to w.left,
                            "top" to w.top,
                            "right" to w.right,
                            "bottom" to w.bottom,
                        )
                    }
                    result.success(windows)
                }
                "updateEnforcementRules" -> {
                    val pkgMap = call.argument<Map<String, String>>("packageCategories") ?: emptyMap()
                    val spentMap = call.argument<Map<String, Int>>("categorySpent") ?: emptyMap()
                    val today = SimpleDateFormat("yyyy-MM-dd", Locale.US).format(Date())
                    flutterPrefs.edit()
                        .putString("flutter.pkg_category_map_json", JSONObject(pkgMap).toString())
                        .putString("flutter.enforcement_spend_json", JSONObject(spentMap).toString())
                        .putString("flutter.enforcement_spend_date", today)
                        .apply()
                    NativeSnapshotStore.touchHeartbeat(this)
                    AttentionAccessibilityService.requestReevaluate()
                    result.success(true)
                }
                "updateEnforcementSnapshot" -> {
                    val snapshotJson = call.argument<String>("snapshotJson") ?: "{}"
                    NativeSnapshotStore.saveSnapshotJson(this, snapshotJson)
                    AttentionAccessibilityService.requestReevaluate()
                    result.success(true)
                }
                "updateAllowlist" -> {
                    val pkgs = call.argument<List<String>>("packages") ?: emptyList()
                    NativeSnapshotStore.saveAllowlist(this, pkgs)
                    AttentionAccessibilityService.requestReevaluate()
                    result.success(true)
                }
                "getNativeHealth" -> {
                    val nowMs = System.currentTimeMillis()
                    val overlayGranted = Settings.canDrawOverlays(this)
                    val payStatus = PaymentModeManager.getStatus(this, nowMs)
                    val (missedReason, missedTs) = NativeSnapshotStore.getMissedEnforcement(this, nowMs)
                    result.success(
                        mapOf(
                            "lastHeartbeatMs" to NativeSnapshotStore.getLastHeartbeatMs(this),
                            "monitorRunning" to AttentionMonitorService.isRunning,
                            "accessibilityActive" to (AttentionAccessibilityService.instance != null),
                            "accessibilityEnabled" to AttentionAccessibilityService.isServiceEnabled(this),
                            "overlayGranted" to overlayGranted,
                            "usageGranted" to hasUsageStatsPermission(),
                            "protectionMode" to payStatus.protectionMode,
                            "isPaymentModeActive" to payStatus.isPaymentModeActive,
                            "anyOverlayShowing" to SingleOverlayCoordinator.isAnyOverlayShowing(),
                            "overlayOwner" to SingleOverlayCoordinator.currentOwner().name,
                            "lastSafetyGateReason" to AttentionAccessibilityService.lastSafetyGateReason,
                            "snapshotResyncNeeded" to NativeSnapshotStore.isResyncRequested(this),
                            "missedEnforcementReason" to missedReason,
                            "missedEnforcementTs" to missedTs,
                        )
                    )
                }
                "markOAuthGrace" -> {
                    RuntimeSafetyResolver.markSelfOAuthFlowStarted()
                    result.success(true)
                }
                "getOverlayDoctorReport" -> {
                    permissionExecutor.execute {
                        val report = buildOverlayDoctorReport()
                        runOnUiThread { result.success(report) }
                    }
                }
                "testOverlayNow" -> {
                    val accSvc = AttentionAccessibilityService.instance
                    if (accSvc != null) {
                        accSvc.testOverlayCard { ok, mech, err ->
                            runOnUiThread {
                                result.success(mapOf("shown" to ok, "mechanism" to mech, "error" to err))
                            }
                        }
                    } else {
                        val mgr = BlockOverlayManager(applicationContext, useAccessibilityOverlay = false)
                        mgr.showTestOverlayCard { ok, mech, err ->
                            runOnUiThread {
                                result.success(mapOf("shown" to ok, "mechanism" to mech, "error" to err))
                            }
                        }
                    }
                }
                "simulateOverdrawnDebug" -> {
                    if (!DebugStateDumpReceiver.isDebuggableBuild(this)) {
                        result.error("NOT_DEBUG", "Simulate overdrawn is only available in debug builds.", null)
                        return@setMethodCallHandler
                    }
                    val nowMs = System.currentTimeMillis()
                    val today = NativeSnapshotStore.todayDateKey(nowMs)
                    val p = NativeSnapshotStore.prefs(this)
                    val uid = p.getString("flutter.active_budget_uid", null)
                    val simBudgetJson = JSONObject(mapOf("deep_work" to 120, "social" to 1, "learning" to 90, "entertainment" to 45, "utility" to 45)).toString()
                    val editor = p.edit()
                        .putString("flutter.budget_allocations_v1", simBudgetJson)
                        .putString("flutter.budget_committed_allocations_v1", simBudgetJson)
                        .putString("flutter.native_live_seconds_$today", JSONObject(mapOf("social" to 56L)).toString())
                        .putLong("flutter.debug_sim_social_override_until_ms", nowMs + 25_000L)
                    if (!uid.isNullOrEmpty()) {
                        editor
                            .putString("flutter.budget_allocations_v1_$uid", simBudgetJson)
                            .putString("flutter.budget_committed_allocations_v1_$uid", simBudgetJson)
                            .putString("flutter.budget_committed_date_$uid", today)
                    }
                    // Also patch live snapshot directly so next tick evaluates 56s/1m immediately
                    val rawSnap = p.getString("flutter.native_enforcement_snapshot_v1", null)
                    if (!rawSnap.isNullOrBlank()) {
                        try {
                            val obj = JSONObject(rawSnap)
                            obj.put("date", today)
                            obj.put("updatedAtMs", nowMs)
                            val b = obj.optJSONObject("budgetsMinutes") ?: JSONObject()
                            b.put("social", 1)
                            obj.put("budgetsMinutes", b)
                            val sp = obj.optJSONObject("syncedSpentMinutes") ?: JSONObject()
                            sp.put("social", 0)
                            obj.put("syncedSpentMinutes", sp)
                            val spm = obj.optJSONObject("syncedPackageMinutes") ?: JSONObject()
                            spm.put("com.instagram.android", 0)
                            obj.put("syncedPackageMinutes", spm)
                            editor.putString("flutter.native_enforcement_snapshot_v1", obj.toString())
                        } catch (_: Exception) {}
                    }
                    editor.apply()
                    AttentionAccessibilityService.instance?.getEngineForDiagnostics()?.spendAccumulator?.let {
                        it.forceExactCategorySecondsForDebug(today, "social", 56L)
                        it.forceExactPackageSecondsForDebug(today, "com.instagram.android", 56L)
                    }
                    AttentionMonitorService.resetCategoryForDebug(this, "social", 56L)
                    AttentionAccessibilityService.requestReevaluate()
                    result.success(true)
                }
                "exportDiagnosticJson" -> {
                    permissionExecutor.execute {
                        val payload = DebugStateDumpReceiver.buildDiagnosticJson(this, redactPackages = true).toString(2)
                        runOnUiThread { result.success(payload) }
                    }
                }
                "getPaymentModeStatus" -> {
                    result.success(paymentStatusMap(PaymentModeManager.getStatus(this)))
                }
                "enablePaymentMode" -> {
                    val durMin = call.argument<Int>("durationMinutes")
                    val src = call.argument<String>("source") ?: "app"
                    val status = PaymentModeManager.enablePaymentMode(
                        context = this,
                        durationMinutes = durMin,
                        source = src,
                    )
                    result.success(paymentStatusMap(status))
                }
                "disablePaymentMode" -> {
                    val src = call.argument<String>("source") ?: "app"
                    val status = PaymentModeManager.disablePaymentMode(this, source = src)
                    result.success(paymentStatusMap(status))
                }
                "setOperatingMode" -> {
                    val mode = call.argument<String>("mode") ?: ProtectionMode.FULL
                    val src = call.argument<String>("source") ?: "app"
                    val status = PaymentModeManager.setOperatingMode(this, mode, source = src)
                    result.success(paymentStatusMap(status))
                }
                "getCompatibilityDiagnostics" -> {
                    permissionExecutor.execute {
                        val diag = buildCompatibilityDiagnostics()
                        runOnUiThread { result.success(diag) }
                    }
                }
                "updateContentRules" -> {
                    val keywordsJson = call.argument<String>("keywordsJson")
                    val overridesMap = call.argument<Map<String, String>>("overrides")
                    val editor = flutterPrefs.edit()
                    if (keywordsJson != null) {
                        editor.putString("flutter.content_keywords_json", keywordsJson)
                    }
                    if (overridesMap != null) {
                        editor.putString("flutter.content_overrides_json", JSONObject(overridesMap).toString())
                    }
                    editor.apply()
                    AttentionAccessibilityService.requestReevaluate()
                    result.success(true)
                }
                "setActiveContentCategory" -> {
                    val pkg = call.argument<String>("packageId") ?: ""
                    val cat = call.argument<String>("categoryId")
                    if (pkg.isNotEmpty()) {
                        ActiveWindowRegistry.setActiveContentCategory(pkg, cat)
                        AttentionAccessibilityService.requestReevaluate()
                    }
                    result.success(true)
                }
                "refreshOverlaySettings" -> {
                    if (!NativeSnapshotStore.isPauseAudioOnOverlayEnabled(this)) {
                        OverlayAudioFocusCoordinator.release()
                    }
                    AttentionAccessibilityService.requestReevaluate()
                    result.success(true)
                }
                "getPauseState" -> {
                    val (used, until) = BlockOverlayManager.getPauseState(this)
                    result.success(
                        mapOf(
                            "usedCount" to used,
                            "maxPerDay" to BlockOverlayManager.MAX_PAUSES_PER_DAY,
                            "pausedUntilMs" to until,
                            "isPausedNow" to (System.currentTimeMillis() < until),
                        )
                    )
                }
                "pauseProtectionFor5Min" -> {
                    val catId = call.argument<String>("categoryId") ?: "social"
                    val overMin = call.argument<Int>("overspendMinutes") ?: 0
                    val ok = BlockOverlayManager.activate5MinPause(this, catId, overMin)
                    if (ok) {
                        AttentionAccessibilityService.requestReevaluate()
                    }
                    result.success(ok)
                }
                "consumePendingPauseEvents" -> {
                    val raw = flutterPrefs.getString("flutter.pending_pause_events_json", "[]") ?: "[]"
                    flutterPrefs.edit().putString("flutter.pending_pause_events_json", "[]").apply()
                    val out = ArrayList<Map<String, Any?>>()
                    try {
                        val arr = JSONArray(raw)
                        for (i in 0 until arr.length()) {
                            val o = arr.getJSONObject(i)
                            val pkgId = o.optString("packageId", "")
                            val reason = o.optString("reasoningText", "")
                            val dur = if (o.has("durationSeconds") && !o.isNull("durationSeconds")) {
                                o.optInt("durationSeconds")
                            } else {
                                null
                            }
                            out.add(
                                mapOf(
                                    "id" to o.optString("id"),
                                    "trigger" to o.optString("trigger"),
                                    "categoryId" to o.optString("categoryId"),
                                    "packageId" to pkgId.ifEmpty { null },
                                    "overspendMinutes" to o.optInt("overspendMinutes", 0),
                                    "durationSeconds" to dur,
                                    "severity" to o.optString("severity", "hard"),
                                    "deliveredAt" to o.optString("deliveredAt"),
                                    "userAction" to o.optString("userAction", "paused_5m"),
                                    "reasoningText" to reason.ifEmpty { null },
                                )
                            )
                        }
                    } catch (_: Exception) {}
                    result.success(out)
                }
                else -> result.notImplemented()
            }
        }

        // ── Accessibility event stream ───────────────────────────────────────
        EventChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            accessibilityEventsName
        ).setStreamHandler(object : EventChannel.StreamHandler {
            override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                AttentionAccessibilityService.eventSink = { payload ->
                    runOnUiThread { events?.success(payload) }
                }
            }

            override fun onCancel(arguments: Any?) {
                AttentionAccessibilityService.eventSink = null
            }
        })

        // ── Event-driven permission/accessibility change stream (zero polling) ─
        EventChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            permissionEventsName
        ).setStreamHandler(object : EventChannel.StreamHandler {
            override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                permissionEventSink = events
                registerAccessibilityObserver()
            }

            override fun onCancel(arguments: Any?) {
                permissionEventSink = null
                unregisterAccessibilityObserver()
            }
        })

        // ── Installed package add / remove / replace stream ──────────────────
        EventChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            packageEventsName
        ).setStreamHandler(object : EventChannel.StreamHandler {
            override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                packageEventSink = events
                registerPackageChangeReceiver()
            }

            override fun onCancel(arguments: Any?) {
                packageEventSink = null
            }
        })

        // ── Export & SAF Import channel ──────────────────────────────────────
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            exportChannelName
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "saveToDownloads" -> {
                    val content = call.argument<String>("content")
                    val fileName = call.argument<String>("fileName") ?: "attention_lens_export.json"
                    if (content == null) {
                        result.error("INVALID_ARGS", "Missing export JSON content", null)
                        return@setMethodCallHandler
                    }
                    if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q &&
                        ContextCompat.checkSelfPermission(
                            this,
                            Manifest.permission.WRITE_EXTERNAL_STORAGE
                        ) != PackageManager.PERMISSION_GRANTED
                    ) {
                        if (pendingSaveResult != null) {
                            result.error("BUSY", "Another save request is in progress", null)
                            return@setMethodCallHandler
                        }
                        pendingSaveResult = result
                        pendingSaveContent = content
                        pendingSaveFileName = fileName
                        ActivityCompat.requestPermissions(
                            this,
                            arrayOf(Manifest.permission.WRITE_EXTERNAL_STORAGE),
                            REQ_WRITE_STORAGE
                        )
                    } else {
                        performDownloadsSave(content, fileName, result)
                    }
                }
                "openExportedFile" -> {
                    val uri = call.argument<String>("uri")
                    val mimeType = call.argument<String>("mimeType")
                    if (uri.isNullOrBlank()) {
                        result.error("INVALID_ARGS", "Missing file URI", null)
                        return@setMethodCallHandler
                    }
                    try {
                        val opened = ExportStorageHelper.openExportedFile(this, uri, mimeType)
                        result.success(opened)
                    } catch (e: Exception) {
                        result.error("OPEN_ERROR", e.message, null)
                    }
                }
                "shareExportedFile" -> {
                    val uri = call.argument<String>("uri")
                    val mimeType = call.argument<String>("mimeType")
                    val fileName = call.argument<String>("fileName")
                    if (uri.isNullOrBlank()) {
                        result.error("INVALID_ARGS", "Missing file URI", null)
                        return@setMethodCallHandler
                    }
                    try {
                        ExportStorageHelper.shareExportedFile(this, uri, mimeType, fileName)
                        result.success(true)
                    } catch (e: Exception) {
                        result.error("SHARE_ERROR", e.message, null)
                    }
                }
                "pickJsonFile" -> {
                    if (pendingPickResult != null) {
                        result.error("BUSY", "File picker is already open", null)
                        return@setMethodCallHandler
                    }
                    pendingPickResult = result
                    try {
                        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                            addCategory(Intent.CATEGORY_OPENABLE)
                            type = "*/*"
                            putExtra(
                                Intent.EXTRA_MIME_TYPES,
                                arrayOf(
                                    "application/json",
                                    "text/plain",
                                    "application/octet-stream"
                                )
                            )
                            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                        }
                        startActivityForResult(intent, REQ_PICK_JSON_FILE)
                    } catch (e: Exception) {
                        pendingPickResult = null
                        result.error("PICK_ERROR", e.message, null)
                    }
                }
                "getDeviceMetadata" -> {
                    result.success(ExportStorageHelper.getDeviceMetadata(this))
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun performDownloadsSave(
        content: String,
        fileName: String,
        result: MethodChannel.Result,
    ) {
        Thread {
            try {
                val saved = ExportStorageHelper.saveToDownloads(this, content, fileName)
                runOnUiThread { result.success(saved.toMap()) }
            } catch (e: Exception) {
                runOnUiThread {
                    result.error("SAVE_ERROR", e.message ?: "Failed to save export", null)
                }
            }
        }.start()
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == REQ_WRITE_STORAGE) {
            val res = pendingSaveResult
            val content = pendingSaveContent
            val fileName = pendingSaveFileName
            pendingSaveResult = null
            pendingSaveContent = null
            pendingSaveFileName = null
            if (res != null && content != null && fileName != null) {
                val granted = grantResults.isNotEmpty() &&
                    grantResults[0] == PackageManager.PERMISSION_GRANTED
                if (granted) {
                    performDownloadsSave(content, fileName, res)
                } else {
                    res.error(
                        "PERMISSION_DENIED",
                        "Storage permission is required to save directly to Downloads on Android 9 and below.",
                        null
                    )
                }
            }
        }
    }

    @Suppress("DEPRECATION")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode == REQ_PICK_JSON_FILE) {
            val res = pendingPickResult
            pendingPickResult = null
            if (res == null) return
            if (resultCode != Activity.RESULT_OK || data?.data == null) {
                res.success(null)
                return
            }
            val uri = data.data!!
            Thread {
                try {
                    val payload = ExportStorageHelper.readJsonFromSafUri(this, uri)
                    runOnUiThread { res.success(payload) }
                } catch (e: Exception) {
                    runOnUiThread {
                        res.error("READ_ERROR", e.message ?: "Could not read selected file", null)
                    }
                }
            }.start()
        }
    }

    private fun captureDeepLink(intent: Intent?) {
        pendingDeepLink = extractDeepLink(intent)
    }

    private fun extractDeepLink(intent: Intent?): Map<String, Any?>? {
        if (intent == null) return null
        val route = intent.getStringExtra("deep_link_route") ?: return null
        return mapOf(
            "route" to route,
            "category" to intent.getStringExtra("focus_category"),
            "minutes" to intent.getIntExtra("focus_minutes", 25),
            "eventId" to intent.getStringExtra("overdrawn_event_id"),
            "overdrawnCategory" to intent.getStringExtra("overdrawn_category"),
            "overdrawnMinutes" to intent.getIntExtra("overdrawn_minutes", 0),
        )
    }

    private fun buildPermissionBundle(): Map<String, Any> {
        val accEnabled = AttentionAccessibilityService.isServiceEnabled(this)
        val usageGranted = hasUsageStatsPermission()
        val overlayGranted = Settings.canDrawOverlays(this)
        val exactGranted = AlarmHelper.canScheduleExact(this)
        val batteryExempt = isBatteryOptimizationIgnored()
        val installer = resolveInstallerPackage()
        val restrictedLikely = isRestrictedSettingsLikely(accEnabled, installer)
        return mapOf(
            "usageGranted" to usageGranted,
            "overlayGranted" to overlayGranted,
            "exactAlarmsGranted" to exactGranted,
            "batteryExempt" to batteryExempt,
            "accessibilityEnabled" to accEnabled,
            "restrictedSettingsLikely" to restrictedLikely,
            "manufacturer" to (Build.MANUFACTURER ?: ""),
            "brand" to (Build.BRAND ?: ""),
            "sdkInt" to Build.VERSION.SDK_INT,
            "installerPackage" to (installer ?: ""),
        )
    }

    private fun isBatteryOptimizationIgnored(): Boolean {
        val pm = getSystemService(Context.POWER_SERVICE) as? PowerManager ?: return false
        return pm.isIgnoringBatteryOptimizations(packageName)
    }

    private fun resolveInstallerPackage(): String? {
        return try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                val info = packageManager.getInstallSourceInfo(packageName)
                info.installingPackageName ?: info.initiatingPackageName
            } else {
                @Suppress("DEPRECATION")
                packageManager.getInstallerPackageName(packageName)
            }
        } catch (_: Exception) {
            null
        }
    }

    private fun isRestrictedSettingsLikely(
        accessibilityEnabled: Boolean,
        installerPackage: String?,
    ): Boolean {
        if (Build.VERSION.SDK_INT < 33 || accessibilityEnabled) return false
        val trustedStores = setOf(
            "com.android.vending",
            "com.sec.android.app.samsungapps",
            "com.amazon.venezia",
            "com.huawei.appmarket",
        )
        // Null installer (ADB sideload) or package installer / browser implies
        // Android 13+ Restricted Settings protection may lock Accessibility.
        return installerPackage == null || !trustedStores.contains(installerPackage)
    }

    private fun registerAccessibilityObserver() {
        if (accessibilityObserver != null) return
        val observer = object : ContentObserver(Handler(Looper.getMainLooper())) {
            override fun onChange(selfChange: Boolean) {
                cachedPermBundleAtMs = 0L
                emitPermissionChangeEvent()
            }
        }
        accessibilityObserver = observer
        try {
            contentResolver.registerContentObserver(
                Settings.Secure.getUriFor(Settings.Secure.ENABLED_ACCESSIBILITY_SERVICES),
                false,
                observer,
            )
            contentResolver.registerContentObserver(
                Settings.Secure.getUriFor(Settings.Secure.ACCESSIBILITY_ENABLED),
                false,
                observer,
            )
        } catch (_: Exception) {}
    }

    private fun unregisterAccessibilityObserver() {
        val observer = accessibilityObserver ?: return
        accessibilityObserver = null
        try {
            contentResolver.unregisterContentObserver(observer)
        } catch (_: Exception) {}
    }

    private fun registerPackageChangeReceiver() {
        if (packageChangeReceiver != null) return
        val receiver = object : BroadcastReceiver() {
            override fun onReceive(context: Context?, intent: Intent?) {
                val action = intent?.action ?: return
                val pkg = intent.data?.schemeSpecificPart?.trim().orEmpty()
                if (pkg.isEmpty()) return
                val replacing = intent.getBooleanExtra(Intent.EXTRA_REPLACING, false)
                val kind = when (action) {
                    Intent.ACTION_PACKAGE_ADDED -> "added"
                    Intent.ACTION_PACKAGE_REMOVED -> "removed"
                    Intent.ACTION_PACKAGE_REPLACED -> "replaced"
                    else -> return
                }
                InstalledAppInspector.invalidateCache(this@MainActivity, pkg)
                val event = mapOf(
                    "action" to kind,
                    "packageId" to pkg,
                    "replacing" to replacing,
                    "timestampMs" to System.currentTimeMillis(),
                )
                runOnUiThread {
                    try {
                        packageEventSink?.success(event)
                    } catch (_: Exception) {}
                }
            }
        }
        packageChangeReceiver = receiver
        val filter = IntentFilter().apply {
            addAction(Intent.ACTION_PACKAGE_ADDED)
            addAction(Intent.ACTION_PACKAGE_REMOVED)
            addAction(Intent.ACTION_PACKAGE_REPLACED)
            addDataScheme("package")
        }
        try {
            ContextCompat.registerReceiver(this, receiver, filter, ContextCompat.RECEIVER_EXPORTED)
        } catch (_: Exception) {}
    }

    private fun unregisterPackageChangeReceiver() {
        val receiver = packageChangeReceiver ?: return
        packageChangeReceiver = null
        try {
            unregisterReceiver(receiver)
        } catch (_: Exception) {}
    }

    private fun emitPermissionChangeEvent() {
        val sink = permissionEventSink ?: return
        permissionExecutor.execute {
            val fresh = buildPermissionBundle()
            cachedPermBundle = fresh
            cachedPermBundleAtMs = System.currentTimeMillis()
            runOnUiThread {
                try {
                    sink.success(fresh)
                } catch (_: Exception) {}
            }
        }
    }

    private fun openUsageAccessSettingsSafe() {
        val pkgUri = Uri.parse("package:$packageName")
        val scoped = Intent(Settings.ACTION_USAGE_ACCESS_SETTINGS).apply {
            data = pkgUri
            flags = Intent.FLAG_ACTIVITY_NEW_TASK
        }
        if (tryStartActivity(scoped)) return
        val generic = Intent(Settings.ACTION_USAGE_ACCESS_SETTINGS).apply {
            flags = Intent.FLAG_ACTIVITY_NEW_TASK
        }
        if (tryStartActivity(generic)) return
        openAppInfoSettingsSafe()
    }

    private fun openOverlaySettingsSafe() {
        val scoped = Intent(
            Settings.ACTION_MANAGE_OVERLAY_PERMISSION,
            Uri.parse("package:$packageName"),
        ).apply {
            flags = Intent.FLAG_ACTIVITY_NEW_TASK
        }
        if (tryStartActivity(scoped)) return
        openAppInfoSettingsSafe()
    }

    private fun openExactAlarmSettingsSafe() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            val scoped = Intent(
                Settings.ACTION_REQUEST_SCHEDULE_EXACT_ALARM,
                Uri.parse("package:$packageName"),
            ).apply {
                flags = Intent.FLAG_ACTIVITY_NEW_TASK
            }
            if (tryStartActivity(scoped)) return
        }
        openAppInfoSettingsSafe()
    }

    private fun openBatteryOptimizationSettingsSafe() {
        val direct = Intent(
            Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS,
            Uri.parse("package:$packageName"),
        ).apply {
            flags = Intent.FLAG_ACTIVITY_NEW_TASK
        }
        if (tryStartActivity(direct)) return
        val listSettings = Intent(Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS).apply {
            flags = Intent.FLAG_ACTIVITY_NEW_TASK
        }
        if (tryStartActivity(listSettings)) return
        openAppInfoSettingsSafe()
    }

    private fun openAccessibilitySettingsSafe() {
        val intent = Intent(Settings.ACTION_ACCESSIBILITY_SETTINGS).apply {
            flags = Intent.FLAG_ACTIVITY_NEW_TASK
        }
        if (tryStartActivity(intent)) return
        openAppInfoSettingsSafe()
    }

    private fun openAppInfoSettingsSafe() {
        val intent = Intent(
            Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
            Uri.parse("package:$packageName"),
        ).apply {
            flags = Intent.FLAG_ACTIVITY_NEW_TASK
        }
        startActivity(intent)
    }

    private fun openAppNotificationSettingsSafe() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val intent = Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS).apply {
                putExtra(Settings.EXTRA_APP_PACKAGE, packageName)
                flags = Intent.FLAG_ACTIVITY_NEW_TASK
            }
            if (tryStartActivity(intent)) return
        }
        openAppInfoSettingsSafe()
    }

    private fun showProtectionCooldownBannerNotification(label: String, untilMs: Long) {
        try {
            val nm = getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager ?: return
            val openIntent = Intent(this, MainActivity::class.java).apply {
                flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP
                putExtra("deep_link_route", "/settings/permissions-protection")
            }
            val openPi = android.app.PendingIntent.getActivity(
                this,
                NotificationActionReceiver.COOLDOWN_NOTIFY_ID,
                openIntent,
                android.app.PendingIntent.FLAG_UPDATE_CURRENT or android.app.PendingIntent.FLAG_IMMUTABLE,
            )
            val cancelIntent = Intent(this, NotificationActionReceiver::class.java).apply {
                action = NotificationActionReceiver.ACTION_CANCEL_COOLDOWN
            }
            val cancelPi = android.app.PendingIntent.getBroadcast(
                this,
                NotificationActionReceiver.COOLDOWN_NOTIFY_ID + 1,
                cancelIntent,
                android.app.PendingIntent.FLAG_UPDATE_CURRENT or android.app.PendingIntent.FLAG_IMMUTABLE,
            )
            val timeStr = SimpleDateFormat("HH:mm", Locale.getDefault()).format(Date(untilMs))
            val notification = NotificationCompat.Builder(this, NotificationChannelsHelper.CHANNEL_BUDGET_OVERRUN)
                .setSmallIcon(R.mipmap.ic_launcher)
                .setContentTitle("10m cool-down active for $label")
                .setContentText("Enforcing until $timeStr. Tap Cancel to keep protection on.")
                .setOngoing(true)
                .setOnlyAlertOnce(true)
                .setContentIntent(openPi)
                .addAction(0, "Cancel", cancelPi)
                .build()
            nm.notify(NotificationActionReceiver.COOLDOWN_NOTIFY_ID, notification)
        } catch (_: Exception) {}
    }

    private fun tryStartActivity(intent: Intent): Boolean {
        return try {
            RuntimeSafetyResolver.markSelfOAuthFlowStarted()
            startActivity(intent)
            true
        } catch (_: Exception) {
            false
        }
    }

    private fun paymentStatusMap(s: PaymentModeStatus): Map<String, Any> = mapOf(
        "isPaymentModeActive" to s.isPaymentModeActive,
        "protectionMode" to s.protectionMode,
        "previousMode" to s.previousMode,
        "untilMs" to s.untilMs,
        "usedToday" to s.usedToday,
        "remainingToday" to s.remainingToday,
        "maxPerDay" to s.maxPerDay,
        "capped" to s.capped,
    )

    private fun buildCompatibilityDiagnostics(): Map<String, Any?> {
        val now = System.currentTimeMillis()
        val payStatus = PaymentModeManager.getStatus(this, now)
        val signals = RuntimeSafetyResolver.collectSignals(this, nowMs = now)

        val knownSidebarsPresent = listOf(
            "com.vivo.upslide",
            "com.vivo.floatingball",
            "com.vivo.smartmultiwindow",
            "com.vivo.gamecube",
            "com.samsung.android.app.cocktailbarservice",
            "com.miui.securitycenter",
            "com.coloros.smartsidebar",
            "com.oplus.smartsidebar",
            "com.motorola.sidebar",
        ).filter { pkg ->
            try {
                packageManager.getPackageInfo(pkg, 0)
                true
            } catch (_: Exception) {
                false
            }
        }

        var upiHandlerCount = 0
        try {
            val upiIntent = Intent(Intent.ACTION_VIEW, Uri.parse("upi://pay?pa=test@upi"))
            upiHandlerCount = packageManager.queryIntentActivities(upiIntent, 0).size
        } catch (_: Exception) {}

        var nfcPaymentServiceCount = 0
        try {
            nfcPaymentServiceCount = packageManager.queryIntentServices(
                Intent("android.nfc.cardemulation.action.HOST_APDU_SERVICE"),
                0,
            ).size
        } catch (_: Exception) {}

        return mapOf(
            "generatedAtIso" to SimpleDateFormat("yyyy-MM-dd'T'HH:mm:ss'Z'", Locale.US).apply {
                timeZone = java.util.TimeZone.getTimeZone("UTC")
            }.format(Date(now)),
            "deviceManufacturer" to (Build.MANUFACTURER ?: ""),
            "deviceBrand" to (Build.BRAND ?: ""),
            "deviceModel" to (Build.MODEL ?: ""),
            "androidRelease" to (Build.VERSION.RELEASE ?: ""),
            "sdkInt" to Build.VERSION.SDK_INT,
            "protectionMode" to payStatus.protectionMode,
            "isPaymentModeActive" to payStatus.isPaymentModeActive,
            "paymentModeUntilMs" to payStatus.untilMs,
            "paymentModeUsedToday" to payStatus.usedToday,
            "paymentModeMaxPerDay" to payStatus.maxPerDay,
            "accessibilityEnabled" to AttentionAccessibilityService.isServiceEnabled(this),
            "accessibilityInstanceAlive" to (AttentionAccessibilityService.instance != null),
            "overlayPermissionGranted" to Settings.canDrawOverlays(this),
            "usageAccessGranted" to hasUsageStatsPermission(),
            "exactAlarmsGranted" to AlarmHelper.canScheduleExact(this),
            "batteryOptimizationExempt" to isBatteryOptimizationIgnored(),
            "monitorServiceRunning" to AttentionMonitorService.isRunning,
            "anyOverlayWindowAttached" to SingleOverlayCoordinator.isAnyOverlayShowing(),
            "activeOverlayOwner" to SingleOverlayCoordinator.currentOwner().name,
            "lastSafetyGateReason" to AttentionAccessibilityService.lastSafetyGateReason,
            "financialCooldownActive" to RuntimeSafetyResolver.isInFinancialCooldown(now),
            "discoveredFinancialAppsCount" to signals.financialPackages.size,
            "discoveredUpiHandlersCount" to upiHandlerCount,
            "discoveredNfcPaymentCount" to nfcPaymentServiceCount,
            "discoveredAccessibilityServicesCount" to signals.accessibilityServicePackages.size,
            "detectedOemSidebarsPresent" to knownSidebarsPresent.isNotEmpty(),
            "detectedOemSidebarCount" to knownSidebarsPresent.size,
            "detectedOemSidebars" to knownSidebarsPresent,
            "redacted" to true,
        )
    }

    private fun buildOverlayDoctorReport(): Map<String, Any?> {
        val nowMs = System.currentTimeMillis()
        val today = NativeSnapshotStore.todayDateKey(nowMs)
        val p = NativeSnapshotStore.prefs(this)
        val rawSnapshot = p.getString("flutter.native_enforcement_snapshot_v1", null)
        val meta = NativeSnapshotStore.loadEffectiveSnapshotWithMeta(this, nowMs)
        val snap = meta.snapshot
        val payStatus = PaymentModeManager.getStatus(this, nowMs)
        val (pausesUsed, pauseUntilMs) = BlockOverlayManager.getPauseState(this)
        val heartbeatMs = NativeSnapshotStore.getLastHeartbeatMs(this)
        val heartbeatAgeMs = if (heartbeatMs > 0L) (nowMs - heartbeatMs).coerceAtLeast(0L) else -1L
        val (missedReason, missedTs) = NativeSnapshotStore.getMissedEnforcement(this, nowMs)

        val engine = AttentionAccessibilityService.instance?.getEngineForDiagnostics()
            ?: OverdrawnDecisionEngine(packageName).also {
                NativeSnapshotStore.restorePersistedLiveSeconds(this, it.spendAccumulator, nowMs)
                it.spendAccumulator.reconcileSyncedMinutes(today, snap.syncedSpentMinutes)
                NativeSnapshotStore.reconcileWithUsageStatsIfAllowed(this, snap, it.spendAccumulator, nowMs)
            }
        val acc = engine.spendAccumulator

        val names = mapOf(
            "social" to "Social",
            "entertainment" to "Entertainment",
            "utility" to "Utility",
            "deep_work" to "Deep Work",
            "learning" to "Learning",
        )
        val categoryRows = listOf("social", "entertainment", "utility", "deep_work", "learning").map { cat ->
            val spentSec = acc.effectiveSecondsFor(today, cat)
            val spentMin = acc.effectiveMinutesFor(today, cat)
            val budgetMin = snap.budgetsMinutes[cat]
            val pct = when {
                budgetMin == null -> 0
                budgetMin > 0 -> ((spentMin * 100) / budgetMin).coerceAtLeast(0)
                spentSec > 0L -> 100
                else -> 0
            }
            val enforced = engine.isCategoryEnforced(cat, budgetMin)
            mapOf(
                "categoryId" to cat,
                "categoryName" to (names[cat] ?: cat),
                "spentMinutes" to spentMin,
                "spentSeconds" to spentSec,
                "budgetMinutes" to budgetMin,
                "percentUsed" to pct,
                "enforced" to enforced,
                "overdrawn" to engine.isCategoryOverdrawn(cat, spentMin, budgetMin),
            )
        }

        val lastEntry = DecisionTraceRecorder.getLastDecision(this)
        val recentMaps = DecisionTraceRecorder.getRecentMaps(this, 50)

        return mapOf(
            "generatedAtMs" to nowMs,
            "todayDate" to today,
            "isDebuggable" to DebugStateDumpReceiver.isDebuggableBuild(this),
            "lastHeartbeatMs" to heartbeatMs,
            "heartbeatAgeMs" to heartbeatAgeMs,
            "monitorRunning" to AttentionMonitorService.isRunning,
            "accessibilityActive" to (AttentionAccessibilityService.instance != null),
            "accessibilityEnabled" to AttentionAccessibilityService.isServiceEnabled(this),
            "overlayGranted" to Settings.canDrawOverlays(this),
            "usageGranted" to hasUsageStatsPermission(),
            "batteryExempt" to isBatteryOptimizationIgnored(),
            "protectionMode" to payStatus.protectionMode,
            "isPaymentModeActive" to payStatus.isPaymentModeActive,
            "paymentUntilMs" to payStatus.untilMs,
            "pauseActive" to (nowMs < pauseUntilMs),
            "pauseUntilMs" to pauseUntilMs,
            "pausesUsedToday" to pausesUsed,
            "protectionEnabled" to snap.protectionEnabled,
            "contentDetectionEnabled" to snap.contentDetectionEnabled,
            "liveTrackingEnabled" to snap.liveTrackingEnabled,
            "snapshotPresent" to !rawSnapshot.isNullOrBlank(),
            "snapshotDate" to meta.rawSnapshotDate,
            "snapshotAgeMs" to meta.snapshotAgeMs,
            "snapshotStale" to meta.isStale,
            "snapshotResyncNeeded" to NativeSnapshotStore.isResyncRequested(this),
            "budgetSource" to snap.effectiveBudgetSource,
            "anyOverlayShowing" to SingleOverlayCoordinator.isAnyOverlayShowing(),
            "overlayOwner" to SingleOverlayCoordinator.currentOwner().name,
            "lastSafetyGateReason" to AttentionAccessibilityService.lastSafetyGateReason,
            "missedEnforcementReason" to missedReason,
            "missedEnforcementTs" to missedTs,
            "currentForegroundPackage" to (ActiveWindowRegistry.latestActivePackage ?: lastEntry?.foregroundPackage),
            "currentForegroundSource" to (lastEntry?.foregroundSource ?: "none"),
            "currentResolvedCategory" to lastEntry?.resolvedCategory,
            "currentCategorySource" to (lastEntry?.categorySource ?: "none"),
            "currentGateResult" to (lastEntry?.outcome ?: "NONE"),
            "currentGateReasonCode" to (lastEntry?.reasonCode ?: "NONE"),
            "currentGateDetail" to (lastEntry?.detail ?: ""),
            "categoryProgress" to categoryRows,
            "recentDecisions" to recentMaps,
        )
    }

    private fun hasUsageStatsPermission(): Boolean {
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

    private fun resolveAppMeta(pkg: String): Pair<String, Int> {
        val cachedLabel = appLabelCache[pkg]
        val cachedCat = appOsCategoryCache[pkg]
        if (cachedLabel != null && cachedCat != null) {
            return cachedLabel to cachedCat
        }
        return try {
            val info = packageManager.getApplicationInfo(pkg, 0)
            val label = packageManager.getApplicationLabel(info)?.toString()?.trim()
                ?.takeIf { it.isNotEmpty() } ?: pkg
            val osCat = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                info.category
            } else {
                -1 // ApplicationInfo.CATEGORY_UNDEFINED
            }
            appLabelCache[pkg] = label
            appOsCategoryCache[pkg] = osCat
            label to osCat
        } catch (_: Exception) {
            pkg to -1
        }
    }

    private fun getAppUsage(startTime: Long, endTime: Long): List<Map<String, Any>> {
        if (!hasUsageStatsPermission()) return emptyList()
        val usm = getSystemService(Context.USAGE_STATS_SERVICE) as? UsageStatsManager
            ?: return emptyList()

        // Use interval extraction for short/single-day ranges so overlapping INTERVAL_DAILY
        // buckets across midnight never double-count foreground minutes (e.g. 212m -> 424m).
        if (endTime - startTime <= 36 * 3_600_000L) {
            val intervals = UsageOverlapHelper.extractAppIntervals(usm, startTime, endTime)
            val byPkg = UsageOverlapHelper.aggregatePackageStats(intervals)
            if (byPkg.isNotEmpty()) {
                return byPkg.entries.mapNotNull { (pkg, pair) ->
                    val mins = (pair.first / 60L).toInt()
                    if (mins <= 0) {
                        null
                    } else {
                        val (label, osCat) = resolveAppMeta(pkg)
                        mapOf(
                            "packageName" to pkg,
                            "appLabel" to label,
                            "osCategory" to osCat,
                            "durationMinutes" to mins,
                            "lastTimeUsed" to pair.second,
                        )
                    }
                }
            }
        }

        val stats = usm.queryUsageStats(
            UsageStatsManager.INTERVAL_DAILY, startTime, endTime
        ) ?: return emptyList()

        // Deduplicate by package taking the single bucket with latest lastTimeUsed / max time
        val deduped = HashMap<String, android.app.usage.UsageStats>()
        for (stat in stats) {
            if (stat.totalTimeInForeground <= 60_000L) continue
            val prev = deduped[stat.packageName]
            if (prev == null || stat.totalTimeInForeground > prev.totalTimeInForeground) {
                deduped[stat.packageName] = stat
            }
        }

        return deduped.values.map { stat ->
            val (label, osCat) = resolveAppMeta(stat.packageName)
            mapOf(
                "packageName" to stat.packageName,
                "appLabel" to label,
                "osCategory" to osCat,
                "durationMinutes" to (stat.totalTimeInForeground / 60000).toInt(),
                "lastTimeUsed" to stat.lastTimeUsed,
            )
        }
    }

    private fun getAppIntervals(startTime: Long, endTime: Long): List<Map<String, Any>> {
        if (!hasUsageStatsPermission()) return emptyList()
        val usm = getSystemService(Context.USAGE_STATS_SERVICE) as? UsageStatsManager
            ?: return emptyList()
        return UsageOverlapHelper.extractAppIntervals(usm, startTime, endTime).map { iv ->
            mapOf(
                "packageName" to iv.packageName,
                "startMs" to iv.startMs,
                "endMs" to iv.endMs,
            )
        }
    }

    private fun getHourlyBuckets(): List<Int> {
        val buckets = MutableList(24) { 0 }
        if (!hasUsageStatsPermission()) return buckets

        val usm = getSystemService(Context.USAGE_STATS_SERVICE) as? UsageStatsManager
            ?: return buckets

        val calendar = java.util.Calendar.getInstance()
        val currentHour = calendar.get(java.util.Calendar.HOUR_OF_DAY)

        for (h in 0 until currentHour) {
            calendar.set(java.util.Calendar.HOUR_OF_DAY, h)
            calendar.set(java.util.Calendar.MINUTE, 0)
            calendar.set(java.util.Calendar.SECOND, 0)
            val start = calendar.timeInMillis
            val end = start + 3_600_000L

            val stats = usm.queryUsageStats(
                UsageStatsManager.INTERVAL_BEST, start, end
            ) ?: continue

            val total = stats.sumOf { it.totalTimeInForeground / 60000L }
            buckets[h] = total.toInt()
        }
        return buckets
    }

    private fun getHourlyAppUsage(startTime: Long?, endTime: Long?): List<Map<String, Any>> {
        if (!hasUsageStatsPermission()) return emptyList()
        val usm = getSystemService(Context.USAGE_STATS_SERVICE) as? UsageStatsManager
            ?: return emptyList()
        val cal = java.util.Calendar.getInstance().apply {
            set(java.util.Calendar.HOUR_OF_DAY, 0)
            set(java.util.Calendar.MINUTE, 0)
            set(java.util.Calendar.SECOND, 0)
            set(java.util.Calendar.MILLISECOND, 0)
        }
        val dayStart = startTime ?: cal.timeInMillis
        val dayEnd = endTime ?: System.currentTimeMillis()
        return UsageOverlapHelper.extractHourlyAppUsage(usm, dayStart, dayEnd)
    }

    private fun showTimerCompletionNotification(category: String, minutes: Int) {
        try {
            NotificationChannelsHelper.ensureAllChannels(this)
            val nm = getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager
                ?: return
            val notification = NotificationCompat.Builder(
                this,
                NotificationChannelsHelper.CHANNEL_TIMER_DONE
            )
                .setSmallIcon(R.mipmap.ic_launcher)
                .setContentTitle("Focus Session Complete 🎉")
                .setContentText("Great job! You completed $minutes min of $category.")
                .setPriority(NotificationCompat.PRIORITY_HIGH)
                .setAutoCancel(true)
                .build()
            nm.notify(9001, notification)
        } catch (_: Exception) {
            // Best-effort
        }
    }
}
