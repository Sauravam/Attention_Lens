import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import '../../theme/app_colors.dart';
import '../../theme/neubrutalist_decorations.dart';
import '../../widgets/sub_page_header.dart';
import '../../widgets/neubrutalist_button.dart';
import '../../widgets/category_icon.dart';

/// Parental Controls screen — lock categories and set screen time limits
/// for a child profile.
class ParentalControlsScreen extends StatefulWidget {
  const ParentalControlsScreen({super.key});

  @override
  State<ParentalControlsScreen> createState() => _ParentalControlsScreenState();
}

class _ParentalControlsScreenState extends State<ParentalControlsScreen> {
  bool _enabled = false;
  bool _pinSet = false;
  final Map<String, bool> _locked = {
    'Social': false,
    'Entertainment': false,
    'Deep Work': false,
    'Learning': false,
    'Utility': false,
  };
  final Map<String, double> _childBudgets = {
    'Social': 30,
    'Entertainment': 30,
    'Deep Work': 90,
    'Learning': 60,
    'Utility': 30,
  };

  static const Map<String, Color> _catColors = {
    'Deep Work': AppColors.categoryDeepWork,
    'Social': AppColors.categorySocial,
    'Learning': AppColors.categoryLearning,
    'Entertainment': AppColors.categoryEntertainment,
    'Utility': AppColors.categoryUtility,
  };

  static const Map<String, IconData> _catIcons = {
    'Deep Work': Icons.psychology_outlined,
    'Social': Icons.chat_bubble_outline,
    'Learning': Icons.school_outlined,
    'Entertainment': Icons.play_circle_outline,
    'Utility': Icons.build_outlined,
  };

  @override
  Widget build(BuildContext context) {
    final brightness = Theme.of(context).brightness;
    final isLight = brightness == Brightness.light;

    return Scaffold(
      backgroundColor: isLight ? AppColors.lightBackground : AppColors.darkBackground,
      body: SafeArea(
        child: Column(
          children: [
            SubPageHeader(pageTitle: 'Parental'),
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // ── Master toggle ──
                    Container(
                      padding: const EdgeInsets.all(16),
                      decoration: NeubrutalistDecorations.heroCard(
                        brightness: brightness,
                        backgroundColor: _enabled
                            ? AppColors.primary.withValues(alpha: 0.08)
                            : null,
                      ),
                      child: Row(
                        children: [
                          Container(
                            width: 48,
                            height: 48,
                            decoration: BoxDecoration(
                              color: AppColors.primary.withValues(alpha: 0.15),
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: const Icon(
                              Icons.family_restroom_outlined,
                              color: AppColors.primary,
                            ),
                          ),
                          const SizedBox(width: 14),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'Parental Controls',
                                  style: GoogleFonts.spaceGrotesk(
                                    fontSize: 16,
                                    fontWeight: FontWeight.w800,
                                    color: isLight
                                        ? AppColors.lightOnBackground
                                        : AppColors.darkOnBackground,
                                  ),
                                ),
                                Text(
                                  _enabled ? 'Active — child profile secured' : 'Disabled',
                                  style: GoogleFonts.spaceGrotesk(
                                    fontSize: 12,
                                    color: _enabled
                                        ? AppColors.success
                                        : (isLight ? AppColors.lightSubtext : AppColors.darkSubtext),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          Switch(
                            value: _enabled,
                            onChanged: (v) => setState(() => _enabled = v),
                          ),
                        ],
                      ),
                    ),

                    if (_enabled) ...[
                      const SizedBox(height: 20),

                      // PIN lock
                      _sectionLabel('CHILD PROFILE PIN', isLight: isLight),
                      const SizedBox(height: 10),
                      Container(
                        decoration: NeubrutalistDecorations.standardCard(brightness: brightness),
                        child: InkWell(
                          onTap: _showPinDialog,
                          child: Padding(
                            padding: const EdgeInsets.all(16),
                            child: Row(
                              children: [
                                const Icon(Icons.lock_outline, color: AppColors.warning),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Text(
                                    _pinSet ? 'PIN is set — tap to change' : 'Set PIN to lock controls',
                                    style: GoogleFonts.spaceGrotesk(
                                      fontSize: 14,
                                      fontWeight: FontWeight.w600,
                                      color: isLight
                                          ? AppColors.lightOnBackground
                                          : AppColors.darkOnBackground,
                                    ),
                                  ),
                                ),
                                if (_pinSet)
                                  const Icon(Icons.verified_outlined, color: AppColors.success, size: 20),
                              ],
                            ),
                          ),
                        ),
                      ),

                      const SizedBox(height: 20),
                      _sectionLabel('LOCK CATEGORIES', isLight: isLight),
                      const SizedBox(height: 10),

                      // Category locks
                      Container(
                        decoration: NeubrutalistDecorations.standardCard(brightness: brightness),
                        child: Column(
                          children: _locked.entries.map((e) {
                            final isLast = e.key == _locked.keys.last;
                            return Column(
                              children: [
                                Padding(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 16, vertical: 10),
                                  child: Row(
                                    children: [
                                      CategoryIcon(
                                        icon: _catIcons[e.key]!,
                                        color: _catColors[e.key]!,
                                        size: 36,
                                      ),
                                      const SizedBox(width: 12),
                                      Expanded(
                                        child: Text(
                                          e.key,
                                          style: GoogleFonts.spaceGrotesk(
                                            fontSize: 14,
                                            fontWeight: FontWeight.w600,
                                            color: isLight
                                                ? AppColors.lightOnBackground
                                                : AppColors.darkOnBackground,
                                          ),
                                        ),
                                      ),
                                      Switch(
                                        value: e.value,
                                        onChanged: (v) =>
                                            setState(() => _locked[e.key] = v),
                                      ),
                                    ],
                                  ),
                                ),
                                if (!isLast)
                                  Divider(
                                    height: 1,
                                    indent: 64,
                                    color: isLight ? AppColors.lightBorder : AppColors.darkBorder,
                                  ),
                              ],
                            );
                          }).toList(),
                        ),
                      ),

                      const SizedBox(height: 20),
                      _sectionLabel('CHILD DAILY BUDGETS', isLight: isLight),
                      const SizedBox(height: 10),

                      // Child budgets
                      ..._childBudgets.entries.map((e) {
                        final val = e.value;
                        final h = val ~/ 60;
                        final m = val.toInt() % 60;
                        final color = _catColors[e.key]!;
                        return Container(
                          margin: const EdgeInsets.only(bottom: 8),
                          padding: const EdgeInsets.all(14),
                          decoration: NeubrutalistDecorations.standardCard(brightness: brightness),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                children: [
                                  Row(
                                    children: [
                                      CategoryIcon(
                                          icon: _catIcons[e.key]!,
                                          color: color,
                                          size: 32),
                                      const SizedBox(width: 10),
                                      Text(
                                        e.key,
                                        style: GoogleFonts.spaceGrotesk(
                                          fontSize: 13,
                                          fontWeight: FontWeight.w700,
                                          color: isLight
                                              ? AppColors.lightOnBackground
                                              : AppColors.darkOnBackground,
                                        ),
                                      ),
                                    ],
                                  ),
                                  Text(
                                    h > 0 ? '${h}h ${m}m' : '${m}m',
                                    style: GoogleFonts.spaceGrotesk(
                                      fontSize: 14,
                                      fontWeight: FontWeight.w800,
                                      color: color,
                                    ),
                                  ),
                                ],
                              ),
                              SliderTheme(
                                data: SliderTheme.of(context).copyWith(
                                  activeTrackColor: color,
                                  thumbColor: color,
                                  inactiveTrackColor:
                                      isLight ? AppColors.lightBorder : AppColors.darkBorder,
                                  trackHeight: 5,
                                ),
                                child: Slider(
                                  value: val,
                                  min: 5,
                                  max: 120,
                                  divisions: 23,
                                  onChanged: (v) =>
                                      setState(() => _childBudgets[e.key] = v),
                                ),
                              ),
                            ],
                          ),
                        );
                      }),

                      const SizedBox(height: 16),
                      NeubrutalistButton.accent(
                        label: 'Save Parental Settings',
                        onPressed: () {
                          // TODO: persist
                          Navigator.of(context).pop();
                        },
                      ),
                    ],

                    const SizedBox(height: 24),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _sectionLabel(String text, {required bool isLight}) {
    return Text(
      text,
      style: GoogleFonts.spaceGrotesk(
        fontSize: 11,
        fontWeight: FontWeight.w700,
        letterSpacing: 1.5,
        color: isLight ? AppColors.lightSubtext : AppColors.darkSubtext,
      ),
    );
  }

  void _showPinDialog() {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(
          'Set PIN',
          style: GoogleFonts.spaceGrotesk(fontWeight: FontWeight.w800),
        ),
        content: Text(
          'PIN functionality will be wired to secure storage in a future update.',
          style: GoogleFonts.spaceGrotesk(fontSize: 14),
        ),
        actions: [
          TextButton(
            onPressed: () {
              setState(() => _pinSet = true);
              Navigator.pop(ctx);
            },
            child: Text('OK', style: GoogleFonts.spaceGrotesk()),
          ),
        ],
      ),
    );
  }
}
