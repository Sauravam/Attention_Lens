package com.attentionlens.attention_lens

import android.app.usage.UsageEvents
import android.app.usage.UsageStatsManager
import kotlin.math.max
import kotlin.math.min

data class AppInterval(
    val packageName: String,
    val startMs: Long,
    val endMs: Long,
)

/**
 * Extracts foreground activity intervals via [UsageStatsManager.queryEvents]
 * using ACTIVITY_RESUMED / ACTIVITY_PAUSED (plus STOPPED / SCREEN_NON_INTERACTIVE),
 * supporting split-screen concurrent foreground windows and hourly app buckets.
 */
object UsageOverlapHelper {

    fun extractAppIntervals(
        usm: UsageStatsManager,
        startTime: Long,
        endTime: Long,
    ): List<AppInterval> {
        if (endTime <= startTime) return emptyList()
        val events = usm.queryEvents(startTime, endTime) ?: return emptyList()
        val event = UsageEvents.Event()

        // Track open intervals by "package|className" so two split-screen apps
        // (or two tasks) can remain simultaneously active without cancelling each other.
        val openStarts = HashMap<String, Long>()
        val intervals = ArrayList<AppInterval>()

        while (events.hasNextEvent()) {
            events.getNextEvent(event)
            val pkg = event.packageName ?: continue
            val cls = event.className ?: ""
            val key = "$pkg|$cls"
            val ts = event.timeStamp

            when (event.eventType) {
                UsageEvents.Event.ACTIVITY_RESUMED,
                @Suppress("DEPRECATION")
                UsageEvents.Event.MOVE_TO_FOREGROUND -> {
                    if (!openStarts.containsKey(key)) {
                        openStarts[key] = max(startTime, ts)
                    }
                }
                UsageEvents.Event.ACTIVITY_PAUSED,
                UsageEvents.Event.ACTIVITY_STOPPED,
                @Suppress("DEPRECATION")
                UsageEvents.Event.MOVE_TO_BACKGROUND -> {
                    val s = openStarts.remove(key)
                    if (s != null && ts > s) {
                        intervals.add(AppInterval(pkg, s, min(endTime, ts)))
                    } else if (s == null) {
                        // Also close any open entry with matching package if className differs
                        val fallbackKey = openStarts.keys.firstOrNull { it.startsWith("$pkg|") }
                        if (fallbackKey != null) {
                            val fs = openStarts.remove(fallbackKey)
                            if (fs != null && ts > fs) {
                                intervals.add(AppInterval(pkg, fs, min(endTime, ts)))
                            }
                        }
                    }
                }
                UsageEvents.Event.SCREEN_NON_INTERACTIVE,
                UsageEvents.Event.DEVICE_SHUTDOWN -> {
                    for ((openKey, s) in openStarts) {
                        val openPkg = openKey.substringBefore('|')
                        if (ts > s) {
                            intervals.add(AppInterval(openPkg, s, min(endTime, ts)))
                        }
                    }
                    openStarts.clear()
                }
            }
        }

        // Close any still-visible apps up to endTime (capped sensibly at 6 hours
        // in case an event missed its pause event due to process death).
        for ((openKey, s) in openStarts) {
            val openPkg = openKey.substringBefore('|')
            val boundedEnd = min(endTime, s + 6 * 3_600_000L)
            if (boundedEnd > s) {
                intervals.add(AppInterval(openPkg, s, boundedEnd))
            }
        }

        return intervals
    }

    /**
     * Deduplicate overlapping intervals per category so simultaneous apps in the
     * SAME category count only once, while simultaneous apps in DIFFERENT categories
     * each receive full credit.
     */
    fun aggregateCategoryMinutes(
        intervals: List<AppInterval>,
        categoryResolver: (String) -> String,
    ): Map<String, Int> =
        aggregateCategorySeconds(intervals, categoryResolver)
            .mapValues { (_, sec) -> (sec / 60L).toInt() }
            .filterValues { it > 0 }

    fun aggregateCategorySeconds(
        intervals: List<AppInterval>,
        categoryResolver: (String) -> String,
    ): Map<String, Long> {
        val byCategory = HashMap<String, MutableList<Pair<Long, Long>>>()
        for (iv in intervals) {
            val cat = categoryResolver(iv.packageName)
            byCategory.getOrPut(cat) { ArrayList() }.add(iv.startMs to iv.endMs)
        }

        val result = HashMap<String, Long>()
        for ((cat, spans) in byCategory) {
            val secs = mergedDurationMs(spans) / 1000L
            if (secs > 0L) result[cat] = secs
        }
        return result
    }

    fun aggregatePackageStats(
        intervals: List<AppInterval>,
    ): Map<String, Pair<Long, Long>> {
        val spansByPkg = HashMap<String, MutableList<Pair<Long, Long>>>()
        val lastUsedByPkg = HashMap<String, Long>()
        for (iv in intervals) {
            spansByPkg.getOrPut(iv.packageName) { ArrayList() }.add(iv.startMs to iv.endMs)
            val prev = lastUsedByPkg[iv.packageName] ?: 0L
            if (iv.endMs > prev) lastUsedByPkg[iv.packageName] = iv.endMs
        }
        val out = HashMap<String, Pair<Long, Long>>(spansByPkg.size)
        for ((pkg, spans) in spansByPkg) {
            val secs = mergedDurationMs(spans) / 1000L
            if (secs > 0L) {
                out[pkg] = secs to (lastUsedByPkg[pkg] ?: 0L)
            }
        }
        return out
    }

    /**
     * Compute per-hour, per-package usage minutes from [intervals] within [dayStartMs, dayEndMs].
     */
    fun extractHourlyAppUsage(
        usm: UsageStatsManager,
        dayStartMs: Long,
        dayEndMs: Long,
    ): List<Map<String, Any>> {
        val intervals = extractAppIntervals(usm, dayStartMs, dayEndMs)
        if (intervals.isEmpty()) return emptyList()

        // (hour, packageName) -> list of (start, end)
        val bucketSpans = HashMap<Pair<Int, String>, MutableList<Pair<Long, Long>>>()
        for (iv in intervals) {
            for (h in 0..23) {
                val hStart = dayStartMs + h * 3_600_000L
                val hEnd = hStart + 3_600_000L
                if (iv.endMs <= hStart || iv.startMs >= hEnd) continue
                val clippedStart = max(iv.startMs, hStart)
                val clippedEnd = min(iv.endMs, hEnd)
                if (clippedEnd > clippedStart) {
                    bucketSpans.getOrPut(h to iv.packageName) { ArrayList() }
                        .add(clippedStart to clippedEnd)
                }
            }
        }

        val rows = ArrayList<Map<String, Any>>()
        for ((key, spans) in bucketSpans) {
            val mins = (mergedDurationMs(spans) / 60_000L).toInt()
            if (mins > 0) {
                rows.add(
                    mapOf(
                        "hour" to key.first,
                        "packageName" to key.second,
                        "minutes" to mins,
                    )
                )
            }
        }
        return rows
    }

    fun mergedDurationMs(spans: List<Pair<Long, Long>>): Long {
        if (spans.isEmpty()) return 0L
        val sorted = spans.sortedBy { it.first }
        var total = 0L
        var curStart = sorted[0].first
        var curEnd = sorted[0].second
        for (i in 1 until sorted.size) {
            val (s, e) = sorted[i]
            if (s <= curEnd) {
                curEnd = max(curEnd, e)
            } else {
                total += (curEnd - curStart)
                curStart = s
                curEnd = e
            }
        }
        total += (curEnd - curStart)
        return total
    }
}
