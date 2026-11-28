import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../theme/app_colors.dart';
import '../../theme/neubrutalist_decorations.dart';
import '../../widgets/neubrutalist_button.dart';
import '../../widgets/category_icon.dart';

/// Onboarding Step 2 — Categorize your apps.
///
/// Shows a list of mock installed apps and lets the user assign each
/// to a category (Deep Work, Social, Learning, Utility, Entertainment).
/// When done, navigates to the main dashboard.
class CategorizeAppsScreen extends StatefulWidget {
  const CategorizeAppsScreen({super.key});

  @override
  State<CategorizeAppsScreen> createState() => _CategorizeAppsScreenState();
}

class _CategorizeAppsScreenState extends State<CategorizeAppsScreen> {
  // Mock apps for demonstration
  final List<_AppEntry> _apps = [
    _AppEntry(name: 'Instagram', icon: Icons.photo_camera_outlined, category: 'Social'),
    _AppEntry(name: 'Twitter / X', icon: Icons.alternate_email, category: 'Social'),
    _AppEntry(name: 'YouTube', icon: Icons.play_circle_outline, category: 'Entertainment'),
    _AppEntry(name: 'Notion', icon: Icons.notes_outlined, category: 'Deep Work'),
    _AppEntry(name: 'Duolingo', icon: Icons.school_outlined, category: 'Learning'),
    _AppEntry(name: 'Spotify', icon: Icons.music_note_outlined, category: 'Entertainment'),
    _AppEntry(name: 'WhatsApp', icon: Icons.chat_bubble_outline, category: 'Social'),
    _AppEntry(name: 'Gmail', icon: Icons.mail_outline, category: 'Utility'),
    _AppEntry(name: 'Maps', icon: Icons.map_outlined, category: 'Utility'),
    _AppEntry(name: 'VS Code', icon: Icons.code, category: 'Deep Work'),
  ];

  static const _categories = ['Deep Work', 'Social', 'Learning', 'Utility', 'Entertainment'];

  static const Map<String, Color> _categoryColors = {
    'Deep Work': AppColors.categoryDeepWork,
    'Social': AppColors.categorySocial,
    'Learning': AppColors.categoryLearning,
    'Utility': AppColors.categoryUtility,
    'Entertainment': AppColors.categoryEntertainment,
  };

  static const Map<String, IconData> _categoryIcons = {
    'Deep Work': Icons.psychology_outlined,
    'Social': Icons.chat_bubble_outline,
    'Learning': Icons.school_outlined,
    'Utility': Icons.build_outlined,
    'Entertainment': Icons.play_circle_outline,
  };

  void _setCategory(int index, String category) {
    setState(() => _apps[index].category = category);
  }

  Future<void> _finish() async {
    // Mark onboarding as complete so PermissionScreen can detect re-grant flows
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('onboarding_complete', true);
    if (mounted) context.go('/dashboard');
  }

  @override
  Widget build(BuildContext context) {
    final brightness = Theme.of(context).brightness;
    final isLight = brightness == Brightness.light;

    return Scaffold(
      backgroundColor: isLight ? AppColors.lightBackground : AppColors.darkBackground,
      body: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Header
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                    decoration: BoxDecoration(
                      color: AppColors.primary.withValues(alpha: 0.15),
                      borderRadius: BorderRadius.circular(100),
                      border: Border.all(color: AppColors.primary, width: 1.5),
                    ),
                    child: Text(
                      'STEP 2 OF 2',
                      style: GoogleFonts.spaceGrotesk(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        color: AppColors.primary,
                        letterSpacing: 1.5,
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),
                  Text(
                    'Sort your apps\ninto categories',
                    style: GoogleFonts.spaceGrotesk(
                      fontSize: 28,
                      fontWeight: FontWeight.w900,
                      color: isLight ? AppColors.lightOnBackground : AppColors.darkOnBackground,
                      height: 1.2,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'We\'ll set time budgets based on these categories.',
                    style: GoogleFonts.spaceGrotesk(
                      fontSize: 14,
                      color: isLight ? AppColors.lightSubtext : AppColors.darkSubtext,
                    ),
                  ),
                ],
              ),
            ),

            // App list
            Expanded(
              child: ListView.separated(
                padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 8),
                itemCount: _apps.length,
                separatorBuilder: (_, _) => const SizedBox(height: 10),
                itemBuilder: (context, i) {
                  final app = _apps[i];
                  final catColor = _categoryColors[app.category] ?? AppColors.primary;
                  return Container(
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                    decoration: NeubrutalistDecorations.standardCard(brightness: brightness),
                    child: Row(
                      children: [
                        CategoryIcon(
                          icon: _categoryIcons[app.category] ?? Icons.apps,
                          color: catColor,
                          size: 42,
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Text(
                            app.name,
                            style: GoogleFonts.spaceGrotesk(
                              fontSize: 15,
                              fontWeight: FontWeight.w600,
                              color: isLight
                                  ? AppColors.lightOnBackground
                                  : AppColors.darkOnBackground,
                            ),
                          ),
                        ),
                        // Category dropdown
                        GestureDetector(
                          onTap: () => _showCategoryPicker(context, i, brightness),
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                            decoration: BoxDecoration(
                              color: catColor.withValues(alpha: 0.15),
                              borderRadius: BorderRadius.circular(6),
                              border: Border.all(
                                color: isLight ? AppColors.lightBorder : AppColors.darkBorder,
                                width: 1.5,
                              ),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  app.category,
                                  style: GoogleFonts.spaceGrotesk(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w600,
                                    color: catColor,
                                  ),
                                ),
                                const SizedBox(width: 4),
                                Icon(Icons.expand_more, color: catColor, size: 16),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                  );
                },
              ),
            ),

            // Finish button
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 12, 24, 24),
              child: NeubrutalistButton.accent(
                label: 'Finish Setup →',
                onPressed: _finish,
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _showCategoryPicker(BuildContext context, int appIndex, Brightness brightness) {
    final isLight = brightness == Brightness.light;
    showModalBottomSheet(
      context: context,
      backgroundColor: isLight ? AppColors.lightSurface : AppColors.darkSurface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
        side: BorderSide(color: AppColors.lightBorder, width: 2),
      ),
      builder: (ctx) {
        return SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const SizedBox(height: 16),
              Text(
                'Select Category',
                style: GoogleFonts.spaceGrotesk(
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                  color: isLight ? AppColors.lightOnBackground : AppColors.darkOnBackground,
                ),
              ),
              const SizedBox(height: 12),
              ..._categories.map((cat) {
                final color = _categoryColors[cat]!;
                return ListTile(
                  leading: Icon(_categoryIcons[cat], color: color),
                  title: Text(
                    cat,
                    style: GoogleFonts.spaceGrotesk(
                      fontWeight: FontWeight.w600,
                      color: isLight ? AppColors.lightOnBackground : AppColors.darkOnBackground,
                    ),
                  ),
                  trailing: _apps[appIndex].category == cat
                      ? Icon(Icons.check_circle, color: color)
                      : null,
                  onTap: () {
                    _setCategory(appIndex, cat);
                    Navigator.of(ctx).pop();
                  },
                );
              }),
              const SizedBox(height: 8),
            ],
          ),
        );
      },
    );
  }
}

class _AppEntry {
  final String name;
  final IconData icon;
  String category;

  _AppEntry({required this.name, required this.icon, required this.category});
}
