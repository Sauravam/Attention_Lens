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

    fun setActiveContentCategory(packageId: String, categoryId: String?) {
        if (categoryId.isNullOrEmpty()) {
            activeContentCategories.remove(packageId)
        } else {
            activeContentCategories[packageId] = categoryId
        }
    }

    fun activeContentCategoryFor(packageId: String): String? =
        activeContentCategories[packageId]

    fun clear() {
        latestActivePackage = null
        activeContentCategories.clear()
    }
}
