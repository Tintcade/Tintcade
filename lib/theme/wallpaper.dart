import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';

/// What is behind the windows: a picture, or only a colour.
typedef Wallpaper = ({File? picture, String color});

/// Runs a small program and gives what it printed, or nothing.
typedef Ask = Future<String> Function(String program, List<String> arguments);

Future<String> _ask(String program, List<String> arguments) async {
  try {
    final result = await Process.run(program, arguments)
        .timeout(const Duration(seconds: 4));
    return result.exitCode == 0 ? '${result.stdout}' : '';
  } catch (_) {
    return '';
  }
}

/// Reads which wallpaper the desktop shows, from its own settings.
class DesktopWallpaper {
  DesktopWallpaper({
    Map<String, String>? environment,
    this.ask = _ask,
    this.dark = _yes,
  }) : _env = environment ?? Platform.environment;

  final Map<String, String> _env;
  final Ask ask;

  /// Whether the desktop itself is dark; some have a picture for each.
  final bool Function() dark;

  static bool _yes() => true;

  String get _home => _env['HOME'] ?? '';
  String get _config => switch (_env['XDG_CONFIG_HOME']) {
        final dir? when dir.isNotEmpty => dir,
        _ => '$_home/.config',
      };
  String get _cache => switch (_env['XDG_CACHE_HOME']) {
        final dir? when dir.isNotEmpty => dir,
        _ => '$_home/.cache',
      };
  String get _desktop => (_env['XDG_CURRENT_DESKTOP'] ?? '').toLowerCase();

  String get _kde => '$_config/plasma-org.kde.plasma.desktop-appletsrc';
  String get _xfce =>
      '$_config/xfce4/xfconf/xfce-perchannel-xml/xfce4-desktop.xml';
  String get _cosmic => '$_config/cosmic/com.system76.CosmicBackground/v1/all';

  /// Desktops that are put together by hand keep it in one of these.
  Map<String, RegExp> get _files => {
        '$_config/pcmanfm-qt/lxqt/settings.conf': RegExp(r'^Wallpaper=(.+)$'),
        '$_config/waypaper/config.ini': RegExp(r'^wallpaper\s*=\s*(.+)$'),
        '$_config/hypr/hyprpaper.conf':
            RegExp(r'^\s*(?:wallpaper\s*=[^,]*,|path\s*=)\s*(.+)$'),
        '$_config/sway/config':
            RegExp(r'^\s*output\s+\S+\s+(?:bg|background)\s+(.+?)'
                r'(?:\s+(?:fill|fit|stretch|center|tile))?\s*$'),
        '$_config/nitrogen/bg-saved.cfg': RegExp(r'^file=(.+)$'),
        '$_home/.fehbg': RegExp(r"^feh .*'([^']+)'\s*$"),
      };

  /// The folders in which something is written when the wallpaper changes.
  List<Directory> get watched => {
        if (_desktop.contains('kde'))
          _config
        else if (_desktop.contains('xfce'))
          File(_xfce).parent.path
        else if (_desktop.contains('cosmic'))
          File(_cosmic).parent.path
        else if (_schema != null)
          '$_config/dconf'
        else ...{
          for (final file in _files.keys)
            if (File(file).existsSync() && !file.endsWith('.fehbg'))
              File(file).parent.path,
        },
      }.map(Directory.new).where((dir) => dir.existsSync()).toList();

  /// Whether a changed file may mean another wallpaper.
  bool about(String path) => !_desktop.contains('kde') || path == _kde;

  (String, String)? get _schema => _desktop.contains('cinnamon')
      ? ('org.cinnamon.desktop.background', 'picture-uri')
      : _desktop.contains('mate')
          ? ('org.mate.background', 'picture-filename')
          : const ['gnome', 'unity', 'budgie', 'pantheon']
                  .any(_desktop.contains)
              ? ('org.gnome.desktop.background', 'picture-uri')
              : null;

  Future<Wallpaper?> read() async {
    if (_desktop.contains('kde')) return _fromKde();
    if (_desktop.contains('xfce')) {
      return _first(_xfce, RegExp(r'name="last-image"[^>]*value="([^"]+)"'));
    }
    if (_desktop.contains('cosmic')) {
      return _first(_cosmic, RegExp(r'Path\("([^"]+)"\)'));
    }
    if (_schema case (final schema, final key)) return _fromSettings(schema, key);
    for (final MapEntry(key: file, value: line) in _files.entries) {
      final found = await _first(file, line);
      if (found != null) return found;
    }
    return _fromSwww();
  }

  Future<Wallpaper?> _fromSettings(String schema, String key) async {
    final listed = await ask('gsettings', ['list-recursively', schema]);
    final values = <String, String>{};
    for (final line in listed.split('\n')) {
      final words = line.trim().split(' ');
      if (words.length < 3 || words.first != schema) continue;
      values[words[1]] =
          words.skip(2).join(' ').replaceAll(RegExp(r"^'|'$"), '');
    }
    final uri = switch (values['$key-dark']) {
      final other? when other.isNotEmpty && dark() => other,
      _ => values[key] ?? '',
    };
    if (uri.isEmpty || values['picture-options'] == 'none') {
      final color = values['primary-color'] ?? '';
      return color.startsWith('#') ? (picture: null, color: color) : null;
    }
    return _picture(uri);
  }

  Future<Wallpaper?> _fromKde() async {
    final String text;
    try {
      text = await File(_kde).readAsString();
    } on FileSystemException {
      return null;
    }
    // Each screen and activity has a part; the last used are written last.
    String? image;
    String? color;
    var section = '';
    for (final line in text.split('\n')) {
      if (line.startsWith('[')) section = line;
      if (line.startsWith('Image=') && section.contains('[Wallpaper]')) {
        image = line.substring(6).trim();
      }
      if (line.startsWith('Color=') &&
          section.contains('[org.kde.color]')) {
        color = line.substring(6).trim();
      }
    }
    if (image != null && image.isNotEmpty) return _picture(image);
    final parts = color?.split(',').map(int.tryParse).toList() ?? const [];
    if (parts.length < 3 || parts.take(3).any((part) => part == null)) {
      return null;
    }
    String hex(int? part) =>
        part!.clamp(0, 255).toRadixString(16).padLeft(2, '0');
    return (picture: null, color: '#${parts.take(3).map(hex).join()}');
  }

  /// A daemon that writes the picture of each screen to a file of its own.
  Future<Wallpaper?> _fromSwww() async {
    for (final name in const ['swww', 'awww']) {
      try {
        await for (final file
            in Directory('$_cache/$name').list(recursive: true)) {
          if (file is! File) continue;
          final path = RegExp('/[^\u0000\n]+')
              .firstMatch(await file.readAsString())?[0];
          if (path == null) continue;
          if (await _picture(path.trim()) case final found?) return found;
        }
      } catch (_) {
        // It is not used.
      }
    }
    return null;
  }

  Future<Wallpaper?> _first(String file, RegExp value) async {
    try {
      for (final line in await File(file).readAsLines()) {
        final path = value.firstMatch(line)?[1]?.trim();
        if (path == null || path.isEmpty) continue;
        if (await _picture(path) case final found?) return found;
      }
    } catch (_) {
      // Another program may be the one.
    }
    return null;
  }

  Future<Wallpaper?> _picture(String from) async {
    var path = from.replaceAll(RegExp(r'''^["']|["']$'''), '');
    if (path.startsWith('file://')) {
      try {
        path = Uri.parse(path).toFilePath();
      } catch (_) {
        path = path.substring(7);
      }
    }
    if (path.startsWith('~/')) path = '$_home${path.substring(1)}';
    path = path.replaceFirst(RegExp(r'^\$HOME(?=/)'), _home);
    if (path.length > 1 && path.endsWith('/')) {
      path = path.substring(0, path.length - 1);
    }
    if (await FileSystemEntity.isDirectory(path)) {
      // A package of the same picture in many sizes.
      final sizes = <(int, File)>[];
      try {
        final images = Directory('$path/contents/images');
        await for (final file in images.list()) {
          if (file is File) sizes.add((await file.length(), file));
        }
      } on FileSystemException {
        return null;
      }
      if (sizes.isEmpty) return null;
      sizes.sort((a, b) => a.$1.compareTo(b.$1));
      return (picture: sizes.first.$2, color: '');
    }
    final file = File(path);
    if (!await file.exists()) return null;
    if (path.endsWith('.xml')) {
      // Pictures that change with the time of day.
      final first = RegExp(r'<(?:file|from)>\s*([^<\s][^<]*)<')
          .firstMatch(await file.readAsString())?[1];
      return first == null || first.endsWith('.xml') ? null : _picture(first);
    }
    return (picture: file, color: '');
  }

  /// The small copy the file manager keeps of a picture, which is much
  /// lighter to read.
  Future<File> small(File picture) async {
    final uri = Uri.file(picture.path).toString();
    try {
      final sum = '${md5.convert(utf8.encode(uri))}';
      final written = await picture.lastModified();
      for (final size in const ['normal', 'large', 'x-large']) {
        final copy = File('$_cache/thumbnails/$size/$sum.png');
        if (await copy.exists() &&
            !(await copy.lastModified()).isBefore(written)) {
          return copy;
        }
      }
    } catch (_) {
      // The picture itself will do.
    }
    return picture;
  }
}
