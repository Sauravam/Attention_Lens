package com.attentionlens.attention_lens

import android.content.Context
import org.json.JSONObject
import java.security.MessageDigest

data class NativeContentClassification(
    val category: String,
    val confidence: Double,
    val domain: String?,
)

/**
 * Native content classification & synced rule mirror so enforcement (#2, #8)
 * respects content-level categories (#9) even when Flutter UI is suspended.
 */
object NativeContentRules {
    private const val PREF_KEYWORDS_JSON = "flutter.content_keywords_json"
    private const val PREF_OVERRIDES_JSON = "flutter.content_overrides_json"
    private const val PREF_FOCUS_MUSIC_DW = "flutter.treat_focus_music_as_deep_work"

    private val searchDomains = setOf(
        "google.com", "google.co.in", "bing.com", "duckduckgo.com",
        "search.brave.com", "ecosia.org", "startpage.com", "yahoo.com",
    )

    private val focusMusicTerms = listOf(
        "lofi", "lo-fi", "study music", "focus music", "study beats",
        "deep focus music", "pomodoro music", "binaural beats", "brown noise",
    )

    private val defaultDomains = mapOf(
        "leetcode.com" to "learning",
        "geeksforgeeks.org" to "learning",
        "stackoverflow.com" to "learning",
        "coursera.org" to "learning",
        "nptel.ac.in" to "learning",
        "edx.org" to "learning",
        "khanacademy.org" to "learning",
        "udemy.com" to "learning",
        "brilliant.org" to "learning",
        "github.com" to "deep_work",
        "gitlab.com" to "deep_work",
        "notion.so" to "deep_work",
        "docs.google.com" to "deep_work",
        "netflix.com" to "entertainment",
        "primevideo.com" to "entertainment",
        "hotstar.com" to "entertainment",
        "jiocinema.com" to "entertainment",
        "instagram.com" to "social",
        "reddit.com" to "social",
        "x.com" to "social",
        "twitter.com" to "social",
        "facebook.com" to "social",
    )

    private val defaultLearningTerms = listOf(
        "lecture" to 3.0, "tutorial" to 2.8, "full course" to 3.4, "crash course" to 3.2,
        "course" to 2.5, "explained" to 2.4, "chapter" to 2.4, "nptel" to 3.5, "gate" to 2.6,
        "how to" to 2.0, "programming" to 2.6, "python" to 2.6, "flutter" to 2.6, "dart" to 2.4,
        "dsa" to 3.0, "algorithm" to 2.8, "data structures" to 3.0, "leetcode" to 3.0,
        "revision" to 2.8, "exam" to 2.5, "physics wallah" to 3.4, "one shot" to 2.8,
        "padhai" to 3.0, "samjho" to 2.6, "sikho" to 2.6, "kaksha" to 2.8, "abhyas" to 2.8,
        "pariksha" to 2.8, "taiyari" to 2.6, "ncert" to 3.0, "jee" to 2.8, "neet" to 2.8,
    )

    private val defaultEntertainmentTerms = listOf(
        "song" to 2.8, "music video" to 3.2, "official video" to 3.0, "trailer" to 3.0,
        "vlog" to 3.0, "comedy" to 3.0, "roast" to 3.0, "reaction" to 2.8, "gameplay" to 3.0,
        "funny" to 2.8, "prank" to 3.0, "full movie" to 3.4, "movie" to 2.6,
        "live stream" to 2.6, "podcast" to 2.2, "shorts" to 2.8, "reels" to 3.0,
        "gaana" to 3.0, "naach" to 2.8, "masti" to 2.8, "bakchodi" to 3.2, "mazak" to 2.8,
    )

    fun fallbackAppCategory(packageId: String): String {
        return when {
            packageId.startsWith("com.instagram") ||
                packageId.startsWith("com.facebook") ||
                packageId.startsWith("com.twitter") ||
                packageId.startsWith("com.zhiliaoapp") ||
                packageId.startsWith("com.ss.android.ugc") ||
                packageId.startsWith("com.whatsapp") ||
                packageId.startsWith("com.telegram") ||
                packageId.startsWith("org.telegram") ||
                packageId.startsWith("com.snapchat") ||
                packageId.startsWith("com.pinterest") ||
                packageId.startsWith("com.linkedin") ||
                packageId.startsWith("com.discord") -> "social"

            packageId.startsWith("com.google.android.youtube") ||
                packageId.startsWith("com.netflix") ||
                packageId.startsWith("com.spotify") ||
                packageId.startsWith("com.hotstar") ||
                packageId.startsWith("com.jio.media") ||
                packageId.startsWith("com.amazon.avod") ||
                packageId.startsWith("com.reddit") ||
                packageId.startsWith("tv.twitch") -> "entertainment"

            packageId.startsWith("com.duolingo") ||
                packageId.startsWith("com.coursera") ||
                packageId.startsWith("com.udemy") ||
                packageId.startsWith("org.khanacademy") -> "learning"

            packageId.startsWith("notion.id") ||
                packageId.startsWith("com.notion") ||
                packageId.startsWith("com.slack") ||
                packageId.startsWith("com.microsoft.teams") ||
                packageId.startsWith("com.microsoft.office") -> "deep_work"

            else -> "utility"
        }
    }

    fun sha256Hex(input: String): String {
        val bytes = MessageDigest.getInstance("SHA-256").digest(input.trim().lowercase().toByteArray())
        return bytes.joinToString("") { "%02x".format(it) }
    }

    fun extractDomain(rawUrl: String?): String? {
        if (rawUrl.isNullOrBlank()) return null
        var candidate = rawUrl.trim().lowercase()
        val schemeIdx = candidate.indexOf("://")
        if (schemeIdx >= 0) {
            candidate = candidate.substring(schemeIdx + 3)
        }
        val slashIdx = candidate.indexOf('/')
        if (slashIdx >= 0) candidate = candidate.substring(0, slashIdx)
        val qIdx = candidate.indexOf('?')
        if (qIdx >= 0) candidate = candidate.substring(0, qIdx)
        val portIdx = candidate.indexOf(':')
        if (portIdx >= 0) candidate = candidate.substring(0, portIdx)
        if (candidate.startsWith("www.")) candidate = candidate.substring(4)
        if (candidate.startsWith("m.")) candidate = candidate.substring(2)
        if (!candidate.contains('.') || candidate.contains(' ')) return null
        return candidate
    }

    fun extractUrlPath(rawUrl: String?): String? {
        if (rawUrl.isNullOrBlank()) return null
        var candidate = rawUrl.trim().lowercase()
        val schemeIdx = candidate.indexOf("://")
        if (schemeIdx >= 0) candidate = candidate.substring(schemeIdx + 3)
        val slashIdx = candidate.indexOf('/')
        if (slashIdx < 0) return null
        val pathPart = candidate.substring(slashIdx)
        val qIdx = pathPart.indexOf('?')
        return if (qIdx >= 0) pathPart.substring(0, qIdx) else pathPart
    }

    fun extractSearchQuery(rawUrl: String?): String? {
        if (rawUrl.isNullOrBlank()) return null
        val qIdx = rawUrl.indexOf('?')
        if (qIdx < 0) return null
        val query = rawUrl.substring(qIdx + 1)
        for (pair in query.split('&')) {
            val eqIdx = pair.indexOf('=')
            if (eqIdx <= 0) continue
            val key = pair.substring(0, eqIdx).lowercase()
            if (key == "q" || key == "query" || key == "search_query" || key == "p") {
                return try {
                    java.net.URLDecoder.decode(pair.substring(eqIdx + 1), "UTF-8").trim()
                        .takeIf { it.isNotEmpty() }
                } catch (_: Exception) {
                    null
                }
            }
        }
        return null
    }

    fun parseDurationSeconds(raw: String?): Int? {
        if (raw.isNullOrBlank()) return null
        val parts = raw.trim().split(':')
        if (parts.size !in 2..3) return null
        val nums = parts.map { it.toIntOrNull() ?: return null }
        return if (nums.size == 2) nums[0] * 60 + nums[1] else nums[0] * 3600 + nums[1] * 60 + nums[2]
    }

    fun classifyNative(
        context: Context,
        title: String?,
        channel: String?,
        domain: String?,
        isShorts: Boolean,
        urlPath: String? = null,
        searchQuery: String? = null,
        categoryChip: String? = null,
        durationSeconds: Int? = null,
        isLive: Boolean = false,
        hasPlaylist: Boolean = false,
    ): NativeContentClassification? {
        val prefs = context.getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)
        val overridesRaw = prefs.getString(PREF_OVERRIDES_JSON, null)
        if (!overridesRaw.isNullOrEmpty()) {
            try {
                val overrides = JSONObject(overridesRaw)
                if (!channel.isNullOrBlank()) {
                    val key = "channel:${sha256Hex(channel)}"
                    if (overrides.has(key)) {
                        return NativeContentClassification(overrides.getString(key), 1.0, domain)
                    }
                }
                if (!domain.isNullOrBlank()) {
                    val key = "domain:${domain.lowercase()}"
                    if (overrides.has(key)) {
                        return NativeContentClassification(overrides.getString(key), 1.0, domain)
                    }
                }
            } catch (_: Exception) {}
        }

        val cleanPath = urlPath?.lowercase()
        if (isShorts || cleanPath?.startsWith("/shorts") == true || cleanPath?.contains("/reel/") == true) {
            return NativeContentClassification("entertainment", 0.96, domain)
        }

        val scores = mutableMapOf(
            "learning" to 0.0,
            "deep_work" to 0.0,
            "entertainment" to 0.0,
            "social" to 0.0,
            "utility" to 0.0,
        )

        val cleanDomain = domain?.lowercase()
        val isYouTubeDomain = cleanDomain != null &&
            (cleanDomain == "youtube.com" || cleanDomain == "youtu.be" || cleanDomain.endsWith(".youtube.com"))
        val isSearchPage = cleanDomain != null &&
            (searchDomains.contains(cleanDomain) || (isYouTubeDomain && cleanPath?.startsWith("/results") == true))
        val isGitHubIo = cleanDomain != null && cleanDomain.endsWith(".github.io")

        if (cleanDomain != null && !isYouTubeDomain && !isGitHubIo) {
            val mapped = lookupDomain(prefs, cleanDomain)
            if (mapped != null) {
                if (isSearchPage) {
                    scores["utility"] = (scores["utility"] ?: 0.0) + 1.4
                } else {
                    scores[mapped] = (scores[mapped] ?: 0.0) + 3.5
                }
            }
        }

        if (cleanPath != null) {
            if (cleanDomain == "github.com" && (cleanPath.contains("/pull") || cleanPath.contains("/issues") || cleanPath.contains("/blob/"))) {
                scores["deep_work"] = (scores["deep_work"] ?: 0.0) + 2.2
            } else if (cleanPath.contains("/docs") || cleanPath.contains("/tutorial") || cleanPath.contains("/learn") || cleanPath.contains("/course") || cleanPath.contains("/wiki/")) {
                scores["learning"] = (scores["learning"] ?: 0.0) + 2.2
            }
        }

        val combinedTitle = (title ?: "").lowercase()
        val combinedChannel = (channel ?: "").lowercase()
        val combinedQuery = (searchQuery ?: "").lowercase()
        val combinedChip = (categoryChip ?: "").lowercase()

        if (cleanDomain == "reddit.com" || combinedTitle.contains("r/")) {
            val subCtx = "${cleanPath ?: ""} $combinedTitle"
            val prodSubs = listOf("r/machinelearning", "r/learnprogramming", "r/cscareerquestions", "r/flutterdev", "r/programming", "r/rust", "r/science", "r/datascience")
            if (prodSubs.any { subCtx.contains(it) }) {
                scores["learning"] = (scores["learning"] ?: 0.0) + 4.2
            } else if (subCtx.contains("r/memes") || subCtx.contains("r/funny") || subCtx.contains("r/gaming")) {
                scores["entertainment"] = (scores["entertainment"] ?: 0.0) + 2.4
            }
        }

        val kwRaw = prefs.getString(PREF_KEYWORDS_JSON, null)
        var threshold = 0.52
        var treatFocusMusicAsDw = prefs.getBoolean(PREF_FOCUS_MUSIC_DW, false)
        var matchedFocusMusic = false
        for (term in focusMusicTerms) {
            if (matchesTerm(combinedTitle, term) || matchesTerm(combinedChannel, term) || matchesTerm(combinedQuery, term)) {
                matchedFocusMusic = true
            }
        }

        if (!kwRaw.isNullOrEmpty()) {
            try {
                val root = JSONObject(kwRaw)
                threshold = root.optDouble("confidenceThreshold", 0.52)
                if (root.has("treatFocusMusicAsDeepWork") && !prefs.contains(PREF_FOCUS_MUSIC_DW)) {
                    treatFocusMusicAsDw = root.optBoolean("treatFocusMusicAsDeepWork", false)
                }
                val kwObj = root.optJSONObject("keywords")
                if (kwObj != null) {
                    for (cat in kwObj.keys()) {
                        val arr = kwObj.optJSONArray(cat) ?: continue
                        for (i in 0 until arr.length()) {
                            val item = arr.optJSONObject(i) ?: continue
                            val term = item.optString("term").lowercase()
                            val w = item.optDouble("weight", 2.0)
                            if (term.isNotEmpty()) {
                                if (matchesTerm(combinedTitle, term)) {
                                    scores[cat] = (scores[cat] ?: 0.0) + w
                                }
                                if (matchesTerm(combinedChannel, term)) {
                                    scores[cat] = (scores[cat] ?: 0.0) + (w * 1.15)
                                }
                                if (matchesTerm(combinedQuery, term)) {
                                    scores[cat] = (scores[cat] ?: 0.0) + (w * 1.1)
                                }
                                if (matchesTerm(combinedChip, term)) {
                                    scores[cat] = (scores[cat] ?: 0.0) + (w * 0.9)
                                }
                            }
                        }
                    }
                }
            } catch (_: Exception) {
                scoreDefaults(combinedTitle, combinedChannel, scores)
            }
        } else {
            scoreDefaults(combinedTitle, combinedChannel, scores)
        }

        if (matchedFocusMusic) {
            if (treatFocusMusicAsDw) {
                scores["deep_work"] = (scores["deep_work"] ?: 0.0) + 4.0
            } else {
                scores["entertainment"] = (scores["entertainment"] ?: 0.0) + 4.0
            }
        }
        if (durationSeconds != null && durationSeconds >= 1800 && (scores["entertainment"] ?: 0.0) <= 2.5) {
            scores["learning"] = (scores["learning"] ?: 0.0) + 1.6
        }
        if (hasPlaylist && (scores["learning"] ?: 0.0) > 0.0) {
            scores["learning"] = (scores["learning"] ?: 0.0) + 0.8
        }
        if (isLive && (scores["learning"] ?: 0.0) <= 0.0 && (scores["deep_work"] ?: 0.0) <= 0.0) {
            scores["entertainment"] = (scores["entertainment"] ?: 0.0) + 1.4
        }
        if (matchesTerm(combinedTitle, "podcast") || matchesTerm(combinedChannel, "podcast")) {
            val isEduPodcast = (scores["learning"] ?: 0.0) >= 2.0 || (scores["deep_work"] ?: 0.0) >= 2.0
            if (isEduPodcast) {
                scores["learning"] = (scores["learning"] ?: 0.0) + 2.6
            } else {
                scores["entertainment"] = (scores["entertainment"] ?: 0.0) + 2.4
            }
        }

        val sorted = scores.entries.sortedByDescending { it.value }
        val top = sorted.firstOrNull() ?: return null
        if (top.value <= 0.0) return null
        val topGroup = macroGroup(top.key)
        val crossGroupSecond = sorted.drop(1).firstOrNull { macroGroup(it.key) != topGroup }?.value ?: 0.0

        val margin = (top.value - crossGroupSecond) / (top.value + 1e-6)
        val conf = ((top.value / (top.value + 1.5)) * (0.5 + 0.5 * margin)).coerceIn(0.0, 0.99)
        if (conf < threshold) return null
        return NativeContentClassification(top.key, conf, domain)
    }

    private fun macroGroup(cat: String): String = when (cat) {
        "learning", "deep_work" -> "productive"
        "entertainment", "social" -> "leisure"
        else -> "utility"
    }

    private fun lookupDomain(prefs: android.content.SharedPreferences, domain: String): String? {
        if (domain.startsWith("docs.")) return "learning"
        val kwRaw = prefs.getString(PREF_KEYWORDS_JSON, null)
        if (!kwRaw.isNullOrEmpty()) {
            try {
                val root = JSONObject(kwRaw)
                val domains = root.optJSONObject("domainCategories")
                if (domains != null) {
                    if (domains.has(domain)) return domains.getString(domain)
                    for (k in domains.keys()) {
                        if (domain.endsWith(".$k")) return domains.getString(k)
                    }
                }
            } catch (_: Exception) {}
        }
        if (defaultDomains.containsKey(domain)) return defaultDomains[domain]
        for ((k, v) in defaultDomains) {
            if (domain.endsWith(".$k")) return v
        }
        return null
    }

    private fun matchesTerm(text: String, term: String): Boolean {
        if (text.isEmpty() || term.isEmpty()) return false
        var idx = text.indexOf(term)
        while (idx >= 0) {
            val leftOk = idx == 0 || !text[idx - 1].isLetterOrDigit()
            val end = idx + term.length
            val rightOk = end == text.length || !text[end].isLetterOrDigit()
            if (leftOk && rightOk) return true
            idx = text.indexOf(term, idx + 1)
        }
        return false
    }

    private fun scoreDefaults(
        title: String,
        channel: String,
        scores: MutableMap<String, Double>,
    ) {
        for ((term, w) in defaultLearningTerms) {
            if (matchesTerm(title, term)) scores["learning"] = (scores["learning"] ?: 0.0) + w
            if (matchesTerm(channel, term)) scores["learning"] = (scores["learning"] ?: 0.0) + (w * 1.15)
        }
        for ((term, w) in defaultEntertainmentTerms) {
            if (matchesTerm(title, term)) scores["entertainment"] = (scores["entertainment"] ?: 0.0) + w
            if (matchesTerm(channel, term)) scores["entertainment"] = (scores["entertainment"] ?: 0.0) + (w * 1.15)
        }
    }
}
