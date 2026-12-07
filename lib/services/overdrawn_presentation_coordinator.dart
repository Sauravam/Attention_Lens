import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'budget_rules_service.dart';

/// Describes an incoming overdrawn alert / screen presentation event.
class OverdrawnPresentationEvent {
  final String dateKey;
  final String categoryId;
  final String eventId;
  final String source; // 'in_app_dialog' | 'deep_link' | 'route'

  const OverdrawnPresentationEvent({
    required this.dateKey,
    required this.categoryId,
    required this.eventId,
    required this.source,
  });

  String get compositeKey => '$dateKey|$categoryId|$eventId';
}

/// Single source of truth for displaying in-app "Budget Overdrawn" overlays
/// and `/nudge` screens across cold start, resume, and deep links.
///
/// Enforces idempotent presentation keyed by `(dateKey, categoryId, eventId)`:
/// - Only one overdrawn screen/dialog can be active at once.
/// - Consumed `(date, category)` alerts are never re-shown on resume or
///   provider invalidation unless a genuinely new category overdraws or a
///   fresh [eventId] arrives.
/// - Never pushes if the app is backgrounded or already viewing `/nudge`.
class OverdrawnPresentationCoordinator {
  bool _isPresenting = false;
  String? _activeKey;
  final Set<String> _consumedCompositeKeys = <String>{};
  final Set<String> _consumedDayCategories = <String>{};

  bool get isPresenting => _isPresenting;
  String? get activeKey => _activeKey;

  bool hasConsumed(OverdrawnPresentationEvent event) =>
      _consumedCompositeKeys.contains(event.compositeKey);

  bool hasConsumedCategoryForDate(String dateKey, String categoryId) =>
      _consumedDayCategories.contains('$dateKey|$categoryId');

  /// Atomically claim presentation right for [event].
  ///
  /// Returns `true` only once per unique event while not already presenting
  /// or viewing `/nudge`. Deep links still honor explicit new [eventId] values
  /// while guarding against same-event replay on resume/cold-start.
  bool tryBeginPresentation(
    OverdrawnPresentationEvent event, {
    bool isAppInForeground = true,
    String? currentRoute,
    bool allowNewEventForSameCategory = false,
  }) {
    if (!isAppInForeground) return false;
    if (_isPresenting) return false;

    final normalizedRoute = normalizeRoutePath(currentRoute);
    if (normalizedRoute == '/nudge') return false;

    if (_consumedCompositeKeys.contains(event.compositeKey)) {
      return false;
    }

    final dayCatKey = '${event.dateKey}|${event.categoryId}';
    if (!allowNewEventForSameCategory &&
        _consumedDayCategories.contains(dayCatKey)) {
      return false;
    }

    _isPresenting = true;
    _activeKey = event.compositeKey;
    _consumedCompositeKeys.add(event.compositeKey);
    _consumedDayCategories.add(dayCatKey);
    return true;
  }

  void markDismissed() {
    _isPresenting = false;
    _activeKey = null;
  }

  void resetAll() {
    _isPresenting = false;
    _activeKey = null;
    _consumedCompositeKeys.clear();
    _consumedDayCategories.clear();
  }

  /// Normalize `/nudge/hard` and `/nudge?...` paths so GoRouter never fails
  /// with `GoException: no routes for location: /nudge/hard`.
  static String normalizeRoutePath(String? route) {
    if (route == null || route.isEmpty) return '/';
    final pathOnly = route.split('?').first;
    if (pathOnly == '/nudge/hard' || pathOnly.startsWith('/nudge/')) {
      return '/nudge';
    }
    return pathOnly;
  }

  static String todayKey([DateTime? now]) =>
      BudgetRulesService.dateKey(now ?? DateTime.now());
}

final overdrawnPresentationCoordinatorProvider =
    Provider<OverdrawnPresentationCoordinator>(
  (ref) => OverdrawnPresentationCoordinator(),
);
