package com.attentionlens.attention_lens

import java.util.concurrent.ConcurrentHashMap

/**
 * Shared in-process state bridging AttentionAccessibilityService (Phase 3/4)
 * and AttentionMonitorService / MainActivity without tight coupling.
 */
object ActiveWindowRegistry {
    @Volatile
    var latestActivePackage: String? = null

    private val activeContentCategories = ConcurrentHashMap<String, String>()
    private val browserSurfaceHints = ConcurrentHashMap<String, String>()

    fun setActiveContentCategory(packageId: String, categoryId: String?) {
        if (categoryId.isNullOrEmpty()) {
            activeContentCategories.remove(packageId)
        } else {
            activeContentCategories[packageId] = categoryId
        }
    }

    fun activeContentCategoryFor(packageId: String): String? =
        activeContentCategories[packageId]

    fun setBrowserSurfaceHint(packageId: String, surfaceHint: String?) {
        if (surfaceHint.isNullOrBlank()) {
            browserSurfaceHints.remove(packageId)
        } else {
            browserSurfaceHints[packageId] = surfaceHint
        }
    }

    fun browserSurfaceHintFor(packageId: String): String? =
        browserSurfaceHints[packageId]

    fun clear() {
        latestActivePackage = null
        activeContentCategories.clear()
        browserSurfaceHints.clear()
    }
}
