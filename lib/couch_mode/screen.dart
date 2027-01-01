import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'pad.dart';

typedef ScreenMode = ({int width, int height, double rate, String id});

typedef Screen = ({
  String name,
  String label,
  List<ScreenMode> modes,
  ScreenMode? current,
  String place,
});

typedef ScreenTool = ({
  List<String> list,
  List<Screen> Function(String text) read,
  List<String> Function(Screen screen, ScreenMode mode) use,
});

String sizeOf(ScreenMode mode) => '${mode.width}x${mode.height}';

List<ScreenMode> bestModes(Screen screen) {
  final best = <String, ScreenMode>{};
  for (final mode in screen.modes) {
    if (mode.height < 720) continue;
    final other = best[sizeOf(mode)];
    if (other == null || mode.rate > other.rate) best[sizeOf(mode)] = mode;
  }
  return best.values.toList()
    ..sort((a, b) => (b.width * b.height).compareTo(a.width * a.height));
}

ScreenMode _mode(num width, num height, double rate, String id) =>
    (width: width.toInt(), height: height.toInt(), rate: rate, id: id);

Screen _screen(
  String name,
  List<ScreenMode> modes,
  ScreenMode? current, [
  String place = '',
]) =>
    (name: name, label: name, modes: modes, current: current, place: place);

List<Screen> readNiri(String text) => [
      for (final output
          in (jsonDecode(text) as Map<String, dynamic>).values)
        () {
          final modes = [
            for (final mode in output['modes'] as List)
              _mode(
                mode['width'] as num,
                mode['height'] as num,
                (mode['refresh_rate'] as num) / 1000,
                '${mode['width']}x${mode['height']}@'
                '${((mode['refresh_rate'] as num) / 1000).toStringAsFixed(3)}',
              ),
          ];
          final at = output['current_mode'] as int?;
          return _screen(
            output['name'] as String,
            modes,
            at == null || at >= modes.length ? null : modes[at],
          );
        }(),
    ];

List<Screen> readKde(String text) => [
      for (final output in jsonDecode(text)['outputs'] as List)
        if (output['connected'] == true && output['enabled'] == true)
          () {
            final modes = [
              for (final mode in output['modes'] as List)
                _mode(
                  mode['size']['width'] as num,
                  mode['size']['height'] as num,
                  (mode['refreshRate'] as num).toDouble(),
                  '${mode['id']}',
                ),
            ];
            return _screen(
              output['name'] as String,
              modes,
              modes
                  .where((mode) => mode.id == '${output['currentModeId']}')
                  .firstOrNull,
            );
          }(),
    ];

List<Screen> readHyprland(String text) => [
      for (final output in jsonDecode(text) as List)
        _screen(
          output['name'] as String,
          [
            for (final mode in output['availableModes'] as List)
              if (RegExp(r'^(\d+)x(\d+)@([\d.]+)Hz$').firstMatch('$mode')
                  case final found?)
                _mode(
                  int.parse(found[1]!),
                  int.parse(found[2]!),
                  double.parse(found[3]!),
                  '${found[1]}x${found[2]}@${found[3]}',
                ),
          ],
          _mode(
            output['width'] as num,
            output['height'] as num,
            (output['refreshRate'] as num).toDouble(),
            '${output['width']}x${output['height']}@${output['refreshRate']}',
          ),
          '${output['x']}x${output['y']},${output['scale']}',
        ),
    ];

List<Screen> readSway(String text) => [
      for (final output in jsonDecode(text) as List)
        if (output['active'] == true)
          () {
            ScreenMode read(dynamic mode) {
              final rate = (mode['refresh'] as num) / 1000;
              return _mode(
                mode['width'] as num,
                mode['height'] as num,
                rate,
                '${mode['width']}x${mode['height']}@'
                '${rate.toStringAsFixed(3)}Hz',
              );
            }

            final current = output['current_mode'];
            return _screen(
              output['name'] as String,
              [for (final mode in output['modes'] as List) read(mode)],
              current == null ? null : read(current),
            );
          }(),
    ];

List<Screen> readWlroots(String text) => [
      for (final output in jsonDecode(text) as List)
        if (output['enabled'] == true)
          () {
            final modes = <ScreenMode>[];
            ScreenMode? current;
            for (final mode in output['modes'] as List) {
              final rate = (mode['refresh'] as num).toDouble();
              modes.add(_mode(
                mode['width'] as num,
                mode['height'] as num,
                rate,
                '${mode['width']}x${mode['height']}@'
                '${rate.toStringAsFixed(6)}Hz',
              ));
              if (mode['current'] == true) current = modes.last;
            }
            return _screen(output['name'] as String, modes, current);
          }(),
    ];

List<Screen> readXrandr(String text) {
  final screens = <Screen>[];
  for (final line in const LineSplitter().convert(text)) {
    final name = RegExp(r'^(\S+) (connected|disconnected)').firstMatch(line);
    if (name != null) {
      screens.add(_screen(name[1]!, [], null));
      continue;
    }
    final size = RegExp(r'^\s+(\d+)x(\d+)\s+(.+)$').firstMatch(line);
    if (size == null || screens.isEmpty) continue;
    for (final rate in RegExp(r'(\d+\.\d+)(\*?)').allMatches(size[3]!)) {
      final mode = _mode(
        int.parse(size[1]!),
        int.parse(size[2]!),
        double.parse(rate[1]!),
        rate[1]!,
      );
      final screen = screens.last;
      screen.modes.add(mode);
      if (rate[2] == '*') {
        screens.last = _screen(screen.name, screen.modes, mode);
      }
    }
  }
  return [
    for (final screen in screens)
      if (screen.current != null) screen,
  ];
}

ScreenTool? screenTool(Map<String, String> env) {
  bool has(String name) => (env[name] ?? '').isNotEmpty;
  final desktop = (env['XDG_CURRENT_DESKTOP'] ?? '').toLowerCase().split(':');
  if (desktop.contains('gamescope')) return null;
  if (!has('WAYLAND_DISPLAY')) {
    if (!has('DISPLAY')) return null;
    return (
      list: ['xrandr', '--query'],
      read: readXrandr,
      use: (screen, mode) => [
            'xrandr', '--output', screen.name,
            '--mode', sizeOf(mode), '--rate', mode.id,
          ],
    );
  }
  if (has('NIRI_SOCKET')) {
    return (
      list: ['niri', 'msg', '--json', 'outputs'],
      read: readNiri,
      use: (screen, mode) =>
          ['niri', 'msg', 'output', screen.name, 'mode', mode.id],
    );
  }
  if (has('HYPRLAND_INSTANCE_SIGNATURE')) {
    return (
      list: ['hyprctl', '-j', 'monitors'],
      read: readHyprland,
      use: (screen, mode) => [
            'hyprctl', 'keyword', 'monitor',
            '${screen.name},${mode.id},${screen.place}',
          ],
    );
  }
  if (has('SWAYSOCK')) {
    return (
      list: ['swaymsg', '-r', '-t', 'get_outputs'],
      read: readSway,
      use: (screen, mode) =>
          ['swaymsg', 'output', screen.name, 'mode', mode.id],
    );
  }
  if (desktop.contains('kde')) {
    return (
      list: ['kscreen-doctor', '-j'],
      read: readKde,
      use: (screen, mode) =>
          ['kscreen-doctor', 'output.${screen.name}.mode.${mode.id}'],
    );
  }
  if (desktop.contains('gnome')) return null;
  return (
    list: ['wlr-randr', '--json'],
    read: readWlroots,
    use: (screen, mode) =>
        ['wlr-randr', '--output', screen.name, '--mode', mode.id],
  );
}

Future<String?> _command(List<String> command) async {
  try {
    final result = await Process.run(command.first, command.sublist(1))
        .timeout(const Duration(seconds: 5));
    return result.exitCode == 0 ? result.stdout as String : null;
  } catch (_) {
    return null;
  }
}

class CouchScreen {
  CouchScreen({
    this._run = _command,
    Map<String, String>? env,
  }) : _tool = screenTool(env ?? Platform.environment);

  final Future<String?> Function(List<String> command) _run;
  final ScreenTool? _tool;
  Screen? _before;
  Future<void> _last = Future.value();

  Future<T> _next<T>(Future<T> Function() work) {
    final done = _last.then((_) => work());
    _last = done.then((_) {}, onError: (_) {});
    return done;
  }

  Future<List<Screen>> _look() async {
    final shown = await screenNames();
    if (shown.isEmpty) return [];
    final tool = _tool;
    var known = <Screen>[];
    if (tool != null) {
      final text = await _run(tool.list);
      try {
        if (text != null) known = tool.read(text);
      } catch (_) {
        known = [];
      }
    }
    return [
      for (final (:name, :model) in shown)
        () {
          final found = known.where((one) => one.name == name).firstOrNull;
          return (
            name: name,
            label: model.isEmpty || model == name ? name : '$model ($name)',
            modes: found?.current == null ? <ScreenMode>[] : found!.modes,
            current: found?.current,
            place: found?.place ?? '',
          );
        }(),
    ];
  }

  Future<List<Screen>> screens() => _next(_look);

  Future<bool> _set(Screen screen, ScreenMode mode) async {
    final tool = _tool;
    if (tool == null) return false;
    final said = await _run(tool.use(screen, mode));
    return said != null &&
        (tool.list.first != 'hyprctl' || said.trim() == 'ok');
  }

  Future<bool> _restore() async {
    final before = _before;
    if (before == null) return true;
    _before = null;
    return _set(before, before.current!);
  }

  Future<bool> _use(String name, String size) async {
    if (_before != null && (size.isEmpty || _before!.name != name)) {
      await _restore();
    }
    if (size.isEmpty) return true;
    final screen = (await _look()).where((one) => one.name == name).firstOrNull;
    final current = screen?.current;
    if (screen == null || current == null) return false;
    if (sizeOf(current) == size) return true;
    if (_before != null && sizeOf(_before!.current!) == size) {
      return _restore();
    }
    final mode =
        bestModes(screen).where((mode) => sizeOf(mode) == size).firstOrNull;
    if (mode == null) return false;
    _before ??= screen;
    return _set(screen, mode);
  }

  Future<bool> use(String name, String size) => _next(() => _use(name, size));

  Future<void> enter(String name, String size) => _next(() async {
        if (name.isNotEmpty) await setScreen(name);
        await setFullscreen(true);
        if (name.isNotEmpty) await _use(name, size);
      });

  Future<void> leave() => _next(() async {
        await setFullscreen(false);
        await _restore();
      });

  Future<void> restore() => _next(_restore);
}

CouchScreen couchScreen = CouchScreen();
