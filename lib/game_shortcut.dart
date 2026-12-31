import 'dart:io';
import 'dart:ui' as ui;

import 'art_cache.dart';
import 'autostart.dart' show desktopArgument;
import 'files.dart';
import 'game_library.dart';
import 'paths.dart';
import 'play_request.dart';
import 'steam.dart';

/// Where a game can be started from without opening Tintcade first.
enum ShortcutPlace { desktop, menu }

Directory _place(ShortcutPlace place, Map<String, String> env) {
  final home = env['HOME'] ?? '.';
  if (place == ShortcutPlace.menu) {
    return Directory(
      '${env['XDG_DATA_HOME'] ?? '$home/.local/share'}/applications',
    );
  }
  try {
    final dirs = File(
      '${env['XDG_CONFIG_HOME'] ?? '$home/.config'}/user-dirs.dirs',
    ).readAsStringSync();
    final chosen = RegExp(r'^\s*XDG_DESKTOP_DIR="([^"]+)"', multiLine: true)
        .firstMatch(dirs)?[1];
    if (chosen != null) {
      return Directory(chosen.replaceFirst(r'$HOME', home));
    }
  } on IOException {
    // The usual folder then.
  }
  return Directory('$home/Desktop');
}

String _fileName(String key) =>
    'tintcade-${key.replaceAll(RegExp('[^A-Za-z0-9_-]'), '-')}';

/// The shortcut of [game], which may not be there.
File shortcutFile(
  Game game,
  ShortcutPlace place, [
  Map<String, String>? environment,
]) =>
    File(
      '${_place(place, environment ?? Platform.environment).path}/'
      '${_fileName(playKey(game))}.desktop',
    );

/// The contents of a shortcut that has [program] start [game].
String shortcutText(Game game, {required String program, String icon = ''}) {
  String value(String text) => text
      .replaceAll(r'\', r'\\')
      .replaceAll(RegExp(r'[\x00-\x1f]'), ' ')
      .trim();
  return '[Desktop Entry]\n'
      'Type=Application\n'
      'Name=${value(game.name)}\n'
      'Comment=${value('Play ${game.name} with Tintcade')}\n'
      'Exec=${desktopArgument(program)} --play ${desktopArgument(playKey(game))}\n'
      'Icon=${value(icon.isEmpty ? 'dev.noxygalaxy.tintcade' : icon)}\n'
      'Terminal=false\n'
      'Categories=Game;\n';
}

/// A square picture out of the middle of [file], as PNG.
Future<List<int>?> _square(File file, {int least = 0}) async {
  const size = 256;
  final codec = await ui.instantiateImageCodec(await file.readAsBytes());
  final image = (await codec.getNextFrame()).image;
  codec.dispose();
  try {
    final side = image.width < image.height ? image.width : image.height;
    if (side < least) return null;
    final out = side < size ? side : size;
    final recorder = ui.PictureRecorder();
    ui.Canvas(recorder).drawImageRect(
      image,
      ui.Rect.fromLTWH(
        (image.width - side) / 2,
        (image.height - side) / 2,
        side.toDouble(),
        side.toDouble(),
      ),
      ui.Rect.fromLTWH(0, 0, out.toDouble(), out.toDouble()),
      ui.Paint()..filterQuality = ui.FilterQuality.medium,
    );
    final picture = recorder.endRecording();
    final small = await picture.toImage(out, out);
    picture.dispose();
    try {
      final data = await small.toByteData(format: ui.ImageByteFormat.png);
      return data?.buffer.asUint8List();
    } finally {
      small.dispose();
    }
  } finally {
    image.dispose();
  }
}

Future<File?> _pictureFile(String url) async {
  if (url.isEmpty) return null;
  final file = url.startsWith('file:')
      ? File.fromUri(Uri.parse(url))
      : url.startsWith('/')
          ? File(url)
          : await steamArt.onDisk(url) ?? await ArtCache.localFile(url);
  return file != null && await file.exists() ? file : null;
}

/// Keeps a picture for the shortcut, since the desktop reads it at any time.
/// Empty when the game has none.
Future<String> _icon(Game game) async {
  final file = File(
    '${configDir().path}/shortcut-icons/${_fileName(playKey(game))}.png',
  );
  final icon = switch ((game.art.icon, game.steamId)) {
    (final icon?, _) when icon.isNotEmpty => icon,
    (_, final appid?) => steamIconUrl(appid),
    _ => '',
  };
  // The icons of Steam are tiny, and a cover is nicer than those.
  for (final (url, least) in [
    (icon, 64),
    (game.art.cover ?? '', 64),
    (icon, 0),
  ]) {
    try {
      final picture = await _pictureFile(url);
      if (picture == null) continue;
      final bytes = await _square(picture, least: least);
      if (bytes == null) continue;
      await file.parent.create(recursive: true);
      await file.writeAsBytes(bytes, flush: true);
      return file.path;
    } catch (_) {
      // Not every picture can be read.
    }
  }
  return '';
}

/// Makes a shortcut for [game], or removes the one Tintcade made.
Future<void> setShortcut(
  Game game,
  ShortcutPlace place,
  bool on, {
  String? program,
  Map<String, String>? environment,
  Future<String> Function(Game game) icon = _icon,
}) async {
  final file = shortcutFile(game, place, environment);
  if (!on) {
    if (await file.exists()) await file.delete();
    final other = ShortcutPlace.values.firstWhere((other) => other != place);
    final picture = File(
      '${configDir().path}/shortcut-icons/${_fileName(playKey(game))}.png',
    );
    if (!await shortcutFile(game, other, environment).exists() &&
        await picture.exists()) {
      await picture.delete();
    }
    return;
  }
  await replaceFile(
    file,
    shortcutText(
      game,
      // Inside an AppImage the program is in a folder that is gone tomorrow.
      program: program ??
          Platform.environment['APPIMAGE'] ??
          Platform.resolvedExecutable,
      icon: await icon(game),
    ),
  );
  if (place != ShortcutPlace.desktop) return;
  // Desktops only start files there that are marked as programs.
  for (final (command, arguments) in [
    ('chmod', ['+x', file.path]),
    ('gio', ['set', file.path, 'metadata::trusted', 'true']),
  ]) {
    try {
      await Process.run(command, arguments);
    } on ProcessException {
      // It asks the first time then.
    }
  }
}
