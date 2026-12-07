import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:attention_lens/providers/timer_provider.dart'
    show sharedPreferencesProvider;
import 'package:attention_lens/screens/onboarding/categorize_apps_screen.dart';
import 'package:attention_lens/services/auto_categorization_service.dart';
import 'package:attention_lens/services/local_db_service.dart';

class _FakeLocalDbService extends LocalDbService {
  final Map<String, String> _corrections = {};
  final Map<String, ({String appName, String category, String source})>
      _dailyAuto = {};

  @override
  Future<String?> getCorrectionFor(String packageId) async =>
      _corrections[packageId];

  @override
  Future<void> saveCorrection(String packageId, String category) async {
    _corrections[packageId] = category;
  }

  @override
  Future<List<({String packageId, String appName})>>
      getAutoCategorizedAppPackages() async {
    return _dailyAuto.entries
        .where((e) => !_corrections.containsKey(e.key))
        .map((e) => (packageId: e.key, appName: e.value.appName))
        .toList();
  }

  @override
  Future<int> updateAutoCategorizedPackages(
    Map<String, ({String category, String source, double confidence})> updates,
  ) async {
    var updated = 0;
    for (final entry in updates.entries) {
      if (_corrections.containsKey(entry.key)) continue;
      final prev = _dailyAuto[entry.key];
      if (prev != null && prev.source == 'user_correction') continue;
      _dailyAuto[entry.key] = (
        appName: prev?.appName ?? entry.key,
        category: entry.value.category,
        source: entry.value.source,
      );
      updated++;
    }
    return updated;
  }
}

void main() {
  group('Asset artifacts', () {
    test('categorizer.tflite is a real non-placeholder FlatBuffer binary', () {
      final tfliteFile = File('assets/models/categorizer.tflite');
      expect(tfliteFile.existsSync(), isTrue);
      final bytes = tfliteFile.readAsBytesSync();
      // Placeholder was 768 bytes of markdown text; real quantized model is > 100 KB.
      expect(bytes.length, greaterThan(100 * 1024));
      expect(bytes.length, lessThan(2 * 1024 * 1024));
      // TFLite FlatBuffer magic 'TFL3' appears at bytes 4..7.
      final magic = String.fromCharCodes(bytes.sublist(4, 8));
      expect(magic, equals('TFL3'));
    });

    test('vocab.txt preserves special token header and expected size', () {
      final vocabFile = File('assets/models/vocab.txt');
      expect(vocabFile.existsSync(), isTrue);
      final vocabMap =
          AutoCategorizationService.parseVocabLines(vocabFile.readAsStringSync());
      expect(vocabMap['[PAD]'], equals(0));
      expect(vocabMap['[UNK]'], equals(1));
      expect(vocabMap['[CLS]'], equals(2));
      expect(vocabMap['[SEP]'], equals(3));
      expect(vocabMap.length, greaterThan(1000));
    });
  });

  group('Python <-> Dart tokenizer parity', () {
    test('produces bit-for-bit identical token IDs on all 36 golden cases', () {
      final vocabMap = AutoCategorizationService.parseVocabLines(
        File('assets/models/vocab.txt').readAsStringSync(),
      );
      final golden = jsonDecode(
        File('test/assets/golden_parity.json').readAsStringSync(),
      ) as Map<String, dynamic>;
      final cases = (golden['cases'] as List).cast<Map<String, dynamic>>();

      expect(cases.length, greaterThanOrEqualTo(30));

      for (final c in cases) {
        final appName = c['appName'] as String;
        final packageId = c['packageId'] as String;
        final expectedInput = c['inputText'] as String;
        final expectedIds = (c['expectedTokenIds'] as List).cast<int>();

        final actualInput =
            AutoCategorizationService.formatModelInput(appName, packageId);
        expect(actualInput, equals(expectedInput),
            reason: 'Input formatting mismatch for $appName ($packageId)');

        final actualIds =
            AutoCategorizationService.tokenize(actualInput, vocabMap);
        expect(actualIds, equals(expectedIds),
            reason: 'Token ID mismatch for "$actualInput"');
      }
    });
  });

  group('AutoCategorizationService decision chain & fallback', () {
    test('enforces 5-tier priority: user_correction -> tflite -> heuristic -> keyword -> null', () async {
      final fakeDb = _FakeLocalDbService();
      final vocabMap = AutoCategorizationService.parseVocabLines(
        File('assets/models/vocab.txt').readAsStringSync(),
      );

      final golden = jsonDecode(
        File('test/assets/golden_parity.json').readAsStringSync(),
      ) as Map<String, dynamic>;
      final cases = (golden['cases'] as List).cast<Map<String, dynamic>>();

      // Use golden TFLite predictions to simulate the native interpreter in unit tests.
      final service = AutoCategorizationService(
        fakeDb,
        initialVocabToId: vocabMap,
        customRunner: (tokenIds) async {
          for (final c in cases) {
            final expectedIds = (c['expectedTokenIds'] as List).cast<int>();
            if (expectedIds.toString() == tokenIds.toString()) {
              return (
                labelIndex: c['expectedTopIndex'] as int,
                confidence: (c['expectedConfidence'] as num).toDouble(),
              );
            }
          }
          // Low-confidence unknown output -> triggers fallback to heuristic/keyword
          return (labelIndex: 4, confidence: 0.35);
        },
      );

      // Tier 2: High-confidence TFLite match (e.g., Instagram)
      final tfliteResult = await service.suggest(
        appName: 'Instagram',
        packageId: 'com.instagram.android',
      );
      expect(tfliteResult, isNotNull);
      expect(tfliteResult!.source, equals('tflite'));
      expect(tfliteResult.suggestedCategory, equals('social'));
      expect(tfliteResult.confidenceScore, greaterThanOrEqualTo(0.60));

      // Tier 1: User correction overrides TFLite & heuristics
      await service.acceptCorrection('com.instagram.android', 'deep_work');
      final userOverride = await service.suggest(
        appName: 'Instagram',
        packageId: 'com.instagram.android',
      );
      expect(userOverride!.source, equals('user_correction'));
      expect(userOverride.suggestedCategory, equals('deep_work'));
      expect(userOverride.confidenceScore, equals(1.0));

      // Tier 3: Low TFLite confidence falls through to package heuristic
      final heuristicResult = await service.suggest(
        appName: 'My Custom App',
        packageId: 'com.duolingo.extra',
      );
      expect(heuristicResult!.source, equals('heuristic'));
      expect(heuristicResult.suggestedCategory, equals('learning'));
      expect(heuristicResult.confidenceScore, equals(0.85));

      // Tier 4: Unknown package falls through to app-label keyword
      final keywordResult = await service.suggest(
        appName: 'Daily Focus Planner',
        packageId: 'com.unknown.xyz123',
      );
      expect(keywordResult!.source, equals('keyword'));
      expect(keywordResult.suggestedCategory, equals('deep_work'));
      expect(keywordResult.confidenceScore, equals(0.60));

      // Tier 5: Completely unknown -> returns null for manual UI
      final unknownResult = await service.suggest(
        appName: 'Zqxwvy',
        packageId: 'com.zqxwvy.unknown',
      );
      expect(unknownResult, isNull);
    });

    test('gracefully falls back to curated DB & heuristics when TFLite initialization fails', () async {
      TestWidgetsFlutterBinding.ensureInitialized();
      final fakeDb = _FakeLocalDbService();
      final service = AutoCategorizationService(fakeDb);
      await service.initialize(); // Headless test env has no native TFLite blob

      final s = await service.suggest(
        appName: 'WhatsApp',
        packageId: 'com.whatsapp',
      );
      expect(s, isNotNull);
      expect(s!.source, equals('curated_db'));
      expect(s.suggestedCategory, equals('social'));

      final clone = await service.suggest(
        appName: 'WhatsApp Custom',
        packageId: 'com.whatsapp.enterprise',
      );
      expect(clone, isNotNull);
      expect(clone!.source, equals('heuristic'));
      expect(clone.suggestedCategory, equals('social'));
    });

    test('maps Android ApplicationInfo.category constants cleanly & rejects undefined', () async {
      expect(AutoCategorizationService.mapAndroidOsCategory(0), 'entertainment');
      expect(AutoCategorizationService.mapAndroidOsCategory(1), 'entertainment');
      expect(AutoCategorizationService.mapAndroidOsCategory(2), 'entertainment');
      expect(AutoCategorizationService.mapAndroidOsCategory(3), 'utility');
      expect(AutoCategorizationService.mapAndroidOsCategory(4), 'social');
      expect(AutoCategorizationService.mapAndroidOsCategory(5), 'learning');
      expect(AutoCategorizationService.mapAndroidOsCategory(6), 'utility');
      expect(AutoCategorizationService.mapAndroidOsCategory(7), 'deep_work');
      expect(AutoCategorizationService.mapAndroidOsCategory(8), 'utility');
      expect(AutoCategorizationService.mapAndroidOsCategory(-1), isNull);
      expect(AutoCategorizationService.mapAndroidOsCategory(null), isNull);

      final service = AutoCategorizationService(
        _FakeLocalDbService(),
        curatedDbOverride: const {},
      );
      final osHit = await service.suggest(
        appName: 'Unknown Studio App',
        packageId: 'com.unknown.brandnewgame',
        osCategory: 0,
      );
      expect(osHit, isNotNull);
      expect(osHit!.source, equals('os_category'));
      expect(osHit.suggestedCategory, equals('entertainment'));
    });

    test('word-boundary keywords prevent Clockify/italki/PlayBooks collisions & TFLite checks confidence', () async {
      final service = AutoCategorizationService(
        _FakeLocalDbService(),
        curatedDbOverride: const {},
        initialVocabToId: AutoCategorizationService.parseVocabLines(
          File('assets/models/vocab.txt').readAsStringSync(),
        ),
        // Borderline confidence 0.62 (< 0.65 threshold) falls through to heuristics/keywords
        customRunner: (_) async => (labelIndex: 1, confidence: 0.62),
      );

      // Borderline 0.62 is rejected; Clockify must NOT hit 'clock' (utility)
      final clockify = await service.suggest(
        appName: 'Clockify',
        packageId: 'com.unknown.clockifyclone',
      );
      expect(clockify, isNull);

      // italki must NOT hit 'talk' (social)
      final italki = await service.suggest(
        appName: 'italki',
        packageId: 'com.unknown.italkiclone',
      );
      expect(italki, isNull);

      // Play Books matches multi-word phrase -> learning (NOT 'play' -> entertainment)
      final playBooks = await service.suggest(
        appName: 'Google Play Books clone',
        packageId: 'com.unknown.playbooksclone',
      );
      expect(playBooks, isNotNull);
      expect(playBooks!.suggestedCategory, equals('learning'));
      expect(playBooks.source, equals('keyword'));
    });

    test('reconcileCategorizerVersionIfNeeded updates stale auto categories while preserving user_correction', () async {
      SharedPreferences.setMockInitialValues({'categorizer_version': 1});
      final prefs = await SharedPreferences.getInstance();
      final db = _FakeLocalDbService();
      // User explicitly categorized Netflix as learning (must be preserved)
      await db.saveCorrection('com.netflix.mediaclient', 'learning');
      // Previously misclassified ChatGPT (TFLite v1.3 said social)
      db._dailyAuto['com.openai.chatgpt'] = (
        appName: 'ChatGPT',
        category: 'social',
        source: 'tflite',
      );

      final curated = AutoCategorizationService.parseCuratedDbJson(
        File('assets/app_category_db.json').readAsStringSync(),
      );
      final service = AutoCategorizationService(db, curatedDbOverride: curated);
      final updated = await service.reconcileCategorizerVersionIfNeeded(
        prefs: prefs,
      );

      expect(updated, equals(1));
      expect(
        prefs.getInt(AutoCategorizationService.kCategorizerVersionKey),
        equals(AutoCategorizationService.currentCategorizerVersion),
      );
      expect(db._dailyAuto['com.openai.chatgpt']!.category, equals('deep_work'));
      expect(db._dailyAuto['com.openai.chatgpt']!.source, equals('curated_db'));
      expect(await db.getCorrectionFor('com.netflix.mediaclient'), equals('learning'));
    });
  });

  group('Accuracy Gate on 350-app benchmark (eval)', () {
    test('achieves >= 90% overall and >= 85% per category on test/data/app_category_eval.json', () async {
      final rawEval = jsonDecode(
        File('test/data/app_category_eval.json').readAsStringSync(),
      ) as Map<String, dynamic>;
      final apps = (rawEval['apps'] as List).cast<Map<String, dynamic>>();
      final curated = AutoCategorizationService.parseCuratedDbJson(
        File('assets/app_category_db.json').readAsStringSync(),
      );
      expect(curated.length, greaterThanOrEqualTo(1000));

      final service = AutoCategorizationService(
        _FakeLocalDbService(),
        curatedDbOverride: curated,
      );

      const cats = ['deep_work', 'social', 'learning', 'entertainment', 'utility'];
      final perCatTotal = {for (final c in cats) c: 0};
      final perCatCorrect = {for (final c in cats) c: 0};
      final tierCounts = <String, int>{};
      final tierCorrect = <String, int>{};
      final confusion = {
        for (final t in cats)
          t: {for (final p in [...cats, 'uncategorized']) p: 0}
      };

      var totalCorrect = 0;
      for (final row in apps) {
        final pkg = row['packageId'] as String;
        final name = row['appName'] as String;
        final expected = row['expectedCategory'] as String;
        final pred = await service.suggest(appName: name, packageId: pkg);
        final predCat = pred?.suggestedCategory ?? 'uncategorized';
        final tier = pred?.source ?? 'uncategorized';

        perCatTotal[expected] = perCatTotal[expected]! + 1;
        tierCounts[tier] = (tierCounts[tier] ?? 0) + 1;
        confusion[expected]![predCat] = confusion[expected]![predCat]! + 1;
        if (predCat == expected) {
          totalCorrect++;
          perCatCorrect[expected] = perCatCorrect[expected]! + 1;
          tierCorrect[tier] = (tierCorrect[tier] ?? 0) + 1;
        }
      }

      final overallAcc = totalCorrect / apps.length;
      // Emit structured summary in test logs for report generation verification.
      // ignore: avoid_print
      print('EVAL_OVERALL=$totalCorrect/${apps.length} (${(overallAcc * 100).toStringAsFixed(2)}%)');
      for (final c in cats) {
        final acc = perCatCorrect[c]! / perCatTotal[c]!;
        // ignore: avoid_print
        print('EVAL_CAT[$c]=${perCatCorrect[c]}/${perCatTotal[c]} (${(acc * 100).toStringAsFixed(1)}%)');
        expect(acc, greaterThanOrEqualTo(0.85), reason: 'Category $c below 85%');
      }
      for (final t in tierCounts.keys) {
        // ignore: avoid_print
        print('EVAL_TIER[$t]=${tierCorrect[t] ?? 0}/${tierCounts[t]}');
      }
      // ignore: avoid_print
      print('EVAL_CONFUSION=${jsonEncode(confusion)}');

      // Also measure fallback generalization with curated_db disabled (prefixes + word keywords)
      final fallbackService = AutoCategorizationService(
        _FakeLocalDbService(),
        curatedDbOverride: const {},
      );
      var fbCorrect = 0;
      var fbCovered = 0;
      for (final row in apps) {
        final s = await fallbackService.suggest(
          appName: row['appName'] as String,
          packageId: row['packageId'] as String,
        );
        if (s != null) {
          fbCovered++;
          if (s.suggestedCategory == row['expectedCategory']) fbCorrect++;
        }
      }
      // ignore: avoid_print
      print('EVAL_FALLBACK_NO_DB=$fbCorrect/$fbCovered covered (${apps.length} total, precision=${(fbCorrect / (fbCovered == 0 ? 1 : fbCovered) * 100).toStringAsFixed(1)}%)');

      expect(overallAcc, greaterThanOrEqualTo(0.90));
    });
  });

  group('CategorizeAppsScreen live queue & bulk confirm', () {
    test('unseen long-tail apps not in curated_db still classify accurately via os_category/heuristic/keyword', () async {
      final service = AutoCategorizationService(
        _FakeLocalDbService(),
        curatedDbOverride: const {},
      );
      final cases = <({String name, String pkg, int? osCat, String expected, String expectedTier})>[
        (name: 'Duolingo Lite', pkg: 'com.duolingo.fork', osCat: null, expected: 'learning', expectedTier: 'heuristic'),
        (name: 'Focus Notes Pro', pkg: 'org.acme.focusnotes', osCat: null, expected: 'deep_work', expectedTier: 'keyword'),
        (name: 'Indie Racer 3D', pkg: 'com.studio.racer', osCat: 0, expected: 'entertainment', expectedTier: 'os_category'),
        (name: 'Town Community Hub', pkg: 'com.local.townhub', osCat: 4, expected: 'social', expectedTier: 'os_category'),
        (name: 'Metro Transit Map', pkg: 'com.city.metroapp', osCat: 6, expected: 'utility', expectedTier: 'os_category'),
        (name: 'Word Study Quiz', pkg: 'org.unknown.vocabquiz', osCat: null, expected: 'learning', expectedTier: 'keyword'),
      ];
      for (final c in cases) {
        final s = await service.suggest(
          appName: c.name,
          packageId: c.pkg,
          osCategory: c.osCat,
        );
        expect(s, isNotNull, reason: '${c.pkg} should classify');
        expect(s!.suggestedCategory, equals(c.expected), reason: c.pkg);
        expect(s.source, equals(c.expectedTier), reason: c.pkg);
      }
    });

    testWidgets('shows source/confidence badges & supports Confirm All Suggested',
        (tester) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final fakeDb = _FakeLocalDbService();
      final curated = AutoCategorizationService.parseCuratedDbJson(
        File('assets/app_category_db.json').readAsStringSync(),
      );
      final vocabMap = AutoCategorizationService.parseVocabLines(
        File('assets/models/vocab.txt').readAsStringSync(),
      );
      AutoCategorizationService.setSharedCuratedDbForTest(curated);
      addTearDown(() => AutoCategorizationService.setSharedCuratedDbForTest(null));

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sharedPreferencesProvider.overrideWithValue(prefs),
            localDbServiceProvider.overrideWithValue(fakeDb),
            autoCategorizationServiceProvider.overrideWithValue(
              AutoCategorizationService(
                fakeDb,
                curatedDbOverride: curated,
                initialVocabToId: vocabMap,
                customRunner: (_) async => null,
              ),
            ),
          ],
          child: MaterialApp(
            home: CategorizeAppsScreen(
              loadAppsOverride: () async => const [
                (
                  packageId: 'com.unknown.mystery',
                  appLabel: 'Mystery App',
                  osCategory: -1,
                ),
                (
                  packageId: 'com.openai.chatgpt',
                  appLabel: 'ChatGPT',
                  osCategory: 7,
                ),
                (
                  packageId: 'com.instagram.android',
                  appLabel: 'Instagram',
                  osCategory: 4,
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Unclassified app appears first, plus suggested apps show source & confidence
      expect(find.text('Mystery App'), findsOneWidget);
      expect(find.text('ChatGPT'), findsOneWidget);
      expect(find.text('Needs Review'), findsOneWidget);
      expect(find.textContaining('Curated DB · 96%'), findsWidgets);
      expect(find.text('Confirm All Suggested (2)'), findsOneWidget);

      await tester.tap(find.text('Confirm All Suggested (2)'));
      await tester.pumpAndSettle();

      expect(await fakeDb.getCorrectionFor('com.openai.chatgpt'), equals('deep_work'));
      expect(await fakeDb.getCorrectionFor('com.instagram.android'), equals('social'));
    });
  });
}
