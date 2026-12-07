import 'dart:async';
import 'dart:collection';
import 'dart:typed_data';
import 'package:flutter/foundation.dart' show ValueNotifier;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../models/allowed_app.dart';
import 'usage_tracking_service.dart';

typedef AppIconBatchFetcher = Future<Map<String, Uint8List>> Function(
  List<({String appKey, String packageId, int userSerial})> requests, {
  int sizePx,
});

/// Load lifecycle state for a single app icon in [AppIconService].
enum AppIconLoadStatus {
  loading,
  loaded,
  missing,
}

/// Immutable value emitted by [AppIconService] for a visible app icon.
class AppIconEntry {
  final AppIconLoadStatus status;
  final Uint8List? bytes;

  const AppIconEntry({
    required this.status,
    this.bytes,
  });

  const AppIconEntry.loading()
      : status = AppIconLoadStatus.loading,
        bytes = null;

  const AppIconEntry.loaded(this.bytes) : status = AppIconLoadStatus.loaded;

  const AppIconEntry.missing()
      : status = AppIconLoadStatus.missing,
        bytes = null;

  bool get hasBytes =>
      status == AppIconLoadStatus.loaded && bytes != null && bytes!.isNotEmpty;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is AppIconEntry &&
          runtimeType == other.runtimeType &&
          status == other.status &&
          identical(bytes, other.bytes);

  @override
  int get hashCode => Object.hash(status, bytes?.length);
}

/// Shared lazy batched app-icon loader, bounded LRU RAM cache, and wrapper over
/// Android's `getAppIconsBatch` disk + persistent thumbnail cache.
///
/// Guarantees:
/// - Never invokes a platform channel inside `build()`.
/// - Coalesces visible-row misses over a 40ms window into a single batch RPC
///   of at most 18 apps (continuing on 50ms slices if more rows remain queued).
/// - Evicts old entries cleanly once [maxEntries] (default 140) is exceeded.
class AppIconService {
  static const int defaultMaxEntries = 140;
  static const int maxBatchSize = 18;

  final int maxEntries;
  final AppIconBatchFetcher _fetcher;
  final LinkedHashMap<String, Uint8List> _lru = LinkedHashMap();
  final Map<String, ValueNotifier<AppIconEntry>> _stateNotifiers = {};
  final Map<String, ValueNotifier<Uint8List?>> _byteNotifiers = {};
  final Map<String, ({String appKey, String packageId, int userSerial})>
      _pending = {};
  final Set<String> _inFlight = {};
  final Set<String> _missing = {};
  Timer? _batchTimer;

  AppIconService({
    this.maxEntries = defaultMaxEntries,
    AppIconBatchFetcher? fetcher,
  }) : _fetcher = fetcher ?? UsageTrackingService().fetchAppIconsBatch;

  static String makeAppKey(String packageId, {int userSerial = 0}) {
    final clean = packageId.trim();
    return userSerial <= 0 ? clean : '$clean#u$userSerial';
  }

  static String basePackageId(String appKey) {
    final idx = appKey.indexOf('#u');
    return idx > 0 ? appKey.substring(0, idx) : appKey;
  }

  /// Non-allocating RAM cache peek (returns `null` without enqueuing fetch).
  Uint8List? peekCached(String appKey) => _lru[appKey];

  bool isKnownMissing(String appKey) => _missing.contains(appKey);

  /// Reactive rich load state notifier (`loading` / `loaded` / `missing`).
  ValueNotifier<AppIconEntry> stateNotifierForKey({
    required String packageId,
    int userSerial = 0,
    String? appKey,
  }) {
    final cleanPkg = basePackageId(packageId.trim());
    final key = (appKey != null && appKey.trim().isNotEmpty)
        ? appKey.trim()
        : makeAppKey(cleanPkg, userSerial: userSerial);

    final cached = _touch(key);
    final initial = cached != null && cached.isNotEmpty
        ? AppIconEntry.loaded(cached)
        : (_missing.contains(key)
            ? const AppIconEntry.missing()
            : (cleanPkg.isEmpty
                ? const AppIconEntry.missing()
                : const AppIconEntry.loading()));

    final notifier = _stateNotifiers.putIfAbsent(
      key,
      () => ValueNotifier<AppIconEntry>(initial),
    );

    if (cached != null && !notifier.value.hasBytes) {
      notifier.value = AppIconEntry.loaded(cached);
    } else if (cleanPkg.isNotEmpty &&
        cached == null &&
        !_missing.contains(key) &&
        !_inFlight.contains(key) &&
        !_pending.containsKey(key)) {
      _enqueue(appKey: key, packageId: cleanPkg, userSerial: userSerial);
    }
    return notifier;
  }

  /// Byte-only notifier kept compatible with legacy callers.
  ValueNotifier<Uint8List?> notifierFor(InstalledAppInfo app) {
    final notifier = _byteNotifiers.putIfAbsent(
      app.appKey,
      () => ValueNotifier<Uint8List?>(_touch(app.appKey)),
    );
    stateNotifierForKey(
      packageId: app.packageId,
      userSerial: app.userSerial,
      appKey: app.appKey,
    );
    return notifier;
  }

  /// Seed or mark a missing icon synchronously (useful for tests & preloads).
  void seedForTest(String appKey, Uint8List? bytes) {
    if (bytes != null && bytes.isNotEmpty) {
      _missing.remove(appKey);
      _putLru(appKey, bytes);
      _stateNotifiers[appKey]?.value = AppIconEntry.loaded(bytes);
      _byteNotifiers[appKey]?.value = bytes;
    } else {
      _missing.add(appKey);
      _stateNotifiers[appKey]?.value = const AppIconEntry.missing();
      _byteNotifiers[appKey]?.value = null;
    }
  }

  /// Coalesce preloading for a visible window of packages outside `build()`.
  void warmVisiblePackages(Iterable<String> packageIds, {int sizePx = 96}) {
    _preferredSizePx = sizePx;
    for (final pkg in packageIds) {
      final clean = basePackageId(pkg.trim());
      if (clean.isEmpty) continue;
      stateNotifierForKey(packageId: clean);
    }
  }

  int _preferredSizePx = 96;

  Uint8List? _touch(String key) {
    final hit = _lru.remove(key);
    if (hit != null) {
      _lru[key] = hit;
    }
    return hit;
  }

  void _enqueue({
    required String appKey,
    required String packageId,
    required int userSerial,
  }) {
    _pending[appKey] = (
      appKey: appKey,
      packageId: packageId,
      userSerial: userSerial,
    );
    _batchTimer?.cancel();
    _batchTimer = Timer(const Duration(milliseconds: 40), _flushBatch);
  }

  Future<void> _flushBatch() async {
    if (_pending.isEmpty) return;
    final batch = _pending.values.take(maxBatchSize).toList();
    for (final req in batch) {
      _pending.remove(req.appKey);
      _inFlight.add(req.appKey);
    }
    if (_pending.isNotEmpty) {
      _batchTimer = Timer(const Duration(milliseconds: 50), _flushBatch);
    }

    try {
      final loaded = await _fetcher(batch, sizePx: _preferredSizePx);
      for (final req in batch) {
        _inFlight.remove(req.appKey);
        final bytes = loaded[req.appKey];
        if (bytes != null && bytes.isNotEmpty) {
          _missing.remove(req.appKey);
          _putLru(req.appKey, bytes);
          _stateNotifiers[req.appKey]?.value = AppIconEntry.loaded(bytes);
          final bn = _byteNotifiers[req.appKey];
          if (bn != null && bn.value != bytes) {
            bn.value = bytes;
          }
        } else {
          _missing.add(req.appKey);
          _stateNotifiers[req.appKey]?.value = const AppIconEntry.missing();
          _byteNotifiers[req.appKey]?.value = null;
        }
      }
    } catch (_) {
      for (final req in batch) {
        _inFlight.remove(req.appKey);
        _missing.add(req.appKey);
        _stateNotifiers[req.appKey]?.value = const AppIconEntry.missing();
      }
    }
  }

  void _putLru(String key, Uint8List bytes) {
    _lru.remove(key);
    _lru[key] = bytes;
    while (_lru.length > maxEntries) {
      final oldestKey = _lru.keys.first;
      _lru.remove(oldestKey);
      _stateNotifiers[oldestKey]?.value = const AppIconEntry.loading();
      _byteNotifiers[oldestKey]?.value = null;
    }
  }

  void invalidatePackage(String packageId) {
    final prefix = '$packageId#u';
    final keysToClear = <String>{
      ..._lru.keys.where((k) => k == packageId || k.startsWith(prefix)),
      ..._missing.where((k) => k == packageId || k.startsWith(prefix)),
      ..._stateNotifiers.keys.where((k) => k == packageId || k.startsWith(prefix)),
    };
    for (final k in keysToClear) {
      _lru.remove(k);
      _missing.remove(k);
      _stateNotifiers[k]?.value = const AppIconEntry.loading();
      _byteNotifiers[k]?.value = null;
    }
  }

  void dispose() {
    _batchTimer?.cancel();
    for (final n in _stateNotifiers.values) {
      n.dispose();
    }
    for (final n in _byteNotifiers.values) {
      n.dispose();
    }
    _stateNotifiers.clear();
    _byteNotifiers.clear();
    _lru.clear();
    _pending.clear();
    _inFlight.clear();
    _missing.clear();
  }
}

final appIconServiceProvider = Provider<AppIconService>((ref) {
  final tracker = ref.watch(usageTrackingServiceProvider);
  final service = AppIconService(fetcher: tracker.fetchAppIconsBatch);
  ref.onDispose(service.dispose);
  return service;
});
