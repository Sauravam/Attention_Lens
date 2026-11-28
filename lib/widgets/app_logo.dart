import 'package:flutter/material.dart';
import 'attention_lens_logo.dart';

/// Thin compatibility shim — all existing `AppLogo` call-sites continue to
/// work unchanged while rendering the new vector [AttentionLensLogo] under
/// the hood.
///
/// Prefer [AttentionLensLogo] directly in new code for the full API.
class AppLogo extends StatelessWidget {
  final double size;

  const AppLogo({super.key, this.size = 80});

  const AppLogo.small({super.key}) : size = 56;
  const AppLogo.medium({super.key}) : size = 96;
  const AppLogo.large({super.key}) : size = 140;

  @override
  Widget build(BuildContext context) {
    return AttentionLensLogo(
      diameter: size,
      padding: size * 0.08,
      borderWidth: 0, // AppLogo callers don't expect the ring
    );
  }
}
