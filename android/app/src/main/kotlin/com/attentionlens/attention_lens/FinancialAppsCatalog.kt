package com.attentionlens.attention_lens

import android.content.Context
import org.json.JSONObject
import java.util.Locale

/**
 * Curated + runtime financial/UPI/wallet exemption catalog shared by
 * [SystemWindowSafetyGate], [OverdrawnDecisionEngine], and [AttentionAccessibilityService].
 */
object FinancialAppsCatalog {

    val defaultPackages: Set<String> = setOf(
        "in.org.npci.upiapp",
        "com.google.android.apps.nbu.paisa.user",
        "com.phonepe.app",
        "com.phonepe.app.business",
        "net.one97.paytm",
        "com.paytm.business",
        "com.dreamplug.androidapp",
        "com.mobikwik_new",
        "com.freecharge.android",
        "com.google.android.apps.walletnfcrel",
        "com.sbi.lotusintouch",
        "com.sbi.SBIFreedomPlus",
        "com.sbicard.mobile",
        "com.snapwork.hdfc",
        "com.hdfcbank.payzapp",
        "com.csam.icici.bank.imobile",
        "com.axis.mobile",
        "com.msf.kotak.mobile",
        "com.kotak811mobilebankingapp.instantsavingsupiscanandpayrecharge",
        "com.kotak.neo",
        "com.boi.ua.android",
        "com.bankofbaroda.mconnect",
        "com.canarabank.mobility",
        "com.msf.angelmobile",
        "com.zerodha.kite3",
        "com.groww.android",
        "com.google.android.apps.authenticator2",
        "com.digilocker.android",
        "com.paypal.android.p2pmobile",
    )

    val defaultPackageHints: List<String> = listOf(
        "upi",
        "mobilebanking",
        "netbanking",
        "payzapp",
        "yono",
        "bhim",
        "phonepe",
        "paytm",
        "imobile",
        "hdfc",
        "icici",
        "sbi",
        "kotak",
        "axisbank",
        "canarabank",
        "bankofbaroda",
        "unionbank",
        "indusind",
        "idfcfirst",
    )

    @Volatile
    var knownPackages: Set<String> = defaultPackages
        private set

    @Volatile
    var packageKeywordHints: List<String> = defaultPackageHints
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
                    .open("flutter_assets/assets/financial_apps.json")
                    .bufferedReader()
                    .use { it.readText() }
                loadFromJson(raw)
            } catch (_: Exception) {
                // Keep compiled defaults if running outside Flutter assets.
            }
        }
    }

    internal fun loadFromJson(rawJson: String) {
        val obj = JSONObject(rawJson)
        val pkgs = HashSet<String>(defaultPackages)
        obj.optJSONArray("packages")?.let { arr ->
            for (i in 0 until arr.length()) {
                val item = arr.optJSONObject(i) ?: continue
                val id = item.optString("id", "").trim().lowercase(Locale.US)
                if (id.isNotEmpty()) pkgs.add(id)
            }
        }
        val hints = LinkedHashSet<String>(defaultPackageHints)
        obj.optJSONArray("packageKeywordHints")?.let { arr ->
            for (i in 0 until arr.length()) {
                val h = arr.optString(i, "").trim().lowercase(Locale.US)
                if (h.isNotEmpty()) hints.add(h)
            }
        }
        knownPackages = pkgs
        packageKeywordHints = hints.toList()
    }

    fun isFinancialPackage(
        packageId: String,
        runtimeDiscovered: Set<String> = emptySet(),
    ): Boolean {
        val clean = packageId.trim()
        if (clean.isEmpty()) return false
        val lower = clean.lowercase(Locale.US)
        if (knownPackages.contains(lower)) return true
        if (runtimeDiscovered.any { it.equals(lower, ignoreCase = true) }) return true
        return packageKeywordHints.any { hint ->
            lower.contains(hint)
        }
    }
}
