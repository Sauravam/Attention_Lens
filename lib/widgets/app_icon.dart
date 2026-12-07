import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../services/app_icon_service.dart';
import '../theme/app_colors.dart';
import '../theme/app_typography.dart';

/// Shared app icon widget displaying cached native launcher icons with
/// category-tinted rounded-square initial placeholders and optional content-type
/// corner badges.
///
/// Decorative visuals are wrapped in [ExcludeSemantics] because parent rows
/// already announce the app label cleanly.
class AppIcon extends ConsumerStatefulWidget {
  final String packageId;
  final String appLabel;
  final String categoryId;
  final int userSerial;
  final String? appKey;
  final bool isSystem;
  final double size;
  final String? contentTypeBadge;
  final double? borderRadius;
  final bool showBorder;
  final AppIconService? iconService;

  const AppIcon({
    super.key,
    required this.packageId,
    required this.appLabel,
    this.categoryId = 'utility',
    this.userSerial = 0,
    this.appKey,
    this.isSystem = false,
    this.size = 40,
    this.contentTypeBadge,
    this.borderRadius,
    this.showBorder = true,
    this.iconService,
  });

  @override
  ConsumerState<AppIcon> createState() => _AppIconState();
}

class _AppIconState extends ConsumerState<AppIcon> {
  late AppIconService _service;
  late ValueNotifier<AppIconEntry> _notifier;

  String get _resolvedKey =>
      widget.appKey?.trim().isNotEmpty == true
          ? widget.appKey!.trim()
          : AppIconService.makeAppKey(
              widget.packageId,
              userSerial: widget.userSerial,
            );

  void _bindNotifier() {
    _service = widget.iconService ?? ref.read(appIconServiceProvider);
    _notifier = _service.stateNotifierForKey(
      packageId: widget.packageId,
      userSerial: widget.userSerial,
      appKey: _resolvedKey,
    );
  }

  @override
  void initState() {
    super.initState();
    _bindNotifier();
  }

  @override
  void didUpdateWidget(covariant AppIcon oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.packageId != widget.packageId ||
        oldWidget.userSerial != widget.userSerial ||
        oldWidget.appKey != widget.appKey ||
        oldWidget.iconService != widget.iconService) {
      _bindNotifier();
    }
  }

  @override
  Widget build(BuildContext context) {
    final brightness = Theme.of(context).brightness;
    final radius = widget.borderRadius ?? (widget.size * 0.25).clamp(6.0, 12.0);
    final border = brightness == Brightness.light
        ? AppColors.lightBorder
        : AppColors.darkBorder;
    final dpr = MediaQuery.maybeDevicePixelRatioOf(context) ?? 2.0;
    final decodePx = (widget.size * dpr).round().clamp(48, 256);

    final badge = widget.contentTypeBadge;
    final baseBox = ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: ValueListenableBuilder<AppIconEntry>(
        valueListenable: _notifier,
        builder: (context, entry, _) {
          if (entry.hasBytes) {
            return Container(
              width: widget.size,
              height: widget.size,
              decoration: BoxDecoration(
                color: brightness == Brightness.light
                    ? AppColors.lightBackground
                    : AppColors.darkSurfaceElevated,
                borderRadius: BorderRadius.circular(radius),
                border: widget.showBorder
                    ? Border.all(color: border, width: 1.2)
                    : null,
              ),
              child: Image.memory(
                entry.bytes!,
                width: widget.size,
                height: widget.size,
                cacheWidth: decodePx,
                cacheHeight: decodePx,
                fit: BoxFit.cover,
                gaplessPlayback: true,
                filterQuality: FilterQuality.medium,
                errorBuilder: (_, _, _) => _PlaceholderTile(
                  appLabel: widget.appLabel,
                  packageId: widget.packageId,
                  categoryId: widget.categoryId,
                  size: widget.size,
                  radius: radius,
                  showBorder: widget.showBorder,
                  isLoading: false,
                  brightness: brightness,
                ),
              ),
            );
          }

          return _PlaceholderTile(
            key: ValueKey(
              entry.status == AppIconLoadStatus.loading
                  ? 'app_icon_loading_${widget.packageId}'
                  : 'app_icon_placeholder_${widget.packageId}',
            ),
            appLabel: widget.appLabel,
            packageId: widget.packageId,
            categoryId: widget.categoryId,
            size: widget.size,
            radius: radius,
            showBorder: widget.showBorder,
            isLoading: entry.status == AppIconLoadStatus.loading,
            brightness: brightness,
          );
        },
      ),
    );

    return ExcludeSemantics(
      child: badge == null || badge.isEmpty
          ? baseBox
          : SizedBox(
              width: widget.size,
              height: widget.size,
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                  Positioned.fill(child: baseBox),
                  Positioned(
                    right: -3,
                    bottom: -3,
                    child: _CornerContentBadge(
                      contentType: badge,
                      categoryId: widget.categoryId,
                      brightness: brightness,
                    ),
                  ),
                ],
              ),
            ),
    );
  }
}

class _PlaceholderTile extends StatelessWidget {
  final String appLabel;
  final String packageId;
  final String categoryId;
  final double size;
  final double radius;
  final bool showBorder;
  final bool isLoading;
  final Brightness brightness;

  const _PlaceholderTile({
    super.key,
    required this.appLabel,
    required this.packageId,
    required this.categoryId,
    required this.size,
    required this.radius,
    required this.showBorder,
    required this.isLoading,
    required this.brightness,
  });

  String _initialLetter() {
    final trimmed = appLabel.trim();
    if (trimmed.isNotEmpty) {
      return trimmed.substring(0, 1).toUpperCase();
    }
    final cleanPkg = packageId.trim().split('.').lastOrNull ?? '';
    if (cleanPkg.isNotEmpty) {
      return cleanPkg.substring(0, 1).toUpperCase();
    }
    return '?';
  }

  @override
  Widget build(BuildContext context) {
    final fill = AppColors.categorySurfaceColor(categoryId, brightness);
    final border = AppColors.categoryBorderColor(categoryId, brightness);
    final fg = AppColors.categoryTextColor(categoryId, brightness);

    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: isLoading ? fill.withValues(alpha: 0.65) : fill,
        borderRadius: BorderRadius.circular(radius),
        border: showBorder ? Border.all(color: border, width: 1.4) : null,
      ),
      child: Text(
        _initialLetter(),
        style: AppTypography.spaceGrotesk(
          fontSize: (size * 0.46).clamp(13.0, 24.0),
          fontWeight: FontWeight.w800,
          color: fg,
          height: 1.0,
        ),
      ),
    );
  }
}

class _CornerContentBadge extends StatelessWidget {
  final String contentType;
  final String categoryId;
  final Brightness brightness;

  const _CornerContentBadge({
    required this.contentType,
    required this.categoryId,
    required this.brightness,
  });

  @override
  Widget build(BuildContext context) {
    final icon = contentTypeBadgeIcon(contentType);
    final bg = AppColors.categorySurfaceColor(categoryId, brightness);
    final fg = AppColors.categoryTextColor(categoryId, brightness);
    final border = AppColors.categoryBorderColor(categoryId, brightness);

    return Container(
      key: ValueKey('app_icon_badge_$contentType'),
      width: 18,
      height: 18,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: bg,
        shape: BoxShape.circle,
        border: Border.all(color: border, width: 1.3),
      ),
      child: Icon(icon, size: 11, color: fg),
    );
  }
}

/// Canonical icon lookup for content-type chips (`lecture`, `deep_work`,
/// `entertainment`, `shorts`, `music`, `social`, `search`, `news`).
IconData contentTypeBadgeIcon(String contentType) {
  switch (contentType.toLowerCase()) {
    case 'lecture':
    case 'course':
    case 'tutorial':
      return Icons.menu_book_rounded;
    case 'deep_work':
    case 'coding':
    case 'docs':
    case 'research':
      return Icons.code_rounded;
    case 'shorts':
    case 'reels':
      return Icons.bolt_rounded;
    case 'music':
    case 'podcast':
      return Icons.music_note_rounded;
    case 'social':
      return Icons.forum_outlined;
    case 'search':
      return Icons.search_rounded;
    case 'news':
      return Icons.newspaper_rounded;
    case 'entertainment':
    case 'video':
    default:
      return Icons.play_arrow_rounded;
  }
}

/// Human-friendly short chip label for split Statement/Insights rows.
String contentTypeDisplayLabel(String? contentType) {
  switch ((contentType ?? 'general').toLowerCase()) {
    case 'lecture':
      return 'lecture';
    case 'course':
      return 'course';
    case 'tutorial':
      return 'tutorial';
    case 'coding':
      return 'coding';
    case 'docs':
      return 'docs';
    case 'website':
      return 'website';
    case 'research':
      return 'research';
    case 'deep_work':
      return 'deep work';
    case 'shorts':
      return 'shorts';
    case 'reels':
      return 'reels';
    case 'music':
      return 'music';
    case 'podcast':
      return 'podcast';
    case 'social':
      return 'social';
    case 'search':
      return 'search';
    case 'news':
      return 'news';
    case 'entertainment':
      return 'entertainment';
    default:
      return 'general';
  }
}
