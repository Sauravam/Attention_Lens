import 'dart:convert';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'firebase_options.dart';
import 'router/app_router.dart';
import 'theme/app_theme.dart';
import 'theme/theme_provider.dart';
import 'services/background_worker.dart';
import 'services/nudge_service.dart';
import 'providers/timer_provider.dart';

const _kAllocations = 'budget_allocations_v1';

const _defaultBudgets = [
  {'id': 'deep_work',     'name': 'Deep Work',     'allocatedMinutes': 120},
  {'id': 'social',        'name': 'Social',         'allocatedMinutes': 60},
  {'id': 'learning',      'name': 'Learning',       'allocatedMinutes': 90},
  {'id': 'entertainment', 'name': 'Entertainment',  'allocatedMinutes': 45},
  {'id': 'utility',       'name': 'Utility',        'allocatedMinutes': 45},
];

const _categoryNames = {
  'deep_work': 'Deep Work',
  'social': 'Social',
  'learning': 'Learning',
  'entertainment': 'Entertainment',
  'utility': 'Utility',
};

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // ── Critical path: only what runApp() NEEDS ─────────────────────────────
  // Run Firebase + SharedPreferences IN PARALLEL — they are independent.
  // This cuts ~500-800ms off cold startup vs running them sequentially.
  final results = await Future.wait([
    Firebase.initializeApp(options: DefaultFirebaseOptions.currentPlatform),
    SharedPreferences.getInstance(),
  ]);

  final prefs = results[1] as SharedPreferences;

  // ── Launch the UI immediately ────────────────────────────────────────────
  // WorkManager + notification channels are NOT needed before first frame.
  // Defer them to a post-frame callback so the screen appears instantly.
  runApp(
    ProviderScope(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
      ],
      child: const AttentionLensApp(),
    ),
  );

  // ── Deferred init (runs after first frame is painted) ───────────────────
  WidgetsBinding.instance.addPostFrameCallback((_) async {
    // WorkManager dispatcher registration
    await BackgroundWorker.initialize();

    // Schedule periodic background sync with persisted budget allocations.
    // KEEP_EXISTING policy means this is a no-op if task is already scheduled.
    final budgets = _loadBudgets(prefs);
    await BackgroundWorker.schedulePeriodicSync(categoryBudgets: budgets);

    // Android notification channels — safe to call multiple times
    await NudgeService().initialize();
  });
}

List<Map<String, dynamic>> _loadBudgets(SharedPreferences prefs) {
  final raw = prefs.getString(_kAllocations);
  if (raw == null) return List<Map<String, dynamic>>.from(_defaultBudgets);
  try {
    final decoded = jsonDecode(raw) as Map<String, dynamic>;
    return decoded.entries.map((e) {
      return <String, dynamic>{
        'id': e.key,
        'name': _categoryNames[e.key] ?? e.key,
        'allocatedMinutes': (e.value as num).toInt(),
      };
    }).toList();
  } catch (_) {
    return List<Map<String, dynamic>>.from(_defaultBudgets);
  }
}

class AttentionLensApp extends ConsumerWidget {
  const AttentionLensApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final themeMode = ref.watch(themeProvider);
    final router = ref.watch(appRouterProvider);

    return MaterialApp.router(
      title: 'Attention Lens',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.lightTheme(),
      darkTheme: AppTheme.darkTheme(),
      themeMode: themeMode,
      routerConfig: router,
    );
  }
}
