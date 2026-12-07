import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:attention_lens/services/content_classifier.dart';

void main() {
  late ContentClassifier classifier;

  setUp(() {
    classifier = ContentClassifier();
    classifier.loadFromJsonStrings(
      keywordsJson: File('assets/content_keywords.json').readAsStringSync(),
      domainsJson: File('assets/domain_categories.json').readAsStringSync(),
      rulesJson: File('assets/content_rules.json').readAsStringSync(),
    );
  });

  group('Phase 4 (#9) — ContentClassifier', () {
    test('assets load valid v2 config with EN + Hinglish + 500+ domains + rules',
        () {
      expect(classifier.config.version, equals(2));
      expect(classifier.config.keywords['learning'], isNotEmpty);
      expect(classifier.config.keywords['entertainment'], isNotEmpty);
      expect(classifier.config.domainCategories.length,
          greaterThanOrEqualTo(500));
      expect(classifier.config.appRules, isNotEmpty);
    });

    test('classifies YouTube lecture vs entertainment titles accurately', () {
      final lecture = classifier.classify(
        packageId: 'com.google.android.youtube',
        source: 'youtube_app',
        title: 'MIT Lecture 3: Data Structures & Algorithms Full Course',
        channel: 'MIT OCW',
      );
      expect(lecture, isNotNull);
      expect(lecture!.category, equals('learning'));
      expect(lecture.confidence, greaterThanOrEqualTo(0.55));
      expect(lecture.matchedSignals, isNotEmpty);

      final ent = classifier.classify(
        packageId: 'com.google.android.youtube',
        source: 'youtube_app',
        title: 'Official Music Video — Funny Comedy Vlog & Prank Reaction',
        channel: 'Entertainment Hub',
      );
      expect(ent, isNotNull);
      expect(ent!.category, equals('entertainment'));
      expect(ent.confidence, greaterThanOrEqualTo(0.55));
    });

    test('classifies Hinglish / Hindi study vs entertainment titles', () {
      final hinglishStudy = classifier.classify(
        packageId: 'com.google.android.youtube',
        source: 'youtube_app',
        title: 'Electrostatics One Shot Revision | Class 12 Padhai & PYQ',
        channel: 'Physics Wallah',
      );
      expect(hinglishStudy, isNotNull);
      expect(hinglishStudy!.category, equals('learning'));

      final hinglishFun = classifier.classify(
        packageId: 'com.google.android.youtube',
        source: 'youtube_app',
        title: 'Desi Comedy Roast & Masti Vlog | Gaana + Mazak',
        channel: 'Comedy Channel',
      );
      expect(hinglishFun, isNotNull);
      expect(hinglishFun!.category, equals('entertainment'));
    });

    test('detects YouTube Shorts as entertainment by default', () {
      final shortsApp = classifier.classify(
        packageId: 'com.google.android.youtube',
        source: 'youtube_app',
        title: 'Quick coding tip',
        isShorts: true,
      );
      expect(shortsApp, isNotNull);
      expect(shortsApp!.category, equals('entertainment'));
      expect(shortsApp.matchedSignals, contains('youtube_shorts'));

      final shortsWeb = classifier.classify(
        packageId: 'com.android.chrome',
        source: 'browser',
        urlOrDomain: 'https://m.youtube.com/shorts/abc123',
      );
      expect(shortsWeb, isNotNull);
      expect(shortsWeb!.category, equals('entertainment'));
    });

    test('classifies browser domains and YouTube-in-browser cleanly', () {
      expect(
        classifier
            .classify(
              packageId: 'com.android.chrome',
              source: 'browser',
              urlOrDomain: 'https://leetcode.com/problems/two-sum/',
              title: 'Two Sum - LeetCode',
            )
            ?.category,
        equals('learning'),
      );

      expect(
        classifier
            .classify(
              packageId: 'org.mozilla.firefox',
              source: 'browser',
              urlOrDomain: 'https://github.com/flutter/flutter/pull/100',
            )
            ?.category,
        equals('deep_work'),
      );

      expect(
        classifier
            .classify(
              packageId: 'com.android.chrome',
              source: 'browser',
              urlOrDomain: 'https://docs.flutter.dev/ui/layout',
            )
            ?.category,
        equals('learning'),
      );

      expect(
        classifier
            .classify(
              packageId: 'com.brave.browser',
              source: 'browser',
              urlOrDomain: 'https://www.netflix.com/watch/99999',
            )
            ?.category,
        equals('entertainment'),
      );

      expect(
        classifier
            .classify(
              packageId: 'com.android.chrome',
              source: 'browser',
              urlOrDomain: 'https://x.com/home',
            )
            ?.category,
        equals('social'),
      );

      // YouTube-in-browser evaluates video title rather than blindly marking entertainment
      expect(
        classifier
            .classify(
              packageId: 'com.android.chrome',
              source: 'browser',
              urlOrDomain: 'https://www.youtube.com/watch?v=gate123',
              title: 'GATE Operating Systems Lecture 5 Explained',
            )
            ?.category,
        equals('learning'),
      );
    });

    test('returns null below confidence threshold for unknown pages', () {
      final unknown = classifier.classify(
        packageId: 'com.android.chrome',
        source: 'browser',
        urlOrDomain: 'https://example.org/about',
        title: 'About Us',
      );
      expect(unknown, isNull);
    });

    test('user channel/domain override beats keyword scoring with confidence 1.0',
        () {
      const channel = 'My Favorite Creator';
      final key = ContentClassifier.channelOverrideKey(channel);
      final overridden = classifier.classify(
        packageId: 'com.google.android.youtube',
        source: 'youtube_app',
        title: 'Official Gameplay Reaction Vlog',
        channel: channel,
        userOverrides: {key: 'learning'},
      );
      expect(overridden, isNotNull);
      expect(overridden!.category, equals('learning'));
      expect(overridden.confidence, equals(1.0));

      final domKey = ContentClassifier.domainOverrideKey('reddit.com');
      final domOverridden = classifier.classify(
        packageId: 'com.android.chrome',
        source: 'browser',
        urlOrDomain: 'https://www.reddit.com/r/MachineLearning',
        userOverrides: {domKey: 'learning'},
      );
      expect(domOverridden!.category, equals('learning'));
      expect(domOverridden.confidence, equals(1.0));
    });

    test('extractDomain strips paths/queries and splitAppUsageByContent preserves total',
        () {
      expect(
        ContentClassifier.extractDomain(
            'https://www.youtube.com/watch?v=secret&token=abc'),
        equals('youtube.com'),
      );

      final splits = ContentClassifier.splitAppUsageByContent(
        appTotalMinutes: {'com.google.android.youtube': 60},
        appDefaultCategories: {'com.google.android.youtube': 'entertainment'},
        sessions: const [
          ContentSessionRecord(
            packageId: 'com.google.android.youtube',
            source: 'youtube_app',
            category: 'learning',
            startTs: 0,
            endTs: 40 * 60000,
            confidence: 0.9,
          ),
        ],
      );

      expect(splits['com.google.android.youtube']!['learning'], equals(40));
      expect(splits['com.google.android.youtube']!['entertainment'], equals(20));
    });
  });

  group('v1.6 Content Categorisation Benchmark & Rules', () {
    test('focus/study music defaults to entertainment and switches to deep_work when enabled',
        () {
      final offResult = classifier.classify(
        packageId: 'com.google.android.youtube',
        source: 'youtube_app',
        title: 'lofi hip hop radio - beats to relax/study to',
        channel: 'Lofi Girl',
        isLive: true,
      );
      expect(offResult, isNotNull);
      expect(offResult!.category, equals('entertainment'));

      classifier.setTreatFocusMusicAsDeepWork(true);
      final onResult = classifier.classify(
        packageId: 'com.google.android.youtube',
        source: 'youtube_app',
        title: 'lofi hip hop radio - beats to relax/study to',
        channel: 'Lofi Girl',
        isLive: true,
      );
      expect(onResult, isNotNull);
      expect(onResult!.category, equals('deep_work'));
    });

    test('distinguishes github.com repos vs github.io sites and YouTube Shorts',
        () {
      final ghRepo = classifier.classify(
        packageId: 'com.android.chrome',
        source: 'browser',
        urlOrDomain: 'https://github.com/flutter/flutter/pull/154320',
        title: 'Fix framework layout assertion in SliverList',
      );
      expect(ghRepo?.category, equals('deep_work'));

      final ghIoVlog = classifier.classify(
        packageId: 'com.android.chrome',
        source: 'browser',
        urlOrDomain:
            'https://alexdoe.github.io/posts/my-europe-travel-vlog-memes',
        title: 'My Europe Travel Vlog & Funny Memes',
      );
      expect(ghIoVlog?.category, equals('entertainment'));

      final shorts = classifier.classify(
        packageId: 'com.android.chrome',
        source: 'browser',
        urlOrDomain: 'https://www.youtube.com/shorts/dQw4w9WgXcQ',
        isShorts: true,
      );
      expect(shorts?.category, equals('entertainment'));
    });

    test('ContentSessionTracker enforces 5s stability and closes on switch/exit',
        () {
      final tracker = ContentSessionTracker(stabilityMs: 5000);
      final lecture = classifier.classify(
        packageId: 'com.google.android.youtube',
        source: 'youtube_app',
        title: 'MIT Lecture 3 Algorithms Full Course',
        channel: 'MIT OCW',
      );
      final ent = classifier.classify(
        packageId: 'com.google.android.youtube',
        source: 'youtube_app',
        title: 'Funny Comedy Roast Meme Compilation',
        channel: 'Meme Channel',
      );

      // Start lecture and stabilize past 5s
      expect(
        tracker.ingest(
          packageId: 'com.google.android.youtube',
          source: 'youtube_app',
          tsMs: 1000,
          classification: lecture,
        ),
        isEmpty,
      );
      expect(
        tracker.ingest(
          packageId: 'com.google.android.youtube',
          source: 'youtube_app',
          tsMs: 6500,
          classification: lecture,
        ),
        isEmpty,
      );
      expect(tracker.activeCategory, equals('learning'));

      // 2s entertainment blip should NOT split or replace committed lecture
      expect(
        tracker.ingest(
          packageId: 'com.google.android.youtube',
          source: 'youtube_app',
          tsMs: 8000,
          classification: ent,
        ),
        isEmpty,
      );
      expect(
        tracker.ingest(
          packageId: 'com.google.android.youtube',
          source: 'youtube_app',
          tsMs: 10000,
          classification: lecture,
        ),
        isEmpty,
      );
      expect(tracker.activeCategory, equals('learning'));

      // Sustained switch (>= 5s) closes lecture cleanly and promotes entertainment
      expect(
        tracker.ingest(
          packageId: 'com.google.android.youtube',
          source: 'youtube_app',
          tsMs: 12000,
          classification: ent,
        ),
        isEmpty,
      );
      final switched = tracker.ingest(
        packageId: 'com.google.android.youtube',
        source: 'youtube_app',
        tsMs: 17500,
        classification: ent,
      );
      expect(switched.length, equals(1));
      expect(switched.first.category, equals('learning'));
      expect(switched.first.startTs, equals(1000));
      expect(switched.first.endTs, equals(12000));
      expect(tracker.activeCategory, equals('entertainment'));

      // Closing active (screen off / app switch / service disable) emits entertainment
      final closed = tracker.closeActive(endTsMs: 40000);
      expect(closed.length, equals(1));
      expect(closed.first.category, equals('entertainment'));
      expect(closed.first.startTs, equals(12000));
      expect(closed.first.endTs, equals(40000));
    });

    test('content_eval.json achieves >= 90% productive-vs-entertainment accuracy',
        () {
      final raw =
          jsonDecode(File('test/data/content_eval.json').readAsStringSync())
              as Map<String, dynamic>;
      final cases = (raw['cases'] as List<dynamic>).cast<Map<String, dynamic>>();
      expect(cases.length, greaterThanOrEqualTo(200));

      String toGroup(String? cat) {
        if (cat == 'learning' || cat == 'deep_work') return 'productive';
        if (cat == 'entertainment' || cat == 'social') return 'entertainment';
        return 'neutral';
      }

      int totalNonNeutral = 0;
      int groupCorrect = 0;
      int exactCorrect = 0;
      int unresolved = 0;
      final failures = <String>[];
      final confusion = <String, Map<String, int>>{};

      for (final c in cases) {
        final expected = c['expected'] as String;
        final expectedGroup = c['group'] as String;
        final result = classifier.classify(
          packageId: c['packageId'] as String,
          source: c['source'] as String,
          title: c['title'] as String?,
          channel: c['channel'] as String?,
          urlOrDomain: c['urlOrDomain'] as String?,
          durationSeconds: c['durationSeconds'] as int?,
          isShorts: c['isShorts'] as bool? ?? false,
          isLive: c['isLive'] as bool? ?? false,
          hasPlaylist: c['hasPlaylist'] as bool? ?? false,
          categoryChip: c['categoryChip'] as String?,
        );

        final predicted = result?.category ?? 'unresolved';
        if (result == null) unresolved++;
        confusion.putIfAbsent(expected, () => <String, int>{});
        confusion[expected]![predicted] =
            (confusion[expected]![predicted] ?? 0) + 1;

        if (predicted == expected) exactCorrect++;
        if (expectedGroup == 'productive' || expectedGroup == 'entertainment') {
          totalNonNeutral++;
          final predGroup = toGroup(result?.category);
          if (predGroup == expectedGroup) {
            groupCorrect++;
          } else {
            failures.add(
              '${c['id']} (${c['note']}): exp=$expected ($expectedGroup), got=$predicted ($predGroup) [${c['title'] ?? c['urlOrDomain']}]',
            );
          }
        }
      }

      final groupAcc = groupCorrect / totalNonNeutral;
      final exactAcc = exactCorrect / cases.length;
      // ignore: avoid_print
      print(
        'EVAL SUMMARY: total=${cases.length}, nonNeutral=$totalNonNeutral, '
        'groupCorrect=$groupCorrect (${(groupAcc * 100).toStringAsFixed(2)}%), '
        'exactCorrect=$exactCorrect (${(exactAcc * 100).toStringAsFixed(2)}%), '
        'unresolved=$unresolved',
      );
      // ignore: avoid_print
      print('CONFUSION MATRIX: $confusion');
      if (failures.isNotEmpty) {
        // ignore: avoid_print
        print('FAILURES (${failures.length}):\n${failures.join('\n')}');
      }

      expect(groupAcc, greaterThanOrEqualTo(0.90),
          reason:
              'Expected >=90% accuracy on productive vs entertainment, got ${(groupAcc * 100).toStringAsFixed(2)}%. Failures:\n${failures.take(15).join('\n')}');
    });
  });
}
