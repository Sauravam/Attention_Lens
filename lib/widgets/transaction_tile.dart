import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import '../theme/app_colors.dart';
import '../theme/neubrutalist_decorations.dart';
import 'category_icon.dart';

/// Bank-statement style transaction row.
/// 
/// Used on the Statement screen (Recent Transfers) and adaptable for
/// Insights breakdown rows. Shows app icon, name, wallet label,
/// signed amount (green/red), and timestamp.
class TransactionTile extends StatelessWidget {
  final IconData icon;
  final Color iconColor;
  final String appName;
  final String walletLabel;
  final String amount;
  final bool isPositive;
  final String timestamp;
  final VoidCallback? onTap;

  const TransactionTile({
    super.key,
    required this.icon,
    required this.iconColor,
    required this.appName,
    required this.walletLabel,
    required this.amount,
    required this.isPositive,
    required this.timestamp,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final brightness = Theme.of(context).brightness;
    final isLight = brightness == Brightness.light;
    final textTheme = Theme.of(context).textTheme;

    return GestureDetector(
      onTap: onTap,
      child: Container(
        margin: const EdgeInsets.symmetric(horizontal: 20, vertical: 5),
        padding: const EdgeInsets.all(14),
        decoration: NeubrutalistDecorations.standardCard(brightness: brightness),
        child: Row(
          children: [
            // Category icon
            CategoryIcon(
              icon: icon,
              color: iconColor,
              size: 42,
            ),
            const SizedBox(width: 12),

            // App name & wallet label
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    appName,
                    style: textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    walletLabel.toUpperCase(),
                    style: GoogleFonts.spaceGrotesk(
                      fontSize: 11,
                      fontWeight: FontWeight.w500,
                      color: isLight ? AppColors.lightSubtext : AppColors.darkSubtext,
                      letterSpacing: 0.8,
                    ),
                  ),
                ],
              ),
            ),

            // Amount & timestamp
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text(
                  '${isPositive ? '+' : '-'}$amount',
                  style: GoogleFonts.spaceGrotesk(
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                    color: isPositive ? AppColors.success : AppColors.error,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  timestamp,
                  style: GoogleFonts.spaceGrotesk(
                    fontSize: 11,
                    fontWeight: FontWeight.w400,
                    color: isLight ? AppColors.lightSubtext : AppColors.darkSubtext,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
