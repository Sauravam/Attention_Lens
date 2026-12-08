import 'dart:convert';
import 'package:flutter/services.dart' show rootBundle;

class FinancialCatalogEntry {
  final String packageId;
  final String name;
  final String kind; // 'upi', 'bank', 'broker', 'wallet', 'security', 'identity'
  final String verified;

  const FinancialCatalogEntry({
    required this.packageId,
    required this.name,
    required this.kind,
    this.verified = 'play',
  });

  String get defaultReason => switch (kind) {
        'upi' => 'Verified UPI payment app (protected for smooth transactions)',
        'bank' => 'Banking app (never blocked & paused during transactions)',
        'broker' => 'Investment / trading app (protected by banking compatibility)',
        'wallet' => 'Digital wallet / NFC payment app',
        'security' => 'Authenticator / transaction 2FA app',
        'identity' => 'Verified government / KYC identity app',
        _ => 'Financial or banking app (never blocked)',
      };
}

/// Loads `assets/financial_apps.json` and classifies verified UPI, banking,
/// trading/broker, wallet, and 2FA authenticator apps with a compiled fallback
/// for pure Dart unit tests.
class FinancialAppsCatalog {
  final int version;
  final Map<String, FinancialCatalogEntry> byPackage;
  final List<String> packageKeywordHints;
  final List<String> appLabelKeywordHints;

  const FinancialAppsCatalog({
    required this.version,
    required this.byPackage,
    required this.packageKeywordHints,
    required this.appLabelKeywordHints,
  });

  static String _stripProfileSuffix(String keyOrPkg) {
    final idx = keyOrPkg.indexOf('#u');
    return idx > 0 ? keyOrPkg.substring(0, idx) : keyOrPkg;
  }

  static final FinancialAppsCatalog compiledFallback = FinancialAppsCatalog(
    version: 1,
    byPackage: {
      for (final e in _compiledEntries) e.packageId: e,
    },
    packageKeywordHints: const [
      'upi',
      'mobilebanking',
      'netbanking',
      'payzapp',
      'yono',
      'bhim',
      'phonepe',
      'paytm',
      'imobile',
      'hdfc',
      'icici',
      'sbi',
      'kotak',
      'axisbank',
      'canarabank',
      'bankofbaroda',
      'unionbank',
      'indusind',
      'idfcfirst',
    ],
    appLabelKeywordHints: const [
      'upi',
      'mobile banking',
      'net banking',
      'payzapp',
      'bhim',
      'yono',
      'wallet',
      'authenticator',
    ],
  );

  static Future<FinancialAppsCatalog> loadFromAsset([
    String path = 'assets/financial_apps.json',
  ]) async {
    try {
      final raw = await rootBundle.loadString(path);
      return fromJsonString(raw);
    } catch (_) {
      return compiledFallback;
    }
  }

  static FinancialAppsCatalog fromJsonString(String raw) {
    final decoded = jsonDecode(raw) as Map<String, dynamic>;
    final version = (decoded['version'] as num?)?.toInt() ?? 1;
    final map = <String, FinancialCatalogEntry>{};
    final pkgList = (decoded['packages'] as List<dynamic>? ?? const []);
    for (final item in pkgList) {
      if (item is! Map) continue;
      final id = (item['id'] as String? ?? '').trim();
      if (id.isEmpty) continue;
      map[id] = FinancialCatalogEntry(
        packageId: id,
        name: (item['name'] as String? ?? id).trim(),
        kind: (item['kind'] as String? ?? 'bank').trim(),
        verified: (item['verified'] as String? ?? 'play').trim(),
      );
    }
    final pkgHints = [
      for (final h in (decoded['packageKeywordHints'] as List<dynamic>? ?? const []))
        h.toString().trim().toLowerCase(),
    ]..removeWhere((s) => s.isEmpty);
    final labelHints = [
      for (final h in (decoded['appLabelKeywordHints'] as List<dynamic>? ?? const []))
        h.toString().trim().toLowerCase(),
    ]..removeWhere((s) => s.isEmpty);

    return FinancialAppsCatalog(
      version: version,
      byPackage: map.isEmpty ? compiledFallback.byPackage : map,
      packageKeywordHints:
          pkgHints.isEmpty ? compiledFallback.packageKeywordHints : pkgHints,
      appLabelKeywordHints:
          labelHints.isEmpty ? compiledFallback.appLabelKeywordHints : labelHints,
    );
  }

  FinancialCatalogEntry? entryFor(String packageIdOrKey) {
    final base = _stripProfileSuffix(packageIdOrKey);
    return byPackage[base];
  }

  bool isFinancialPackage(
    String packageIdOrKey, {
    String? appLabel,
  }) {
    final base = _stripProfileSuffix(packageIdOrKey).trim().toLowerCase();
    if (base.isEmpty) return false;
    if (byPackage.containsKey(_stripProfileSuffix(packageIdOrKey))) {
      return true;
    }
    // Avoid false positives on generic store/browser/benchmark apps unless exact.
    if (base.contains('browser') || base.contains('chrome')) return false;
    for (final hint in packageKeywordHints) {
      if (base.contains(hint)) return true;
    }
    final label = (appLabel ?? '').trim().toLowerCase();
    if (label.isNotEmpty) {
      for (final hint in appLabelKeywordHints) {
        if (label.contains(hint)) return true;
      }
    }
    return false;
  }

  String reasonFor(String packageIdOrKey, {String? appLabel}) {
    final entry = entryFor(packageIdOrKey);
    if (entry != null) return entry.defaultReason;
    return 'Detected banking, UPI or verification app (never blocked)';
  }
}

const List<FinancialCatalogEntry> _compiledEntries = [
  FinancialCatalogEntry(packageId: 'in.org.npci.upiapp', name: 'BHIM', kind: 'upi', verified: 'on_device'),
  FinancialCatalogEntry(packageId: 'com.google.android.apps.nbu.paisa.user', name: 'Google Pay', kind: 'upi', verified: 'on_device'),
  FinancialCatalogEntry(packageId: 'com.phonepe.app', name: 'PhonePe', kind: 'upi', verified: 'on_device'),
  FinancialCatalogEntry(packageId: 'com.phonepe.app.business', name: 'PhonePe Business', kind: 'upi', verified: 'play'),
  FinancialCatalogEntry(packageId: 'net.one97.paytm', name: 'Paytm', kind: 'upi', verified: 'on_device'),
  FinancialCatalogEntry(packageId: 'com.paytm.business', name: 'Paytm for Business', kind: 'upi', verified: 'play'),
  FinancialCatalogEntry(packageId: 'com.dreamplug.androidapp', name: 'CRED', kind: 'upi', verified: 'play'),
  FinancialCatalogEntry(packageId: 'com.mobikwik_new', name: 'MobiKwik', kind: 'upi', verified: 'play'),
  FinancialCatalogEntry(packageId: 'com.freecharge.android', name: 'Freecharge', kind: 'upi', verified: 'play'),
  FinancialCatalogEntry(packageId: 'com.google.android.apps.walletnfcrel', name: 'Google Wallet', kind: 'wallet', verified: 'on_device'),
  FinancialCatalogEntry(packageId: 'com.sbi.lotusintouch', name: 'YONO SBI', kind: 'bank', verified: 'play'),
  FinancialCatalogEntry(packageId: 'com.sbi.SBIFreedomPlus', name: 'YONO Lite SBI', kind: 'bank', verified: 'play'),
  FinancialCatalogEntry(packageId: 'com.sbicard.mobile', name: 'SBI Card', kind: 'bank', verified: 'play'),
  FinancialCatalogEntry(packageId: 'com.snapwork.hdfc', name: 'HDFC Bank', kind: 'bank', verified: 'play'),
  FinancialCatalogEntry(packageId: 'com.hdfcbank.payzapp', name: 'PayZapp', kind: 'upi', verified: 'play'),
  FinancialCatalogEntry(packageId: 'com.csam.icici.bank.imobile', name: 'iMobile Pay', kind: 'bank', verified: 'play'),
  FinancialCatalogEntry(packageId: 'com.axis.mobile', name: 'Axis Mobile', kind: 'bank', verified: 'play'),
  FinancialCatalogEntry(packageId: 'com.msf.kotak.mobile', name: 'Kotak Mobile Banking', kind: 'bank', verified: 'play'),
  FinancialCatalogEntry(packageId: 'com.kotak811mobilebankingapp.instantsavingsupiscanandpayrecharge', name: 'Kotak811', kind: 'bank', verified: 'play'),
  FinancialCatalogEntry(packageId: 'com.kotak.neo', name: 'Kotak Neo', kind: 'broker', verified: 'play'),
  FinancialCatalogEntry(packageId: 'com.boi.ua.android', name: 'BOI Mobile', kind: 'bank', verified: 'on_device'),
  FinancialCatalogEntry(packageId: 'com.bankofbaroda.mconnect', name: 'bob World', kind: 'bank', verified: 'play'),
  FinancialCatalogEntry(packageId: 'com.canarabank.mobility', name: 'Canara ai1', kind: 'bank', verified: 'play'),
  FinancialCatalogEntry(packageId: 'com.msf.angelmobile', name: 'Angel One', kind: 'broker', verified: 'on_device'),
  FinancialCatalogEntry(packageId: 'com.zerodha.kite3', name: 'Zerodha Kite', kind: 'broker', verified: 'play'),
  FinancialCatalogEntry(packageId: 'com.groww.android', name: 'Groww', kind: 'broker', verified: 'play'),
  FinancialCatalogEntry(packageId: 'com.google.android.apps.authenticator2', name: 'Google Authenticator', kind: 'security', verified: 'on_device'),
  FinancialCatalogEntry(packageId: 'com.digilocker.android', name: 'DigiLocker', kind: 'identity', verified: 'on_device'),
  FinancialCatalogEntry(packageId: 'com.paypal.android.p2pmobile', name: 'PayPal', kind: 'wallet', verified: 'play'),
];

class FinancialAppsService {
  FinancialAppsCatalog _catalog = FinancialAppsCatalog.compiledFallback;
  bool _loaded = false;

  FinancialAppsCatalog get catalog => _catalog;

  Future<FinancialAppsCatalog> ensureLoaded() async {
    if (_loaded) return _catalog;
    _catalog = await FinancialAppsCatalog.loadFromAsset();
    _loaded = true;
    return _catalog;
  }

  bool isFinancialPackage(String packageIdOrKey, {String? appLabel}) =>
      _catalog.isFinancialPackage(packageIdOrKey, appLabel: appLabel);

  String reasonFor(String packageIdOrKey, {String? appLabel}) =>
      _catalog.reasonFor(packageIdOrKey, appLabel: appLabel);
}
