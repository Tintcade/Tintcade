import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';

/// A controller that is connected.
@immutable
class Controller {
  const Controller({
    required this.id,
    required this.name,
    required this.vendor,
    required this.product,
    this.wireless = false,
    this.battery,
    this.level = '',
    this.charging = false,
  });

  /// Its device, such as "event21".
  final String id;
  final String name;
  final int vendor;
  final int product;
  final bool wireless;

  /// In percent. Null when it does not say.
  final int? battery;

  /// What some say instead: "Full", "High", "Normal", "Low" or "Critical".
  final String level;
  final bool charging;

  bool get low =>
      !charging && ((battery ?? 100) <= 15 || level == 'Low' || level == 'Critical');

  /// Empty when nothing is known, as with a cable.
  String get power => battery != null ? '$battery%' : level;

  @override
  bool operator ==(Object other) =>
      other is Controller &&
      other.id == id &&
      other.name == name &&
      other.battery == battery &&
      other.level == level &&
      other.charging == charging;

  @override
  int get hashCode => Object.hash(id, name, battery, level, charging);
}

const _gamepad = 0x130; // BTN_GAMEPAD
const _bluetooth = 5; // BUS_BLUETOOTH

/// Whether the keys of a device, as the kernel lists them, have [code].
bool _hasKey(String keys, int code) {
  final words = keys.trim().split(' ');
  final word = code ~/ 64;
  if (word >= words.length) return false;
  final bits = BigInt.tryParse(words[words.length - 1 - word], radix: 16);
  return bits != null && (bits >> (code % 64)).isOdd;
}

/// The controllers the kernel knows, without opening one. [root] is "/sys".
Future<List<Controller>> readControllers([String root = '/sys']) async {
  Future<String> line(String path) async {
    try {
      return (await File(path).readAsString()).trim();
    } on FileSystemException {
      return '';
    }
  }

  Future<List<String>> inside(String path) async {
    try {
      return [await for (final entry in Directory(path).list()) entry.path];
    } on FileSystemException {
      return const [];
    }
  }

  // Where each battery hangs, which is the controller itself.
  final batteries = <String, String>{};
  for (final path in await inside('$root/class/power_supply')) {
    try {
      final real = await Directory(path).resolveSymbolicLinks();
      final at = real.lastIndexOf('/power_supply/');
      if (at > 0) batteries[real.substring(0, at)] = real;
    } on FileSystemException {
      // It is gone again.
    }
  }

  final found = <Controller>[];
  for (final path in await inside('$root/class/input')) {
    final id = path.split('/').last;
    if (!id.startsWith('event')) continue;
    final device = '$path/device';
    if (!_hasKey(await line('$device/capabilities/key'), _gamepad)) continue;
    int hex(String text) => int.tryParse(text, radix: 16) ?? 0;
    final vendor = hex(await line('$device/id/vendor'));
    final product = hex(await line('$device/id/product'));
    // Steam adds a controller of its own for every real one.
    if (vendor == 0x28de && product == 0x11ff) continue;
    String? battery;
    try {
      final real = await Directory(device).resolveSymbolicLinks();
      battery = batteries.entries
          .where((entry) => real.startsWith('${entry.key}/'))
          .firstOrNull
          ?.value;
    } on FileSystemException {
      continue;
    }
    final name = await line('$device/name');
    final status = battery == null ? '' : await line('$battery/status');
    final level = battery == null ? '' : await line('$battery/capacity_level');
    found.add(Controller(
      id: id,
      name: name.isEmpty ? 'Controller' : name,
      vendor: vendor,
      product: product,
      wireless: hex(await line('$device/id/bustype')) == _bluetooth,
      battery:
          battery == null ? null : int.tryParse(await line('$battery/capacity')),
      level: const {'Full', 'High', 'Normal', 'Low', 'Critical'}.contains(level)
          ? level
          : '',
      charging: status == 'Charging',
    ));
  }
  return found..sort((a, b) => a.id.compareTo(b.id));
}

/// The controllers and their batteries, looked at now and then while someone
/// shows them.
class Controllers extends ChangeNotifier {
  Controllers([this._read = readControllers]);

  final Future<List<Controller>> Function() _read;
  static const _every = Duration(seconds: 30);

  List<Controller> _all = const [];
  Timer? _timer;
  bool _busy = false;

  /// Whether it was looked for them yet.
  bool get loaded => _loaded;
  bool _loaded = false;

  List<Controller> get all => _all;

  /// The one with the least left, of those that tell.
  Controller? get lowest {
    Controller? lowest;
    for (final one in _all) {
      if (one.battery == null) continue;
      if (lowest == null || one.battery! < lowest.battery!) lowest = one;
    }
    return lowest ?? _all.where((one) => one.level.isNotEmpty).firstOrNull;
  }

  Future<void> look() async {
    if (_busy) return;
    _busy = true;
    try {
      final next = await _read();
      if (_loaded && listEquals(next, _all)) return;
      _loaded = true;
      _all = next;
      if (hasListeners) notifyListeners();
    } finally {
      _busy = false;
    }
  }

  @override
  void addListener(VoidCallback listener) {
    super.addListener(listener);
    if (_timer != null) return;
    _timer = Timer.periodic(_every, (_) => unawaited(look()));
    unawaited(look());
  }

  @override
  void removeListener(VoidCallback listener) {
    super.removeListener(listener);
    if (hasListeners) return;
    _timer?.cancel();
    _timer = null;
  }
}

/// The ones of this computer; tests put others in its place.
Controllers controllers = Controllers();
