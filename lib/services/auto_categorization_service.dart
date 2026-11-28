import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:tflite_flutter/tflite_flutter.dart';
import '../models/category_suggestion.dart';
import 'local_db_service.dart';

/// Phase 2, Model 2 — On-device app auto-categorization.
///
/// Decision chain (in priority order):
///   1. SQLite user correction  → confidence 1.0, source 'user'
///   2. TFLite MobileBERT model → confidence from softmax output
///   3. Package-name heuristics → confidence 0.85, source 'heuristic'
///   4. App-label keyword match → confidence 0.60, source 'keyword'
///   5. Returns null            → app shown in manual categorization UI
///
/// The TFLite interpreter is loaded once and cached as a singleton so
/// repeated calls don't pay the 200ms initialization cost.
class AutoCategorizationService {
  final LocalDbService _db;

  // ── Category index ↔ ID mapping (must match model output order) ──
  // IMPORTANT: These are snake_case IDs, NOT display names.
  // The rest of the app (providers, SQLite, wallets) all use these IDs.
  static const List<String> _categoryLabels = [
    'deep_work',      // index 0
    'social',         // index 1
    'learning',       // index 2
    'entertainment',  // index 3
    'utility',        // index 4
  ];

  // Minimum softmax probability to trust the TFLite output.
  // Below this we fall through to heuristics.
  static const double _tfliteConfidenceThreshold = 0.60;

  // ── Package-prefix heuristic table (returns snake_case category IDs) ────
  static const Map<String, int> _packagePrefixTable = {
    // Social
    'com.instagram':       1,
    'com.facebook':        1,
    'com.twitter':         1,
    'com.snapchat':        1,
    'com.zhiliaoapp':      1, // TikTok
    'com.ss.android.ugc':  1, // TikTok alt
    'com.whatsapp':        1,
    'com.linkedin':        1,
    'com.bereal':          1,
    'com.discord':         1,
    'com.reddit':          3, // Primarily entertainment/doom-scroll
    'com.tumblr':          1,
    'com.pinterest':       1,
    'com.telegram':        1,
    'org.telegram':        1,
    // Entertainment
    'com.google.android.youtube': 3,
    'com.netflix':         3,
    'com.spotify':         3,
    'com.amazon.avod':     3, // Prime Video
    'com.hotstar':         3,
    'com.jio.media':       3, // JioCinema
    'com.mxtech':          3, // MX Player
    'com.zhiliao':         3, // Bilibili
    'tv.twitch':           3,
    'com.soundcloud':      3,
    'com.apple.android':   3, // Apple Music
    'com.amazon.mp3':      3,
    // Learning
    'com.duolingo':        2,
    'com.coursera':        2,
    'com.udemy':           2,
    'org.khanacademy':     2,
    'com.quizlet':         2,
    'com.memrise':         2,
    'com.babbel':          2,
    'com.google.android.apps.classroom': 2,
    'de.linguee':          2,
    // Deep Work
    'notion.id':           0,
    'com.notion':          0,
    'com.microsoft.office': 0,
    'com.microsoft.teams': 0,
    'com.microsoft.todos': 0,
    'com.google.android.apps.docs': 0,
    'com.google.android.apps.sheets': 0,
    'com.google.android.apps.slides': 0,
    'com.todoist':         0,
    'com.anydo':           0,
    'com.obsidianmd':      0,
    'com.evernote':        0,
    'com.roamresearch':    0,
    'com.slack':           0,
    // Utility
    'com.google.android.gm':    4,
    'com.google.android.apps.maps': 4,
    'com.google.android.calendar': 4,
    'com.google.android.keep':   4,
    'com.google.android.contacts': 4,
    'com.android.settings':      4,
    'com.samsung.android':       4,
    'com.miui':                  4,
    'com.oneplus':               4,
    'com.paypal':                4,
    'net.one97.paytm':           4,
    'com.phonepe':               4,
    'com.gpay':                  4,
    'com.google.android.apps.messaging': 4,
    'com.samsung.android.messaging': 4,
    'com.android.chrome':        4,
    'org.mozilla.firefox':       4,
    'com.google.android.dialer': 4,
    'com.samsung.android.dialer': 4,
  };


  // ── App-label keyword table ──────────────────────────────────────
  // Maps keyword (lowercase substring) → category index.
  // Evaluated after all prefix checks fail.
  static const Map<String, int> _labelKeywordTable = {
    // Entertainment
    'game': 3, 'play': 3, 'video': 3, 'movie': 3, 'stream': 3,
    'music': 3, 'podcast': 3, 'radio': 3, 'tv': 3,
    // Social
    'chat': 1, 'message': 1, 'social': 1, 'meet': 1, 'talk': 1,
    'call': 1, 'friend': 1, 'community': 1,
    // Learning
    'learn': 2, 'course': 2, 'study': 2, 'tutor': 2, 'quiz': 2,
    'lesson': 2, 'skill': 2, 'edu': 2, 'school': 2,
    // Deep Work
    'note': 0, 'task': 0, 'todo': 0, 'work': 0, 'code': 0,
    'write': 0, 'plan': 0, 'focus': 0, 'project': 0, 'office': 0,
    // Utility
    'bank': 4, 'pay': 4, 'wallet': 4, 'finance': 4, 'map': 4,
    'mail': 4, 'email': 4, 'file': 4, 'scan': 4, 'camera': 4,
    'clock': 4, 'alarm': 4, 'weather': 4, 'calculator': 4,
  };

  // ── TFLite interpreter (lazy-loaded singleton) ───────────────────
  Interpreter? _interpreter;
  List<String>? _vocab;
  bool _tfliteAvailable = false;

  AutoCategorizationService(this._db);

  /// Load the TFLite model and vocabulary from assets.
  /// Called once during app initialization; safe to call multiple times.
  Future<void> initialize() async {
    try {
      _interpreter = await Interpreter.fromAsset(
        'assets/models/categorizer.tflite',
      );
      _vocab = await _loadVocab();
      _tfliteAvailable = true;
    } catch (_) {
      // Model not yet downloaded or corrupt — fall through to heuristics.
      _tfliteAvailable = false;
    }
  }

  Future<List<String>> _loadVocab() async {
    final raw = await rootBundle.loadString('assets/models/vocab.txt');
    return raw.split('\n').map((l) => l.trim()).toList();
  }

  // ── Public API ───────────────────────────────────────────────────

  /// Suggest a category for a single app.
  ///
  /// [appName]   — human-readable label shown on the launcher (e.g. "Instagram")
  /// [packageId] — Android package identifier (e.g. "com.instagram.android")
  ///
  /// Returns null if confidence is below all thresholds — the app will be
  /// shown in the manual categorization onboarding screen.
  Future<CategorySuggestion?> suggest({
    required String appName,
    required String packageId,
  }) async {
    // ── Step 1: User correction always wins ─────────────────────
    final stored = await _db.getCorrectionFor(packageId);
    if (stored != null) {
      return CategorySuggestion(
        appName: appName,
        packageId: packageId,
        suggestedCategory: stored,
        confidenceScore: 1.0,
        source: 'user_correction',
        generatedAt: DateTime.now(),
      );
    }

    // ── Step 2: TFLite inference ─────────────────────────────────
    if (_tfliteAvailable && _interpreter != null && _vocab != null) {
      final result = await _runTfliteInference(appName);
      if (result != null && result.confidence >= _tfliteConfidenceThreshold) {
        return CategorySuggestion(
          appName: appName,
          packageId: packageId,
          suggestedCategory: _categoryLabels[result.labelIndex],
          confidenceScore: result.confidence,
          source: 'tflite',
          generatedAt: DateTime.now(),
        );
      }
    }

    // ── Step 3: Package-prefix heuristic ─────────────────────────
    for (final entry in _packagePrefixTable.entries) {
      if (packageId.startsWith(entry.key)) {
        return CategorySuggestion(
          appName: appName,
          packageId: packageId,
          suggestedCategory: _categoryLabels[entry.value],
          confidenceScore: 0.85,
          source: 'heuristic',
          generatedAt: DateTime.now(),
        );
      }
    }

    // ── Step 4: App-label keyword matching ───────────────────────
    final nameLower = appName.toLowerCase();
    for (final entry in _labelKeywordTable.entries) {
      if (nameLower.contains(entry.key)) {
        return CategorySuggestion(
          appName: appName,
          packageId: packageId,
          suggestedCategory: _categoryLabels[entry.value],
          confidenceScore: 0.60,
          source: 'keyword',
          generatedAt: DateTime.now(),
        );
      }
    }

    // ── Step 5: Unknown — ask the user ───────────────────────────
    return null;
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

  /// Tokenise [appName] → run model → return highest-confidence output.
  Future<_InferenceResult?> _runTfliteInference(String appName) async {
    try {
      final vocab = _vocab!;
      final interpreter = _interpreter!;

      // Tokenise: split app name into words, map each to vocab ID,
      // pad/truncate to 16 tokens (small fixed sequence for fast inference).
      const maxLen = 16;
      final tokens = _tokenize(appName, vocab, maxLen);

      // Input tensor shape: [1, maxLen] of int32
      final input = [tokens];

      // Output tensor shape: [1, 5] — softmax probability per category
      final output = List.generate(1, (_) => List.filled(5, 0.0));

      interpreter.run(input, output);

      final probs = output[0];
      // Find index of highest probability
      int bestIdx = 0;
      double bestProb = probs[0];
      for (int i = 1; i < probs.length; i++) {
        if (probs[i] > bestProb) {
          bestProb = probs[i];
          bestIdx = i;
        }
      }

      return _InferenceResult(labelIndex: bestIdx, confidence: bestProb);
    } catch (_) {
      return null;
    }
  }

  /// Convert [text] to a fixed-length list of vocabulary IDs.
  ///
  /// Unknown words map to index 1 ([UNK]).
  /// Short sequences are zero-padded. Long sequences are truncated.
  List<int> _tokenize(String text, List<String> vocab, int maxLen) {
    // Simple whitespace + lowercase tokenisation
    final words = text.toLowerCase().split(RegExp(r'[\s_\-\.]+'));
    final ids = <int>[];
    for (final w in words) {
      final idx = vocab.indexOf(w);
      ids.add(idx == -1 ? 1 : idx); // 1 = [UNK]
      if (ids.length >= maxLen) break;
    }
    // Zero-pad to maxLen
    while (ids.length < maxLen) {
      ids.add(0); // 0 = [PAD]
    }
    return ids;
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
  const _InferenceResult({required this.labelIndex, required this.confidence});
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
