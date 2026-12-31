import 'dart:io';

import '../paths.dart';
import '../steam.dart' show steamSavedAccounts;
import 'app_log.dart';
import 'app_version.dart';
import 'updates.dart' show appRepository;

const _hidden = '[removed]';

/// Takes out of [text] what nobody but the user should know. [names] are
/// words that are known to be personal, as the name of an account.
String withoutPersonal(
  String text, {
  String home = '',
  Iterable<String> names = const [],
}) {
  var clean = text;
  if (home.length > 1) clean = clean.replaceAll(home, '~');
  clean = clean
      .replaceAll(RegExp(r'/(home|Users)/[^/\s:"]+'), '~')
      .replaceAll(
        RegExp(r'[A-Za-z0-9._%+-]+@[A-Za-z0-9-]+(\.[A-Za-z0-9-]+)+'),
        _hidden,
      )
      // Everything behind the ? of an address may be a key.
      .replaceAllMapped(
        RegExp(r'(https?://[^\s?#"<>]+)[?#][^\s"<>]*'),
        (match) => '${match[1]}?$_hidden',
      )
      .replaceAll(RegExp(r'https?://[^\s/@]+@'), 'https://')
      .replaceAll(RegExp(r'\beyJ[\w-]+\.[\w-]+(\.[\w-]*)?'), _hidden)
      .replaceAllMapped(
        RegExp(
          r'''((?:[\w-]*(?:token|secret|passw(?:or)?d|cookie|session|auth(?:orization)?|api[_-]?key|\bkey|code|sid))["']?\s*[:=]\s*)(?:Bearer\s+)?["']?[^\s"',;&}]+''',
          caseSensitive: false,
        ),
        (match) => '${match[1]}$_hidden',
      )
      .replaceAll(RegExp(r'\bBearer\s+\S+', caseSensitive: false), _hidden)
      .replaceAll(RegExp(r'\b7656119\d{10}\b'), _hidden)
      .replaceAll(RegExp(r'\[?\b[UGCI]:1:\d+\]?'), _hidden)
      .replaceAll(RegExp(r'\bSTEAM_\d:\d:\d+\b'), _hidden)
      .replaceAll(RegExp(r'\buserdata/\d+'), 'userdata/$_hidden')
      .replaceAll(RegExp(r'\b(?:\d{1,3}\.){3}\d{1,3}\b'), _hidden)
      .replaceAll(
        RegExp(r'\b(?:[0-9a-f]{1,4}:){4,7}[0-9a-f]{1,4}\b',
            caseSensitive: false),
        _hidden,
      )
      // Long mixes of letters and digits are ids and keys.
      .replaceAllMapped(
        RegExp(r'[A-Za-z0-9_+=-]{28,}'),
        (match) => RegExp(r'\d').hasMatch(match[0]!) ? _hidden : match[0]!,
      );
  final known = {
    for (final name in names)
      if (name.trim().length > 2) name.trim(),
  }.toList()
    ..sort((a, b) => b.length.compareTo(a.length));
  for (final name in known) {
    clean = clean.replaceAll(
      RegExp(
        '(?<![\\p{L}\\p{N}])${RegExp.escape(name)}(?![\\p{L}\\p{N}])',
        caseSensitive: false,
        unicode: true,
      ),
      _hidden,
    );
  }
  return clean;
}

Future<String> _first(String path) async {
  try {
    return (await File(path).readAsString()).trim();
  } on FileSystemException {
    return '';
  }
}

/// The maker and driver of each graphics card.
Future<List<String>> graphicsCards({String root = '/sys/class/drm'}) async {
  const makers = {
    '0x10de': 'NVIDIA',
    '0x1002': 'AMD',
    '0x8086': 'Intel',
    '0x1af4': 'Virtio',
    '0x15ad': 'VMware',
  };
  final cards = <String>[];
  try {
    await for (final entry in Directory(root).list()) {
      if (!RegExp(r'/card\d+$').hasMatch(entry.path)) continue;
      final maker = await _first('${entry.path}/device/vendor');
      if (maker.isEmpty) continue;
      final model = await _first('${entry.path}/device/device');
      var driver = '';
      try {
        driver = (await Link('${entry.path}/device/driver').target())
            .split('/')
            .last;
      } on FileSystemException {
        // It has none.
      }
      cards.add([makers[maker] ?? maker, model, driver]
          .where((part) => part.isNotEmpty)
          .join(' '));
    }
  } on FileSystemException {
    // Some systems have no such folder.
  }
  return cards..sort();
}

/// Everything about this computer that helps to find a mistake, without
/// anything that tells whose it is.
Future<String> problemReport({AppLog? log}) async {
  final env = Platform.environment;
  final system = await _first('/etc/os-release');
  final distro =
      RegExp(r'^PRETTY_NAME="?([^"\n]*)', multiLine: true).firstMatch(system);
  final version = await appVersion();
  final kernel = await _first('/proc/sys/kernel/osrelease');
  final package = env['APPIMAGE'] != null
      ? 'AppImage'
      : env['FLATPAK_ID'] != null
          ? 'Flatpak'
          : 'folder';
  final names = <String>{
    ?env['USER'],
    ?env['LOGNAME'],
    ?env['HOSTNAME'],
    Platform.localHostname,
  };
  try {
    for (final account in await steamSavedAccounts()) {
      names.addAll([account.name, account.id]);
    }
  } catch (_) {
    // Without Steam there are none.
  }
  final styles = await File('${configDir().path}/style.css').exists();
  final lines = (log ?? appLog).lines;
  final text = [
    'Tintcade: ${version.isEmpty ? 'unknown' : version} ($package)',
    'System: ${distro?[1] ?? Platform.operatingSystem}'
        '${kernel.isEmpty ? '' : ', Linux $kernel'}',
    'Desktop: ${env['XDG_CURRENT_DESKTOP'] ?? 'unknown'}, '
        '${env['XDG_SESSION_TYPE'] ?? 'unknown'}',
    'Graphics: ${(await graphicsCards()).join('; ')}',
    'Memory in use: ${ProcessInfo.currentRss ~/ (1024 * 1024)} MB',
    if (styles) 'Custom CSS: yes',
    '',
    'Last errors:',
    if (lines.isEmpty) 'none' else ...lines,
  ].join('\n');
  return withoutPersonal(text, home: env['HOME'] ?? '', names: names);
}

/// The form for a new issue, filled in. Longer texts than an address can have
/// are cut, and the user pastes them.
({Uri url, bool cut}) issueAddress(String what, String details) {
  const most = 5500;
  final system = details.split('\n').take(3).join(' · ');
  Uri build(String extra) => Uri.https(
        'github.com',
        '/$appRepository/issues/new',
        {
          'template': 'bug_report.yml',
          'what': what.length > 1500 ? what.substring(0, 1500) : what,
          'version': system.length > 250 ? system.substring(0, 250) : system,
          'extra': extra,
        },
      );
  var extra = details;
  var url = build(extra);
  while ('$url'.length > most && extra.isNotEmpty) {
    extra = extra.substring(0, extra.length * 3 ~/ 4);
    url = build(extra);
  }
  return (url: url, cut: extra.length < details.length);
}
