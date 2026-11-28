import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../models/linked_profile.dart';
import '../models/time_extension_request.dart';
import '../models/lockdown_window.dart';

/// Parental controls state
class ParentalState {
  final List<LinkedProfile> linkedProfiles;
  final List<TimeExtensionRequest> pendingRequests;
  final List<LockdownWindow> lockdownWindows;

  const ParentalState({
    this.linkedProfiles = const [],
    this.pendingRequests = const [],
    this.lockdownWindows = const [],
  });

  ParentalState copyWith({
    List<LinkedProfile>? linkedProfiles,
    List<TimeExtensionRequest>? pendingRequests,
    List<LockdownWindow>? lockdownWindows,
  }) =>
      ParentalState(
        linkedProfiles: linkedProfiles ?? this.linkedProfiles,
        pendingRequests: pendingRequests ?? this.pendingRequests,
        lockdownWindows: lockdownWindows ?? this.lockdownWindows,
      );
}

class ParentalNotifier extends StateNotifier<ParentalState> {
  ParentalNotifier() : super(const ParentalState()) {
    _loadMockData();
  }

  void _loadMockData() {
    // Mock child profile + pending request for demonstration
    state = ParentalState(
      linkedProfiles: [
        const LinkedProfile(
          id: 'child_1',
          childName: 'Alex',
          deviceLinked: true,
          status: 'active',
        ),
      ],
      pendingRequests: [
        TimeExtensionRequest(
          id: 'req_1',
          requesterId: 'child_1',
          categoryId: 'entertainment',
          minutesRequested: 30,
          status: 'pending',
          requestedAt: DateTime.now().subtract(const Duration(minutes: 5)),
        ),
      ],
      lockdownWindows: [
        const LockdownWindow(
          id: 'lock_1',
          linkedProfileId: 'child_1',
          startTime: '22:00',
          endTime: '07:00',
          enabled: true,
        ),
      ],
    );
  }

  /// Approve or deny a time extension request
  void resolveRequest(String requestId, String status) {
    final updated = state.pendingRequests.map((r) {
      if (r.id == requestId) return r.copyWith(status: status);
      return r;
    }).toList();
    state = state.copyWith(pendingRequests: updated);
  }

  /// Toggle a lockdown window on/off
  void toggleLockdown(String windowId, bool enabled) {
    final updated = state.lockdownWindows.map((w) {
      if (w.id == windowId) return w.copyWith(enabled: enabled);
      return w;
    }).toList();
    state = state.copyWith(lockdownWindows: updated);
  }

  /// Remove a linked profile
  void unlinkProfile(String profileId) {
    state = state.copyWith(
      linkedProfiles: state.linkedProfiles
          .where((p) => p.id != profileId)
          .toList(),
    );
  }
}

final parentalProvider =
    StateNotifierProvider<ParentalNotifier, ParentalState>(
        (ref) => ParentalNotifier());
