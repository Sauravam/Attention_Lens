import 'dart:io';

/// Read-only preflight safety check to run before pushing to GitHub:
///   dart run tool/preflight.dart
///
/// Fails with exit code 1 if:
/// 1. Any tracked or stageable file matches secret / personal-data patterns.
/// 2. Any forbidden secret/config file exists and is tracked or not ignored.
/// 3. Any tracked or stageable file exceeds 5 MB.
/// 4. More than the two allowed Markdown files (`README.md`, `DOCUMENTATION.md`)
///    exist outside ignored folders.
/// 5. Any relative Markdown image link or `<img src="...">` in `README.md` or
///    `DOCUMENTATION.md` does not resolve on disk.
void main() {
  final failures = <String>[];
  final warnings = <String>[];

  final trackedResult = Process.runSync('git', ['ls-files']);
  if (trackedResult.exitCode != 0) {
    stderr.writeln('Error: unable to run `git ls-files`: ${trackedResult.stderr}');
    exit(1);
  }
  final untrackedResult = Process.runSync(
    'git',
    ['ls-files', '--others', '--exclude-standard'],
  );

  final trackedFiles = _splitLines(trackedResult.stdout.toString());
  final stageableUntracked = _splitLines(untrackedResult.stdout.toString());
  final trackedSet = trackedFiles.toSet();
  final candidateFiles = {...trackedFiles, ...stageableUntracked}.toList()..sort();

  // 1. Forbidden files check (both tracked and unignored on disk)
  final forbiddenExact = <String>{
    'android/key.properties',
    'key.properties',
    'android/local.properties',
    'local.properties',
    'android/app/google-services.json',
    'ios/Runner/GoogleService-Info.plist',
    'lib/firebase_options.dart',
    '.firebaserc',
    '.env',
  };
  final forbiddenRegex = RegExp(
    r'(\.(?:jks|keystore|p12|pem|key|db|sqlite|sqlite3)$|^\.env\.|service-account.*\.json$)',
    caseSensitive: false,
  );

  for (final rel in trackedFiles) {
    if (_isForbidden(rel, forbiddenExact, forbiddenRegex)) {
      failures.add('FORBIDDEN TRACKED FILE: $rel (must be untracked via git rm --cached)');
    }
  }
  for (final rel in stageableUntracked) {
    if (_isForbidden(rel, forbiddenExact, forbiddenRegex)) {
      failures.add('FORBIDDEN UNIGNORED FILE: $rel (add to .gitignore)');
    }
  }
  for (final rel in forbiddenExact) {
    if (File(rel).existsSync()) {
      final chk = Process.runSync('git', ['check-ignore', '--no-index', '-q', rel]);
      if (chk.exitCode != 0) {
        failures.add('FORBIDDEN FILE NOT IGNORED: $rel');
      }
    }
  }

  // 2. Secret & PII regex scan across tracked + stageable text files
  final secretPatterns = <(String, RegExp)>[
    ('private_key_block', RegExp(r'-----BEGIN [A-Z0-9 ]*PRIVATE KEY-----')),
    ('private_key_json', RegExp(r'"private_key"\s*:\s*"[^"]{8,}"')),
    ('google_api_key', RegExp(r'\bAIza[0-9A-Za-z\-_]{30,45}\b')),
    ('aws_access_key', RegExp(r'\bAKIA[0-9A-Z]{16}\b')),
    ('github_token', RegExp(r'\b(?:gh[pousr]_[A-Za-z0-9]{20,}|github_pat_[A-Za-z0-9_]{20,})\b')),
    ('slack_token', RegExp(r'\bxox[baprs]-[0-9A-Za-z\-]{10,}\b')),
    ('stripe_live_key', RegExp(r'\b(?:sk|rk)_live_[0-9A-Za-z]{16,}\b')),
    ('client_secret', RegExp(r'"?client_secret"?\s*[:=]\s*["\x27]?[A-Za-z0-9\-_]{8,}')),
    ('signing_password', RegExp(r'\b(?:storePassword|keyPassword)\s*[:=]\s*["\x27]?(?!YOUR_|releaseStorePassword|releaseKeyPassword|\$)[^\s"\x27,}]+')),
    ('jwt_token', RegExp(r'\beyJ[A-Za-z0-9_\-]{10,}\.eyJ[A-Za-z0-9_\-]{10,}\.[A-Za-z0-9_\-]{10,}\b')),
    ('sentry_dsn', RegExp(r'https://[0-9a-f]{16,}@[a-z0-9.\-]+\.ingest\.sentry\.io/\d+')),
    ('local_home_path', RegExp(r'/home/[a-zA-Z0-9_\-]+/')),
    ('device_serial', RegExp(r'\b10BG8T0ZQS001M5\b')),
  ];

  const binaryExts = {
    '.png', '.jpg', '.jpeg', '.webp', '.gif', '.svg', '.ico',
    '.tflite', '.keras', '.so', '.jar', '.bin', '.ttf', '.otf',
    '.pdf', '.docx', '.zip', '.apk', '.aab',
  };

  for (final rel in candidateFiles) {
    if (rel == 'tool/preflight.dart' || rel.endsWith('.example')) continue;
    final file = File(rel);
    if (!file.existsSync()) continue;
    final lower = rel.toLowerCase();
    if (binaryExts.any(lower.endsWith)) continue;

    String content;
    try {
      content = file.readAsStringSync();
    } catch (_) {
      continue;
    }

    final lines = content.split('\n');
    for (var i = 0; i < lines.length; i++) {
      final line = lines[i];
      for (final (label, rx) in secretPatterns) {
        final match = rx.firstMatch(line);
        if (match != null) {
          final redacted = _redact(match.group(0) ?? '');
          failures.add('SECRET/PII HIT [$label] in $rel:${i + 1} ($redacted)');
        }
      }
    }
  }

  // 3. File size check (> 5 MB)
  const maxBytes = 5 * 1024 * 1024;
  for (final rel in candidateFiles) {
    final file = File(rel);
    if (!file.existsSync()) continue;
    final size = file.lengthSync();
    if (size > maxBytes) {
      final mb = (size / (1024 * 1024)).toStringAsFixed(2);
      failures.add('FILE TOO LARGE (> 5 MB): $rel ($mb MB)');
    }
  }

  // 4. Allowed Markdown files check (exactly README.md and DOCUMENTATION.md)
  const allowedMd = {'README.md', 'DOCUMENTATION.md'};
  final foundMd = candidateFiles
      .where((f) => f.toLowerCase().endsWith('.md') && File(f).existsSync())
      .toSet();
  for (final md in foundMd) {
    if (!allowedMd.contains(md)) {
      failures.add('DISALLOWED MARKDOWN FILE: $md (only README.md and DOCUMENTATION.md allowed)');
    }
  }
  for (final req in allowedMd) {
    if (!File(req).existsSync()) {
      warnings.add('MISSING EXPECTED MARKDOWN FILE: $req');
    }
  }

  // 5. Image links check in README.md and DOCUMENTATION.md (ignoring HTML comments)
  final mdImgRe = RegExp(r'!\[[^\]]*\]\(([^)]+)\)');
  final htmlImgRe = RegExp(r'<img[^>]+src="([^"]+)"', caseSensitive: false);
  final commentRe = RegExp(r'<!--[\s\S]*?-->');

  for (final docPath in allowedMd) {
    final docFile = File(docPath);
    if (!docFile.existsSync()) continue;
    final raw = docFile.readAsStringSync().replaceAll(commentRe, '');
    final refs = <String>[
      for (final m in mdImgRe.allMatches(raw)) m.group(1)!.trim(),
      for (final m in htmlImgRe.allMatches(raw)) m.group(1)!.trim(),
    ];
    for (final ref in refs) {
      if (ref.startsWith('http://') || ref.startsWith('https://') || ref.startsWith('data:')) {
        continue;
      }
      final cleanRef = ref.split('#').first.split('?').first;
      if (!File(cleanRef).existsSync()) {
        failures.add('BROKEN IMAGE LINK in $docPath: $cleanRef');
      }
    }
  }

  stdout.writeln('=== Attention Lens Public-Release Preflight ===');
  stdout.writeln('Scanned ${candidateFiles.length} tracked/stageable files.');
  if (warnings.isNotEmpty) {
    for (final w in warnings) {
      stdout.writeln('WARN: $w');
    }
  }
  if (failures.isNotEmpty) {
    stderr.writeln('\nFAILED (${failures.length} issue(s)):');
    for (final f in failures) {
      stderr.writeln('  - $f');
    }
    exit(1);
  }
  stdout.writeln('PASS: No unignored secrets, oversized files, extra Markdown files, or broken images.');
}

List<String> _splitLines(String raw) => raw
    .split('\n')
    .map((s) => s.trim())
    .where((s) => s.isNotEmpty)
    .toList();

bool _isForbidden(String rel, Set<String> exact, RegExp rx) =>
    exact.contains(rel) || rx.hasMatch(rel);

String _redact(String val) {
  final s = val.trim();
  if (s.length <= 6) return '****';
  return '${s.substring(0, 2)}...${s.substring(s.length - 2)} (len=${s.length})';
}
