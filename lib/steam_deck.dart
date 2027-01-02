import 'dart:io';

import 'package:flutter/foundation.dart';

bool inOwnSession(Map<String, String> env) => env['TINTCADE_SESSION'] == '1';

bool inGameMode(Map<String, String> env) =>
    !inOwnSession(env) &&
    ((env['SteamGamepadUI'] ?? '').isNotEmpty ||
        (env['XDG_CURRENT_DESKTOP'] ?? '').toLowerCase() == 'gamescope');

String _line(String path) {
  try {
    return File(path).readAsStringSync().trim();
  } on FileSystemException {
    return '';
  }
}

List<String> _names(String folder) {
  try {
    return [
      for (final entry in Directory(folder).listSync())
        entry.path.split('/').last,
    ]..sort();
  } on FileSystemException {
    return const [];
  }
}

bool isSteamOs(String release) =>
    RegExp(r'^ID="?steamos"?$', multiLine: true).hasMatch(release);

bool _steamOs() => isSteamOs(
      [_line('/etc/os-release'), _line('/usr/lib/os-release')]
          .firstWhere((text) => text.isNotEmpty, orElse: () => ''),
    );

bool steamSession = Platform.isLinux && inGameMode(Platform.environment);

bool ownSession = Platform.isLinux && inOwnSession(Platform.environment);

bool onSteamOs = Platform.isLinux && _steamOs();

bool onSteamDeck = Platform.isLinux &&
    (Platform.environment['SteamDeck'] == '1' ||
        const ['Jupiter', 'Galileo']
            .contains(_line('/sys/class/dmi/id/board_name')));

const _handhelds = {
  '83E1', '83N0', '83N1', '83L3', '83N6', '83Q2', '83Q3', //
};

bool isHandheld({
  required String vendor,
  required String product,
  required String board,
}) =>
    _handhelds.contains(product) ||
    board.startsWith('MS-1T') ||
    RegExp(
      r'^(ROG (Xbox )?Ally|ONEXPLAYER|ONEXFLY|G1617|G1618|G1619|Loki|Zeenix|'
      r'Win600)',
      caseSensitive: false,
    ).hasMatch(product) ||
    RegExp(r'^(AYANEO|AYADEVICE|AYA NEO|AOKZOE)', caseSensitive: false)
        .hasMatch(vendor) ||
    vendor == 'ZOTAC' && RegExp(r'^G[01]A1W').hasMatch(board);

final _otherHandheld = Platform.isLinux &&
    isHandheld(
      vendor: _line('/sys/class/dmi/id/sys_vendor'),
      product: _line('/sys/class/dmi/id/product_name'),
      board: _line('/sys/class/dmi/id/board_name'),
    );

bool get steamIsTheSystem => steamSession || onSteamOs;

typedef Device = ({
  int? battery,
  bool charging,
  bool? wifi,
  bool docked,
  List<String> cards,
});

const _unknown = (
  battery: null,
  charging: false,
  wifi: null,
  docked: false,
  cards: <String>[],
);

Device readDevice({String sys = '/sys/class', String proc = '/proc'}) {
  int? battery;
  var charging = false;
  for (final name in _names('$sys/power_supply')) {
    final folder = '$sys/power_supply/$name';
    if (_line('$folder/type') != 'Battery' ||
        _line('$folder/scope') == 'Device') {
      continue;
    }
    battery = int.tryParse(_line('$folder/capacity'));
    charging = _line('$folder/status') != 'Discharging';
    if (battery != null) break;
  }
  bool? wifi;
  for (final name in _names('$sys/net')) {
    final up = _line('$sys/net/$name/operstate') == 'up';
    if (Directory('$sys/net/$name/wireless').existsSync() ||
        Link('$sys/net/$name/phy80211').existsSync()) {
      wifi = up || (wifi ?? false);
    }
  }
  final docked = _names('$sys/drm').any((name) =>
      RegExp(r'^card\d+-(DP|HDMI-A)-').hasMatch(name) &&
      _line('$sys/drm/$name/status') == 'connected' &&
      _line('$sys/drm/$name/enabled') == 'enabled');
  return (
    battery: battery,
    charging: charging,
    wifi: wifi,
    docked: docked,
    cards: readCards(_line('$proc/self/mountinfo')),
  );
}

List<String> readCards(String mounts) => {
      for (final line in mounts.split('\n'))
        if (line.split(' ') case final parts
            when parts.length > 4 && parts[4].startsWith('/run/media/'))
          parts[4].replaceAllMapped(
            RegExp(r'\\([0-7]{3})'),
            (match) => String.fromCharCode(int.parse(match[1]!, radix: 8)),
          ),
    }.toList()
      ..sort();

final device = ValueNotifier<Device>(_unknown);

final saveBattery = ValueNotifier(false);

bool get inHands => onSteamDeck && !device.value.docked;

bool get handheld => (onSteamDeck || _otherHandheld) && !device.value.docked;

Device Function() deviceReader = readDevice;

void lookAtDevice({required bool saving}) {
  final now = deviceReader();
  final before = device.value;
  if (now.battery != before.battery ||
      now.charging != before.charging ||
      now.wifi != before.wifi ||
      now.docked != before.docked ||
      !listEquals(now.cards, before.cards)) {
    device.value = now;
  }
  saveBattery.value = saving && now.battery != null && !now.charging;
}

enum PowerAction {
  sleep('suspend'),
  restart('reboot'),
  shutDown('poweroff');

  const PowerAction(this.command);
  final String command;
}

Future<bool> powerTo(PowerAction action) async {
  try {
    final result = await Process.run('systemctl', [action.command]);
    return result.exitCode == 0;
  } on ProcessException {
    return false;
  }
}
