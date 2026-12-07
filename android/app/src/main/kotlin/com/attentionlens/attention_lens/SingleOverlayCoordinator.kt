package com.attentionlens.attention_lens

import java.lang.ref.WeakReference

/**
 * Guarantees strictly ONE overlay source (`ACCESSIBILITY` OR `MONITOR_FALLBACK`)
 * can attach windows at any moment, and enforces an anti-flicker dwell window
 * so transient window changes never cause show/hide strobe loops.
 */
object SingleOverlayCoordinator {

    enum class Owner {
        NONE,
        ACCESSIBILITY,
        MONITOR_FALLBACK,
    }

    private const val FLICKER_DEBOUNCE_MS = 350L

    @Volatile
    private var activeOwner: Owner = Owner.NONE

    @Volatile
    private var accessibilityOverlayRef: WeakReference<BlockOverlayManager>? = null

    @Volatile
    private var fallbackOverlayRef: WeakReference<BlockOverlayManager>? = null

    @Volatile
    private var lastDismissAtMs: Long = 0L

    @Volatile
    private var lastDismissedPkg: String? = null

    @Synchronized
    fun register(owner: Owner, manager: BlockOverlayManager) {
        when (owner) {
            Owner.ACCESSIBILITY -> accessibilityOverlayRef = WeakReference(manager)
            Owner.MONITOR_FALLBACK -> fallbackOverlayRef = WeakReference(manager)
            Owner.NONE -> {}
        }
    }

    @Synchronized
    fun unregister(owner: Owner) {
        when (owner) {
            Owner.ACCESSIBILITY -> {
                accessibilityOverlayRef?.get()?.dismiss("unregister")
                accessibilityOverlayRef = null
                if (activeOwner == Owner.ACCESSIBILITY) activeOwner = Owner.NONE
            }
            Owner.MONITOR_FALLBACK -> {
                fallbackOverlayRef?.get()?.dismiss("unregister")
                fallbackOverlayRef = null
                if (activeOwner == Owner.MONITOR_FALLBACK) activeOwner = Owner.NONE
            }
            Owner.NONE -> {}
        }
    }

    @Synchronized
    fun claimOwnership(owner: Owner, targetPkg: String?, nowMs: Long = System.currentTimeMillis()): Boolean {
        if (owner == Owner.NONE) return false
        // Accessibility always preempts fallback monitor cleanly.
        if (owner == Owner.ACCESSIBILITY && activeOwner == Owner.MONITOR_FALLBACK) {
            fallbackOverlayRef?.get()?.dismiss("preempted_by_accessibility")
            activeOwner = Owner.NONE
        } else if (owner == Owner.MONITOR_FALLBACK &&
            (activeOwner == Owner.ACCESSIBILITY || AttentionAccessibilityService.instance != null)
        ) {
            return false
        }

        // Rate-limit immediate re-attach on the exact same package after recent dismiss.
        if (targetPkg != null &&
            targetPkg == lastDismissedPkg &&
            nowMs - lastDismissAtMs < FLICKER_DEBOUNCE_MS
        ) {
            return false
        }
        activeOwner = owner
        return true
    }

    @Synchronized
    fun noteDismissed(owner: Owner, packageId: String? = null, nowMs: Long = System.currentTimeMillis()) {
        if (activeOwner == owner) {
            activeOwner = Owner.NONE
        }
        lastDismissAtMs = nowMs
        lastDismissedPkg = packageId
    }

    @Synchronized
    fun dismissAll(reason: String) {
        accessibilityOverlayRef?.get()?.dismiss(reason)
        fallbackOverlayRef?.get()?.dismiss(reason)
        activeOwner = Owner.NONE
        lastDismissAtMs = System.currentTimeMillis()
    }

    fun isAnyOverlayShowing(): Boolean {
        return (accessibilityOverlayRef?.get()?.isShowing() == true) ||
            (fallbackOverlayRef?.get()?.isShowing() == true)
    }

    fun currentOwner(): Owner = activeOwner
}
