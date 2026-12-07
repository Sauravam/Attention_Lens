package com.attentionlens.attention_lens

import android.app.usage.UsageStatsManager
import android.content.Context
import android.content.Intent
import android.content.pm.ApplicationInfo
import android.content.pm.LauncherApps
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.drawable.BitmapDrawable
import android.graphics.drawable.Drawable
import android.net.Uri
import android.os.Build
import android.os.Process
import android.os.UserHandle
import android.os.UserManager
import android.provider.Telephony
import android.telecom.TelecomManager
import java.io.ByteArrayOutputStream
import java.io.File
import java.util.Locale
import java.util.concurrent.atomic.AtomicLong
import java.util.concurrent.atomic.AtomicReference
import kotlin.math.max
import kotlin.math.min

/** Raw launchable candidate prior to deduplication across user profiles. */
data class RawLaunchableApp(
    val packageId: String,
    val appLabel: String,
    val osCategory: Int,
    val isSystem: Boolean,
    val installTimeMs: Long,
    val lastTimeUsedMs: Long,
    val userSerial: Long = 0L,
    val isWorkProfile: Boolean = false,
)

/** Deduplicated launchable app record returned to Flutter / UI. */
data class DeduplicatedApp(
    val appKey: String,
    val packageId: String,
    val appLabel: String,
    val osCategory: Int,
    val isSystem: Boolean,
    val installTimeMs: Long,
    val lastTimeUsedMs: Long,
    val userSerial: Long,
    val isWorkProfile: Boolean,
    val isDefaultDialer: Boolean = false,
    val isDefaultSms: Boolean = false,
    val isDefaultBrowser: Boolean = false,
    val isDefaultLauncher: Boolean = false,
) {
    fun toChannelMap(): Map<String, Any> = mapOf(
        "appKey" to appKey,
        "packageId" to packageId,
        "appLabel" to appLabel,
        "osCategory" to osCategory,
        "isSystem" to isSystem,
        "installTimeMs" to installTimeMs,
        "lastTimeUsedMs" to lastTimeUsedMs,
        "userSerial" to userSerial,
        "isWorkProfile" to isWorkProfile,
        "isDefaultDialer" to isDefaultDialer,
        "isDefaultSms" to isDefaultSms,
        "isDefaultBrowser" to isDefaultBrowser,
        "isDefaultLauncher" to isDefaultLauncher,
    )
}

/** Active default Android OS role holders detected without restricted permissions. */
data class OsRoleHolders(
    val dialerPackages: Set<String> = emptySet(),
    val smsPackages: Set<String> = emptySet(),
    val browserPackages: Set<String> = emptySet(),
    val launcherPackages: Set<String> = emptySet(),
) {
    /** Packages automatically safe to treat as essential OS role holders (never browsers). */
    val essentialExemptPackages: Set<String>
        get() = dialerPackages + smsPackages + launcherPackages

    fun toChannelMap(): Map<String, Any> = mapOf(
        "dialerPackages" to dialerPackages.toList().sorted(),
        "smsPackages" to smsPackages.toList().sorted(),
        "browserPackages" to browserPackages.toList().sorted(),
        "launcherPackages" to launcherPackages.toList().sorted(),
    )
}

/** Pure-JVM deduplication and role assignment tested directly in JUnit. */
object InstalledAppDeduplicator {
    fun makeAppKey(packageId: String, userSerial: Long): String {
        val clean = packageId.trim()
        return if (userSerial <= 0L) clean else "$clean#u$userSerial"
    }

    fun basePackageFromKey(appKey: String): String {
        val idx = appKey.indexOf("#u")
        return if (idx > 0) appKey.substring(0, idx) else appKey
    }

    fun deduplicate(
        candidates: List<RawLaunchableApp>,
        roles: OsRoleHolders = OsRoleHolders(),
        selfPackageName: String = "",
        includeSelf: Boolean = true,
    ): List<DeduplicatedApp> {
        val byKey = LinkedHashMap<String, RawLaunchableApp>()
        for (raw in candidates) {
            val pkg = raw.packageId.trim()
            if (pkg.isEmpty()) continue
            if (!includeSelf && pkg == selfPackageName) continue

            val key = makeAppKey(pkg, raw.userSerial)
            val prev = byKey[key]
            if (prev == null) {
                byKey[key] = raw.copy(
                    packageId = pkg,
                    appLabel = raw.appLabel.trim().ifEmpty { pkg },
                )
            } else {
                val chosenLabel = when {
                    prev.appLabel == prev.packageId && raw.appLabel.trim().isNotEmpty() ->
                        raw.appLabel.trim()
                    prev.appLabel.isNotBlank() -> prev.appLabel
                    else -> raw.appLabel.trim().ifEmpty { pkg }
                }
                val chosenInstall = when {
                    prev.installTimeMs > 0L && raw.installTimeMs > 0L ->
                        min(prev.installTimeMs, raw.installTimeMs)
                    else -> max(prev.installTimeMs, raw.installTimeMs)
                }
                byKey[key] = prev.copy(
                    appLabel = chosenLabel,
                    osCategory = if (prev.osCategory >= 0) prev.osCategory else raw.osCategory,
                    isSystem = prev.isSystem || raw.isSystem,
                    installTimeMs = chosenInstall,
                    lastTimeUsedMs = max(prev.lastTimeUsedMs, raw.lastTimeUsedMs),
                    isWorkProfile = prev.isWorkProfile || raw.isWorkProfile,
                )
            }
        }

        return byKey.entries.map { (key, c) ->
            DeduplicatedApp(
                appKey = key,
                packageId = c.packageId,
                appLabel = c.appLabel,
                osCategory = c.osCategory,
                isSystem = c.isSystem,
                installTimeMs = c.installTimeMs,
                lastTimeUsedMs = c.lastTimeUsedMs,
                userSerial = c.userSerial,
                isWorkProfile = c.isWorkProfile,
                isDefaultDialer = roles.dialerPackages.contains(c.packageId),
                isDefaultSms = roles.smsPackages.contains(c.packageId),
                isDefaultBrowser = roles.browserPackages.contains(c.packageId),
                isDefaultLauncher = roles.launcherPackages.contains(c.packageId),
            )
        }.sortedWith(
            compareBy<DeduplicatedApp> { it.appLabel.lowercase(Locale.US) }
                .thenBy { it.userSerial }
                .thenBy { it.packageId },
        )
    }

    fun normalizeRoleSet(vararg candidates: String?): Set<String> {
        val out = LinkedHashSet<String>()
        for (raw in candidates) {
            val clean = raw?.trim().orEmpty()
            if (clean.isNotEmpty() && clean != "android") {
                out.add(clean)
            }
        }
        return out
    }
}

/** Pure-JVM icon version comparison helper for persistent thumbnails. */
object IconVersionPolicy {
    fun shouldRefresh(cachedVersion: Long?, currentVersion: Long?): Boolean {
        if (currentVersion == null || currentVersion <= 0L) return false
        if (cachedVersion == null || cachedVersion <= 0L) return true
        return cachedVersion != currentVersion
    }
}

/**
 * Off-UI-thread launcher enumeration across user/work profiles, default OS role
 * detection, and lazy PNG disk-cached + persistent icon decoding.
 */
object InstalledAppInspector {
    private const val ICON_CACHE_DIR = "app_icons_v1"
    private const val PERSISTENT_ICON_DIR = "app_icons_persistent_v1"
    private const val MAX_DISK_ICON_FILES = 600
    private const val MAX_PERSISTENT_ICON_FILES = 1000
    private const val CACHE_TTL_MS = 30_000L

    private val cachedAppsRef = AtomicReference<List<DeduplicatedApp>?>(null)
    private val cachedRolesRef = AtomicReference<OsRoleHolders?>(null)
    private val cachedAtMs = AtomicLong(0L)
    private val cacheLock = Any()

    fun invalidateCache(context: Context? = null, packageId: String? = null) {
        cachedAppsRef.set(null)
        cachedRolesRef.set(null)
        cachedAtMs.set(0L)
        if (context != null && !packageId.isNullOrBlank()) {
            try {
                val safePrefix = safeFilePrefix(packageId)
                val dir = File(context.cacheDir, ICON_CACHE_DIR)
                if (dir.isDirectory) {
                    dir.listFiles()?.forEach { file ->
                        if (file.name.startsWith("${safePrefix}_")) {
                            file.delete()
                        }
                    }
                }
            } catch (_: Exception) {}
        }
    }

    fun resolveRoleHolders(context: Context): OsRoleHolders {
        val pm = context.packageManager

        val dialer = try {
            val tm = context.getSystemService(Context.TELECOM_SERVICE) as? TelecomManager
            val defaultDialer = tm?.defaultDialerPackage
            val resolvedDial = resolveIntentPackage(
                pm,
                Intent(Intent.ACTION_DIAL),
            )
            InstalledAppDeduplicator.normalizeRoleSet(defaultDialer, resolvedDial)
        } catch (_: Throwable) {
            emptySet()
        }

        val sms = try {
            val defaultSms = Telephony.Sms.getDefaultSmsPackage(context)
            val resolvedSms = resolveIntentPackage(
                pm,
                Intent(Intent.ACTION_SENDTO, Uri.parse("smsto:")),
            )
            InstalledAppDeduplicator.normalizeRoleSet(defaultSms, resolvedSms)
        } catch (_: Throwable) {
            emptySet()
        }

        val browser = try {
            val webIntent = Intent(Intent.ACTION_VIEW, Uri.parse("https://example.com")).apply {
                addCategory(Intent.CATEGORY_BROWSABLE)
            }
            val resolved = resolveIntentPackage(pm, webIntent)
            val fallbackResolver = if (resolved == null || resolved == "com.android.fallback") null else resolved
            InstalledAppDeduplicator.normalizeRoleSet(fallbackResolver)
        } catch (_: Throwable) {
            emptySet()
        }

        val launcher = try {
            val homeIntent = Intent(Intent.ACTION_MAIN).apply {
                addCategory(Intent.CATEGORY_HOME)
            }
            val resolved = resolveIntentPackage(pm, homeIntent)
            InstalledAppDeduplicator.normalizeRoleSet(resolved)
        } catch (_: Throwable) {
            emptySet()
        }

        val roles = OsRoleHolders(
            dialerPackages = dialer,
            smsPackages = sms,
            browserPackages = browser,
            launcherPackages = launcher,
        )
        cachedRolesRef.set(roles)
        persistRolesToPrefs(context, roles)
        return roles
    }

    private fun resolveIntentPackage(pm: PackageManager, intent: Intent): String? {
        val ri = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            pm.resolveActivity(intent, PackageManager.ResolveInfoFlags.of(PackageManager.MATCH_DEFAULT_ONLY.toLong()))
        } else {
            @Suppress("DEPRECATION")
            pm.resolveActivity(intent, PackageManager.MATCH_DEFAULT_ONLY)
        } ?: return null
        val pkg = ri.activityInfo?.packageName?.trim()
        if (pkg.isNullOrEmpty() || pkg == "android" || pkg.contains("intentresolver") || pkg.contains("resolver")) {
            return null
        }
        return pkg
    }

    private fun persistRolesToPrefs(context: Context, roles: OsRoleHolders) {
        try {
            val prefs = NativeSnapshotStore.prefs(context)
            prefs.edit()
                .putString("flutter.os_role_dialer", roles.dialerPackages.joinToString(","))
                .putString("flutter.os_role_sms", roles.smsPackages.joinToString(","))
                .putString("flutter.os_role_browser", roles.browserPackages.joinToString(","))
                .putString("flutter.os_role_launcher", roles.launcherPackages.joinToString(","))
                .apply()
        } catch (_: Exception) {}
    }

    data class EnumeratedResult(
        val apps: List<DeduplicatedApp>,
        val roles: OsRoleHolders,
    )

    fun queryAllLaunchableApps(
        context: Context,
        forceRefresh: Boolean = false,
        includeSelf: Boolean = true,
        hasUsagePermission: Boolean = false,
    ): EnumeratedResult {
        val now = System.currentTimeMillis()
        if (!forceRefresh) {
            val cached = cachedAppsRef.get()
            val cachedRoles = cachedRolesRef.get()
            if (cached != null && cachedRoles != null && now - cachedAtMs.get() in 0..CACHE_TTL_MS) {
                val filtered = if (includeSelf) cached else cached.filter { it.packageId != context.packageName }
                return EnumeratedResult(filtered, cachedRoles)
            }
        }

        synchronized(cacheLock) {
            val recheckNow = System.currentTimeMillis()
            if (!forceRefresh) {
                val cached = cachedAppsRef.get()
                val cachedRoles = cachedRolesRef.get()
                if (cached != null && cachedRoles != null && recheckNow - cachedAtMs.get() in 0..CACHE_TTL_MS) {
                    val filtered = if (includeSelf) cached else cached.filter { it.packageId != context.packageName }
                    return EnumeratedResult(filtered, cachedRoles)
                }
            }

            val roles = resolveRoleHolders(context)
            val pm = context.packageManager
            val um = context.getSystemService(Context.USER_SERVICE) as? UserManager
            val myHandle = Process.myUserHandle()
            val mySerial = try {
                um?.getSerialNumberForUser(myHandle) ?: 0L
            } catch (_: Exception) {
                0L
            }

            val lastUsedMap = readLastUsedMap(context, hasUsagePermission)
            val installTimeCache = HashMap<String, Long>(128)
            val candidates = ArrayList<RawLaunchableApp>(256)

            // 1. Primary user via PackageManager.queryIntentActivities(MAIN/LAUNCHER)
            val mainIntent = Intent(Intent.ACTION_MAIN).apply {
                addCategory(Intent.CATEGORY_LAUNCHER)
            }
            val resolveInfos = try {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                    pm.queryIntentActivities(mainIntent, PackageManager.ResolveInfoFlags.of(0L))
                } else {
                    @Suppress("DEPRECATION")
                    pm.queryIntentActivities(mainIntent, 0)
                }
            } catch (_: Exception) {
                emptyList()
            }

            for (ri in resolveInfos) {
                val ai = ri.activityInfo ?: continue
                val appInfo = ai.applicationInfo ?: continue
                val pkg = ai.packageName ?: continue
                val label = safeAppLabel(pm, appInfo, ri.loadLabel(pm), pkg)
                val isSys = isSystemApp(appInfo)
                val osCat = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                    appInfo.category
                } else {
                    -1 // ApplicationInfo.CATEGORY_UNDEFINED
                }
                val installTs = resolveInstallTime(pm, pkg, installTimeCache)
                val lastUsed = lastUsedMap[pkg] ?: 0L

                candidates.add(
                    RawLaunchableApp(
                        packageId = pkg,
                        appLabel = label,
                        osCategory = osCat,
                        isSystem = isSys,
                        installTimeMs = installTs,
                        lastTimeUsedMs = lastUsed,
                        userSerial = 0L,
                        isWorkProfile = false,
                    ),
                )
            }

            // 2. All exposed profiles (personal + work / dual / clone profiles) via LauncherApps
            try {
                val launcherApps = context.getSystemService(Context.LAUNCHER_APPS_SERVICE) as? LauncherApps
                val profiles: List<UserHandle> = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                    launcherApps?.profiles ?: emptyList()
                } else {
                    um?.userProfiles ?: emptyList()
                }
                for (handle in profiles) {
                    val rawSerial = try {
                        um?.getSerialNumberForUser(handle) ?: 0L
                    } catch (_: Exception) {
                        0L
                    }
                    val isSecondary = handle != myHandle && rawSerial != mySerial
                    val normalizedSerial = if (isSecondary) rawSerial else 0L
                    val activityList = try {
                        launcherApps?.getActivityList(null, handle) ?: emptyList()
                    } catch (_: Throwable) {
                        emptyList()
                    }
                    for (lai in activityList) {
                        val appInfo = lai.applicationInfo ?: continue
                        val pkg = appInfo.packageName ?: continue
                        val label = lai.label?.toString()?.trim()?.takeIf { it.isNotEmpty() }
                            ?: safeAppLabel(pm, appInfo, null, pkg)
                        val isSys = isSystemApp(appInfo)
                        val osCat = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                            appInfo.category
                        } else {
                            -1 // ApplicationInfo.CATEGORY_UNDEFINED
                        }
                        val installTs = resolveInstallTime(pm, pkg, installTimeCache)
                        val lastUsed = lastUsedMap[pkg] ?: 0L

                        candidates.add(
                            RawLaunchableApp(
                                packageId = pkg,
                                appLabel = label,
                                osCategory = osCat,
                                isSystem = isSys,
                                installTimeMs = installTs,
                                lastTimeUsedMs = lastUsed,
                                userSerial = normalizedSerial,
                                isWorkProfile = isSecondary,
                            ),
                        )
                    }
                }
            } catch (_: Throwable) {}

            val allDeduped = InstalledAppDeduplicator.deduplicate(
                candidates = candidates,
                roles = roles,
                selfPackageName = context.packageName,
                includeSelf = true,
            )
            cachedAppsRef.set(allDeduped)
            cachedAtMs.set(System.currentTimeMillis())

            val returned = if (includeSelf) {
                allDeduped
            } else {
                allDeduped.filter { it.packageId != context.packageName }
            }
            return EnumeratedResult(returned, roles)
        }
    }

    fun loadAppIconPng(
        context: Context,
        packageId: String,
        userSerial: Long = 0L,
        sizePx: Int = 96,
    ): ByteArray? {
        val cleanPkg = InstalledAppDeduplicator.basePackageFromKey(packageId).trim()
        if (cleanPkg.isEmpty()) return null
        val boundedSize = sizePx.coerceIn(32, 192)
        val safePrefix = safeFilePrefix(cleanPkg)
        val fileName = "${safePrefix}_u${userSerial}_$boundedSize.png"
        val verFileName = "${safePrefix}_u${userSerial}.ver"

        val cacheDir = File(context.cacheDir, ICON_CACHE_DIR).apply { mkdirs() }
        val cacheFile = File(cacheDir, fileName)
        val persistentDir = File(context.filesDir, PERSISTENT_ICON_DIR).apply { mkdirs() }
        val persistentFile = File(persistentDir, fileName)
        val verFile = File(persistentDir, verFileName)

        val currentVersion = resolveVersionCode(context.packageManager, cleanPkg)
        val cachedVersion = readStoredVersion(verFile)
        val versionChanged = IconVersionPolicy.shouldRefresh(cachedVersion, currentVersion)

        // 1. Installed package matching version: prefer cache, then persistent thumbnail.
        if (!versionChanged) {
            if (cacheFile.isFile && cacheFile.length() > 0L) {
                try {
                    val bytes = cacheFile.readBytes()
                    if (bytes.isNotEmpty()) {
                        ensurePersistentCopy(persistentFile, verFile, bytes, currentVersion)
                        return bytes
                    }
                } catch (_: Exception) {}
            }
            if (persistentFile.isFile && persistentFile.length() > 0L) {
                try {
                    val bytes = persistentFile.readBytes()
                    if (bytes.isNotEmpty()) {
                        writeAtomicFile(cacheFile, bytes)
                        return bytes
                    }
                } catch (_: Exception) {}
            }
        }

        // 2. Render live icon from installed package (or badged clone/work icon).
        val drawable = resolveDrawable(context, cleanPkg, userSerial)
        if (drawable != null) {
            val bytes = renderDrawableToPng(drawable, boundedSize)
            if (bytes != null && bytes.isNotEmpty()) {
                try {
                    pruneIconCacheIfNeeded(cacheDir, MAX_DISK_ICON_FILES)
                    writeAtomicFile(cacheFile, bytes)
                    pruneIconCacheIfNeeded(persistentDir, MAX_PERSISTENT_ICON_FILES)
                    writeAtomicFile(persistentFile, bytes)
                    if (currentVersion != null && currentVersion > 0L) {
                        writeAtomicFile(verFile, currentVersion.toString().toByteArray())
                    }
                } catch (_: Exception) {}
                return bytes
            }
        }

        // 3. Uninstalled / unavailable fallback: serve last-seen persistent thumbnail!
        if (persistentFile.isFile && persistentFile.length() > 0L) {
            return try {
                persistentFile.readBytes()
            } catch (_: Exception) {
                null
            }
        }
        val anyPersistent = persistentDir.listFiles()?.firstOrNull {
            it.isFile &&
                it.name.startsWith("${safePrefix}_u${userSerial}_") &&
                it.name.endsWith(".png") &&
                it.length() > 0L
        }
        if (anyPersistent != null) {
            return try {
                anyPersistent.readBytes()
            } catch (_: Exception) {
                null
            }
        }
        return null
    }

    private fun ensurePersistentCopy(
        persistentFile: File,
        verFile: File,
        bytes: ByteArray,
        version: Long?,
    ) {
        try {
            if (!persistentFile.isFile || persistentFile.length() == 0L) {
                persistentFile.parentFile?.let { pruneIconCacheIfNeeded(it, MAX_PERSISTENT_ICON_FILES) }
                writeAtomicFile(persistentFile, bytes)
            }
            if (version != null && version > 0L && (!verFile.isFile || readStoredVersion(verFile) != version)) {
                writeAtomicFile(verFile, version.toString().toByteArray())
            }
        } catch (_: Exception) {}
    }

    private fun writeAtomicFile(target: File, bytes: ByteArray) {
        val tmp = File(target.parentFile, "${target.name}.tmp")
        tmp.writeBytes(bytes)
        tmp.renameTo(target)
    }

    private fun resolveVersionCode(pm: PackageManager, pkg: String): Long? {
        return try {
            val pi = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                pm.getPackageInfo(pkg, PackageManager.PackageInfoFlags.of(0L))
            } else {
                @Suppress("DEPRECATION")
                pm.getPackageInfo(pkg, 0)
            }
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                pi.longVersionCode
            } else {
                @Suppress("DEPRECATION")
                pi.versionCode.toLong()
            }
        } catch (_: Throwable) {
            null
        }
    }

    private fun readStoredVersion(verFile: File): Long? {
        if (!verFile.isFile) return null
        return try {
            verFile.readText().trim().toLongOrNull()
        } catch (_: Exception) {
            null
        }
    }

    private fun resolveDrawable(
        context: Context,
        packageId: String,
        userSerial: Long,
    ): Drawable? {
        if (userSerial > 0L) {
            try {
                val um = context.getSystemService(Context.USER_SERVICE) as? UserManager
                val launcherApps = context.getSystemService(Context.LAUNCHER_APPS_SERVICE) as? LauncherApps
                val handle = um?.getUserForSerialNumber(userSerial)
                if (handle != null && launcherApps != null) {
                    val acts = launcherApps.getActivityList(packageId, handle)
                    if (acts.isNotEmpty()) {
                        return acts.first().getBadgedIcon(0)
                    }
                }
            } catch (_: Throwable) {}
        }
        return try {
            context.packageManager.getApplicationIcon(packageId)
        } catch (_: Throwable) {
            null
        }
    }

    private fun renderDrawableToPng(drawable: Drawable, sizePx: Int): ByteArray? {
        return try {
            val bitmap = if (drawable is BitmapDrawable &&
                drawable.bitmap != null &&
                drawable.bitmap.width == sizePx &&
                drawable.bitmap.height == sizePx
            ) {
                drawable.bitmap
            } else {
                val bmp = Bitmap.createBitmap(sizePx, sizePx, Bitmap.Config.ARGB_8888)
                val canvas = Canvas(bmp)
                drawable.setBounds(0, 0, sizePx, sizePx)
                drawable.draw(canvas)
                bmp
            }
            val baos = ByteArrayOutputStream(2048)
            bitmap.compress(Bitmap.CompressFormat.PNG, 90, baos)
            baos.toByteArray()
        } catch (_: Throwable) {
            null
        }
    }

    private fun pruneIconCacheIfNeeded(dir: File, maxFiles: Int = MAX_DISK_ICON_FILES) {
        val files = dir.listFiles() ?: return
        if (files.size <= maxFiles) return
        files.sortedBy { it.lastModified() }
            .take(files.size - (maxFiles / 2))
            .forEach { it.delete() }
    }

    private fun safeFilePrefix(packageId: String): String =
        packageId.replace(Regex("[^a-zA-Z0-9._-]"), "_")

    private fun isSystemApp(info: ApplicationInfo): Boolean {
        val flags = info.flags
        return (flags and ApplicationInfo.FLAG_SYSTEM) != 0 ||
            (flags and ApplicationInfo.FLAG_UPDATED_SYSTEM_APP) != 0
    }

    private fun safeAppLabel(
        pm: PackageManager,
        info: ApplicationInfo,
        activityLabel: CharSequence?,
        fallbackPkg: String,
    ): String {
        val appLbl = try {
            pm.getApplicationLabel(info).toString().trim()
        } catch (_: Exception) {
            null
        }
        if (!appLbl.isNullOrEmpty() && appLbl != fallbackPkg) return appLbl
        val actLbl = activityLabel?.toString()?.trim()
        if (!actLbl.isNullOrEmpty()) return actLbl
        return appLbl?.takeIf { it.isNotEmpty() } ?: fallbackPkg
    }

    private fun resolveInstallTime(
        pm: PackageManager,
        pkg: String,
        cache: MutableMap<String, Long>,
    ): Long {
        cache[pkg]?.let { return it }
        val ts = try {
            val pi = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                pm.getPackageInfo(pkg, PackageManager.PackageInfoFlags.of(0L))
            } else {
                @Suppress("DEPRECATION")
                pm.getPackageInfo(pkg, 0)
            }
            pi.firstInstallTime
        } catch (_: Exception) {
            0L
        }
        cache[pkg] = ts
        return ts
    }

    private fun readLastUsedMap(
        context: Context,
        hasUsagePermission: Boolean,
    ): Map<String, Long> {
        if (!hasUsagePermission) return emptyMap()
        val usm = context.getSystemService(Context.USAGE_STATS_SERVICE) as? UsageStatsManager
            ?: return emptyMap()
        val now = System.currentTimeMillis()
        val weekAgo = now - 7L * 24L * 60L * 60L * 1000L
        return try {
            val stats = usm.queryUsageStats(UsageStatsManager.INTERVAL_DAILY, weekAgo, now)
                ?: return emptyMap()
            val out = HashMap<String, Long>(stats.size)
            for (st in stats) {
                val pkg = st.packageName ?: continue
                val prev = out[pkg] ?: 0L
                if (st.lastTimeUsed > prev) {
                    out[pkg] = st.lastTimeUsed
                }
            }
            out
        } catch (_: Exception) {
            emptyMap()
        }
    }
}
