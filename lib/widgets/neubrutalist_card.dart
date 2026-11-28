import 'package:flutter/material.dart';
import '../theme/neubrutalist_decorations.dart';

/// Neubrutalist card wrapper with configurable border weight, shadow, and color.
class NeubrutalistCard extends StatelessWidget {
  final Widget child;
  final bool isHero;
  final Color? backgroundColor;
  final EdgeInsetsGeometry? padding;
  final EdgeInsetsGeometry? margin;

  const NeubrutalistCard({
    super.key,
    required this.child,
    this.isHero = false,
    this.backgroundColor,
    this.padding,
    this.margin,
  });

  @override
  Widget build(BuildContext context) {
    final brightness = Theme.of(context).brightness;
    final decoration = isHero
        ? NeubrutalistDecorations.heroCard(
            brightness: brightness,
            backgroundColor: backgroundColor,
          )
        : NeubrutalistDecorations.standardCard(
            brightness: brightness,
            backgroundColor: backgroundColor,
          );

    return Container(
      margin: margin ?? const EdgeInsets.symmetric(horizontal: 20, vertical: 6),
      padding: padding ?? const EdgeInsets.all(16),
      decoration: decoration,
      child: child,
    );
  }
}
