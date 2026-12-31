import 'dart:convert';
import 'dart:io';

/// What `flutter build` wrote next to the program, or empty in a test.
Future<String> appVersion([String? folder]) async {
  folder ??= File(Platform.resolvedExecutable).parent.path;
  try {
    final raw = jsonDecode(
      await File('$folder/data/flutter_assets/version.json').readAsString(),
    );
    return raw is Map && raw['version'] is String
        ? raw['version'] as String
        : '';
  } catch (_) {
    return '';
  }
}

/// Numbers like 1.12.0, also with a "v" before them. Null when it is none.
List<int>? versionNumbers(String version) {
  final found =
      RegExp(r'^v?(\d{1,6})\.(\d{1,6})(?:\.(\d{1,6}))?$').firstMatch(version);
  return found == null
      ? null
      : [for (var i = 1; i < 4; i++) int.parse(found[i] ?? '0')];
}

bool isNewer(String version, String than) {
  final a = versionNumbers(version), b = versionNumbers(than);
  if (a == null || b == null) return false;
  for (var i = 0; i < 3; i++) {
    if (a[i] != b[i]) return a[i] > b[i];
  }
  return false;
}
