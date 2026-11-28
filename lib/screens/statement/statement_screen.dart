import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';
import '../../models/app_usage_entry.dart';
import '../../providers/budget_provider.dart' show categoriesProvider;
import '../../providers/usage_provider.dart';
import '../../theme/app_colors.dart';
import '../../theme/neubrutalist_decorations.dart';
import '../../widgets/app_header.dart';
import '../../widgets/transaction_tile.dart';

/// Statement screen — bank-statement style live usage ledger.
///
/// Shows:
///  - "AVAILABLE ATTENTION" hero card with remaining budget + trend
///  - TODAY section: real-time UsageStatsManager data
///  - YESTERDAY section: SQLite `daily_usage` history
class StatementScreen extends ConsumerStatefulWidget {
  const StatementScreen({super.key});

  @override
  ConsumerState<StatementScreen> createState() => _StatementScreenState();
}

class _StatementScreenState extends ConsumerState<StatementScreen> {
  late final AppLifecycleListener _lifecycleListener;

  @override
  void initState() {
    super.initState();
    _lifecycleListener = AppLifecycleListener(
      onResume: _refresh,
    );
  }

  @override
  void dispose() {
    _lifecycleListener.dispose();
    super.dispose();
  }

  void _refresh() {
    if (!mounted) return;
    ref.invalidate(todayEntriesProvider);
    ref.invalidate(yesterdayEntriesProvider);
    ref.invalidate(totalMinutesTodayProvider);
    ref.invalidate(categoryMinutesTodayProvider);
  }

  @override
  Widget build(BuildContext context) {
    final brightness = Theme.of(context).brightness;
    final isLight = brightness == Brightness.light;

    // Live providers
    final todayAsync = ref.watch(todayEntriesProvider);
    final totalAsync = ref.watch(totalMinutesTodayProvider);
    final categories = ref.watch(categoriesProvider);

    // Total daily budget across all categories (minutes)
    final totalBudgetMinutes =
        categories.fold<int>(0, (s, c) => s + (c.allocatedMinutes));

    return Scaffold(
      backgroundColor:
          isLight ? AppColors.lightBackground : AppColors.darkBackground,
      body: SafeArea(
        child: CustomScrollView(
          slivers: [
            SliverToBoxAdapter(
              child: AppHeader(title: 'Statement'),
            ),

            // ── AVAILABLE ATTENTION hero card ──
            SliverToBoxAdapter(
              child: totalAsync.when(
                loading: () => _buildHeroSkeleton(brightness),
                error: (e, _) => _buildHeroCard(
                  brightness: brightness,
                  isLight: isLight,
                  totalBudget: totalBudgetMinutes,
                  usedMinutes: 0,
                  weeklyData: const [],
                ),
                data: (totalMinutes) => _buildHeroCard(
                  brightness: brightness,
                  isLight: isLight,
                  totalBudget: totalBudgetMinutes,
                  usedMinutes: totalMinutes,
                  weeklyData: const [], // populated via separate provider
                ),
              ),
            ),

            // ── RECENT TRANSFERS header ──
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 4, 20, 10),
                child: Text(
                  'RECENT TRANSFERS',
                  style: GoogleFonts.spaceGrotesk(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 1.5,
                    color: isLight
                        ? AppColors.lightSubtext
                        : AppColors.darkSubtext,
                  ),
                ),
              ),
            ),

            // ── TODAY section ──
            SliverToBoxAdapter(
              child: _DayHeader(
                label: 'TODAY — ${_todayLabel()}',
                total: totalAsync.when(
                  loading: () => '…',
                  error: (_, _) => '0m',
                  data: (m) => _formatMinutes(m),
                ),
                isLight: isLight,
              ),
            ),

            todayAsync.when(
              loading: () => const SliverToBoxAdapter(
                child: Padding(
                  padding: EdgeInsets.symmetric(vertical: 32),
                  child: Center(child: CircularProgressIndicator()),
                ),
              ),
              error: (e, _) => SliverToBoxAdapter(
                child: _EmptyState(
                    message: 'Grant Usage Access permission to see real data.',
                    isLight: isLight),
              ),
              data: (entries) {
                if (entries.isEmpty) {
                  return SliverToBoxAdapter(
                    child: _EmptyState(
                        message:
                            'No usage data yet. Open some apps and come back!',
                        isLight: isLight),
                  );
                }
                return SliverList(
                  delegate: SliverChildBuilderDelegate(
                    (ctx, i) => _entryToTile(entries[i]),
                    childCount: entries.length,
                  ),
                );
              },
            ),

            // ── YESTERDAY section (real app data via yesterdayEntriesProvider) ──
            _YesterdaySection(isLight: isLight, brightness: brightness),

            const SliverToBoxAdapter(child: SizedBox(height: 24)),
          ],
        ),
      ),
    );
  }

  // ── Hero Card ───────────────────────────────────────────────────────────────

  Widget _buildHeroCard({
    required Brightness brightness,
    required bool isLight,
    required int totalBudget,
    required int usedMinutes,
    required List<int> weeklyData,
  }) {
    final remaining = (totalBudget - usedMinutes).clamp(0, totalBudget);
    final isOverBudget = usedMinutes > totalBudget && totalBudget > 0;
    final displayMinutes = isOverBudget ? usedMinutes - totalBudget : remaining;
    final prefix = isOverBudget ? '-' : '+';
    final color = isOverBudget ? AppColors.error : AppColors.success;

    // Simple trend: if under 50% of budget → good
    final trendPct = totalBudget > 0
        ? ((1 - usedMinutes / totalBudget) * 100).abs().toStringAsFixed(1)
        : '0.0';
    final trendBadge =
        isOverBudget ? '📉 $trendPct%' : '📈 $trendPct%';

    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 4, 20, 16),
      child: Container(
        padding: const EdgeInsets.all(20),
        decoration:
            NeubrutalistDecorations.heroCard(brightness: brightness),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'AVAILABLE ATTENTION',
              style: GoogleFonts.spaceGrotesk(
                fontSize: 11,
                fontWeight: FontWeight.w700,
                letterSpacing: 1.5,
                color:
                    isLight ? AppColors.lightSubtext : AppColors.darkSubtext,
              ),
            ),
            const SizedBox(height: 8),
            Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text(
                  '$prefix${_formatMinutes(displayMinutes)}',
                  style: GoogleFonts.spaceGrotesk(
                    fontSize: 40,
                    fontWeight: FontWeight.w900,
                    color: color,
                    height: 1.0,
                  ),
                ),
                const SizedBox(width: 12),
                Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 10, vertical: 4),
                    decoration: NeubrutalistDecorations.pillBadge(
                      color: color.withValues(alpha: 0.15),
                      borderColor: color,
                    ),
                    child: Text(
                      trendBadge,
                      style: GoogleFonts.spaceGrotesk(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: color,
                      ),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                _StatChip(
                  label: 'Used Today',
                  value: _formatMinutes(usedMinutes),
                  color: AppColors.warning,
                  isLight: isLight,
                ),
                const SizedBox(width: 16),
                _StatChip(
                  label: 'Daily Budget',
                  value: totalBudget > 0
                      ? _formatMinutes(totalBudget)
                      : 'Not set',
                  color: AppColors.info,
                  isLight: isLight,
                ),
                const SizedBox(width: 16),
                _StatChip(
                  label: 'Status',
                  value: isOverBudget ? 'Over 🔴' : 'On Track 🟢',
                  color: isOverBudget ? AppColors.error : AppColors.success,
                  isLight: isLight,
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildHeroSkeleton(Brightness brightness) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 4, 20, 16),
      child: Container(
        height: 130,
        decoration: NeubrutalistDecorations.heroCard(brightness: brightness),
        child: const Center(child: CircularProgressIndicator()),
      ),
    );
  }

  // ── Tile builder ─────────────────────────────────────────────────────────────

  Widget _entryToTile(AppUsageEntry entry) {
    final (icon, color) = _categoryVisuals(entry.categoryId);
    return TransactionTile(
      icon: icon,
      iconColor: color,
      appName: entry.appName,
      walletLabel: _categoryLabel(entry.categoryId),
      amount: _formatMinutes(entry.minutesSpent),
      isPositive: entry.isPositive,
      timestamp: _timeLabel(entry.timestamp),
    );
  }

  // ── Formatters ───────────────────────────────────────────────────────────────

  static String _formatMinutes(int m) {
    if (m < 60) return '${m}m';
    final h = m ~/ 60;
    final min = m % 60;
    return min == 0 ? '${h}h' : '${h}h ${min}m';
  }

  static String _todayLabel() {
    final now = DateTime.now();
    const months = [
      'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
      'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'
    ];
    return '${months[now.month - 1]} ${now.day}';
  }

  static String _timeLabel(DateTime dt) {
    final h = dt.hour;
    final m = dt.minute.toString().padLeft(2, '0');
    final period = h >= 12 ? 'PM' : 'AM';
    final h12 = h == 0 ? 12 : (h > 12 ? h - 12 : h);
    return '$h12:$m $period';
  }

  static (IconData, Color) _categoryVisuals(String catId) {
    return switch (catId) {
      'deep_work' => (Icons.psychology_outlined, AppColors.categoryDeepWork),
      'social' => (Icons.chat_bubble_outline, AppColors.categorySocial),
      'entertainment' =>
        (Icons.play_circle_outline, AppColors.categoryEntertainment),
      'learning' => (Icons.school_outlined, AppColors.categoryLearning),
      _ => (Icons.build_outlined, AppColors.categoryUtility),
    };
  }

  static String _categoryLabel(String catId) {
    return switch (catId) {
      'deep_work' => 'Deep Work Wallet',
      'social' => 'Social Wallet',
      'entertainment' => 'Entertainment Wallet',
      'learning' => 'Learning Wallet',
      _ => 'Utility Wallet',
    };
  }
}

// ── Yesterday Section (uses yesterdayEntriesProvider) ────────────────────────

class _YesterdaySection extends ConsumerWidget {
  final bool isLight;
  final Brightness brightness;

  const _YesterdaySection(
      {required this.isLight, required this.brightness});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final yesterdayAsync = ref.watch(yesterdayEntriesProvider);
    final yesterday = DateTime.now().subtract(const Duration(days: 1));
    const months = [
      'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
      'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'
    ];
    final dayLabel =
        'YESTERDAY — ${months[yesterday.month - 1]} ${yesterday.day}';

    return yesterdayAsync.when(
      loading: () => const SliverToBoxAdapter(
        child: Padding(
          padding: EdgeInsets.symmetric(vertical: 20),
          child: Center(child: CircularProgressIndicator()),
        ),
      ),
      error: (e, _) => SliverToBoxAdapter(
        child: _EmptyState(
            message: 'Could not load yesterday\'s data.',
            isLight: isLight),
      ),
      data: (entries) {
        final total =
            entries.fold<int>(0, (s, e) => s + e.minutesSpent);
        return SliverMainAxisGroup(slivers: [
          SliverToBoxAdapter(
            child: _DayHeader(
              label: dayLabel,
              total: _fmtMin(total),
              isLight: isLight,
            ),
          ),
          if (entries.isEmpty)
            SliverToBoxAdapter(
              child: _EmptyState(
                  message: 'No data for yesterday yet.',
                  isLight: isLight),
            )
          else
            SliverList(
              delegate: SliverChildBuilderDelegate(
                (ctx, i) {
                  final entry = entries[i];
                  final (icon, color) =
                      _statementCategoryVisuals(entry.categoryId);
                  // Format the real timestamp if available
                  final ts = _timeLabel(entry.timestamp);
                  return TransactionTile(
                    icon: icon,
                    iconColor: color,
                    appName: entry.appName,
                    walletLabel: _statementCategoryLabel(entry.categoryId),
                    amount: _fmtMin(entry.minutesSpent),
                    isPositive: entry.isPositive,
                    timestamp: ts,
                  );
                },
                childCount: entries.length,
              ),
            ),
        ]);
      },
    );
  }

  static String _fmtMin(int m) {
    if (m < 60) return '${m}m';
    final h = m ~/ 60;
    final min = m % 60;
    return min == 0 ? '${h}h' : '${h}h ${min}m';
  }

  static String _timeLabel(DateTime dt) {
    final h = dt.hour;
    final m = dt.minute.toString().padLeft(2, '0');
    final period = h >= 12 ? 'PM' : 'AM';
    final h12 = h == 0 ? 12 : (h > 12 ? h - 12 : h);
    return '$h12:$m $period';
  }
}

(IconData, Color) _statementCategoryVisuals(String catId) {
  return switch (catId) {
    'deep_work' => (Icons.psychology_outlined, AppColors.categoryDeepWork),
    'social' => (Icons.chat_bubble_outline, AppColors.categorySocial),
    'entertainment' =>
      (Icons.play_circle_outline, AppColors.categoryEntertainment),
    'learning' => (Icons.school_outlined, AppColors.categoryLearning),
    _ => (Icons.build_outlined, AppColors.categoryUtility),
  };
}

String _statementCategoryLabel(String catId) {
  return switch (catId) {
    'deep_work' => 'Deep Work Wallet',
    'social' => 'Social Wallet',
    'entertainment' => 'Entertainment Wallet',
    'learning' => 'Learning Wallet',
    _ => 'Utility Wallet',
  };
}

// ── Shared widgets ────────────────────────────────────────────────────────────

class _DayHeader extends StatelessWidget {
  final String label;
  final String total;
  final bool isLight;

  const _DayHeader(
      {required this.label, required this.total, required this.isLight});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 8),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(
            label,
            style: GoogleFonts.spaceGrotesk(
              fontSize: 11,
              fontWeight: FontWeight.w700,
              letterSpacing: 1.5,
              color:
                  isLight ? AppColors.lightSubtext : AppColors.darkSubtext,
            ),
          ),
          Container(
            padding:
                const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            decoration: BoxDecoration(
              color: AppColors.primary.withValues(alpha: 0.15),
              borderRadius: BorderRadius.circular(100),
              border: Border.all(color: AppColors.primary, width: 1.5),
            ),
            child: Text(
              total,
              style: GoogleFonts.spaceGrotesk(
                fontSize: 11,
                fontWeight: FontWeight.w700,
                color: AppColors.primary,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _EmptyState extends StatelessWidget {
  final String message;
  final bool isLight;

  const _EmptyState({required this.message, required this.isLight});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
      child: Center(
        child: Text(
          message,
          textAlign: TextAlign.center,
          style: GoogleFonts.spaceGrotesk(
            fontSize: 13,
            fontWeight: FontWeight.w500,
            color: isLight ? AppColors.lightSubtext : AppColors.darkSubtext,
          ),
        ),
      ),
    );
  }
}

class _StatChip extends StatelessWidget {
  final String label;
  final String value;
  final Color color;
  final bool isLight;

  const _StatChip(
      {required this.label,
      required this.value,
      required this.color,
      required this.isLight});

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label.toUpperCase(),
            style: GoogleFonts.spaceGrotesk(
              fontSize: 9,
              fontWeight: FontWeight.w600,
              letterSpacing: 1.0,
              color:
                  isLight ? AppColors.lightSubtext : AppColors.darkSubtext,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            value,
            style: GoogleFonts.spaceGrotesk(
              fontSize: 14,
              fontWeight: FontWeight.w800,
              color: color,
            ),
          ),
        ],
      ),
    );
  }
}
