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

    private val accessibilityRefs = mutableListOf<WeakReference<BlockOverlayManager>>()
    private val fallbackRefs = mutableListOf<WeakReference<BlockOverlayManager>>()

    @Volatile
    private var lastDismissAtMs: Long = 0L

    @Volatile
    private var lastDismissedPkg: String? = null

    private fun listFor(owner: Owner): MutableList<WeakReference<BlockOverlayManager>>? = when (owner) {
        Owner.ACCESSIBILITY -> accessibilityRefs
        Owner.MONITOR_FALLBACK -> fallbackRefs
        Owner.NONE -> null
    }

    private fun pruneDeadLocked() {
        accessibilityRefs.removeAll { it.get() == null }
        fallbackRefs.removeAll { it.get() == null }
    }

    @Synchronized
    fun register(owner: Owner, manager: BlockOverlayManager) {
        val list = listFor(owner) ?: return
        pruneDeadLocked()
        if (list.none { it.get() === manager }) {
            list.add(WeakReference(manager))
        }
    }

    @Synchronized
    fun unregister(owner: Owner, manager: BlockOverlayManager? = null) {
        val list = listFor(owner) ?: return
        pruneDeadLocked()
        val remaining = mutableListOf<WeakReference<BlockOverlayManager>>()
        for (ref in list) {
            val inst = ref.get() ?: continue
            if (manager == null || inst === manager) {
                inst.dismiss("unregister")
            } else {
                remaining.add(ref)
            }
        }
        list.clear()
        list.addAll(remaining)
        if (activeOwner == owner && list.none { it.get()?.isShowing() == true }) {
            activeOwner = Owner.NONE
        }
    }

    @Synchronized
    fun claimOwnership(owner: Owner, targetPkg: String?, nowMs: Long = System.currentTimeMillis()): Boolean {
        if (owner == Owner.NONE) return false
        if (activeOwner == owner) return true
        // Accessibility always preempts fallback monitor cleanly.
        if (owner == Owner.ACCESSIBILITY && activeOwner == Owner.MONITOR_FALLBACK) {
            for (ref in fallbackRefs) {
                ref.get()?.dismiss("preempted_by_accessibility")
            }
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
        pruneDeadLocked()
        for (ref in accessibilityRefs) {
            ref.get()?.dismiss(reason)
        }
        for (ref in fallbackRefs) {
            ref.get()?.dismiss(reason)
        }
        activeOwner = Owner.NONE
        lastDismissAtMs = System.currentTimeMillis()
    }

    @Synchronized
    fun isAnyOverlayShowing(): Boolean {
        pruneDeadLocked()
        return accessibilityRefs.any { it.get()?.isShowing() == true } ||
            fallbackRefs.any { it.get()?.isShowing() == true }
    }

    fun currentOwner(): Owner = activeOwner
}
