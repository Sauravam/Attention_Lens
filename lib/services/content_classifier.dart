import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';
import 'package:flutter/services.dart' show rootBundle;

class ContentKeywordRule {
  final String term;
  final double weight;

  const ContentKeywordRule({required this.term, required this.weight});

  factory ContentKeywordRule.fromJson(Map<String, dynamic> json) =>
      ContentKeywordRule(
        term: (json['term'] as String? ?? '').toLowerCase(),
        weight: (json['weight'] as num?)?.toDouble() ?? 2.0,
      );
}

class ExtensibleAppRule {
  final String id;
  final Set<String> packageIds;
  final String source;
  final String defaultCategory;
  final bool focusMusicEligible;
  final int longFormBoostMinSeconds;
  final double longFormBoostWeight;

  const ExtensibleAppRule({
    required this.id,
    required this.packageIds,
    required this.source,
    required this.defaultCategory,
    this.focusMusicEligible = false,
    this.longFormBoostMinSeconds = 1800,
    this.longFormBoostWeight = 1.6,
  });

  factory ExtensibleAppRule.fromJson(Map<String, dynamic> json) =>
      ExtensibleAppRule(
        id: json['id']?.toString() ?? '',
        packageIds: {
          for (final p in (json['packageIds'] as List? ?? const []))
            if (p != null && p.toString().trim().isNotEmpty)
              p.toString().trim(),
        },
        source: json['source']?.toString() ?? 'browser',
        defaultCategory: json['defaultCategory']?.toString() ?? 'utility',
        focusMusicEligible: json['focusMusicEligible'] as bool? ?? false,
        longFormBoostMinSeconds:
            (json['longFormBoostMinSeconds'] as num?)?.toInt() ?? 1800,
        longFormBoostWeight:
            (json['longFormBoostWeight'] as num?)?.toDouble() ?? 1.6,
      );
}

class ContentKeywordConfig {
  final int version;
  final double confidenceThreshold;
  final String podcastCategory;
  final bool treatFocusMusicAsDeepWork;
  final Map<String, String> domainCategories;
  final Map<String, List<ContentKeywordRule>> keywords;
  final List<ContentKeywordRule> focusMusicKeywords;
  final List<ExtensibleAppRule> appRules;

  const ContentKeywordConfig({
    this.version = 2,
    this.confidenceThreshold = 0.52,
    this.podcastCategory = 'entertainment',
    this.treatFocusMusicAsDeepWork = false,
    this.domainCategories = const {},
    this.keywords = const {},
    this.focusMusicKeywords = const [],
    this.appRules = const [],
  });

  ContentKeywordConfig copyWith({
    Map<String, String>? domainCategories,
    bool? treatFocusMusicAsDeepWork,
    List<ExtensibleAppRule>? appRules,
  }) =>
      ContentKeywordConfig(
        version: version,
        confidenceThreshold: confidenceThreshold,
        podcastCategory: podcastCategory,
        treatFocusMusicAsDeepWork:
            treatFocusMusicAsDeepWork ?? this.treatFocusMusicAsDeepWork,
        domainCategories: domainCategories ?? this.domainCategories,
        keywords: keywords,
        focusMusicKeywords: focusMusicKeywords,
        appRules: appRules ?? this.appRules,
      );

  factory ContentKeywordConfig.fromJson(
    Map<String, dynamic> json, {
    Map<String, String>? extraDomains,
    List<ExtensibleAppRule>? extraAppRules,
  }) {
    final rawDomains =
        (json['domainCategories'] as Map?)?.cast<String, dynamic>() ?? {};
    final domainMap = <String, String>{
      for (final e in rawDomains.entries)
        e.key.toLowerCase(): e.value.toString(),
      ...?extraDomains,
    };

    final rawKw = (json['keywords'] as Map?)?.cast<String, dynamic>() ?? {};
    final kwMap = <String, List<ContentKeywordRule>>{};
    for (final e in rawKw.entries) {
      if (e.value is List) {
        kwMap[e.key] = (e.value as List)
            .whereType<Map>()
            .map((m) => ContentKeywordRule.fromJson(Map<String, dynamic>.from(m)))
            .where((r) => r.term.isNotEmpty)
            .toList();
      }
    }

    final rawFocusMusic = json['focusMusicKeywords'] as List? ?? const [];
    final focusMusic = rawFocusMusic
        .whereType<Map>()
        .map((m) => ContentKeywordRule.fromJson(Map<String, dynamic>.from(m)))
        .where((r) => r.term.isNotEmpty)
        .toList();

    return ContentKeywordConfig(
      version: (json['version'] as num?)?.toInt() ?? 2,
      confidenceThreshold:
          (json['confidenceThreshold'] as num?)?.toDouble() ?? 0.52,
      podcastCategory: json['podcastCategory'] as String? ?? 'entertainment',
      treatFocusMusicAsDeepWork:
          json['treatFocusMusicAsDeepWork'] as bool? ?? false,
      domainCategories: domainMap,
      keywords: kwMap,
      focusMusicKeywords: focusMusic,
      appRules: extraAppRules ?? const [],
    );
  }
}

class ContentClassificationResult {
  final String category;
  final double confidence;
  final List<String> matchedSignals;
  final String? domain;
  final String? overrideKey;
  final String contentType; // lecture, deep_work, coding, docs, shorts, music, entertainment, social, search, news

  const ContentClassificationResult({
    required this.category,
    required this.confidence,
    required this.matchedSignals,
    this.domain,
    this.overrideKey,
    this.contentType = 'entertainment',
  });
}

class ContentSessionRecord {
  final String packageId;
  final String source;
  final String? domain;
  final String category;
  final int startTs;
  final int endTs;
  final double confidence;
  final String contentType;

  const ContentSessionRecord({
    required this.packageId,
    required this.source,
    this.domain,
    required this.category,
    required this.startTs,
    required this.endTs,
    required this.confidence,
    this.contentType = 'general',
  });

  int get durationMs => endTs > startTs ? endTs - startTs : 0;

  int get durationMinutes => math.max(0, (endTs - startTs) ~/ 60000);
}

/// Pure-Dart on-device content-aware classifier for YouTube, browsers,
/// podcasts, Reddit, and extensible app rules.
///
/// Privacy guarantee: never persists raw video titles, search queries, or full
/// URLs. Returns `null` when confidence falls below threshold so callers degrade
/// to app-level categories.
class ContentClassifier {
  static const int defaultLongFormMinSeconds = 1800; // 30 minutes

  static const Set<String> _searchDomains = {
    'google.com',
    'google.co.in',
    'bing.com',
    'duckduckgo.com',
    'search.brave.com',
    'ecosia.org',
    'startpage.com',
    'yahoo.com',
  };

  static const Set<String> _newsDomains = {
    'reuters.com',
    'apnews.com',
    'bbc.com',
    'bbc.co.uk',
    'thehindu.com',
    'indianexpress.com',
    'livemint.com',
    'ndtv.com',
    'timesofindia.indiatimes.com',
    'hindustantimes.com',
    'cnn.com',
    'nytimes.com',
    'theguardian.com',
    'washingtonpost.com',
    'economist.com',
    'ft.com',
    'npr.org',
    'aljazeera.com',
  };

  ContentKeywordConfig _config;
  String? _rawConfigJson;
  String? _rawDomainsJson;
  String? _rawRulesJson;
  String? _podcastCategoryOverride;
  bool? _focusMusicAsDeepWorkOverride;

  ContentClassifier({ContentKeywordConfig? config})
      : _config = config ?? const ContentKeywordConfig();

  ContentKeywordConfig get config => _config;
  String? get rawConfigJson => _rawConfigJson;
  String? get rawDomainsJson => _rawDomainsJson;
  String? get rawRulesJson => _rawRulesJson;

  /// Combined JSON snapshot suitable for mirroring into `NativeContentRules`.
  String? get mergedNativeRulesJson {
    if (_rawConfigJson == null) return null;
    try {
      final base = jsonDecode(_rawConfigJson!) as Map<String, dynamic>;
      base['domainCategories'] = _config.domainCategories;
      base['treatFocusMusicAsDeepWork'] = effectiveFocusMusicAsDeepWork;
      if (_podcastCategoryOverride != null) {
        base['podcastCategory'] = _podcastCategoryOverride;
      }
      return jsonEncode(base);
    } catch (_) {
      return _rawConfigJson;
    }
  }

  Future<void> loadFromAsset([
    String assetPath = 'assets/content_keywords.json',
    String domainsAssetPath = 'assets/domain_categories.json',
    String rulesAssetPath = 'assets/content_rules.json',
  ]) async {
    final kwRaw = await rootBundle.loadString(assetPath);
    String? domainsRaw;
    String? rulesRaw;
    try {
      domainsRaw = await rootBundle.loadString(domainsAssetPath);
    } catch (_) {}
    try {
      rulesRaw = await rootBundle.loadString(rulesAssetPath);
    } catch (_) {}
    loadFromJsonStrings(
      keywordsJson: kwRaw,
      domainsJson: domainsRaw,
      rulesJson: rulesRaw,
    );
  }

  void loadFromJsonString(String rawJson) {
    loadFromJsonStrings(keywordsJson: rawJson);
  }

  void loadFromJsonStrings({
    required String keywordsJson,
    String? domainsJson,
    String? rulesJson,
  }) {
    _rawConfigJson = keywordsJson;
    _rawDomainsJson = domainsJson;
    _rawRulesJson = rulesJson;

    final kwDecoded = jsonDecode(keywordsJson) as Map<String, dynamic>;
    final extraDomains = <String, String>{};
    if (domainsJson != null && domainsJson.trim().isNotEmpty) {
      final domDecoded = jsonDecode(domainsJson) as Map<String, dynamic>;
      final rawMap =
          (domDecoded['domains'] as Map?)?.cast<String, dynamic>() ??
              (domDecoded['domainCategories'] as Map?)?.cast<String, dynamic>() ??
              const <String, dynamic>{};
      for (final e in rawMap.entries) {
        extraDomains[e.key.trim().toLowerCase()] = e.value.toString();
      }
    }

    final extraRules = <ExtensibleAppRule>[];
    if (rulesJson != null && rulesJson.trim().isNotEmpty) {
      final rDecoded = jsonDecode(rulesJson) as Map<String, dynamic>;
      final list = rDecoded['rules'] as List? ?? const [];
      for (final item in list.whereType<Map>()) {
        extraRules.add(ExtensibleAppRule.fromJson(Map<String, dynamic>.from(item)));
      }
    }

    _config = ContentKeywordConfig.fromJson(
      kwDecoded,
      extraDomains: extraDomains,
      extraAppRules: extraRules,
    );
  }

  void setPodcastCategory(String categoryId) {
    _podcastCategoryOverride = categoryId;
  }

  void setTreatFocusMusicAsDeepWork(bool enabled) {
    _focusMusicAsDeepWorkOverride = enabled;
  }

  bool get effectiveFocusMusicAsDeepWork =>
      _focusMusicAsDeepWorkOverride ?? _config.treatFocusMusicAsDeepWork;

  String get effectivePodcastCategory =>
      _podcastCategoryOverride ?? _config.podcastCategory;

  /// Extract bare lowercase hostname (e.g. `leetcode.com`) from a URL or
  /// domain string, discarding paths, query strings, and `www.`/`m.` prefixes.
  static String? extractDomain(String? rawUrl) {
    if (rawUrl == null || rawUrl.trim().isEmpty) return null;
    var candidate = rawUrl.trim().toLowerCase();
    final schemeIdx = candidate.indexOf('://');
    if (schemeIdx >= 0) {
      candidate = candidate.substring(schemeIdx + 3);
    }
    final slashIdx = candidate.indexOf('/');
    if (slashIdx >= 0) candidate = candidate.substring(0, slashIdx);
    final queryIdx = candidate.indexOf('?');
    if (queryIdx >= 0) candidate = candidate.substring(0, queryIdx);
    final hashIdx = candidate.indexOf('#');
    if (hashIdx >= 0) candidate = candidate.substring(0, hashIdx);
    final portIdx = candidate.indexOf(':');
    if (portIdx >= 0) candidate = candidate.substring(0, portIdx);

    if (candidate.startsWith('www.')) candidate = candidate.substring(4);
    if (candidate.startsWith('m.')) candidate = candidate.substring(2);
    if (!candidate.contains('.') || candidate.contains(' ')) return null;
    return candidate;
  }

  /// Extract lowercased URL path (e.g. `/shorts/abc`) if present.
  static String? extractUrlPath(String? rawUrl) {
    if (rawUrl == null || rawUrl.trim().isEmpty) return null;
    var candidate = rawUrl.trim().toLowerCase();
    final schemeIdx = candidate.indexOf('://');
    if (schemeIdx >= 0) {
      candidate = candidate.substring(schemeIdx + 3);
    }
    final slashIdx = candidate.indexOf('/');
    if (slashIdx < 0) return null;
    final pathAndQuery = candidate.substring(slashIdx);
    final qIdx = pathAndQuery.indexOf('?');
    return qIdx >= 0 ? pathAndQuery.substring(0, qIdx) : pathAndQuery;
  }

  /// Extract transient search query parameter (`q`, `query`, `p`, `search_query`)
  /// on-device only; never stored.
  static String? extractSearchQuery(String? rawUrl) {
    if (rawUrl == null || rawUrl.trim().isEmpty) return null;
    final uri = Uri.tryParse(rawUrl.trim().contains('://')
        ? rawUrl.trim()
        : 'https://${rawUrl.trim()}');
    if (uri == null || uri.queryParameters.isEmpty) return null;
    for (final key in const ['q', 'query', 'search_query', 'p', 'wd']) {
      final v = uri.queryParameters[key]?.trim();
      if (v != null && v.isNotEmpty) return v;
    }
    return null;
  }

  /// Parse duration tokens like `"45:12"` or `"1:12:04"` to seconds.
  static int? parseDurationSeconds(String? raw) {
    if (raw == null || raw.trim().isEmpty) return null;
    final parts = raw.trim().split(':');
    if (parts.length < 2 || parts.length > 3) return null;
    final nums = parts.map(int.tryParse).toList();
    if (nums.any((n) => n == null || n < 0)) return null;
    if (parts.length == 2) {
      return nums[0]! * 60 + nums[1]!;
    }
    return nums[0]! * 3600 + nums[1]! * 60 + nums[2]!;
  }

  static String channelOverrideKey(String channelName) =>
      'channel:${sha256Hex(channelName.trim().toLowerCase())}';

  static String domainOverrideKey(String domain) =>
      'domain:${domain.trim().toLowerCase()}';

  ExtensibleAppRule? ruleForPackage(String packageId) {
    for (final r in _config.appRules) {
      if (r.packageIds.contains(packageId)) return r;
    }
    return null;
  }

  /// Classify an active YouTube, browser, podcast, Reddit, or reader view.
  ///
  /// Returns `null` when confidence is below threshold so callers fall back to
  /// app-level categorisation.
  ContentClassificationResult? classify({
    required String packageId,
    required String source,
    String? title,
    String? channel,
    String? urlOrDomain,
    String? urlPath,
    String? searchQuery,
    String? categoryChip,
    int? durationSeconds,
    bool isShorts = false,
    bool isLive = false,
    bool hasPlaylist = false,
    Map<String, String> userOverrides = const {},
  }) {
    final domain = extractDomain(urlOrDomain);
    final resolvedPath =
        (urlPath != null && urlPath.isNotEmpty)
            ? urlPath.toLowerCase()
            : extractUrlPath(urlOrDomain);
    final resolvedQuery = (searchQuery != null && searchQuery.trim().isNotEmpty)
        ? searchQuery.trim()
        : extractSearchQuery(urlOrDomain);

    final chKey = (channel != null && channel.trim().isNotEmpty)
        ? channelOverrideKey(channel)
        : null;
    final domKey = domain != null ? domainOverrideKey(domain) : null;

    // 1. User channel/domain override always wins (confidence 1.0)
    if (chKey != null && userOverrides.containsKey(chKey)) {
      final ovCat = userOverrides[chKey]!;
      return ContentClassificationResult(
        category: ovCat,
        confidence: 1.0,
        matchedSignals: const ['user_override:channel'],
        domain: domain,
        overrideKey: chKey,
        contentType: _inferContentType(
          category: ovCat,
          domain: domain,
          path: resolvedPath,
          isShorts: isShorts,
          title: title,
          chip: categoryChip,
        ),
      );
    }
    if (domKey != null && userOverrides.containsKey(domKey)) {
      final ovCat = userOverrides[domKey]!;
      return ContentClassificationResult(
        category: ovCat,
        confidence: 1.0,
        matchedSignals: const ['user_override:domain'],
        domain: domain,
        overrideKey: domKey,
        contentType: _inferContentType(
          category: ovCat,
          domain: domain,
          path: resolvedPath,
          isShorts: isShorts,
          title: title,
          chip: categoryChip,
        ),
      );
    }

    // 2. YouTube Shorts / Reels path -> entertainment immediately
    if (isShorts ||
        (resolvedPath != null &&
            (resolvedPath.startsWith('/shorts') ||
                resolvedPath.contains('/reel/') ||
                resolvedPath.contains('/reels/')))) {
      return ContentClassificationResult(
        category: 'entertainment',
        confidence: 0.96,
        matchedSignals: const ['youtube_shorts'],
        domain: domain,
        overrideKey: chKey ?? domKey,
        contentType: resolvedPath?.contains('/reel') == true ? 'reels' : 'shorts',
      );
    }

    final scores = <String, double>{
      'learning': 0.0,
      'deep_work': 0.0,
      'entertainment': 0.0,
      'social': 0.0,
      'utility': 0.0,
    };
    final signalsByCat = <String, List<String>>{};

    void addSignal(String cat, String signal, double weight) {
      scores[cat] = (scores[cat] ?? 0.0) + weight;
      signalsByCat.putIfAbsent(cat, () => []).add(signal);
    }

    final titleLow = (title ?? '').toLowerCase();
    final channelLow = (channel ?? '').toLowerCase();
    final queryLow = (resolvedQuery ?? '').toLowerCase();
    final chipLow = (categoryChip ?? '').toLowerCase();
    final domainLow = domain ?? '';

    final isYouTubeDomain = domain != null &&
        (domain == 'youtube.com' ||
            domain == 'youtu.be' ||
            domain.endsWith('.youtube.com'));
    final isSearchEnginePage = domain != null &&
        (_searchDomains.contains(domain) ||
            (isYouTubeDomain &&
                (resolvedPath?.startsWith('/results') == true ||
                    resolvedPath?.startsWith('/search') == true)));
    final isGitHubIoBlog = domain != null && domain.endsWith('.github.io');
    final isNewsDomain = domain != null && _newsDomains.contains(domain);

    // 3. Domain map lookup (skip YouTube so video signals decide, skip *.github.io personal blogs)
    if (domain != null && !isYouTubeDomain && !isGitHubIoBlog) {
      final mappedDomainCat = _lookupDomain(domain);
      if (mappedDomainCat != null) {
        if (isSearchEnginePage) {
          // Search engine base utility weight is mild so query/title wins when informative
          addSignal('utility', 'search_domain:$domain', 1.4);
        } else if (isNewsDomain) {
          addSignal(mappedDomainCat, 'news_domain:$domain', 2.0);
        } else {
          addSignal(mappedDomainCat, 'domain:$domain', 3.5);
        }
      }
    }

    // 4. URL path structural cues
    if (resolvedPath != null) {
      if (domain == 'github.com' &&
          (resolvedPath.contains('/pull') ||
              resolvedPath.contains('/issues') ||
              resolvedPath.contains('/blob/') ||
              resolvedPath.contains('/tree/') ||
              resolvedPath.contains('/commit'))) {
        addSignal('deep_work', 'path:github_code', 2.2);
      } else if (resolvedPath.contains('/docs') ||
          resolvedPath.contains('/tutorial') ||
          resolvedPath.contains('/learn') ||
          resolvedPath.contains('/course') ||
          resolvedPath.contains('/lecture') ||
          resolvedPath.contains('/wiki/')) {
        addSignal('learning', 'path:docs_or_course', 2.2);
      } else if (resolvedPath.contains('/watch') &&
          domain != null &&
          domain != 'youtube.com') {
        addSignal('entertainment', 'path:watch', 1.2);
      }
    }

    // 5. GitHub-hosted blog vs repository disambiguation
    if (isGitHubIoBlog) {
      final hasTechOrStudyKw = _hasAnyKeyword(
        '$titleLow $resolvedPath',
        [
          ...(_config.keywords['learning'] ?? const []),
          ...(_config.keywords['deep_work'] ?? const []),
        ],
      );
      if (hasTechOrStudyKw) {
        addSignal('learning', 'github_io:tech_blog', 2.2);
      }
    }

    // 5b. Reddit subreddit context (in-browser /r/ or in-app Reddit title)
    if (domain == 'reddit.com' ||
        domain == 'old.reddit.com' ||
        packageId == 'com.reddit.frontpage' ||
        packageId == 'com.rubenmayayo.reddit') {
      final subSource = '${resolvedPath ?? ''} $titleLow';
      const productiveSubs = [
        'r/machinelearning',
        'r/learnprogramming',
        'r/cscareerquestions',
        'r/flutterdev',
        'r/programming',
        'r/rust',
        'r/science',
        'r/datascience',
        'r/algorithms',
        'r/askscience',
        'r/askhistorians',
      ];
      if (productiveSubs.any(subSource.contains)) {
        addSignal('learning', 'reddit:productive_sub', 4.2);
      } else if (subSource.contains('r/memes') ||
          subSource.contains('r/funny') ||
          subSource.contains('r/dankmemes') ||
          subSource.contains('r/gaming')) {
        addSignal('entertainment', 'reddit:entertainment_sub', 2.4);
      }
    }

    // 6. Focus / study music preference (e.g. "lofi study music")
    final treatFocusMusicAsDw = effectiveFocusMusicAsDeepWork;
    bool matchedFocusMusic = false;
    for (final rule in _config.focusMusicKeywords) {
      if (_matchesTerm(titleLow, rule.term) ||
          _matchesTerm(channelLow, rule.term) ||
          _matchesTerm(queryLow, rule.term)) {
        matchedFocusMusic = true;
        addSignal(
          treatFocusMusicAsDw ? 'deep_work' : 'entertainment',
          'focus_music:${rule.term}',
          rule.weight,
        );
      }
    }
    if (matchedFocusMusic) {
      if (treatFocusMusicAsDw) {
        addSignal('deep_work', 'focus_music_deep_work_enabled', 3.6);
      } else if (_matchesTerm(titleLow, 'lofi') ||
          _matchesTerm(titleLow, 'lo-fi') ||
          _matchesTerm(titleLow, 'study music') ||
          _matchesTerm(titleLow, 'study beats') ||
          _matchesTerm(titleLow, 'beats')) {
        // Balance accidental "study" boost inside "lofi study beats" when option is OFF
        addSignal('entertainment', 'focus_music_default_ent', 2.8);
      }
    }

    // 7. Weighted keyword scoring over title, channel, domain string, search query, chip
    for (final entry in _config.keywords.entries) {
      final cat = entry.key;
      for (final rule in entry.value) {
        if (_matchesTerm(titleLow, rule.term)) {
          addSignal(cat, 'title:${rule.term}', rule.weight);
        }
        if (_matchesTerm(channelLow, rule.term)) {
          addSignal(cat, 'channel:${rule.term}', rule.weight * 1.15);
        }
        if (_matchesTerm(queryLow, rule.term)) {
          addSignal(cat, 'query:${rule.term}', rule.weight * 1.1);
        }
        if (_matchesTerm(chipLow, rule.term)) {
          addSignal(cat, 'chip:${rule.term}', rule.weight * 0.9);
        }
        if (_matchesTerm(domainLow, rule.term)) {
          addSignal(cat, 'domain_kw:${rule.term}', rule.weight * 0.8);
        }
      }
    }

    // 8. Category chip / Live / Playlist / Long-form duration cues
    if (chipLow.isNotEmpty) {
      if (chipLow.contains('education') ||
          chipLow.contains('science') ||
          chipLow.contains('how-to') ||
          chipLow.contains('learning')) {
        addSignal('learning', 'chip:$chipLow', 2.0);
      } else if (chipLow.contains('gaming') ||
          chipLow.contains('comedy') ||
          chipLow.contains('music') ||
          chipLow.contains('entertainment') ||
          chipLow.contains('sports') ||
          chipLow.contains('movies')) {
        addSignal('entertainment', 'chip:$chipLow', 2.2);
      }
    }

    final appRule = ruleForPackage(packageId);
    final longThreshold = appRule?.longFormBoostMinSeconds ?? defaultLongFormMinSeconds;
    final longWeight = appRule?.longFormBoostWeight ?? 1.6;
    if (durationSeconds != null && durationSeconds >= longThreshold) {
      // Only raise learning probability when not clearly entertainment/movie/vlog/music
      if (scores['entertainment']! <= 2.5) {
        addSignal('learning', 'duration:long_form_30m+', longWeight);
      }
    }
    if (hasPlaylist && scores['learning']! > 0) {
      addSignal('learning', 'playlist_context', 0.8);
    }
    if (isLive && scores['learning']! <= 0 && scores['deep_work']! <= 0) {
      addSignal('entertainment', 'live_stream', 1.4);
    }

    // Configurable podcast classification (educational podcasts still lean learning)
    if (_matchesTerm(titleLow, 'podcast') ||
        _matchesTerm(channelLow, 'podcast')) {
      final hasProdContext =
          scores['learning']! >= 2.0 || scores['deep_work']! >= 2.0;
      if (hasProdContext) {
        addSignal('learning', 'podcast:educational', 2.6);
      } else {
        addSignal(effectivePodcastCategory, 'podcast', 2.4);
      }
    }

    final ranked = scores.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    if (ranked.isEmpty || ranked.first.value <= 0.0) {
      return null;
    }

    final top = ranked.first;
    final topGroup = _macroGroup(top.key);
    // Use strongest score from a DIFFERENT macro-group (productive vs leisure vs
    // utility) so sibling splits (e.g. learning + deep_work or social +
    // entertainment) don't artificially collapse confidence below threshold.
    double crossGroupSecond = 0.0;
    for (final entry in ranked.skip(1)) {
      if (_macroGroup(entry.key) != topGroup) {
        crossGroupSecond = entry.value;
        break;
      }
    }
    final margin = (top.value - crossGroupSecond) / (top.value + 1e-6);
    var confidence = ((top.value / (top.value + 1.5)) * (0.5 + 0.5 * margin))
        .clamp(0.0, 0.99);

    if (confidence < _config.confidenceThreshold) {
      return null;
    }

    return ContentClassificationResult(
      category: top.key,
      confidence: confidence,
      matchedSignals: signalsByCat[top.key] ?? const [],
      domain: domain,
      overrideKey: chKey ?? domKey,
      contentType: _inferContentType(
        category: top.key,
        domain: domain,
        path: resolvedPath,
        isShorts: isShorts,
        title: titleLow,
        chip: chipLow,
        hasQuery: resolvedQuery != null,
        isFocusMusic: matchedFocusMusic,
      ),
    );
  }

  static String _macroGroup(String cat) => switch (cat) {
        'learning' || 'deep_work' => 'productive',
        'entertainment' || 'social' => 'leisure',
        _ => 'utility',
      };

  static String _inferContentType({
    required String category,
    String? domain,
    String? path,
    bool isShorts = false,
    String? title,
    String? chip,
    bool hasQuery = false,
    bool isFocusMusic = false,
  }) {
    if (isShorts || path?.startsWith('/shorts') == true) return 'shorts';
    if (isFocusMusic) return 'music';
    final lowTitle = (title ?? '').toLowerCase();
    final lowChip = (chip ?? '').toLowerCase();
    if (_matchesTerm(lowTitle, 'podcast') || _matchesTerm(lowChip, 'podcast')) {
      return 'podcast';
    }
    if (_matchesTerm(lowTitle, 'song') ||
        _matchesTerm(lowTitle, 'music video') ||
        domain == 'spotify.com' ||
        domain == 'music.youtube.com') {
      return 'music';
    }
    if (hasQuery) return 'search';
    if (domain != null && _newsDomains.contains(domain)) return 'news';
    return switch (category) {
      'learning' =>
        _matchesTerm(lowTitle, 'lecture') || _matchesTerm(lowTitle, 'course')
            ? 'lecture'
            : (domain?.startsWith('docs.') == true ? 'docs' : 'tutorial'),
      'deep_work' => domain == 'github.com' || domain == 'gitlab.com'
          ? 'coding'
          : 'deep_work',
      'social' => 'social',
      _ => 'entertainment',
    };
  }

  bool _hasAnyKeyword(String text, List<ContentKeywordRule> rules) {
    for (final r in rules) {
      if (_matchesTerm(text, r.term)) return true;
    }
    return false;
  }

  String? _lookupDomain(String domain) {
    if (domain.startsWith('docs.')) return 'learning';
    if (_config.domainCategories.containsKey(domain)) {
      return _config.domainCategories[domain];
    }
    for (final entry in _config.domainCategories.entries) {
      if (domain.endsWith('.${entry.key}')) {
        return entry.value;
      }
    }
    return null;
  }

  static final Map<String, RegExp> _termRegexCache = {};

  /// Match [term] on token boundaries (prevents e.g. `exam` matching `example`
  /// or `gate` matching `navigate`).
  static bool _matchesTerm(String text, String term) {
    if (text.isEmpty || term.isEmpty) return false;
    final pattern = _termRegexCache.putIfAbsent(
      term,
      () => RegExp(
        '(?<![a-z0-9])${RegExp.escape(term)}(?![a-z0-9])',
        caseSensitive: false,
      ),
    );
    return pattern.hasMatch(text);
  }

  /// Splits each package's [appTotalMinutes] across recorded [sessions],
  /// assigning any unclassified remainder to [appDefaultCategories].
  static Map<String, Map<String, int>> splitAppUsageByContent({
    required Map<String, int> appTotalMinutes,
    required Map<String, String> appDefaultCategories,
    required List<ContentSessionRecord> sessions,
  }) {
    final rawByPkgCat = <String, Map<String, int>>{};
    for (final s in sessions) {
      final mins = s.durationMinutes;
      if (mins <= 0) continue;
      final pkgMap = rawByPkgCat.putIfAbsent(s.packageId, () => {});
      pkgMap[s.category] = (pkgMap[s.category] ?? 0) + mins;
    }

    final result = <String, Map<String, int>>{};
    for (final entry in appTotalMinutes.entries) {
      final pkg = entry.key;
      final total = entry.value;
      if (total <= 0) continue;

      final defaultCat = appDefaultCategories[pkg] ?? 'utility';
      final contentMap = rawByPkgCat[pkg];
      if (contentMap == null || contentMap.isEmpty) {
        result[pkg] = {defaultCat: total};
        continue;
      }

      final sessionSum = contentMap.values.fold<int>(0, (a, b) => a + b);
      if (sessionSum <= 0) {
        result[pkg] = {defaultCat: total};
        continue;
      }

      final split = <String, int>{};
      if (sessionSum <= total) {
        split.addAll(contentMap);
        final remainder = total - sessionSum;
        if (remainder > 0) {
          split[defaultCat] = (split[defaultCat] ?? 0) + remainder;
        }
      } else {
        // Scale down proportionally so sum matches total app minutes
        int assigned = 0;
        final keys = contentMap.keys.toList();
        for (int i = 0; i < keys.length; i++) {
          final k = keys[i];
          if (i == keys.length - 1) {
            final rem = math.max(0, total - assigned);
            if (rem > 0) split[k] = rem;
          } else {
            final scaled = ((contentMap[k]! / sessionSum) * total).round();
            if (scaled > 0) {
              split[k] = scaled;
              assigned += scaled;
            }
          }
        }
      }
      result[pkg] = split;
    }
    return result;
  }

  /// Standard FIPS 180-4 SHA-256 hex digest (matches Kotlin MessageDigest).
  static String sha256Hex(String input) {
    final bytes = utf8.encode(input);
    const k = <int>[
      0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5,
      0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3, 0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174,
      0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
      0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967,
      0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85,
      0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
      0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3,
      0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208, 0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2,
    ];
    final h = <int>[
      0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a,
      0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19,
    ];

    final bitLen = bytes.length * 8;
    final paddedLen = ((bytes.length + 9 + 63) ~/ 64) * 64;
    final padded = Uint8List(paddedLen)..setAll(0, bytes);
    padded[bytes.length] = 0x80;
    final bd = ByteData.sublistView(padded);
    bd.setUint64(paddedLen - 8, bitLen, Endian.big);

    final w = List<int>.filled(64, 0);
    for (int offset = 0; offset < paddedLen; offset += 64) {
      for (int i = 0; i < 16; i++) {
        w[i] = bd.getUint32(offset + i * 4, Endian.big);
      }
      for (int i = 16; i < 64; i++) {
        final s0 = _rotr(w[i - 15], 7) ^ _rotr(w[i - 15], 18) ^ (w[i - 15] >>> 3);
        final s1 = _rotr(w[i - 2], 17) ^ _rotr(w[i - 2], 19) ^ (w[i - 2] >>> 10);
        w[i] = (w[i - 16] + s0 + w[i - 7] + s1) & 0xffffffff;
      }
      var a = h[0], b = h[1], c = h[2], d = h[3];
      var e = h[4], f = h[5], g = h[6], hh = h[7];

      for (int i = 0; i < 64; i++) {
        final s1 = _rotr(e, 6) ^ _rotr(e, 11) ^ _rotr(e, 25);
        final ch = (e & f) ^ ((~e & 0xffffffff) & g);
        final temp1 = (hh + s1 + ch + k[i] + w[i]) & 0xffffffff;
        final s0 = _rotr(a, 2) ^ _rotr(a, 13) ^ _rotr(a, 22);
        final maj = (a & b) ^ (a & c) ^ (b & c);
        final temp2 = (s0 + maj) & 0xffffffff;

        hh = g;
        g = f;
        f = e;
        e = (d + temp1) & 0xffffffff;
        d = c;
        c = b;
        b = a;
        a = (temp1 + temp2) & 0xffffffff;
      }
      h[0] = (h[0] + a) & 0xffffffff;
      h[1] = (h[1] + b) & 0xffffffff;
      h[2] = (h[2] + c) & 0xffffffff;
      h[3] = (h[3] + d) & 0xffffffff;
      h[4] = (h[4] + e) & 0xffffffff;
      h[5] = (h[5] + f) & 0xffffffff;
      h[6] = (h[6] + g) & 0xffffffff;
      h[7] = (h[7] + hh) & 0xffffffff;
    }

    return h.map((v) => v.toRadixString(16).padLeft(8, '0')).join();
  }

  static int _rotr(int x, int n) =>
      ((x >>> n) | (x << (32 - n))) & 0xffffffff;
}

/// Pure-Dart 5-second stability state machine for `content_sessions`.
///
/// - Requires incoming category switches (within an active package) to stay
///   stable for at least [stabilityMs] (`5000ms` default) before splitting a
///   session. Shorter blips (`< 5s`) are discarded and credited continuously to
///   the active segment.
/// - Cleanly closes active segments on app switch, screen off, or service disable.
class ContentSessionTracker {
  static const int defaultStabilityMs = 5000;

  final int stabilityMs;

  _TrackedSegment? _committed;
  _TrackedSegment? _pending;

  ContentSessionTracker({this.stabilityMs = defaultStabilityMs});

  ContentSessionRecord? get activeCommitted => _committed?.toRecord(_committed!.lastSeenTs);
  String? get activeCategory => (_committed ?? _pending)?.category;
  String? get activePackageId => (_committed ?? _pending)?.packageId;
  bool get hasPendingCandidate => _pending != null;
  int? get pendingSinceMs => _pending?.startTs;

  /// Advance state with a newly classified (or null=unresolved) signal at [tsMs].
  /// Returns any completed [ContentSessionRecord] segments that closed cleanly.
  List<ContentSessionRecord> ingest({
    required String packageId,
    required String source,
    required int tsMs,
    ContentClassificationResult? classification,
  }) {
    final completed = <ContentSessionRecord>[];

    // Package changed -> flush existing active state & treat as fresh stream.
    final currentPkg = _committed?.packageId ?? _pending?.packageId;
    if (currentPkg != null && currentPkg != packageId) {
      completed.addAll(closeActive(endTsMs: tsMs));
    }

    if (classification == null) {
      // Unresolved frame: if pending hasn't stabilized, drop pending blip;
      // if committed existed and unresolved holds >= stabilityMs, advance heartbeat
      // only if later closed; brief unresolved (<5s) is attributed to committed.
      if (_pending != null && tsMs - _pending!.startTs < stabilityMs) {
        _pending = null;
      } else if (_pending != null && tsMs - _pending!.startTs >= stabilityMs) {
        _committed = _pending;
        _pending = null;
      }
      return completed;
    }

    final seg = _TrackedSegment(
      packageId: packageId,
      source: source,
      domain: classification.domain,
      category: classification.category,
      confidence: classification.confidence,
      contentType: classification.contentType,
      startTs: tsMs,
      lastSeenTs: tsMs,
    );

    if (_committed == null) {
      if (_pending == null) {
        _pending = seg;
        return completed;
      }
      if (_pending!.category == seg.category && _pending!.domain == seg.domain) {
        _pending!.lastSeenTs = tsMs;
        if (tsMs - _pending!.startTs >= stabilityMs) {
          _committed = _pending;
          _pending = null;
        }
      } else {
        // Still within initial 5s: reset candidate to latest stable intent
        _pending = seg;
      }
      return completed;
    }

    // Committed segment matches incoming category + domain -> continue seamlessly
    // and cancel any sub-5s blip candidate.
    if (_committed!.category == seg.category &&
        (_committed!.domain == seg.domain || seg.domain == null)) {
      _committed!.lastSeenTs = tsMs;
      _committed!.confidence =
          math.max(_committed!.confidence, seg.confidence);
      _pending = null;
      return completed;
    }

    // Incoming category or domain differs from committed: require `stabilityMs`
    // before switching.
    if (_pending == null ||
        _pending!.category != seg.category ||
        _pending!.domain != seg.domain) {
      _pending = seg;
      return completed;
    }

    _pending!.lastSeenTs = tsMs;
    if (tsMs - _pending!.startTs >= stabilityMs) {
      // Stable >= 5s! Close committed cleanly at pending start and switch.
      if (_pending!.startTs > _committed!.startTs) {
        completed.add(_committed!.toRecord(_pending!.startTs));
      }
      _committed = _pending;
      _pending = null;
    }
    return completed;
  }

  /// Promote a pending candidate after [stabilityMs] elapses with no conflicting blip
  /// (for example when user silently watches a single video for >5s).
  List<ContentSessionRecord> checkStabilityTimeout(int nowMs) {
    final completed = <ContentSessionRecord>[];
    if (_pending != null && nowMs - _pending!.startTs >= stabilityMs) {
      if (_committed != null && _pending!.startTs > _committed!.startTs) {
        completed.add(_committed!.toRecord(_pending!.startTs));
      }
      _committed = _pending;
      _committed!.lastSeenTs = nowMs;
      _pending = null;
    }
    return completed;
  }

  /// Close all active state on app switch, screen off, or service disabled.
  List<ContentSessionRecord> closeActive({required int endTsMs}) {
    final completed = <ContentSessionRecord>[];
    completed.addAll(checkStabilityTimeout(endTsMs));
    if (_committed != null && endTsMs > _committed!.startTs) {
      completed.add(_committed!.toRecord(endTsMs));
    }
    _committed = null;
    _pending = null;
    return completed;
  }
}

class _TrackedSegment {
  final String packageId;
  final String source;
  final String? domain;
  final String category;
  double confidence;
  final String contentType;
  final int startTs;
  int lastSeenTs;

  _TrackedSegment({
    required this.packageId,
    required this.source,
    this.domain,
    required this.category,
    required this.confidence,
    required this.contentType,
    required this.startTs,
    required this.lastSeenTs,
  });

  ContentSessionRecord toRecord(int endTs) => ContentSessionRecord(
        packageId: packageId,
        source: source,
        domain: domain,
        category: category,
        startTs: startTs,
        endTs: endTs,
        confidence: confidence,
        contentType: contentType,
      );
}
