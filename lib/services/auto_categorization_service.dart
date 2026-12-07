import 'dart:convert';
import 'dart:developer' as developer;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tflite_flutter/tflite_flutter.dart';
import '../models/category_suggestion.dart';
import 'local_db_service.dart';

/// Optional custom inference runner for unit testing in headless environments
/// without native TFLite shared libraries.
typedef TfliteInferenceFn = Future<({int labelIndex, double confidence})?>
    Function(List<int> tokenIds);

/// Phase 2 & v1.4 — On-device app auto-categorization.
///
/// Decision chain (in priority order):
///   1. SQLite user correction     → confidence 1.0, source 'user_correction'
///   2. Curated DB (`app_category_db.json`) → confidence 0.96, source 'curated_db'
///   3. Android `ApplicationInfo.category` (API 26+) → confidence 0.86, source 'os_category'
///   4. Calibrated TFLite CNN (prob >= 0.65 & margin >= 0.15) → source 'tflite'
///   5. Longest tightened package-prefix match → confidence 0.85, source 'heuristic'
///   6. Word-boundary label/package token match → confidence 0.60, source 'keyword'
///   7. Returns `null`             → surfaced in manual Categorize Apps UI
class AutoCategorizationService {
  static const int currentCategorizerVersion = 2;
  static const String kCategorizerVersionKey = 'categorizer_version';

  final LocalDbService _db;
  final TfliteInferenceFn? customRunner;
  final Map<String, String>? curatedDbOverride;

  static Map<String, String>? _sharedCuratedDb;
  static bool _sharedCuratedLoadFailed = false;

  // ── Category index ↔ ID mapping (must match model output order) ──
  static const List<String> _categoryLabels = [
    'deep_work',      // index 0
    'social',         // index 1
    'learning',       // index 2
    'entertainment',  // index 3
    'utility',        // index 4
  ];

  // Calibrated confidence threshold + top-1 vs top-2 margin threshold.
  static const double _tfliteConfidenceThreshold = 0.65;
  static const double _tfliteMarginThreshold = 0.15;

  // ── Package-prefix heuristic table (longest prefix checked first) ─
  // Deliberately avoids broad OEM prefixes like `com.samsung.android` /
  // `com.miui` / `com.oneplus` that misclassified OEM notes/browsers/health.
  static const Map<String, int> _packagePrefixTable = {
    // Deep Work (0)
    'com.google.android.apps.docs.editors': 0,
    'com.google.android.apps.meetings': 0,
    'com.google.android.apps.tasks': 0,
    'com.samsung.android.app.notes': 0,
    'notion.id': 0,
    'com.notion': 0,
    'md.obsidian': 0,
    'com.obsidianmd': 0,
    'com.microsoft.office.word': 0,
    'com.microsoft.office.excel': 0,
    'com.microsoft.office.powerpoint': 0,
    'com.microsoft.office.onenote': 0,
    'com.microsoft.office': 0,
    'com.microsoft.teams': 0,
    'com.microsoft.todos': 0,
    'com.microsoft.planner': 0,
    'com.microsoft.copilot': 0,
    'com.google.android.apps.slides': 0,
    'com.google.android.apps.sheets': 0,
    'com.todoist': 0,
    'com.ticktick': 0,
    'com.anydo': 0,
    'com.evernote': 0,
    'com.roamresearch': 0,
    'com.slack': 0,
    'us.zoom': 0,
    'com.github': 0,
    'com.gitlab': 0,
    'com.figma': 0,
    'com.canva': 0,
    'com.openai.chatgpt': 0,
    'com.anthropic.claude': 0,
    'ai.perplexity': 0,
    'com.atlassian': 0,
    'com.trello': 0,
    'com.asana': 0,
    'co.mangotechnologies.clickup': 0,
    'com.linear': 0,
    'cc.forestapp': 0,
    // Social (1)
    'com.instagram': 1,
    'com.facebook': 1,
    'com.twitter': 1,
    'com.snapchat': 1,
    'com.zhiliaoapp': 1,
    'com.ss.android.ugc': 1,
    'com.whatsapp': 1,
    'com.linkedin': 1,
    'com.bereal': 1,
    'com.discord': 1,
    'com.reddit': 1,
    'com.tumblr': 1,
    'com.pinterest': 1,
    'com.telegram': 1,
    'org.telegram': 1,
    'com.quora': 1,
    'com.threads': 1,
    'xyz.blueskyweb': 1,
    'org.joinmastodon': 1,
    'in.mohalla': 1,
    'io.chingari': 1,
    'com.koo': 1,
    'com.tinder': 1,
    'com.bumble': 1,
    'co.hinge': 1,
    'com.shaadi': 1,
    'com.jeevansathi': 1,
    'com.bharatmatrimony': 1,
    'org.thoughtcrime.securesms': 1,
    'jp.naver.line': 1,
    'com.viber': 1,
    'com.kakao': 1,
    'com.tencent.mm': 1,
    // Learning (2)
    'com.duolingo': 2,
    'org.coursera': 2,
    'com.coursera': 2,
    'com.udemy': 2,
    'org.edx': 2,
    'org.khanacademy': 2,
    'com.quizlet': 2,
    'com.memrise': 2,
    'com.babbel': 2,
    'com.busuu': 2,
    'com.google.android.apps.classroom': 2,
    'com.google.android.apps.books': 2,
    'de.linguee': 2,
    'com.unacademy': 2,
    'xyz.penpencil.physicswala': 2,
    'com.byjus': 2,
    'com.vedantu': 2,
    'com.doubtnut': 2,
    'com.testbook': 2,
    'com.adda247': 2,
    'com.allen.digital': 2,
    'com.aakash': 2,
    'com.leetcode': 2,
    'com.hackerrank': 2,
    'com.geeksforgeeks': 2,
    'org.geeksforgeeks': 2,
    'com.sololearn': 2,
    'com.getmimo': 2,
    'com.codecademy': 2,
    'com.datacamp': 2,
    'com.ichi2.anki': 2,
    'com.microblink.photomath': 2,
    'com.wolfram': 2,
    'org.geogebra': 2,
    'com.desmos': 2,
    'com.symbolab': 2,
    'com.amazon.kindle': 2,
    'com.kobobooks': 2,
    'com.scribd': 2,
    'com.blinkist': 2,
    'com.getheadway': 2,
    'org.wikipedia': 2,
    'com.medium': 2,
    'com.ted': 2,
    'com.brilliant': 2,
    // Entertainment (3)
    'com.google.android.youtube': 3,
    'com.google.android.apps.youtube.music': 3,
    'com.google.android.apps.youtube.kids': 3,
    'com.netflix': 3,
    'com.spotify': 3,
    'com.amazon.avod': 3,
    'in.startv.hotstar': 3,
    'com.disney.disneyplus': 3,
    'com.hotstar': 3,
    'com.jio.media': 3,
    'com.jio.jioplay': 3,
    'com.sonyliv': 3,
    'com.graymatrix.did': 3,
    'com.mxtech': 3,
    'com.crunchyroll': 3,
    'com.hulu': 3,
    'tv.danmaku.bili': 3,
    'tv.twitch': 3,
    'com.soundcloud': 3,
    'com.gaana': 3,
    'com.bsbportal.music': 3,
    'com.apple.android.music': 3,
    'com.amazon.mp3': 3,
    'com.audible': 3,
    'com.storytel': 3,
    'com.naver.linewebtoon': 3,
    'wp.wattpad': 3,
    'com.pratilipi': 3,
    'com.pubg': 3,
    'com.tencent.ig': 3,
    'com.dts.freefire': 3,
    'com.activision.callofduty': 3,
    'com.supercell': 3,
    'com.roblox': 3,
    'com.mojang': 3,
    'com.miHoYo': 3,
    'com.nianticlabs.pokemongo': 3,
    'com.chess': 3,
    'org.lichess': 3,
    'com.ludo.king': 3,
    'com.king.candycrush': 3,
    'com.cricbuzz': 3,
    'com.july.cricinfo': 3,
    'com.dream11': 3,
    'com.fancode': 3,
    'com.bt.bms': 3,
    'com.imdb': 3,
    'com.letterboxd': 3,
    'com.kukufm': 3,
    // Utility (4)
    'com.google.android.apps.nbu.paisa': 4,
    'com.google.android.apps.nbu.files': 4,
    'com.google.android.apps.maps': 4,
    'com.google.android.apps.photos': 4,
    'com.google.android.apps.docs': 4,
    'com.google.android.apps.translate': 4,
    'com.google.android.apps.messaging': 4,
    'com.google.android.gm': 4,
    'com.google.android.calendar': 4,
    'com.google.android.keep': 4,
    'com.google.android.contacts': 4,
    'com.google.android.dialer': 4,
    'com.google.android.deskclock': 4,
    'com.google.android.calculator': 4,
    'com.microsoft.office.outlook': 4,
    'com.microsoft.skydrive': 4,
    'com.microsoft.emmx': 4,
    'com.paypal': 4,
    'net.one97.paytm': 4,
    'com.phonepe': 4,
    'in.org.npci.upiapp': 4,
    'com.dreamplug': 4,
    'com.nextbillion.groww': 4,
    'com.zerodha': 4,
    'in.upstox': 4,
    'com.Splitwise': 4,
    'in.swiggy': 4,
    'com.application.zomato': 4,
    'com.grofers': 4,
    'com.zeptoconsumerapp': 4,
    'com.bigbasket': 4,
    'in.amazon.mShop': 4,
    'com.amazon.mShop': 4,
    'com.flipkart': 4,
    'com.myntra': 4,
    'com.ril.ajio': 4,
    'com.meesho': 4,
    'com.ubercab': 4,
    'com.olacabs': 4,
    'com.rapido': 4,
    'com.whereismytrain': 4,
    'cris.org.in': 4,
    'in.redbus': 4,
    'com.makemytrip': 4,
    'com.goibibo': 4,
    'com.booking': 4,
    'com.airbnb': 4,
    'com.android.chrome': 4,
    'org.mozilla': 4,
    'com.brave.browser': 4,
    'com.opera': 4,
    'com.sec.android.app.sbrowser': 4,
    'com.sec.android.gallery3d': 4,
    'com.sec.android.app.shealth': 4,
    'com.duckduckgo': 4,
    'com.truecaller': 4,
    'com.jio.myjio': 4,
    'com.myairtelapp': 4,
    'com.dropbox': 4,
    'com.onepassword': 4,
    'com.x8bit.bitwarden': 4,
    'com.adobe.scan': 4,
    'com.intsig.camscanner': 4,
    'com.android.settings': 4,
    'com.samsung.android.messaging': 4,
    'com.samsung.android.dialer': 4,
    'com.samsung.android.calendar': 4,
  };

  static final List<MapEntry<String, int>> _sortedPrefixes = () {
    final list = _packagePrefixTable.entries
        .map((e) => MapEntry(e.key.toLowerCase(), e.value))
        .toList()
      ..sort((a, b) => b.key.length.compareTo(a.key.length));
    return list;
  }();

  // Multi-word phrase rules evaluated strictly with word boundaries before tokens.
  static const Map<String, int> _phraseKeywordTable = {
    'google meet': 0,
    'microsoft teams': 0,
    'zoom workplace': 0,
    'deep work': 0,
    'focus timer': 0,
    'time tracker': 0,
    'pomodoro timer': 0,
    'play books': 2,
    'khan academy': 2,
    'call of duty': 3,
    'prime video': 3,
    'apple music': 3,
    'apple tv': 3,
    'book my show': 3,
    'google pay': 4,
    'google drive': 4,
    'google maps': 4,
    'google photos': 4,
    'file manager': 4,
    'speed test': 4,
  };

  // Single-word whole-token keyword dictionary (no raw substring collisions).
  static const Map<String, int> _wordKeywordTable = {
    // Deep Work (0)
    'note': 0, 'notes': 0, 'task': 0, 'tasks': 0, 'todo': 0,
    'kanban': 0, 'sprint': 0, 'work': 0, 'workspace': 0, 'code': 0,
    'coding': 0, 'git': 0, 'terminal': 0, 'write': 0, 'writer': 0,
    'plan': 0, 'planner': 0, 'focus': 0, 'pomodoro': 0, 'project': 0,
    'projects': 0, 'office': 0, 'spreadsheet': 0, 'docs': 0, 'slides': 0,
    // Social (1)
    'chat': 1, 'messenger': 1, 'message': 1, 'messaging': 1, 'social': 1,
    'dating': 1, 'matrimony': 1, 'friend': 1, 'friends': 1, 'community': 1,
    'forum': 1,
    // Learning (2)
    'learn': 2, 'learning': 2, 'course': 2, 'courses': 2, 'study': 2,
    'tutor': 2, 'quiz': 2, 'flashcard': 2, 'flashcards': 2, 'lesson': 2,
    'lessons': 2, 'edu': 2, 'school': 2, 'academy': 2, 'exam': 2,
    'prep': 2, 'dictionary': 2, 'encyclopedia': 2, 'reader': 2,
    'ebook': 2, 'ebooks': 2, 'math': 2, 'calculus': 2,
    // Entertainment (3)
    'game': 3, 'games': 3, 'gaming': 3, 'movie': 3, 'movies': 3,
    'stream': 3, 'streaming': 3, 'music': 3, 'podcast': 3, 'podcasts': 3,
    'radio': 3, 'tv': 3, 'cinema': 3, 'anime': 3, 'manga': 3,
    'comics': 3, 'comic': 3, 'fantasy': 3, 'cricket': 3,
    // Utility (4)
    'bank': 4, 'banking': 4, 'pay': 4, 'payments': 4, 'upi': 4,
    'wallet': 4, 'finance': 4, 'invest': 4, 'stocks': 4, 'trading': 4,
    'map': 4, 'maps': 4, 'navigation': 4, 'cab': 4, 'taxi': 4, 'ride': 4,
    'train': 4, 'flight': 4, 'hotel': 4, 'food': 4, 'delivery': 4,
    'grocery': 4, 'shop': 4, 'shopping': 4, 'mail': 4, 'email': 4,
    'browser': 4, 'file': 4, 'files': 4, 'scan': 4, 'scanner': 4,
    'camera': 4, 'gallery': 4, 'clock': 4, 'alarm': 4, 'weather': 4,
    'calculator': 4, 'password': 4, 'authenticator': 4, 'vpn': 4,
    'health': 4, 'fitness': 4,
  };

  static final RegExp _wordSplitRe = RegExp(r'[^a-z0-9]+');

  // ── TFLite interpreter (lazy-loaded singleton) ───────────────────
  static const int maxSeqLen = 16;
  static const int padId = 0;
  static const int unkId = 1;

  static final RegExp _splitPattern = RegExp(r'[\s_\-\.]+');
  static final RegExp _camelPattern = RegExp(
    r'(?<=[a-z])(?=[A-Z])|(?<=[A-Z])(?=[A-Z][a-z])|(?<=[a-zA-Z])(?=[0-9])|(?<=[0-9])(?=[a-zA-Z])',
  );
  static const Set<String> _domainSuffixes = {
    'vpn', 'app', 'sms', 'cam', 'gps', 'pdf', 'msg', 'bot', 'doc', 'edu',
  };

  Interpreter? _interpreter;
  Map<String, int>? _vocabToId;
  bool _tfliteAvailable = false;

  AutoCategorizationService(
    this._db, {
    this.customRunner,
    Map<String, int>? initialVocabToId,
    this.curatedDbOverride,
  }) : _vocabToId = initialVocabToId {
    if (customRunner != null && _vocabToId != null) {
      _tfliteAvailable = true;
    }
  }

  /// Whether the TFLite interpreter and vocabulary loaded successfully.
  bool get isTfliteAvailable => _tfliteAvailable;

  /// Map Android `ApplicationInfo.category` integer constant (API 26+)
  /// into an Attention Lens category ID, or `null` if undefined / unmapped.
  static String? mapAndroidOsCategory(int? osCategory) {
    switch (osCategory) {
      case 0: // CATEGORY_GAME
      case 1: // CATEGORY_AUDIO
      case 2: // CATEGORY_VIDEO
        return 'entertainment';
      case 3: // CATEGORY_IMAGE
      case 6: // CATEGORY_MAPS
      case 8: // CATEGORY_ACCESSIBILITY
        return 'utility';
      case 4: // CATEGORY_SOCIAL
        return 'social';
      case 5: // CATEGORY_NEWS
        return 'learning';
      case 7: // CATEGORY_PRODUCTIVITY
        return 'deep_work';
      default:
        return null;
    }
  }

  /// Parse JSON schema produced by `assets/app_category_db.json`.
  @visibleForTesting
  static Map<String, String> parseCuratedDbJson(String raw) {
    final root = jsonDecode(raw) as Map<String, dynamic>;
    final apps = root['apps'] as Map<String, dynamic>? ?? const {};
    return {
      for (final e in apps.entries)
        e.key.trim().toLowerCase(): e.value.toString().trim(),
    };
  }

  /// Seed the curated DB directly in tests without Flutter asset loading.
  @visibleForTesting
  static void setSharedCuratedDbForTest(Map<String, String>? db) {
    _sharedCuratedDb = db;
    _sharedCuratedLoadFailed = false;
  }

  Future<Map<String, String>> _ensureCuratedDb() async {
    if (curatedDbOverride != null) return curatedDbOverride!;
    final cached = _sharedCuratedDb;
    if (cached != null) return cached;
    if (_sharedCuratedLoadFailed) return const {};
    try {
      final raw = await rootBundle.loadString('assets/app_category_db.json');
      final parsed = parseCuratedDbJson(raw);
      _sharedCuratedDb = parsed;
      return parsed;
    } catch (_) {
      _sharedCuratedLoadFailed = true;
      return const {};
    }
  }

  /// Load the curated app catalog, vocabulary, and TFLite model from assets.
  Future<void> initialize() async {
    await _ensureCuratedDb();
    if (_tfliteAvailable) return;
    try {
      _vocabToId ??= await _loadVocabMap();
      if (customRunner != null) {
        _tfliteAvailable = true;
        return;
      }
      _interpreter = await Interpreter.fromAsset(
        'assets/models/categorizer.tflite',
      );
      _tfliteAvailable = true;
      _log('TFLite model loaded (vocab=${_vocabToId!.length} tokens)');
    } catch (e) {
      // Model/native library unavailable or corrupt — fall through to heuristics.
      _tfliteAvailable = false;
      _log('TFLite unavailable, falling back to heuristics: $e');
    }
  }

  Future<Map<String, int>> _loadVocabMap() async {
    final raw = await rootBundle.loadString('assets/models/vocab.txt');
    return parseVocabLines(raw);
  }

  /// Parse `vocab.txt` content into a token → ID map (line index = token ID).
  @visibleForTesting
  static Map<String, int> parseVocabLines(String raw) {
    final lines = raw.split('\n').map((l) => l.trim()).toList();
    if (lines.isNotEmpty && lines.last.isEmpty) {
      lines.removeLast();
    }
    return {
      for (int i = 0; i < lines.length; i++) lines[i]: i,
    };
  }

  /// Combine [appName] and [packageId] identically to the Python pipeline.
  @visibleForTesting
  static String formatModelInput(String appName, String packageId) {
    final a = appName.trim();
    final p = packageId.trim();
    if (a.isNotEmpty && p.isNotEmpty) return '$a $p';
    return a.isNotEmpty ? a : p;
  }

  // ── Public API ───────────────────────────────────────────────────

  /// Suggest a category for a single app using the 6-tier pipeline:
  /// user_correction -> curated_db -> os_category -> calibrated tflite -> heuristic -> keyword -> null.
  Future<CategorySuggestion?> suggest({
    required String appName,
    required String packageId,
    int? osCategory,
  }) async {
    // ── Step 1: User correction always wins ─────────────────────
    final stored = await _db.getCorrectionFor(packageId);
    if (stored != null) {
      _log('tier=user_correction pkg=$packageId cat=$stored conf=1.00');
      return CategorySuggestion(
        appName: appName,
        packageId: packageId,
        suggestedCategory: stored,
        confidenceScore: 1.0,
        source: 'user_correction',
        generatedAt: DateTime.now(),
      );
    }

    // ── Step 2: Bundled curated database (1,150+ real apps) ─────
    if (curatedDbOverride != null || customRunner == null) {
      final dbMap = await _ensureCuratedDb();
      final curated = dbMap[packageId.trim().toLowerCase()];
      if (curated != null && _categoryLabels.contains(curated)) {
        _log('tier=curated_db pkg=$packageId cat=$curated conf=0.96');
        return CategorySuggestion(
          appName: appName,
          packageId: packageId,
          suggestedCategory: curated,
          confidenceScore: 0.96,
          source: 'curated_db',
          generatedAt: DateTime.now(),
        );
      }
    }

    // ── Step 3: Android ApplicationInfo.category (API 26+) ──────
    final mappedOsCat = mapAndroidOsCategory(osCategory);
    if (mappedOsCat != null) {
      _log('tier=os_category pkg=$packageId raw=$osCategory cat=$mappedOsCat');
      return CategorySuggestion(
        appName: appName,
        packageId: packageId,
        suggestedCategory: mappedOsCat,
        confidenceScore: 0.86,
        source: 'os_category',
        generatedAt: DateTime.now(),
      );
    }

    // ── Step 4: Calibrated TFLite inference (confidence + margin) ──
    if (_tfliteAvailable &&
        _vocabToId != null &&
        (_interpreter != null || customRunner != null)) {
      final result = await _runTfliteInference(appName, packageId);
      final margin = result == null
          ? 0.0
          : (result.confidence - result.secondConfidence);
      if (result != null &&
          result.confidence >= _tfliteConfidenceThreshold &&
          margin >= _tfliteMarginThreshold) {
        final cat = _categoryLabels[result.labelIndex];
        _log(
          'tier=tflite pkg=$packageId cat=$cat '
          'conf=${result.confidence.toStringAsFixed(3)} margin=${margin.toStringAsFixed(3)}',
        );
        return CategorySuggestion(
          appName: appName,
          packageId: packageId,
          suggestedCategory: cat,
          confidenceScore: result.confidence,
          source: 'tflite',
          generatedAt: DateTime.now(),
        );
      } else if (result != null) {
        _log(
          'tier=tflite_below_threshold pkg=$packageId '
          'conf=${result.confidence.toStringAsFixed(3)} < $_tfliteConfidenceThreshold',
        );
      }
    }

    // ── Step 5: Longest tightened package-prefix heuristic ──────
    final lowerPkg = packageId.trim().toLowerCase();
    for (final entry in _sortedPrefixes) {
      if (lowerPkg == entry.key ||
          lowerPkg.startsWith('${entry.key}.') ||
          lowerPkg.startsWith(entry.key)) {
        final cat = _categoryLabels[entry.value];
        _log('tier=heuristic pkg=$packageId cat=$cat conf=0.85');
        return CategorySuggestion(
          appName: appName,
          packageId: packageId,
          suggestedCategory: cat,
          confidenceScore: 0.85,
          source: 'heuristic',
          generatedAt: DateTime.now(),
        );
      }
    }

    // ── Step 6: Word-boundary phrase & token keyword matching ────
    final normalizedLabel = appName.toLowerCase().trim();
    for (final entry in _phraseKeywordTable.entries) {
      if (RegExp(r'\b' + RegExp.escape(entry.key) + r'\b')
          .hasMatch(normalizedLabel)) {
        final cat = _categoryLabels[entry.value];
        _log('tier=keyword_phrase pkg=$packageId phrase="${entry.key}" cat=$cat');
        return CategorySuggestion(
          appName: appName,
          packageId: packageId,
          suggestedCategory: cat,
          confidenceScore: 0.68,
          source: 'keyword',
          generatedAt: DateTime.now(),
        );
      }
    }

    final words = normalizedLabel
        .split(_wordSplitRe)
        .where((w) => w.isNotEmpty)
        .toSet();
    for (final entry in _wordKeywordTable.entries) {
      if (words.contains(entry.key)) {
        final cat = _categoryLabels[entry.value];
        _log(
            'tier=keyword pkg=$packageId token="${entry.key}" cat=$cat conf=0.60');
        return CategorySuggestion(
          appName: appName,
          packageId: packageId,
          suggestedCategory: cat,
          confidenceScore: 0.60,
          source: 'keyword',
          generatedAt: DateTime.now(),
        );
      }
    }

    // ── Step 7: Unknown — surface in manual categorization UI ───
    _log('tier=manual pkg=$packageId cat=null');
    return null;
  }

  /// Re-categorizes stored non-user apps in SQLite once per categorizer version
  /// bump, strictly preserving every `user_correction` override.
  Future<int> reconcileCategorizerVersionIfNeeded({
    required SharedPreferences prefs,
    Map<String, int> osCategoriesByPackage = const {},
    List<({String packageId, String appLabel, int osCategory})> knownApps =
        const [],
  }) async {
    final storedVersion = prefs.getInt(kCategorizerVersionKey) ?? 1;
    if (storedVersion >= currentCategorizerVersion) return 0;

    final pendingRows = await _db.getAutoCategorizedAppPackages();
    final metaByPkg = <String, ({String label, int? osCat})>{
      for (final row in pendingRows)
        row.packageId: (
          label: row.appName,
          osCat: osCategoriesByPackage[row.packageId],
        ),
    };
    for (final app in knownApps) {
      metaByPkg.putIfAbsent(
        app.packageId,
        () => (label: app.appLabel, osCat: app.osCategory),
      );
    }

    final updates =
        <String, ({String category, String source, double confidence})>{};
    for (final entry in metaByPkg.entries) {
      final s = await suggest(
        appName: entry.value.label,
        packageId: entry.key,
        osCategory: entry.value.osCat,
      );
      if (s != null && s.source != 'user_correction') {
        updates[entry.key] = (
          category: s.suggestedCategory,
          source: s.source,
          confidence: s.confidenceScore,
        );
      }
    }

    final changed = await _db.updateAutoCategorizedPackages(updates);
    await prefs.setInt(kCategorizerVersionKey, currentCategorizerVersion);
    return changed;
  }

  /// Batch suggest for a list of apps (packageId → appLabel).
  /// Returns only apps where a confident suggestion was made.
  Future<List<CategorySuggestion>> batchSuggest(
    Map<String, String> appMap,
  ) async {
    final results = <CategorySuggestion>[];
    for (final entry in appMap.entries) {
      final s = await suggest(
        packageId: entry.key,
        appName: entry.value,
      );
      if (s != null) results.add(s);
    }
    return results;
  }

  /// Persist a user's manual category decision for [packageId].
  /// This correction is used as ground-truth in all future [suggest] calls.
  Future<void> acceptCorrection(String packageId, String category) async {
    await _db.saveCorrection(packageId, category);
  }

  // ── TFLite helpers ───────────────────────────────────────────────

  /// Tokenise [appName] + [packageId] → run model → return highest-confidence output.
  Future<_InferenceResult?> _runTfliteInference(
    String appName,
    String packageId,
  ) async {
    try {
      final vocabToId = _vocabToId!;
      final combined = formatModelInput(appName, packageId);
      final tokens = tokenize(combined, vocabToId, maxLen: maxSeqLen);

      if (customRunner != null) {
        final out = await customRunner!(tokens);
        if (out == null) return null;
        final approxSecond = out.confidence >= _tfliteConfidenceThreshold
            ? (1.0 - out.confidence) / 4.0
            : out.confidence;
        return _InferenceResult(
          labelIndex: out.labelIndex,
          confidence: out.confidence,
          secondConfidence: approxSecond,
        );
      }

      final interpreter = _interpreter!;

      // Input tensor shape: [1, maxSeqLen] of int32
      final input = [tokens];

      // Output tensor shape: [1, 5] — softmax probability per category
      final output = List.generate(1, (_) => List.filled(5, 0.0));

      interpreter.run(input, output);

      final probs = output[0];
      int bestIdx = 0;
      double bestProb = -1.0;
      double secondProb = -1.0;
      for (int i = 0; i < probs.length; i++) {
        if (probs[i] > bestProb) {
          secondProb = bestProb;
          bestProb = probs[i];
          bestIdx = i;
        } else if (probs[i] > secondProb) {
          secondProb = probs[i];
        }
      }

      return _InferenceResult(
        labelIndex: bestIdx,
        confidence: bestProb,
        secondConfidence: secondProb < 0 ? 0.0 : secondProb,
      );
    } catch (e) {
      _log('TFLite inference error: $e');
      return null;
    }
  }

  /// Convert [text] to a fixed-length list of vocabulary IDs.
  ///
  /// Matches `ml_training/common.py:tokenize()` bit-for-bit:
  ///   - Splits on `[\s_\-\.]+` preserving case first
  ///   - Exact lowercase lookup in [vocabToId]; if OOV, splits CamelCase/digits
  ///     or resolves 2-way/affix compound words; otherwise maps to 1 ([UNK])
  ///   - Truncates to [maxLen] and zero-pads with 0 ([PAD])
  @visibleForTesting
  static List<int> tokenize(
    String text,
    Map<String, int> vocabToId, {
    int maxLen = maxSeqLen,
  }) {
    final rawSegments =
        text.trim().split(_splitPattern).where((s) => s.isNotEmpty);
    final ids = <int>[];

    for (final seg in rawSegments) {
      final low = seg.toLowerCase();
      final exact = vocabToId[low];
      if (exact != null) {
        ids.add(exact);
      } else {
        final camelParts = seg
            .split(_camelPattern)
            .where((p) => p.isNotEmpty)
            .map((p) => p.toLowerCase())
            .toList();
        if (camelParts.length > 1) {
          for (final part in camelParts) {
            final partId = vocabToId[part];
            if (partId != null) {
              ids.add(partId);
            } else {
              ids.addAll(_splitCompoundWord(part, vocabToId));
            }
            if (ids.length >= maxLen) break;
          }
        } else {
          ids.addAll(_splitCompoundWord(low, vocabToId));
        }
      }
      if (ids.length >= maxLen) {
        ids.removeRange(maxLen, ids.length);
        break;
      }
    }

    while (ids.length < maxLen) {
      ids.add(padId);
    }
    return ids;
  }

  static List<int> _splitCompoundWord(
    String word,
    Map<String, int> vocabToId,
  ) {
    final n = word.length;
    if (n >= 7) {
      (int, int)? bestSplit;
      var bestScore = -1;
      for (int i = 3; i < n - 2; i++) {
        final left = word.substring(0, i);
        final right = word.substring(i);
        final leftOk =
            left.length >= 4 || (left.length >= 3 && right.length >= 4);
        final rightOk =
            right.length >= 4 || _domainSuffixes.contains(right);
        final leftId = vocabToId[left];
        final rightId = vocabToId[right];
        if (leftOk && rightOk && leftId != null && rightId != null) {
          final score = left.length < right.length ? left.length : right.length;
          if (score > bestScore) {
            bestScore = score;
            bestSplit = (leftId, rightId);
          }
        }
      }
      if (bestSplit != null) {
        return [bestSplit.$1, bestSplit.$2];
      }
    }

    if (n >= 6) {
      for (int length = n - 1; length >= 3; length--) {
        final suffix = word.substring(n - length);
        final sufId = vocabToId[suffix];
        if ((suffix.length >= 4 || _domainSuffixes.contains(suffix)) &&
            sufId != null) {
          return [sufId];
        }
        final prefix = word.substring(0, length);
        final preId = vocabToId[prefix];
        if (prefix.length >= 4 && preId != null) {
          return [preId];
        }
      }
    }

    return const [unkId];
  }

  static void _log(String message) {
    developer.log(message, name: 'AutoCategorizationService');
  }

  void dispose() {
    _interpreter?.close();
    _interpreter = null;
    _tfliteAvailable = false;
  }
}

// Internal result type — not exposed outside this file.
class _InferenceResult {
  final int labelIndex;
  final double confidence;
  final double secondConfidence;
  const _InferenceResult({
    required this.labelIndex,
    required this.confidence,
    this.secondConfidence = 0.0,
  });
}

// ── Riverpod provider ─────────────────────────────────────────────

final autoCategorizationServiceProvider =
    Provider<AutoCategorizationService>((ref) {
  final db = ref.watch(localDbServiceProvider);
  final service = AutoCategorizationService(db);
  // Initialize asynchronously; methods fall back to heuristics until ready.
  service.initialize();
  ref.onDispose(service.dispose);
  return service;
});
