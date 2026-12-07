package com.attentionlens.attention_lens

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertTrue
import org.junit.Test

class SystemWindowSafetyGateTest {

    private val selfPkg = "com.attentionlens.attention_lens"
    private val today = "2026-12-08"
    private val screen = WindowBounds(0, 0, 1080, 2400)
    private val safeInsets = SafeInsets(left = 36, top = 84, right = 36, bottom = 128)

    private fun appWin(
        pkg: String,
        l: Int = 0,
        t: Int = 0,
        r: Int = 1080,
        b: Int = 2400,
        layer: Int = 1,
        focused: Boolean = true,
        active: Boolean = true,
        title: String = "",
        pip: Boolean = false,
    ) = LiveWindowInfo(
        packageId = pkg,
        left = l,
        top = t,
        right = r,
        bottom = b,
        type = LiveWindowInfo.TYPE_APPLICATION,
        layer = layer,
        isActive = active,
        isFocused = focused,
        inPictureInPictureMode = pip,
        title = title,
    )

    private fun sysWin(
        pkg: String = "com.android.systemui",
        title: String = "",
        l: Int = 0,
        t: Int = 0,
        r: Int = 1080,
        b: Int = 2400,
        type: Int = LiveWindowInfo.TYPE_SYSTEM,
        layer: Int = 50,
        focused: Boolean = false,
        active: Boolean = false,
    ) = LiveWindowInfo(
        packageId = pkg,
        left = l,
        top = t,
        right = r,
        bottom = b,
        type = type,
        layer = layer,
        isActive = active,
        isFocused = focused,
        title = title,
    )

    private fun overdrawnSnapshot(
        extraPkgMap: Map<String, String> = emptyMap(),
        budgets: Map<String, Int> = mapOf("social" to 0, "entertainment" to 0, "utility" to 10),
        spent: Map<String, Int> = mapOf("social" to 25, "entertainment" to 25, "utility" to 20),
    ) = EnforcementSnapshot(
        date = today,
        updatedAtMs = 1_000_000L,
        effectiveBudgetSource = "committed",
        budgetsMinutes = budgets,
        syncedSpentMinutes = spent,
        packageCategories = mapOf(
            "com.instagram.android" to "social",
            "com.android.chrome" to "entertainment",
            "com.google.android.youtube" to "entertainment",
        ) + extraPkgMap,
        exemptPackages = emptySet(),
        pauseUntilMs = 0L,
        pausesUsedToday = 0,
        suggestionByCategory = mapOf("social" to "Switch to Focus"),
        unfinishedGoals = mapOf("deep_work" to 40, "learning" to 25),
    )

    private fun assertGateBlocksOverlay(
        label: String,
        windows: List<LiveWindowInfo>,
        signals: RuntimeSafetySignals = RuntimeSafetySignals(),
        nowMs: Long = 10_000L,
        screenInteractive: Boolean = true,
        isKeyguardLocked: Boolean = false,
        sensitiveField: Boolean = false,
        browserSurface: String? = null,
    ) {
        val engine = OverdrawnDecisionEngine(selfPkg)
        val res = engine.evaluateLiveWindows(
            liveWindows = windows,
            snapshot = overdrawnSnapshot(),
            todayDate = today,
            nowMs = nowMs,
            screenInteractive = screenInteractive,
            isKeyguardLocked = isKeyguardLocked,
            safetySignals = signals,
            browserSurfaceTextForPkg = { browserSurface },
            isSensitiveTextFocused = sensitiveField,
            screenBounds = screen,
            safeInsets = safeInsets,
        )
        assertTrue("Expected dismissal for [$label], got blocked=${res.blockedTargets}", res.dismissAll)
        assertTrue("Expected 0 blocked targets for [$label]", res.blockedTargets.isEmpty())
    }

    // ── Cases 1..16: System windows, Accessibility UI, Settings, Auth & OEM Sidebars ─

    @Test fun case01_notificationShadeSuppressesOverlay() =
        assertGateBlocksOverlay(
            "NotificationShade",
            listOf(appWin("com.instagram.android"), sysWin(title = "NotificationShade", active = true)),
        )

    @Test fun case02_quickSettingsFocusedSuppressesOverlay() =
        assertGateBlocksOverlay(
            "QuickSettings",
            listOf(appWin("com.instagram.android"), sysWin(title = "Quick Settings", focused = true)),
        )

    @Test fun case03_floatingAccessibilityOverlayOfOtherServiceSuppresses() =
        assertGateBlocksOverlay(
            "OtherAccessibilityOverlay",
            listOf(
                appWin("com.instagram.android"),
                sysWin(
                    pkg = "com.android.systemui.accessibility.accessibilitymenu",
                    type = LiveWindowInfo.TYPE_ACCESSIBILITY_OVERLAY,
                    l = 900, t = 1100, r = 1040, b = 1240,
                ),
            ),
        )

    @Test fun case04_accessibilityShortcutDialogSuppressesOverlay() =
        assertGateBlocksOverlay(
            "AccessibilityShortcut",
            listOf(
                appWin("com.instagram.android"),
                sysWin(pkg = "com.android.systemui", title = "Accessibility shortcut", l = 100, t = 600, r = 980, b = 1800),
            ),
        )

    @Test fun case05_magnificationOverlaySuppressesOverlay() =
        assertGateBlocksOverlay(
            "MagnificationOverlay",
            listOf(
                appWin("com.instagram.android"),
                sysWin(pkg = "android", type = LiveWindowInfo.TYPE_MAGNIFICATION_OVERLAY),
            ),
        )

    @Test fun case06_androidSettingsAndOemSettingsSuppressOverlay() {
        assertGateBlocksOverlay("com.android.settings", listOf(appWin("com.android.settings")))
        assertGateBlocksOverlay("com.android.settings.intelligence", listOf(appWin("com.android.settings.intelligence")))
        assertGateBlocksOverlay("com.vivo.accessibilityenhance", listOf(appWin("com.vivo.accessibilityenhance")))
    }

    @Test fun case07_permissionControllerSuppressesOverlay() {
        assertGateBlocksOverlay("google perm", listOf(appWin("com.google.android.permissioncontroller")))
        assertGateBlocksOverlay("aosp perm", listOf(appWin("com.android.permissioncontroller")))
    }

    @Test fun case08_packageInstallerSuppressesOverlay() =
        assertGateBlocksOverlay(
            "PackageInstaller",
            listOf(appWin("com.instagram.android", focused = false), appWin("com.google.android.packageinstaller", layer = 10, focused = true)),
        )

    @Test fun case09_googleSignInOneTapCredentialManagerSuppressesOverlay() {
        assertGateBlocksOverlay("CredentialManager", listOf(appWin("com.android.credentialmanager")))
        assertGateBlocksOverlay("GMS", listOf(appWin("com.google.android.gms")))
        assertGateBlocksOverlay(
            "OneTapSheet",
            listOf(
                appWin("com.instagram.android", focused = false),
                appWin("com.google.android.gms", title = "Choose an account", l = 40, t = 900, r = 1040, b = 1900, layer = 10, focused = true),
            ),
        )
    }

    @Test fun case10_playStoreAndAuthAppsSuppressOverlay() {
        assertGateBlocksOverlay("PlayStore", listOf(appWin("com.android.vending")))
        assertGateBlocksOverlay("Authenticator", listOf(appWin("com.google.android.apps.authenticator2")))
        assertGateBlocksOverlay("DigiLocker", listOf(appWin("com.digilocker.android")))
    }

    @Test fun case11_samsungEdgePanelSuppressesOverlay() =
        assertGateBlocksOverlay(
            "SamsungCocktailBar",
            listOf(
                appWin("com.instagram.android"),
                sysWin(pkg = "com.samsung.android.app.cocktailbarservice", l = 780, t = 300, r = 1080, b = 1700),
            ),
        )

    @Test fun case12_xiaomiMiuiSidebarSuppressesOverlay() =
        assertGateBlocksOverlay(
            "XiaomiSecuritySidebar",
            listOf(
                appWin("com.instagram.android"),
                sysWin(pkg = "com.miui.securitycenter", title = "Smart Sidebar", l = 0, t = 400, r = 320, b = 1600),
            ),
        )

    @Test fun case13_colorOsAndOplusSidebarSuppressOverlay() {
        assertGateBlocksOverlay(
            "ColorOsSidebar",
            listOf(appWin("com.instagram.android"), sysWin(pkg = "com.coloros.smartsidebar", l = 800, t = 300, r = 1080, b = 1500)),
        )
        assertGateBlocksOverlay(
            "OplusSidebar",
            listOf(appWin("com.instagram.android"), sysWin(pkg = "com.oplus.smartsidebar", l = 800, t = 300, r = 1080, b = 1500)),
        )
        assertGateBlocksOverlay(
            "OplusGames",
            listOf(appWin("com.instagram.android"), sysWin(pkg = "com.oplus.games", l = 0, t = 200, r = 400, b = 1000)),
        )
    }

    @Test fun case14_vivoUpslideAndFloatingBallSuppressOverlay() {
        assertGateBlocksOverlay(
            "VivoUpSlide",
            listOf(
                appWin("com.instagram.android"),
                sysWin(pkg = "com.vivo.upslide", title = "SideSlideDisplayPanel", l = 0, t = 0, r = 1080, b = 2400),
            ),
        )
        assertGateBlocksOverlay(
            "VivoFloatingBall",
            listOf(appWin("com.instagram.android"), sysWin(pkg = "com.vivo.floatingball", l = 960, t = 800, r = 1060, b = 900)),
        )
        assertGateBlocksOverlay(
            "VivoGameCube",
            listOf(appWin("com.instagram.android"), sysWin(pkg = "com.vivo.gamecube", l = 0, t = 100, r = 420, b = 900)),
        )
    }

    @Test fun case15_motorolaSidebarAndNothingLauncherSuppressOverlay() {
        assertGateBlocksOverlay(
            "MotoSidebar",
            listOf(appWin("com.instagram.android"), sysWin(pkg = "com.motorola.sidebar", l = 760, t = 300, r = 1080, b = 1500)),
        )
        assertGateBlocksOverlay("NothingLauncher", listOf(appWin("com.nothing.launcher")))
    }

    @Test fun case16_volumePowerBiometricScreenshotPanelsSuppressOverlay() {
        assertGateBlocksOverlay("Volume", listOf(appWin("com.instagram.android"), sysWin(title = "VolumeDialog", l = 900, t = 400, r = 1040, b = 1100)))
        assertGateBlocksOverlay("Power", listOf(appWin("com.instagram.android"), sysWin(title = "GlobalActions", l = 200, t = 500, r = 880, b = 1900)))
        assertGateBlocksOverlay("Biometric", listOf(appWin("com.instagram.android"), sysWin(title = "Biometric prompt", l = 40, t = 1300, r = 1040, b = 2300)))
        assertGateBlocksOverlay("Screenshot", listOf(appWin("com.instagram.android"), sysWin(title = "Screenshot preview", l = 40, t = 1700, r = 420, b = 2250)))
    }

    // ── Cases 17..26: Chrome passive tolerance, IME, self, OAuth, auth domains, unknown apps ──

    @Test fun case17_passiveEdgeStatusBarAndNavBarAllowSafeBoundedBlocking() {
        val engine = OverdrawnDecisionEngine(selfPkg)
        val windows = listOf(
            appWin("com.instagram.android"),
            sysWin(pkg = "com.android.systemui", title = "StatusBar", l = 0, t = 0, r = 1080, b = 84, focused = false, active = false),
            sysWin(pkg = "com.android.systemui", title = "NavigationBar", l = 0, t = 2272, r = 1080, b = 2400, focused = false, active = false),
        )
        val res = engine.evaluateLiveWindows(
            liveWindows = windows,
            snapshot = overdrawnSnapshot(),
            todayDate = today,
            nowMs = 10_000L,
            screenInteractive = true,
            isKeyguardLocked = false,
            screenBounds = screen,
            safeInsets = safeInsets,
        )
        assertFalse(res.dismissAll)
        assertEquals(1, res.blockedTargets.size)
        // Overlay is clamped strictly inside system bars + side gesture margins!
        assertEquals(WindowBounds(36, 84, 1044, 2272), res.blockedTargets.first().windowBounds)
    }

    @Test fun case18_focusedImeSuppressesAndPassiveImeTrimsBottom() {
        assertGateBlocksOverlay(
            "FocusedIME",
            listOf(
                appWin("com.instagram.android"),
                sysWin(pkg = "com.google.android.inputmethod.latin", type = LiveWindowInfo.TYPE_INPUT_METHOD, l = 0, t = 1500, r = 1080, b = 2400, focused = true),
            ),
        )

        val engine = OverdrawnDecisionEngine(selfPkg)
        val passiveImeWindows = listOf(
            appWin("com.instagram.android"),
            sysWin(pkg = "com.google.android.inputmethod.latin", type = LiveWindowInfo.TYPE_INPUT_METHOD, l = 0, t = 1500, r = 1080, b = 2400, focused = false, active = false),
        )
        val res = engine.evaluateLiveWindows(
            liveWindows = passiveImeWindows,
            snapshot = overdrawnSnapshot(),
            todayDate = today,
            nowMs = 10_000L,
            screenInteractive = true,
            isKeyguardLocked = false,
            screenBounds = screen,
            safeInsets = safeInsets,
            imeTopPx = 1500,
        )
        assertFalse(res.dismissAll)
        assertEquals(WindowBounds(36, 84, 1044, 1500), res.blockedTargets.first().windowBounds)
    }

    @Test fun case19_ownAccessibilityOverlayDoesNotSelfSuppress_OwnActivityDoes() {
        val engine = OverdrawnDecisionEngine(selfPkg)
        val resWithOwnOverlay = engine.evaluateLiveWindows(
            liveWindows = listOf(
                appWin("com.instagram.android"),
                sysWin(pkg = selfPkg, type = LiveWindowInfo.TYPE_ACCESSIBILITY_OVERLAY, l = 36, t = 84, r = 1044, b = 2272),
            ),
            snapshot = overdrawnSnapshot(),
            todayDate = today,
            nowMs = 10_000L,
            screenInteractive = true,
            isKeyguardLocked = false,
            screenBounds = screen,
            safeInsets = safeInsets,
        )
        assertFalse(resWithOwnOverlay.dismissAll)

        // Own TYPE_APPLICATION fullscreen/focused suppresses all overlays!
        assertGateBlocksOverlay(
            "SelfAppFocused",
            listOf(appWin(selfPkg, focused = true, active = true)),
        )
    }

    @Test fun case20_splitScreenOwnAppNeverCoveredWhileOverdrawnPaneBounded() {
        val engine = OverdrawnDecisionEngine(selfPkg)
        val res = engine.evaluateLiveWindows(
            liveWindows = listOf(
                appWin(selfPkg, l = 0, t = 0, r = 1080, b = 1150, focused = false, active = false),
                appWin("com.instagram.android", l = 0, t = 1200, r = 1080, b = 2400, focused = true, active = true),
            ),
            snapshot = overdrawnSnapshot(),
            todayDate = today,
            nowMs = 10_000L,
            screenInteractive = true,
            isKeyguardLocked = false,
            screenBounds = screen,
            safeInsets = safeInsets,
        )
        assertFalse(res.dismissAll)
        assertEquals(1, res.blockedTargets.size)
        assertEquals("com.instagram.android", res.blockedTargets.first().packageId)
        assertEquals(WindowBounds(36, 1200, 1044, 2272), res.blockedTargets.first().windowBounds)
    }

    @Test fun case21_selfOAuthGraceProtectsCustomTabsAndGoogleSignIn() =
        assertGateBlocksOverlay(
            "SelfOAuthGrace",
            listOf(appWin("com.android.chrome")),
            signals = RuntimeSafetySignals(selfOAuthGraceUntilMs = 14_000L),
            nowMs = 12_000L,
        )

    @Test fun case22_browserAuthAndPaymentUrlsSuppressOverlay() {
        assertGateBlocksOverlay("GoogleAccounts", listOf(appWin("com.android.chrome")), browserSurface = "accounts.google.com/o/oauth2/auth Sign in")
        assertGateBlocksOverlay("RazorpayCheckout", listOf(appWin("com.android.chrome")), browserSurface = "api.razorpay.com UPI Checkout")
        assertGateBlocksOverlay("DigiLockerWeb", listOf(appWin("com.android.chrome")), browserSurface = "meripehchaan.gov.in Sign In")
        assertGateBlocksOverlay("NetBanking3DS", listOf(appWin("com.android.chrome")), browserSurface = "hdfcbank.com 3ds OTP")
    }

    @Test fun case23_browserNormalEntertainmentStillBlocksInBoundedFrame() {
        val engine = OverdrawnDecisionEngine(selfPkg)
        val res = engine.evaluateLiveWindows(
            liveWindows = listOf(appWin("com.android.chrome")),
            snapshot = overdrawnSnapshot(),
            todayDate = today,
            nowMs = 10_000L,
            screenInteractive = true,
            isKeyguardLocked = false,
            contentCategoryResolver = { "entertainment" },
            browserSurfaceTextForPkg = { "twitch.tv gaming stream" },
            screenBounds = screen,
            safeInsets = safeInsets,
        )
        assertFalse(res.dismissAll)
        assertEquals("com.android.chrome", res.blockedTargets.first().packageId)
        assertFalse(res.blockedTargets.first().isSplitOrPartial)
        assertEquals(WindowBounds(36, 84, 1044, 2272), res.blockedTargets.first().windowBounds)
    }

    @Test fun case24_sensitivePasswordOrOtpFieldFocusedSuppressesOverlay() =
        assertGateBlocksOverlay(
            "PasswordFieldFocused",
            listOf(appWin("com.instagram.android")),
            sensitiveField = true,
        )

    @Test fun case25_unknownUncategorizedPackageNeverFallsBackToUtilityOverlay() =
        assertGateBlocksOverlay(
            "UnknownVendorPackage",
            listOf(appWin("com.unknown.oem.diagnostics.widget")),
        )

    @Test fun case26_explicitlyMappedCustomPackageBlocksWhenOverdrawn() {
        val engine = OverdrawnDecisionEngine(selfPkg)
        val res = engine.evaluateLiveWindows(
            liveWindows = listOf(appWin("com.custom.errand")),
            snapshot = overdrawnSnapshot(extraPkgMap = mapOf("com.custom.errand" to "utility")),
            todayDate = today,
            nowMs = 10_000L,
            screenInteractive = true,
            isKeyguardLocked = false,
            screenBounds = screen,
            safeInsets = safeInsets,
        )
        assertFalse(res.dismissAll)
        assertEquals("utility", res.blockedTargets.first().categoryId)
    }

    // ── Cases 27..42: Runtime signals, Financial/UPI isolation, Payment mode & Bounds ──

    @Test fun case27_platformSignedPackageSuppressesOverlay() =
        assertGateBlocksOverlay(
            "PlatformSignedVendorPkg",
            listOf(appWin("com.vendor.proprietary.systemdialog")),
            signals = RuntimeSafetySignals(platformSignedPackages = setOf("com.vendor.proprietary.systemdialog")),
        )

    @Test fun case28_dynamicRoleHoldersSuppressOverlay() {
        assertGateBlocksOverlay(
            "RoleDialer",
            listOf(appWin("com.oem.custom.dialer")),
            signals = RuntimeSafetySignals(roleExemptPackages = setOf("com.oem.custom.dialer")),
        )
        assertGateBlocksOverlay(
            "DynamicLauncher",
            listOf(appWin("com.oem.custom.launcher")),
            signals = RuntimeSafetySignals(dynamicLauncherPackage = "com.oem.custom.launcher"),
        )
    }

    @Test fun case29_installedAccessibilityServicePackageSuppressesOverlay() =
        assertGateBlocksOverlay(
            "InstalledA11yService",
            listOf(appWin("com.accessibility.tool.helper")),
            signals = RuntimeSafetySignals(accessibilityServicePackages = setOf("com.accessibility.tool.helper")),
        )

    @Test fun case30_screenOffKeyguardAndEmptyWindowsDismissAll() {
        assertGateBlocksOverlay("ScreenOff", listOf(appWin("com.instagram.android")), screenInteractive = false)
        assertGateBlocksOverlay("Keyguard", listOf(appWin("com.instagram.android")), isKeyguardLocked = true)
        assertGateBlocksOverlay("EmptyWindows", emptyList())
    }

    @Test fun case31_focusedSplitDividerSuppressesOverlay() =
        assertGateBlocksOverlay(
            "FocusedSplitDivider",
            listOf(
                appWin("com.instagram.android", 0, 0, 1080, 1180),
                sysWin(type = LiveWindowInfo.TYPE_SPLIT_SCREEN_DIVIDER, l = 0, t = 1180, r = 1080, b = 1220, focused = true),
            ),
        )

    @Test fun case32_highLayerProtectedWindowAboveOverdrawnAppSuppressesOverlay() =
        assertGateBlocksOverlay(
            "DialogAboveInstagram",
            listOf(
                appWin("com.instagram.android", layer = 1, focused = false),
                appWin("com.android.credentialmanager", l = 60, t = 1200, r = 1020, b = 2200, layer = 8, focused = true),
            ),
        )

    @Test fun case33_allVerifiedFinancialAndUpiCatalogAppsNeverBlocked() {
        val verifiedFinancial = listOf(
            "in.org.npci.upiapp",
            "com.google.android.apps.nbu.paisa.user",
            "com.phonepe.app",
            "net.one97.paytm",
            "com.dreamplug.androidapp",
            "com.sbi.lotusintouch",
            "com.snapwork.hdfc",
            "com.csam.icici.bank.imobile",
            "com.axis.mobile",
            "com.boi.ua.android",
            "com.google.android.apps.walletnfcrel",
            "com.google.android.apps.authenticator2",
        )
        for (pkg in verifiedFinancial) {
            assertGateBlocksOverlay(
                "Financial_$pkg",
                listOf(appWin(pkg)),
            )
        }
        // Runtime discovered UPI/NFC HCE handler even if unlisted in static JSON
        assertGateBlocksOverlay(
            "RuntimeUpiHandler",
            listOf(appWin("com.regional.ruralbank.custom")),
            signals = RuntimeSafetySignals(financialPackages = setOf("com.regional.ruralbank.custom")),
        )
    }

    @Test fun case34_tenSecondFinancialCooldownSuppressesAndResumesCleanly() {
        val signals = RuntimeSafetySignals(
            financialCooldownUntilMs = 20_000L,
            lastFinancialPackage = "com.phonepe.app",
        )
        // Inside 10s tail -> Instagram STILL safe / suppressed!
        assertGateBlocksOverlay("Inside10sCooldown", listOf(appWin("com.instagram.android")), signals = signals, nowMs = 19_999L)

        // Exactly at +10s expiry -> Instagram blocks again normally!
        val engine = OverdrawnDecisionEngine(selfPkg)
        val after = engine.evaluateLiveWindows(
            liveWindows = listOf(appWin("com.instagram.android")),
            snapshot = overdrawnSnapshot(),
            todayDate = today,
            nowMs = 20_000L,
            screenInteractive = true,
            isKeyguardLocked = false,
            safetySignals = signals,
            screenBounds = screen,
            safeInsets = safeInsets,
        )
        assertFalse(after.dismissAll)
        assertEquals("com.instagram.android", after.blockedTargets.first().packageId)
    }

    @Test fun case35_paymentModeSuppressesAllOverlaysUntilDisabledOrExpired() {
        // Active timed Payment mode suppresses overlay
        assertGateBlocksOverlay(
            "TimedPaymentMode",
            listOf(appWin("com.instagram.android")),
            signals = RuntimeSafetySignals(
                protectionMode = ProtectionMode.PAYMENT_SAFE,
                paymentModeUntilMs = 950_000L,
            ),
            nowMs = 900_000L,
        )
        // Indefinite manual Payment mode suppresses overlay
        assertGateBlocksOverlay(
            "ManualPaymentMode",
            listOf(appWin("com.instagram.android")),
            signals = RuntimeSafetySignals(
                protectionMode = ProtectionMode.PAYMENT_SAFE,
                paymentModeUntilMs = 0L,
            ),
            nowMs = 900_000L,
        )
        // Expired Payment mode allows enforcement resume
        val engine = OverdrawnDecisionEngine(selfPkg)
        val expiredRes = engine.evaluateLiveWindows(
            liveWindows = listOf(appWin("com.instagram.android")),
            snapshot = overdrawnSnapshot(),
            todayDate = today,
            nowMs = 950_000L,
            screenInteractive = true,
            isKeyguardLocked = false,
            safetySignals = RuntimeSafetySignals(
                protectionMode = ProtectionMode.PAYMENT_SAFE,
                paymentModeUntilMs = 950_000L,
            ),
            screenBounds = screen,
            safeInsets = safeInsets,
        )
        assertFalse(expiredRes.dismissAll)
    }

    @Test fun case36_paymentModeDailyQuotaAndDurationCaps() {
        for (used in 0 until 6) {
            assertTrue("Expected payment mode allowed at used=$used", PaymentModePolicy.canActivatePaymentMode(used))
        }
        assertFalse(PaymentModePolicy.canActivatePaymentMode(6))
        assertFalse(PaymentModePolicy.canActivatePaymentMode(7))

        assertEquals(15, PaymentModePolicy.clampDurationMinutes(30))
        assertEquals(15, PaymentModePolicy.clampDurationMinutes(15))
        assertEquals(5, PaymentModePolicy.clampDurationMinutes(5))
        assertEquals(null, PaymentModePolicy.clampDurationMinutes(null))
        assertEquals(null, PaymentModePolicy.clampDurationMinutes(0))
    }

    @Test fun case37_singleOverlayCoordinatorMutualExclusionAndFlickerDebounce() {
        SingleOverlayCoordinator.dismissAll("reset")
        assertTrue(SingleOverlayCoordinator.claimOwnership(SingleOverlayCoordinator.Owner.ACCESSIBILITY, "com.instagram.android", 10_000L))
        // Fallback monitor CANNOT claim while Accessibility owns screen
        assertFalse(SingleOverlayCoordinator.claimOwnership(SingleOverlayCoordinator.Owner.MONITOR_FALLBACK, "com.instagram.android", 10_050L))

        // Immediate same-package re-attach within 350ms is debounced to prevent flicker
        SingleOverlayCoordinator.noteDismissed(SingleOverlayCoordinator.Owner.ACCESSIBILITY, "com.instagram.android", 10_100L)
        assertFalse(SingleOverlayCoordinator.claimOwnership(SingleOverlayCoordinator.Owner.ACCESSIBILITY, "com.instagram.android", 10_200L))
        // After >= 350ms passes OR package changes, claim succeeds cleanly
        assertTrue(SingleOverlayCoordinator.claimOwnership(SingleOverlayCoordinator.Owner.ACCESSIBILITY, "com.instagram.android", 10_500L))
    }

    @Test fun case38_clampBoundsToSafeAreaAlwaysExcludesSystemBarsAndGestureEdges() {
        val clamped = SystemWindowSafetyGate.clampBoundsToSafeArea(
            targetBounds = WindowBounds(0, 0, 1080, 2400),
            screenBounds = WindowBounds(0, 0, 1080, 2400),
            insets = SafeInsets(left = 42, top = 96, right = 42, bottom = 144),
        )
        assertNotNull(clamped)
        assertEquals(WindowBounds(42, 96, 1038, 2256), clamped)
    }

    @Test fun case39_catalogJsonParsingAddsPackagesSafely() {
        NeverBlockCatalog.loadFromJson(
            """{"exactPackages":["com.example.custom.sidebar"],"packagePrefixes":["com.example.sys."],"systemWindowTitleMarkers":["customoverlay"],"browserAuthAndPaymentHostMarkers":["custompay.example"]}"""
        )
        assertTrue(NeverBlockCatalog.isNeverBlockPackage("com.example.custom.sidebar"))
        assertTrue(NeverBlockCatalog.isNeverBlockPackage("com.example.sys.dialog"))
        assertTrue(NeverBlockCatalog.isSensitiveSystemWindowTitle("My CustomOverlay Panel"))
        assertTrue(NeverBlockCatalog.isBrowserAuthOrPaymentSurface("pay.custompay.example/checkout"))

        FinancialAppsCatalog.loadFromJson(
            """{"packages":[{"id":"com.example.newbank","name":"NewBank","kind":"bank"}],"packageKeywordHints":["newbankhint"]}"""
        )
        assertTrue(FinancialAppsCatalog.isFinancialPackage("com.example.newbank"))
        assertTrue(FinancialAppsCatalog.isFinancialPackage("com.test.newbankhint.app"))
    }

    @Test fun case40_overlayNeverAttachesToBlockedSystemAppsEvenIfSnapshotCategoriesPoisoned() {
        // Even if someone poisoned packageCategories with com.android.settings -> social, gate still blocks!
        val poisonedSnap = overdrawnSnapshot(extraPkgMap = mapOf("com.android.settings" to "social"))
        val engine = OverdrawnDecisionEngine(selfPkg)
        val res = engine.evaluateLiveWindows(
            liveWindows = listOf(appWin("com.android.settings")),
            snapshot = poisonedSnap,
            todayDate = today,
            nowMs = 10_000L,
            screenInteractive = true,
            isKeyguardLocked = false,
            screenBounds = screen,
            safeInsets = safeInsets,
        )
        assertTrue(res.dismissAll)
        assertTrue(res.blockedTargets.isEmpty())
    }
}
