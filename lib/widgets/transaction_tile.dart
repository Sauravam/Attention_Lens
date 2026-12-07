import 'package:flutter/material.dart';
import '../services/app_icon_service.dart';
import '../theme/app_typography.dart';
import '../theme/app_colors.dart';
import '../theme/neubrutalist_decorations.dart';
import 'app_icon.dart';
import 'category_icon.dart';

/// Bank-statement style transaction row.
class TransactionTile extends StatelessWidget {
  final IconData icon;
  final Color iconColor;
  final String? packageId;
  final String categoryId;
  final String? contentTypeBadge;
  final AppIconService? iconService;
  final String appName;
  final String walletLabel;
  final String amount;
  final bool isPositive;
  final String timestamp;
  final String? subtitle;
  final String? actionLabel;
  final VoidCallback? onActionTap;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;

  const TransactionTile({
    super.key,
    required this.icon,
    required this.iconColor,
    this.packageId,
    this.categoryId = 'utility',
    this.contentTypeBadge,
    this.iconService,
    required this.appName,
    required this.walletLabel,
    required this.amount,
    required this.isPositive,
    required this.timestamp,
    this.subtitle,
    this.actionLabel,
    this.onActionTap,
    this.onTap,
    this.onLongPress,
  });

  @override
  Widget build(BuildContext context) {
    final brightness = Theme.of(context).brightness;
    final isLight = brightness == Brightness.light;
    final textTheme = Theme.of(context).textTheme;

    return GestureDetector(
      onTap: onTap,
      onLongPress: onLongPress,
      child: Container(
        margin: const EdgeInsets.symmetric(horizontal: 20, vertical: 5),
        padding: const EdgeInsets.all(14),
        decoration: NeubrutalistDecorations.standardCard(brightness: brightness),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                if (packageId != null && packageId!.trim().isNotEmpty)
                  AppIcon(
                    packageId: packageId!,
                    appLabel: appName,
                    categoryId: categoryId,
                    size: 42,
                    contentTypeBadge: contentTypeBadge,
                    iconService: iconService,
                  )
                else
                  CategoryIcon(
                    icon: icon,
                    color: iconColor,
                    size: 42,
                  ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        appName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        walletLabel.toUpperCase(),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppTypography.spaceGrotesk(
                          fontSize: 12,
                          fontWeight: FontWeight.w500,
                          color: isLight
                              ? AppColors.lightSubtext
                              : AppColors.darkSubtext,
                          letterSpacing: 0.6,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text(
                      '${isPositive ? '+' : '-'}$amount',
                      style: AppTypography.spaceGrotesk(
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                        color: isPositive
                            ? AppColors.categoryTextColor('deep_work', brightness)
                            : AppColors.error,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      timestamp,
                      style: AppTypography.spaceGrotesk(
                        fontSize: 12,
                        fontWeight: FontWeight.w500,
                        color: isLight
                            ? AppColors.lightSubtext
                            : AppColors.darkSubtext,
                      ),
                    ),
                  ],
                ),
              ],
            ),
            if (subtitle != null || actionLabel != null) ...[
              const SizedBox(height: 8),
              SizedBox(
                width: double.infinity,
                child: Wrap(
                  alignment: subtitle != null
                      ? WrapAlignment.spaceBetween
                      : WrapAlignment.end,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 8,
                  runSpacing: 4,
                  children: [
                    if (subtitle != null)
                      Text(
                        subtitle!,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: AppTypography.spaceGrotesk(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: isLight
                              ? AppColors.lightSubtext
                              : AppColors.darkSubtext,
                        ),
                      ),
                    if (actionLabel != null && onActionTap != null)
                      GestureDetector(
                        onTap: onActionTap,
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 4,
                            vertical: 4,
                          ),
                          child: Text(
                            actionLabel!,
                            style: AppTypography.spaceGrotesk(
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                              color: AppColors.accentText(brightness),
                              decoration: TextDecoration.underline,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
