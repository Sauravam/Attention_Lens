package com.attentionlens.attention_lens

import android.content.Context
import org.json.JSONObject
import java.util.Locale

/**
 * Loads `assets/never_block.json` once into memory (with matching pure-Kotlin
 * defaults for JVM unit tests) so the native gate never blocks OS chrome,
 * Accessibility shortcuts, Settings, Google Sign-In/Credential Manager, IMEs,
 * or OEM sidebars/edge panels.
 */
object NeverBlockCatalog {

    val defaultExactPackages: Set<String> = setOf(
        "android",
        "com.android.systemui",
        "com.android.systemui.accessibility.accessibilitymenu",
        "com.android.systemui.plugin.globalactions.wallet",
        "com.android.settings",
        "com.android.settings.intelligence",
        "com.android.permissioncontroller",
        "com.google.android.permissioncontroller",
        "com.android.packageinstaller",
        "com.google.android.packageinstaller",
        "com.android.credentialmanager",
        "com.android.intentresolver",
        "com.android.documentsui",
        "com.google.android.documentsui",
        "com.android.emergency",
        "com.android.phone",
        "com.android.server.telecom",
        "com.android.incallui",
        "com.google.android.dialer",
        "com.google.android.contacts",
        "com.android.contacts",
        "com.google.android.apps.messaging",
        "com.android.mms",
        "com.google.android.deskclock",
        "com.android.deskclock",
        "com.google.android.calculator",
        "com.android.calculator2",
        "com.android.camera",
        "com.android.camera2",
        "com.google.android.GoogleCamera",
        "com.google.android.apps.maps",
        "com.google.android.inputmethod.latin",
        "com.samsung.android.honeyboard",
        "com.swiftkey.languageprovider",
        "com.touchtype.swiftkey",
        "com.google.android.gms",
        "com.google.android.gsf",
        "com.android.vending",
        "com.google.android.marvin.talkback",
        "com.google.android.accessibility.switchaccess",
        "com.google.android.apps.nexuslauncher",
        "com.google.android.googlequicksearchbox",
        "com.google.android.as",
        "com.android.launcher3",
        "com.sec.android.app.launcher",
        "com.sec.android.app.cocktailbarservice",
        "com.samsung.android.app.cocktailbarservice",
        "com.samsung.accessibility",
        "com.samsung.android.game.gametools",
        "com.miui.securitycenter",
        "com.miui.home",
        "com.miui.accessibility",
        "com.coloros.smartsidebar",
        "com.oplus.smartsidebar",
        "com.coloros.floatassistant",
        "com.oplus.games",
        "com.coloros.gamespaceui",
        "com.android.launcher",
        "com.vivo.upslide",
        "com.vivo.floatingball",
        "com.vivo.smartmultiwindow",
        "com.vivo.gamecube",
        "com.vivo.accessibilityenhance",
        "com.vivo.minscreen",
        "com.vivo.globaldragdrop",
        "com.vivo.safecenter",
        "com.vivo.privacylauncher",
        "com.vivo.simplelauncher",
        "com.bbk.launcher2",
        "com.bbk.SuperPowerSave",
        "com.android.bbk.lockscreen3",
        "com.motorola.sidebar",
        "com.motorola.launcher3",
        "com.nothing.launcher",
        "com.google.android.apps.authenticator2",
        "com.digilocker.android",
    )

    val defaultPackagePrefixes: List<String> = listOf(
        "com.android.systemui",
        "com.android.settings",
        "com.android.permissioncontroller",
        "com.google.android.permissioncontroller",
        "com.android.packageinstaller",
        "com.google.android.packageinstaller",
        "com.android.credentialmanager",
        "com.android.vpndialogs",
        "com.android.wallpaper",
        "com.android.carrier",
        "com.android.stk",
        "com.android.bips",
        "com.android.printspooler",
        "com.google.android.gms",
        "com.samsung.android.biometrics",
        "com.samsung.android.authfw",
        "com.vivo.fingerprint",
        "com.vivo.faceui",
        "com.vivo.upslide",
        "com.vivo.floatingball",
        "com.vivo.accessibility",
        "com.miui.securitycenter",
        "com.coloros.smartsidebar",
        "com.oplus.smartsidebar",
        "com.motorola.sidebar",
    )

    val defaultTitleMarkers: List<String> = listOf(
        "notificationshade",
        "notification shade",
        "quicksettings",
        "quick settings",
        "volumedialog",
        "volume dialog",
        "globalactions",
        "power menu",
        "screenshot",
        "accessibilitymenu",
        "accessibility menu",
        "accessibility button",
        "accessibility shortcut",
        "floating button",
        "edge panel",
        "cocktailbar",
        "smart sidebar",
        "sideslidedisplaypanel",
        "side_dock",
        "game turbo",
        "gametools",
        "gamecube",
        "credential",
        "one tap",
        "choose an account",
        "biometric",
        "fingerprint",
        "face unlock",
        "keyguard",
        "bouncer",
        "assistant",
    )

    val defaultAuthPaymentMarkers: List<String> = listOf(
        "accounts.google.com",
        "accounts.youtube.com",
        "login.microsoftonline.com",
        "login.live.com",
        "appleid.apple.com",
        "github.com/login",
        "auth0.com",
        "okta.com",
        "oauth",
        "sso.",
        "digilocker.gov.in",
        "meripehchaan.gov.in",
        "npci.org.in",
        "upi",
        "razorpay.com",
        "paytm.com",
        "phonepe.com",
        "cashfree.com",
        "billdesk.com",
        "ccavenue.com",
        "payu.in",
        "onlinesbi.sbi",
        "hdfcbank.com",
        "icicibank.com",
        "axisbank.com",
        "kotak.com",
        "3ds",
        "acs.",
    )

    @Volatile
    var exactPackages: Set<String> = defaultExactPackages
        private set

    @Volatile
    var packagePrefixes: List<String> = defaultPackagePrefixes
        private set

    @Volatile
    var systemTitleMarkers: List<String> = defaultTitleMarkers
        private set

    @Volatile
    var browserAuthPaymentMarkers: List<String> = defaultAuthPaymentMarkers
        private set

    @Volatile
    private var loadedFromAssets = false

    fun ensureLoaded(context: Context) {
        if (loadedFromAssets) return
        synchronized(this) {
            if (loadedFromAssets) return
            loadedFromAssets = true
            try {
                val raw = context.assets
                    .open("flutter_assets/assets/never_block.json")
                    .bufferedReader()
                    .use { it.readText() }
                loadFromJson(raw)
            } catch (_: Exception) {
                // Keep compiled defaults if running outside Flutter assets (JVM unit tests).
            }
        }
    }

    internal fun loadFromJson(rawJson: String) {
        val obj = JSONObject(rawJson)
        val exact = HashSet<String>(defaultExactPackages)
        obj.optJSONArray("exactPackages")?.let { arr ->
            for (i in 0 until arr.length()) {
                val s = arr.optString(i, "").trim().lowercase(Locale.US)
                if (s.isNotEmpty()) exact.add(s)
            }
        }
        val prefixes = LinkedHashSet<String>(defaultPackagePrefixes)
        obj.optJSONArray("packagePrefixes")?.let { arr ->
            for (i in 0 until arr.length()) {
                val s = arr.optString(i, "").trim().lowercase(Locale.US)
                if (s.isNotEmpty()) prefixes.add(s)
            }
        }
        val titles = LinkedHashSet<String>(defaultTitleMarkers)
        obj.optJSONArray("systemWindowTitleMarkers")?.let { arr ->
            for (i in 0 until arr.length()) {
                val s = arr.optString(i, "").trim().lowercase(Locale.US)
                if (s.isNotEmpty()) titles.add(s)
            }
        }
        val auth = LinkedHashSet<String>(defaultAuthPaymentMarkers)
        obj.optJSONArray("browserAuthAndPaymentHostMarkers")?.let { arr ->
            for (i in 0 until arr.length()) {
                val s = arr.optString(i, "").trim().lowercase(Locale.US)
                if (s.isNotEmpty()) auth.add(s)
            }
        }
        exactPackages = exact
        packagePrefixes = prefixes.toList()
        systemTitleMarkers = titles.toList()
        browserAuthPaymentMarkers = auth.toList()
    }

    fun isNeverBlockPackage(packageId: String): Boolean {
        val lower = packageId.trim().lowercase(Locale.US)
        if (lower.isEmpty()) return true
        if (exactPackages.contains(lower)) return true
        return packagePrefixes.any { lower.startsWith(it) }
    }

    fun isSensitiveSystemWindowTitle(title: String): Boolean {
        val lower = title.trim().lowercase(Locale.US)
        if (lower.isEmpty()) return false
        return systemTitleMarkers.any { lower.contains(it) }
    }

    fun isBrowserAuthOrPaymentSurface(domainOrText: String?): Boolean {
        val lower = domainOrText?.trim()?.lowercase(Locale.US).orEmpty()
        if (lower.isEmpty()) return false
        return browserAuthPaymentMarkers.any { lower.contains(it) }
    }
}
