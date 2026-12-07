import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:attention_lens/theme/app_colors.dart';
import 'package:attention_lens/theme/neubrutalist_decorations.dart';

void main() {
  group('WCAG 2.1 semantic color tokens & opaque decorations', () {
    test('light & dark text/surface semantic pairs meet >= 4.5:1 contrast', () {
      for (final b in [Brightness.light, Brightness.dark]) {
        final bg = b == Brightness.light
            ? AppColors.lightBackground
            : AppColors.darkBackground;
        final surface = b == Brightness.light
            ? AppColors.lightSurface
            : AppColors.darkSurface;

        expect(
          AppColors.contrastRatio(AppColors.primaryText(b), bg),
          greaterThanOrEqualTo(4.5),
        );
        expect(
          AppColors.contrastRatio(AppColors.secondaryText(b), bg),
          greaterThanOrEqualTo(4.5),
          reason: 'secondaryText on $b background',
        );
        expect(
          AppColors.contrastRatio(AppColors.secondaryText(b), surface),
          greaterThanOrEqualTo(4.5),
        );
        expect(
          AppColors.contrastRatio(AppColors.accentText(b), surface),
          greaterThanOrEqualTo(4.5),
          reason: 'accentText on $b surface',
        );
        expect(
          AppColors.contrastRatio(AppColors.accentText(b), bg),
          greaterThanOrEqualTo(4.5),
          reason: 'accentText on $b background',
        );

        // Paired semantic banners (must be 100% opaque + >= 4.5:1 text + >= 3:1 border)
        final banners = [
          (
            AppColors.surfaceInfo(b),
            AppColors.onSurfaceInfo(b),
            AppColors.borderInfo(b),
          ),
          (
            AppColors.surfaceWarning(b),
            AppColors.onSurfaceWarning(b),
            AppColors.borderWarning(b),
          ),
          (
            AppColors.surfaceSuccess(b),
            AppColors.onSurfaceSuccess(b),
            AppColors.borderSuccess(b),
          ),
          (
            AppColors.surfaceDanger(b),
            AppColors.onSurfaceDanger(b),
            AppColors.borderDanger(b),
          ),
          (
            AppColors.surfaceAccent(b),
            AppColors.onSurfaceAccent(b),
            AppColors.borderAccent(b),
          ),
        ];

        for (final (sBg, sFg, sBorder) in banners) {
          expect(sBg.a, equals(1.0), reason: 'Banner surfaces must be opaque');
          expect(
            AppColors.contrastRatio(sFg, sBg),
            greaterThanOrEqualTo(4.5),
          );
          expect(
            AppColors.contrastRatio(sBorder, sBg),
            greaterThanOrEqualTo(3.0),
          );
        }

        // All 5 category chips & foreground labels on both pill and card surface
        for (final cat in const [
          'deep_work',
          'social',
          'learning',
          'entertainment',
          'utility',
        ]) {
          final cBg = AppColors.categorySurfaceColor(cat, b);
          final cFg = AppColors.categoryTextColor(cat, b);
          final cBorder = AppColors.categoryBorderColor(cat, b);
          expect(cBg.a, equals(1.0));
          expect(
            AppColors.contrastRatio(cFg, cBg),
            greaterThanOrEqualTo(4.5),
            reason: '$cat text on chip surface ($b)',
          );
          expect(
            AppColors.contrastRatio(cFg, surface),
            greaterThanOrEqualTo(4.5),
            reason: '$cat text on card surface ($b)',
          );
          expect(
            AppColors.contrastRatio(cBorder, cBg),
            greaterThanOrEqualTo(3.0),
            reason: '$cat border on chip surface ($b)',
          );
        }
      }
    });

    test('NeubrutalistDecorations guarantees opaque card fills over shadows', () {
      for (final b in [Brightness.light, Brightness.dark]) {
        final dec = NeubrutalistDecorations.sectionCard(
          brightness: b,
          backgroundColor: AppColors.warning.withValues(alpha: 0.14),
        );
        expect(dec.color!.a, equals(1.0));

        final std = NeubrutalistDecorations.standardCard(
          brightness: b,
          backgroundColor: AppColors.primary.withValues(alpha: 0.12),
        );
        expect(std.color!.a, equals(1.0));
      }
    });
  });
}
