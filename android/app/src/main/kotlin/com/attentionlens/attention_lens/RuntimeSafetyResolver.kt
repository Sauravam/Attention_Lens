package com.attentionlens.attention_lens

import android.accessibilityservice.AccessibilityServiceInfo
import android.app.role.RoleManager
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.provider.Settings
import android.view.accessibility.AccessibilityManager
import android.view.inputmethod.InputMethodManager
import java.util.concurrent.ConcurrentHashMap

/**
 * Resolves live Android system/role/IME/accessibility/platform-signature/UPI/NFC-HCE
 * packages cleanly off the hot UI path using a 60s TTL cache.
 */
object RuntimeSafetyResolver {

    private const val CACHE_TTL_MS = 60_000L
    const val SELF_OAUTH_GRACE_MS = 4_000L
    const val FINANCIAL_COOLDOWN_MS = 10_000L

    @Volatile
    private var cachedAtMs: Long = 0L

    @Volatile
    private var cachedRolePackages: Set<String> = emptySet()

    @Volatile
    private var cachedA11yPackages: Set<String> = emptySet()

    @Volatile
    private var cachedFinancialPackages: Set<String> = emptySet()

    @Volatile
    private var cachedLauncherPackage: String? = null

    private val platformSignatureCache = ConcurrentHashMap<String, Boolean>()

    @Volatile
    var selfOAuthGraceUntilMs: Long = 0L
        private set

    @Volatile
    var financialCooldownUntilMs: Long = 0L
        private set

    @Volatile
    var lastFinancialPackage: String? = null
        private set

    fun invalidate() {
        cachedAtMs = 0L
        platformSignatureCache.clear()
    }

    fun markSelfOAuthFlowStarted(nowMs: Long = System.currentTimeMillis()) {
        selfOAuthGraceUntilMs = maxOf(selfOAuthGraceUntilMs, nowMs + SELF_OAUTH_GRACE_MS)
    }

    fun clearSelfOAuthGrace() {
        selfOAuthGraceUntilMs = 0L
    }

    fun noteFinancialAppForeground(packageId: String, nowMs: Long = System.currentTimeMillis()) {
        lastFinancialPackage = packageId
        financialCooldownUntilMs = maxOf(financialCooldownUntilMs, nowMs + FINANCIAL_COOLDOWN_MS)
    }

    fun isInFinancialCooldown(nowMs: Long = System.currentTimeMillis()): Boolean {
        return financialCooldownUntilMs > 0L && nowMs < financialCooldownUntilMs
    }

    fun collectSignals(
        context: Context,
        visiblePackageIds: Collection<String> = emptyList(),
        nowMs: Long = System.currentTimeMillis(),
        imeBottomOccupiedPx: Int = 0,
    ): RuntimeSafetySignals {
        NeverBlockCatalog.ensureLoaded(context)
        FinancialAppsCatalog.ensureLoaded(context)

        if (cachedAtMs == 0L || nowMs - cachedAtMs >= CACHE_TTL_MS) {
            refreshStaticSignals(context, nowMs)
        }

        val platformSigned = HashSet<String>()
        for (pkg in visiblePackageIds) {
            if (pkg.isBlank() || pkg == context.packageName) continue
            if (isPlatformSigned(context, pkg)) {
                platformSigned.add(pkg)
            }
        }

        val modeRaw = NativeSnapshotStore.prefs(context)
            .getString("flutter.protection_mode", ProtectionMode.FULL)
        val paymentUntil = NativeSnapshotStore.prefs(context)
            .getLong("flutter.payment_mode_until_ms", 0L)

        return RuntimeSafetySignals(
            platformSignedPackages = platformSigned,
            roleExemptPackages = cachedRolePackages,
            accessibilityServicePackages = cachedA11yPackages,
            financialPackages = cachedFinancialPackages,
            dynamicLauncherPackage = cachedLauncherPackage,
            selfOAuthGraceUntilMs = selfOAuthGraceUntilMs,
            financialCooldownUntilMs = financialCooldownUntilMs,
            lastFinancialPackage = lastFinancialPackage,
            protectionMode = ProtectionMode.normalize(modeRaw),
            paymentModeUntilMs = paymentUntil,
            imeBottomOccupiedPx = imeBottomOccupiedPx,
        )
    }

    fun isPlatformSigned(context: Context, packageId: String): Boolean {
        if (packageId.isBlank()) return false
        platformSignatureCache[packageId]?.let { return it }
        val signed = try {
            @Suppress("DEPRECATION")
            context.packageManager.checkSignatures("android", packageId) == PackageManager.SIGNATURE_MATCH
        } catch (_: Exception) {
            false
        }
        if (platformSignatureCache.size > 512) {
            platformSignatureCache.clear()
        }
        platformSignatureCache[packageId] = signed
        return signed
    }

    private fun refreshStaticSignals(context: Context, nowMs: Long) {
        synchronized(this) {
            if (cachedAtMs != 0L && nowMs - cachedAtMs < CACHE_TTL_MS) return
            val pm = context.packageManager
            val roles = HashSet<String>()
            val a11y = HashSet<String>()
            val financial = HashSet<String>()
            var launcher: String? = null

            // Default home launcher
            try {
                val homeIntent = Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_HOME)
                val ri = pm.resolveActivity(homeIntent, PackageManager.MATCH_DEFAULT_ONLY)
                launcher = ri?.activityInfo?.packageName
                launcher?.takeIf { it.isNotEmpty() }?.let { roles.add(it) }
            } catch (_: Exception) {}

            // Android RoleManager holders (API 29+)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                try {
                    val rm = context.getSystemService(Context.ROLE_SERVICE) as? RoleManager
                    if (rm != null) {
                        val safeRoles = listOf(
                            RoleManager.ROLE_HOME,
                            RoleManager.ROLE_DIALER,
                            RoleManager.ROLE_SMS,
                            RoleManager.ROLE_EMERGENCY,
                            RoleManager.ROLE_CALL_SCREENING,
                            "android.app.role.SYSTEM_WELLBEING",
                            "android.app.role.SYSTEM_SUPERVISION",
                        )
                        for (role in safeRoles) {
                            try {
                                val method = RoleManager::class.java.getMethod(
                                    "getRoleHolders",
                                    String::class.java,
                                )
                                @Suppress("UNCHECKED_CAST")
                                val holders = method.invoke(rm, role) as? List<String>
                                holders?.forEach { if (it.isNotBlank()) roles.add(it) }
                            } catch (_: Throwable) {}
                        }
                    }
                } catch (_: Exception) {}
            }

            // Default handlers for Settings, Dial, SMS, App Info, Accessibility Settings
            val safeIntents = listOf(
                Intent(Settings.ACTION_SETTINGS),
                Intent(Settings.ACTION_ACCESSIBILITY_SETTINGS),
                Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.parse("package:${context.packageName}")),
                Intent(Intent.ACTION_DIAL),
                Intent(Intent.ACTION_SENDTO, Uri.parse("smsto:")),
            )
            for (intent in safeIntents) {
                try {
                    for (ri in pm.queryIntentActivities(intent, PackageManager.MATCH_DEFAULT_ONLY)) {
                        ri.activityInfo?.packageName?.takeIf { it.isNotBlank() }?.let { roles.add(it) }
                    }
                } catch (_: Exception) {}
            }

            // Enabled IMEs
            try {
                val imm = context.getSystemService(Context.INPUT_METHOD_SERVICE) as? InputMethodManager
                imm?.enabledInputMethodList?.forEach { imi ->
                    imi.packageName?.takeIf { it.isNotBlank() }?.let { roles.add(it) }
                }
            } catch (_: Exception) {}

            // Installed Accessibility Services (protects shortcut/menu/TalkBack/OEM a11y overlays)
            try {
                val am = context.getSystemService(Context.ACCESSIBILITY_SERVICE) as? AccessibilityManager
                am?.getEnabledAccessibilityServiceList(AccessibilityServiceInfo.FEEDBACK_ALL_MASK)
                    ?.forEach { info ->
                        info.resolveInfo?.serviceInfo?.packageName?.takeIf { it.isNotBlank() }
                            ?.let { a11y.add(it) }
                    }
                am?.installedAccessibilityServiceList?.forEach { info ->
                    info.resolveInfo?.serviceInfo?.packageName?.takeIf { it.isNotBlank() }
                        ?.let { a11y.add(it) }
                }
            } catch (_: Exception) {}

            // UPI URI handlers (discovers every installed UPI / payment app automatically)
            try {
                val upiIntent = Intent(Intent.ACTION_VIEW, Uri.parse("upi://pay?pa=test@upi"))
                for (ri in pm.queryIntentActivities(upiIntent, 0)) {
                    val pkg = ri.activityInfo?.packageName?.takeIf { it.isNotBlank() } ?: continue
                    financial.add(pkg)
                }
            } catch (_: Exception) {}

            // NFC Host Card Emulation (tap-to-pay banking/wallet services)
            for (hceAction in listOf(
                "android.nfc.cardemulation.action.HOST_APDU_SERVICE",
                "android.nfc.cardemulation.action.OFF_HOST_APDU_SERVICE",
            )) {
                try {
                    val hceIntent = Intent(hceAction)
                    for (ri in pm.queryIntentServices(hceIntent, 0)) {
                        val pkg = ri.serviceInfo?.packageName?.takeIf { it.isNotBlank() } ?: continue
                        financial.add(pkg)
                    }
                } catch (_: Exception) {}
            }

            // Verified financial/banking packages installed on-device (beyond manifest UPI intents).
            for (pkg in FinancialAppsCatalog.defaultPackages) {
                try {
                    @Suppress("DEPRECATION")
                    pm.getPackageInfo(pkg, 0)
                    financial.add(pkg)
                } catch (_: Exception) {}
            }

            cachedLauncherPackage = launcher
            cachedRolePackages = roles
            cachedA11yPackages = a11y
            cachedFinancialPackages = financial
            cachedAtMs = nowMs
        }
    }
}
