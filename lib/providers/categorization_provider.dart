import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../models/category_suggestion.dart';
import '../models/category_correction.dart';

/// AI Model 2 — auto-categorization for uncategorized apps.
///
/// In production uses k-means clustering on app metadata + package name heuristics.
/// For MVP uses a heuristic lookup table with known package prefixes.
class CategorizationState {
  final List<CategorySuggestion> pendingSuggestions;
  final List<CategoryCorrection> corrections;

  const CategorizationState({
    this.pendingSuggestions = const [],
    this.corrections = const [],
  });
}

class CategorizationNotifier extends StateNotifier<CategorizationState> {
  CategorizationNotifier() : super(const CategorizationState()) {
    _loadSuggestions();
  }

  void _loadSuggestions() {
    // Stub: simulate AI finding an uncategorized app
    state = CategorizationState(
      pendingSuggestions: [
        CategorySuggestion(
          appName: 'BeReal',
          packageId: 'com.bereal.ft',
          suggestedCategory: 'Social',
          confidenceScore: 0.91,
          source: 'heuristic',
          generatedAt: DateTime.now(),
        ),
      ],
    );
  }

  /// User accepts the suggestion
  void acceptSuggestion(CategorySuggestion suggestion) {
    final remaining = state.pendingSuggestions
        .where((s) => s.packageId != suggestion.packageId)
        .toList();
    state = CategorizationState(
      pendingSuggestions: remaining,
      corrections: state.corrections,
    );
  }

  /// User corrects the suggestion to a different category
  void correctSuggestion(CategorySuggestion suggestion, String correctedCategory) {
    final correction = CategoryCorrection(
      packageId: suggestion.packageId,
      suggestedCategory: suggestion.suggestedCategory,
      userAssignedCategory: correctedCategory,
      correctedAt: DateTime.now(),
    );
    final remaining = state.pendingSuggestions
        .where((s) => s.packageId != suggestion.packageId)
        .toList();
    state = CategorizationState(
      pendingSuggestions: remaining,
      corrections: [correction, ...state.corrections],
    );
  }
}

final categorizationProvider =
    StateNotifierProvider<CategorizationNotifier, CategorizationState>(
        (ref) => CategorizationNotifier());
