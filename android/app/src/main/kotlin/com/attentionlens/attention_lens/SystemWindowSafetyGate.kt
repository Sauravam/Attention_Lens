package com.attentionlens.attention_lens

import java.util.Locale
import kotlin.math.max
import kotlin.math.min

/**
 * Pure-Kotlin representation of a live window returned by
 * `AccessibilityService.getWindows()` (preserving type, layer, focus, title, and bounds).
 */
data class LiveWindowInfo(
    val packageId: String = "",
    val left: Int = 0,
    val top: Int = 0,
    val right: Int = 0,
    val bottom: Int = 0,
    val type: Int = TYPE_APPLICATION,
    val layer: Int = 0,
    val isActive: Boolean = false,
    val isFocused: Boolean = false,
    val isAccessibilityFocused: Boolean = false,
    val inPictureInPictureMode: Boolean = false,
    val title: String = "",
    val windowId: Int = -1,
) {
    val width: Int get() = max(0, right - left)
    val height: Int get() = max(0, bottom - top)
    val area: Long get() = width.toLong() * height.toLong()

    companion object {
        // Matches android.view.accessibility.AccessibilityWindowInfo constants
        const val TYPE_APPLICATION = 1
        const val TYPE_INPUT_METHOD = 2
        const val TYPE_SYSTEM = 3
        const val TYPE_ACCESSIBILITY_OVERLAY = 4
        const val TYPE_SPLIT_SCREEN_DIVIDER = 5
        const val TYPE_MAGNIFICATION_OVERLAY = 6
    }
}

data class SafeInsets(
    val left: Int = 0,
    val top: Int = 0,
    val right: Int = 0,
    val bottom: Int = 0,
)

data class RuntimeSafetySignals(
    val platformSignedPackages: Set<String> = emptySet(),
    val roleExemptPackages: Set<String> = emptySet(),
    val accessibilityServicePackages: Set<String> = emptySet(),
    val financialPackages: Set<String> = emptySet(),
    val dynamicLauncherPackage: String? = null,
    val selfOAuthGraceUntilMs: Long = 0L,
    val financialCooldownUntilMs: Long = 0L,
    val lastFinancialPackage: String? = null,
    val protectionMode: String = ProtectionMode.FULL,
    val paymentModeUntilMs: Long = 0L,
    val imeBottomOccupiedPx: Int = 0,
) {
    fun isPaymentModeActive(nowMs: Long): Boolean {
        if (protectionMode != ProtectionMode.PAYMENT_SAFE) return false
        return paymentModeUntilMs <= 0L || nowMs < paymentModeUntilMs
    }

    fun isInFinancialCooldown(nowMs: Long): Boolean {
        return financialCooldownUntilMs > 0L && nowMs < financialCooldownUntilMs
    }
}

object ProtectionMode {
    const val FULL = "full"
    const val BASIC = "basic"
    const val PAYMENT_SAFE = "payment_safe"

    fun normalize(raw: String?): String = when (raw?.trim()?.lowercase(Locale.US)) {
        BASIC, "basic_no_accessibility" -> BASIC
        PAYMENT_SAFE, "minimal", "stats_only" -> PAYMENT_SAFE
        else -> FULL
    }
}

data class SafetyGateResult(
    val allowEvaluation: Boolean,
    val blockReason: String? = null,
    val focusedAppPackage: String? = null,
    val eligibleAppWindows: List<LiveWindowInfo> = emptyList(),
    val suppressOverlaysOnly: Boolean = false,
)

/**
 * Positive enforcement safety gate (`v1.7`):
 * An overlay may ONLY be shown when EVERY safety condition holds strictly
 * from the live window hierarchy (never from cached historical packages).
 */
object SystemWindowSafetyGate {

    fun evaluate(
        liveWindows: List<LiveWindowInfo>,
        selfPackageName: String,
        screenInteractive: Boolean,
        isKeyguardLocked: Boolean,
        nowMs: Long,
        screenBounds: WindowBounds?,
        signals: RuntimeSafetySignals = RuntimeSafetySignals(),
        snapshotExemptPackages: Set<String> = emptySet(),
        osRoleExemptPackages: Set<String> = emptySet(),
        isSensitiveTextFocused: Boolean = false,
        browserSurfaceTextForPkg: (String) -> String? = { null },
    ): SafetyGateResult {
        if (!screenInteractive) {
            return SafetyGateResult(allowEvaluation = false, blockReason = "screen_off")
        }
        if (isKeyguardLocked) {
            return SafetyGateResult(allowEvaluation = false, blockReason = "keyguard_locked")
        }
        if (liveWindows.isEmpty()) {
            return SafetyGateResult(allowEvaluation = false, blockReason = "no_live_windows")
        }

        if (signals.isPaymentModeActive(nowMs)) {
            return SafetyGateResult(
                allowEvaluation = false,
                blockReason = "payment_mode_active",
                suppressOverlaysOnly = true,
            )
        }

        if (signals.isInFinancialCooldown(nowMs)) {
            return SafetyGateResult(
                allowEvaluation = false,
                blockReason = "financial_cooldown_10s",
                suppressOverlaysOnly = true,
            )
        }

        if (isSensitiveTextFocused) {
            return SafetyGateResult(
                allowEvaluation = false,
                blockReason = "sensitive_password_or_otp_field",
                suppressOverlaysOnly = true,
            )
        }

        if (signals.selfOAuthGraceUntilMs > 0L && nowMs < signals.selfOAuthGraceUntilMs) {
            return SafetyGateResult(
                allowEvaluation = false,
                blockReason = "self_oauth_grace",
                suppressOverlaysOnly = true,
            )
        }

        val combinedRoles = HashSet<String>(signals.roleExemptPackages).apply {
            addAll(osRoleExemptPackages)
            addAll(signals.accessibilityServicePackages)
            signals.dynamicLauncherPackage?.takeIf { it.isNotEmpty() }?.let { add(it) }
        }

        val scrW = screenBounds?.let { max(1, it.right - it.left) } ?: 1080
        val scrH = screenBounds?.let { max(1, it.bottom - it.top) } ?: 2400
        val scrArea = scrW.toLong() * scrH.toLong()

        // 1. Inspect non-app/overlay windows BEFORE evaluating app windows.
        for (w in liveWindows) {
            // Do not self-suppress because of our OWN bounded accessibility overlay window.
            if (w.packageId == selfPackageName &&
                w.type == LiveWindowInfo.TYPE_ACCESSIBILITY_OVERLAY
            ) {
                continue
            }

            if (w.type == LiveWindowInfo.TYPE_ACCESSIBILITY_OVERLAY ||
                w.type == LiveWindowInfo.TYPE_MAGNIFICATION_OVERLAY
            ) {
                return SafetyGateResult(
                    allowEvaluation = false,
                    blockReason = "other_accessibility_overlay:${w.packageId}",
                )
            }

            if (w.type == LiveWindowInfo.TYPE_SPLIT_SCREEN_DIVIDER) {
                if (w.isFocused || w.isActive) {
                    return SafetyGateResult(
                        allowEvaluation = false,
                        blockReason = "split_divider_active",
                    )
                }
                continue
            }

            if (w.type == LiveWindowInfo.TYPE_INPUT_METHOD) {
                if (w.isFocused) {
                    return SafetyGateResult(
                        allowEvaluation = false,
                        blockReason = "ime_focused",
                        suppressOverlaysOnly = true,
                    )
                }
                continue
            }

            if (w.type == LiveWindowInfo.TYPE_SYSTEM) {
                if (isBlockingSystemWindow(w, scrW, scrH, scrArea)) {
                    return SafetyGateResult(
                        allowEvaluation = false,
                        blockReason = "blocking_system_window:${w.packageId}:${w.title}",
                    )
                }
            }
        }

        val appWindows = liveWindows.filter {
            it.type == LiveWindowInfo.TYPE_APPLICATION &&
                it.packageId.isNotBlank() &&
                !(it.width == 0 && it.height == 0 && screenBounds != null)
        }
        if (appWindows.isEmpty()) {
            return SafetyGateResult(allowEvaluation = false, blockReason = "no_app_window")
        }

        // Split screen: when Attention Lens occupies >= 80% screen OR is the sole app window OR
        // sits in focused non-split mode, suppress everything; if Attention Lens sits peacefully in a
        // side-by-side / top-bottom split pane (< 80% screen) alongside an overdrawn app, keep our own
        // pane uncovered while still allowing the sibling overdrawn pane to be blocked.
        val selfAppWindow = appWindows.firstOrNull { it.packageId == selfPackageName }
        if (selfAppWindow != null) {
            val coversMostly = scrArea > 0L && selfAppWindow.area * 100L >= scrArea * 80L
            val hasOtherNonSystemApps = appWindows.any { w ->
                w.packageId != selfPackageName &&
                    !isNeverBlockOrFinancialPackage(
                        pkg = w.packageId,
                        selfPackageName = selfPackageName,
                        signals = signals,
                        combinedRoles = combinedRoles,
                        snapshotExemptPackages = snapshotExemptPackages,
                        windowTitle = w.title,
                        browserSurfaceText = browserSurfaceTextForPkg(w.packageId),
                    )
            }
            if (coversMostly || !hasOtherNonSystemApps) {
                return SafetyGateResult(
                    allowEvaluation = false,
                    blockReason = "self_foreground",
                )
            }
        }

        // Top focused non-self (or overall) app window cleanly resolved.
        val nonSelfApps = appWindows.filterNot { it.packageId == selfPackageName }
        val topFocusedApp = nonSelfApps.firstOrNull { it.isFocused }
            ?: nonSelfApps.firstOrNull { it.isActive }
            ?: nonSelfApps.maxByOrNull { it.layer }

        if (topFocusedApp == null) {
            return SafetyGateResult(allowEvaluation = false, blockReason = "no_focused_app")
        }

        // If the top-focused non-self app OR any higher-layer dialog/sheet (layer > topFocusedApp.layer)
        // is never-block (Play Services / Credential Manager / PermissionController / Settings /
        // Installer / Sidebar / Financial), suppress overlays across the whole screen immediately.
        for (w in nonSelfApps) {
            val isFocusedOrAbove = w.isFocused || w.layer > topFocusedApp.layer || w === topFocusedApp
            if (isFocusedOrAbove && isNeverBlockOrFinancialPackage(
                    pkg = w.packageId,
                    selfPackageName = selfPackageName,
                    signals = signals,
                    combinedRoles = combinedRoles,
                    snapshotExemptPackages = snapshotExemptPackages,
                    windowTitle = w.title,
                    browserSurfaceText = browserSurfaceTextForPkg(w.packageId),
                )
            ) {
                return SafetyGateResult(
                    allowEvaluation = false,
                    blockReason = "protected_app_on_top:${w.packageId}",
                    focusedAppPackage = topFocusedApp.packageId,
                    suppressOverlaysOnly = FinancialAppsCatalog.isFinancialPackage(
                        w.packageId,
                        signals.financialPackages,
                    ),
                )
            }
        }

        // Collect all visible non-exempt split/floating app windows eligible for positive evaluation.
        val eligible = nonSelfApps.filterNot { w ->
            isNeverBlockOrFinancialPackage(
                pkg = w.packageId,
                selfPackageName = selfPackageName,
                signals = signals,
                combinedRoles = combinedRoles,
                snapshotExemptPackages = snapshotExemptPackages,
                windowTitle = w.title,
                browserSurfaceText = browserSurfaceTextForPkg(w.packageId),
            )
        }

        if (eligible.isEmpty()) {
            return SafetyGateResult(
                allowEvaluation = false,
                blockReason = "no_eligible_app",
                focusedAppPackage = topFocusedApp.packageId,
            )
        }

        return SafetyGateResult(
            allowEvaluation = true,
            focusedAppPackage = topFocusedApp.packageId,
            eligibleAppWindows = eligible,
        )
    }

    private fun isNeverBlockOrFinancialPackage(
        pkg: String,
        selfPackageName: String,
        signals: RuntimeSafetySignals,
        combinedRoles: Set<String>,
        snapshotExemptPackages: Set<String>,
        windowTitle: String,
        browserSurfaceText: String?,
    ): Boolean {
        val clean = pkg.trim()
        if (clean.isEmpty() || clean == selfPackageName) return true
        if (signals.platformSignedPackages.contains(clean)) return true
        if (combinedRoles.contains(clean)) return true
        if (NeverBlockCatalog.isNeverBlockPackage(clean)) return true
        if (NeverBlockCatalog.isSensitiveSystemWindowTitle(windowTitle)) return true
        if (FinancialAppsCatalog.isFinancialPackage(clean, signals.financialPackages)) return true
        if (NeverBlockCatalog.isBrowserAuthOrPaymentSurface(browserSurfaceText)) return true
        if (NeverBlockCatalog.isBrowserAuthOrPaymentSurface(windowTitle)) return true
        // User or built-in exempt package with empty rules check handled alongside AllowedRule in engine;
        // financial or system packages must never leak through even if snapshot lags.
        return snapshotExemptPackages.contains(clean) && isBuiltInSystemNameHint(clean)
    }

    private fun isBuiltInSystemNameHint(pkg: String): Boolean {
        val lower = pkg.lowercase(Locale.US)
        return lower == "android" ||
            lower.contains("dialer") ||
            lower.contains("telecom") ||
            lower.contains("incallui") ||
            lower.contains("emergency") ||
            lower.contains("inputmethod") ||
            lower.contains("keyguard") ||
            lower.contains("permissioncontroller") ||
            lower.contains("packageinstaller") ||
            lower.contains("biometric") ||
            lower.contains("autofill") ||
            lower.contains("credential") ||
            lower.contains("accessibility")
    }

    /**
     * Distinguishes passive thin screen-edge chrome (non-focused StatusBar / nav bar /
     * hidden gesture strip) from active interactive system panels (NotificationShade,
     * Quick Settings, Volume/Power dialogs, Accessibility Menu, Floating Accessibility
     * Button, OEM Edge Panels/Smart Sidebars, BiometricPrompt, Screenshot preview).
     */
    internal fun isBlockingSystemWindow(
        w: LiveWindowInfo,
        scrW: Int,
        scrH: Int,
        scrArea: Long,
    ): Boolean {
        if (w.isFocused || w.isActive || w.isAccessibilityFocused) return true
        if (NeverBlockCatalog.isSensitiveSystemWindowTitle(w.title)) return true

        val lowerPkg = w.packageId.lowercase(Locale.US)
        // Explicit sidebar / floating panel packages are ALWAYS blocking even when non-focused!
        if (lowerPkg.contains("upslide") ||
            lowerPkg.contains("cocktailbar") ||
            lowerPkg.contains("smartsidebar") ||
            lowerPkg.contains("floatassistant") ||
            lowerPkg.contains("floatingball") ||
            lowerPkg.contains("gamecube") ||
            lowerPkg.contains("gametools") ||
            lowerPkg.contains("accessibilitymenu") ||
            lowerPkg.contains("accessibilityenhance") ||
            lowerPkg.contains("credential") ||
            lowerPkg.contains("permissioncontroller") ||
            lowerPkg.contains("packageinstaller")
        ) {
            return true
        }

        // Ignore completely zero-sized invisible/placeholder windows only when non-focused & generic.
        if (w.width <= 0 || w.height <= 0) return false

        // Thin passive edge bars anchored at top (StatusBar) or bottom (NavigationBar / gesture pill)
        // or narrow horizontal edge strips (<= 48px) do not block enforcement on their own.
        val isTopStatusBarBand = w.top <= 4 && w.height <= (scrH * 0.08).toInt().coerceAtLeast(120) &&
            w.width >= (scrW * 0.5).toInt()
        val isBottomNavBand = w.bottom >= scrH - 4 &&
            w.height <= (scrH * 0.09).toInt().coerceAtLeast(140) &&
            w.width >= (scrW * 0.5).toInt()
        val isNarrowEdgeHandle = min(w.width, w.height) <= 48

        if (isTopStatusBarBand || isBottomNavBand || isNarrowEdgeHandle) {
            return false
        }

        // Any larger floating dialog, volume slider, accessibility menu/FAB, or modal panel blocks overlay!
        return w.area > 0L && (w.area * 100L >= scrArea * 2L || w.width >= 100 && w.height >= 100)
    }

    /**
     * Intersects [targetBounds] with the safe usable screen region (display minus
     * system bars, display cutouts, system gesture zones, and active IME if covering)
     * so overlays never obscure status/nav bars, edge gestures, or floating a11y buttons.
     */
    fun clampBoundsToSafeArea(
        targetBounds: WindowBounds?,
        screenBounds: WindowBounds,
        insets: SafeInsets,
        imeTopPx: Int? = null,
    ): WindowBounds? {
        val safeLeft = screenBounds.left + max(0, insets.left)
        val safeTop = screenBounds.top + max(0, insets.top)
        val safeRight = screenBounds.right - max(0, insets.right)
        var safeBottom = screenBounds.bottom - max(0, insets.bottom)
        if (imeTopPx != null && imeTopPx > safeTop && imeTopPx < safeBottom) {
            safeBottom = imeTopPx
        }
        if (safeRight <= safeLeft + 80 || safeBottom <= safeTop + 80) {
            return null
        }

        val raw = targetBounds ?: screenBounds
        val clampedLeft = max(raw.left, safeLeft)
        val clampedTop = max(raw.top, safeTop)
        val clampedRight = min(raw.right, safeRight)
        val clampedBottom = min(raw.bottom, safeBottom)
        if (clampedRight <= clampedLeft + 80 || clampedBottom <= clampedTop + 80) {
            return null
        }
        return WindowBounds(
            left = clampedLeft,
            top = clampedTop,
            right = clampedRight,
            bottom = clampedBottom,
        )
    }
}
