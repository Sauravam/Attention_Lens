package com.attentionlens.attention_lens

import android.app.PendingIntent
import android.content.Intent
import android.os.Build
import android.provider.Settings
import android.service.quicksettings.Tile
import android.service.quicksettings.TileService

/**
 * Android Quick Settings tile (`API 24+`) to toggle 15-minute Payment mode
 * (immediately pauses overlays & disables Accessibility Guard cleanly) or resume
 * full protection back.
 */
class AttentionProtectionTileService : TileService() {

    override fun onStartListening() {
        super.onStartListening()
        syncTileUi()
    }

    override fun onClick() {
        super.onClick()
        val now = System.currentTimeMillis()
        val status = PaymentModeManager.getStatus(this, now)

        if (status.isPaymentModeActive) {
            val restored = PaymentModeManager.disablePaymentMode(this, source = "qs_tile")
            syncTileUi()
            if (restored.protectionMode == ProtectionMode.FULL &&
                !AttentionAccessibilityService.isServiceEnabled(this)
            ) {
                openIntentSafely(Intent(Settings.ACTION_ACCESSIBILITY_SETTINGS))
            }
        } else if (!status.capped) {
            PaymentModeManager.enablePaymentMode(
                context = this,
                durationMinutes = PaymentModePolicy.DEFAULT_DURATION_MINUTES,
                source = "qs_tile",
            )
            syncTileUi()
        } else {
            // Quota (6/day) reached -> open permissions/troubleshooter screen in app.
            syncTileUi()
            openIntentSafely(
                Intent(this, MainActivity::class.java).apply {
                    putExtra("deep_link_route", "/settings/permissions-protection")
                }
            )
        }
    }

    private fun syncTileUi() {
        val tile = qsTile ?: return
        val status = PaymentModeManager.getStatus(this)
        if (status.isPaymentModeActive) {
            tile.state = Tile.STATE_ACTIVE
            tile.label = "Payment Mode ON"
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                tile.subtitle = "15m safe pay • Tap to resume"
            }
        } else {
            tile.state = Tile.STATE_INACTIVE
            tile.label = "Payment Mode"
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                tile.subtitle = if (status.capped) {
                    "6/6 used today"
                } else {
                    "Tap for 15m safe pay"
                }
            }
        }
        tile.updateTile()
    }

    private fun openIntentSafely(intent: Intent) {
        val launchIntent = intent.apply {
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP
        }
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
                val pi = PendingIntent.getActivity(
                    this,
                    9905,
                    launchIntent,
                    PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
                )
                startActivityAndCollapse(pi)
            } else {
                @Suppress("DEPRECATION")
                startActivityAndCollapse(launchIntent)
            }
        } catch (_: Exception) {}
    }
}
