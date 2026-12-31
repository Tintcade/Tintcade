part of '../steam.dart';

/// A phone, tablet or television that may play from this computer.
typedef PairedDevice = ({String id, String name, bool streaming});

/// What Steam itself keeps. Null is what this Steam does not tell.
typedef SteamOptions = ({
  int? region,
  bool? shaders,
  bool? shaderWork,

  /// In bytes.
  int shaderSize,
  List<PairedDevice>? devices,
});

typedef SteamRegion = ({int id, String name});

/// Settings of the running Steam, which it changes itself; see
/// linux/runner/steam_settings.h.
class SteamSettings {
  const SteamSettings([
    this._ask = SteamService.ask,
    this._interval = const Duration(seconds: 1),
  ]);

  final SteamAsk _ask;
  final Duration _interval;

  /// How long Steam may take to let a device in.
  static const _pairTries = 12;

  /// Null when Steam is closed.
  Future<SteamOptions?> read() async {
    final raw = await _ask('settings');
    if (raw == null) return null;
    bool? on(String key) => raw[key] is bool ? raw[key] as bool : null;
    return (
      region: _asInt(raw['region']),
      shaders: on('shaders'),
      shaderWork: on('shaderWork'),
      shaderSize: _asInt(raw['shaderSize']) ?? 0,
      devices: switch (_asList(raw['devices'])) {
        null => null,
        final devices => [
            for (final item in devices.map(_asMap))
              if (_nonEmpty(item['id']) case final id?)
                (
                  id: id,
                  name: _nonEmpty(item['name']) ?? '',
                  streaming: item['streaming'] == true,
                ),
          ],
      },
    );
  }

  /// Steam uses it from its next start on.
  Future<void> setRegion(int id) => _expect('region $id');

  Future<void> setShaders(bool on) => _expect('shaders ${on ? 1 : 0}');

  Future<void> setShaderWork(bool on) => _expect('shader-work ${on ? 1 : 0}');

  /// Lets the device in that shows these four digits. Throws when none came.
  Future<void> pair(String digits) async {
    final before = (await read())?.devices;
    if (before == null) throw PlatformExceptionText(_noAnswer);
    final known = {for (final device in before) device.id};
    await _expect('pair $digits');
    for (var tries = 0; tries < _pairTries; tries++) {
      await Future<void>.delayed(_interval);
      final now = (await read())?.devices ?? const [];
      if (now.any((device) => !known.contains(device.id))) return;
    }
    throw PlatformExceptionText(
      'No new device came. Look whether it still shows the same code. A device '
      'that was paired before is not added again.',
    );
  }

  Future<void> unpair(PairedDevice device) => _expect('unpair ${device.id}');

  Future<void> unpairAll() => _expect('unpair-all');

  /// What a device has to enter each time it plays. Empty for nothing.
  Future<void> setPin(String digits) =>
      _expect('stream-pin ${digits.isEmpty ? '-' : digits}');

  static const _noAnswer = 'Steam did not answer. Open Steam and try again.';

  Future<void> _expect(String command) async {
    final raw = await _ask(command);
    if (raw == null) throw PlatformExceptionText(_noAnswer);
    if (raw['ok'] != true) throw PlatformExceptionText('Steam did not do it.');
  }
}

/// The one for the running Steam; tests put another in its place.
SteamSettings steamSettings = const SteamSettings();

/// Steam's own number among its apps, which has the list of regions.
const _steamItself = 7;

/// The regions Steam downloads from, by name in [language].
Future<List<SteamRegion>> steamRegions({String? root, String language = 'en'}) async {
  final base = root ?? await _currentSteamRoot();
  if (base == null) return const [];
  return Isolate.run(() => _readRegions(base, language));
}

List<SteamRegion> _readRegions(String root, String language) {
  final keys = <int, String>{};
  for (final file in _appInfoFiles(root)) {
    try {
      final bytes = file.readAsBytesSync();
      _eachSteamApp(bytes, (_, app) {
        final cells = _asMap(_asMap(app['config'])['client_cell_list']);
        for (final MapEntry(:key, :value) in cells.entries) {
          final id = int.tryParse(key);
          final cell = _asMap(value);
          final name = _nonEmpty(cell['loc_name']);
          // Those are for the Steam of China alone.
          if (id == null || name == null || '${cell['steamchina']}' == '1') {
            continue;
          }
          keys[id] = name;
        }
      }, wanted: (id) => id == _steamItself);
    } catch (_) {
      // Another file may have it.
    }
    if (keys.isNotEmpty) break;
  }
  if (keys.isEmpty) return const [];
  final steamName = const {
    'tr': 'turkish',
    'de': 'german',
    'es': 'spanish',
    'fr': 'french',
    'pt-BR': 'brazilian',
    'ru': 'russian',
  }[language];
  final names = <String, String>{};
  for (final file in ['english', ?steamName]) {
    try {
      final text = utf8.decode(
        File('$root/public/steamui_$file.txt').readAsBytesSync(),
        allowMalformed: true,
      );
      for (final match
          in RegExp(r'"DownloadRegion_(\w+)"\s+"([^"]+)"').allMatches(text)) {
        names[match[1]!.toLowerCase()] = match[2]!;
      }
    } on FileSystemException {
      // Then it is called what Steam calls it inside.
    }
  }
  return [
    for (final MapEntry(key: id, value: name) in keys.entries)
      (id: id, name: names[name.toLowerCase()] ?? name.replaceAll('_', ' ')),
  ]..sort((a, b) => a.name.compareTo(b.name));
}

/// What Steam notifies about, by ESteamNotificationType.
const steamNoticeKinds = <int, String>{
  2: 'Gifts',
  3: 'Comments',
  4: 'New items',
  5: 'Friend requests',
  6: 'Big sales',
  7: 'Preloads',
  8: 'Wishlist sales',
  steamTradeNotice: 'Trade offers',
  11: 'Steam Support',
  12: 'Your turn in a game',
  16: 'Family invitations',
  28: 'Playtest invitations',
};

/// Where a notification goes: Steam's list and a pop-up. Phones and mail have
/// others, which stay as they are.
const _inSteam = 1 | 8;

/// The kinds that Steam tells about here, and where else they go. Kinds that
/// were never set are missing.
Future<Map<int, int>> steamNoticePreferences({
  SteamServiceCall call = SteamService.call,
}) async {
  final answer = await call('SteamNotification.GetPreferences', const {});
  return {
    for (final item in answer.messages(1)) item.number(1): item.number(2),
  };
}

bool steamNoticeOn(int targets) => targets & _inSteam != 0;

/// Has Steam tell about [kind] or not. Returns where it goes now.
Future<int> setSteamNotice(
  int kind,
  int targets,
  bool on, {
  SteamServiceCall call = SteamService.call,
}) async {
  final next = on ? targets | _inSteam : targets & ~_inSteam;
  await call('SteamNotification.SetPreferences', {
    1: {1: kind, 2: next},
  });
  return next;
}
