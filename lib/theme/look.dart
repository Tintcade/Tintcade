import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show mapEquals;
import 'package:flutter/rendering.dart' show RenderRepaintBoundary;
import 'package:flutter/scheduler.dart';
import 'package:material_ui/material_ui.dart';

import '../art_cache.dart';
import '../config.dart';
import '../css.dart';
import '../paths.dart';
import '../platform.dart' show releaseFreedMemory;
import '../tokens.dart';
import 'palette.dart';
import 'wallpaper.dart';

/// The size a picture is read at to find its colour.
const _sample = 40;

/// The colour a picture is remembered by. Decoded beside the app's own work.
Future<Color?> pictureSeed(ui.ImmutableBuffer buffer) async {
  final descriptor = await ui.ImageDescriptor.encoded(buffer);
  try {
    final wide = descriptor.width >= descriptor.height;
    final codec = await descriptor.instantiateCodec(
      targetWidth: wide ? _sample : null,
      targetHeight: wide ? null : _sample,
    );
    final frame = await codec.getNextFrame();
    codec.dispose();
    final data = await frame.image.toByteData();
    frame.image.dispose();
    return data == null ? null : seedOf(data.buffer.asUint8List());
  } finally {
    descriptor.dispose();
    buffer.dispose();
  }
}

String colorHex(Color color) =>
    '#${(color.toARGB32() & 0xffffff).toRadixString(16).padLeft(6, '0')}';

final look = AppLook();

/// Keeps the colours of the app: from the wallpaper, a game's picture, a
/// colour the user chose, or Tintcade's own; and light or dark.
class AppLook with WidgetsBindingObserver {
  AppLook({this._wallpaper});

  final DesktopWallpaper? _wallpaper;
  late final _desktop = _wallpaper ?? DesktopWallpaper(dark: () => _systemDark);

  String _source = '';
  String _theme = '';
  String _custom = '';
  String _own = '';
  bool _contrast = false;
  Color? _seed;
  String _art = '';
  int _asked = 0;
  bool _observing = false;
  final _watches = <StreamSubscription<FileSystemEvent>>[];
  Timer? _soon;

  /// What was read last, which is right at the next start most of the time.
  static File file() => File('${configDir().path}/look.json');

  bool get _systemDark =>
      WidgetsBinding.instance.platformDispatcher.platformBrightness ==
      Brightness.dark;
  bool get light => _theme == 'Light' || _theme == 'System' && !_systemDark;

  /// Whether the colours come from the game that is looked at.
  bool get followsGames => _source == accentFromGame;

  Color? get seed => _seed;

  /// Before anything is drawn, so that it starts in the right colours.
  Future<void> start() async {
    try {
      final saved = jsonDecode(await file().readAsString());
      if (saved is! Map) return;
      _seed = parseCssColor('${saved['seed'] ?? ''}');
      // The desktop tells whether it is dark a little later.
      final light = saved['light'] == true;
      _contrast = saved['contrast'] == true;
      basePalette = _colors(light);
      overlayPalette = _colors(false);
      resetTokens();
    } catch (_) {
      // Tintcade's own colours need no file.
    }
  }

  Map<String, Color> _colors(bool light) {
    final colors = paletteOf(_seed, light: light);
    return _contrast ? contrastOf(colors, light: light) : colors;
  }

  void _observe() {
    if (_observing) return;
    _observing = true;
    WidgetsBinding.instance.addObserver(this);
  }

  /// Called with the settings whenever they are read or may have changed.
  void follow(AppearanceConfig? config) {
    if (config == null) return;
    final own = config.wallpaper.own ? config.wallpaper.color : '';
    if (config.accentSource == _source &&
        config.theme == _theme &&
        config.customColor == _custom &&
        config.highContrast == _contrast &&
        own == _own) {
      return;
    }
    final moved = config.accentSource != _source || own != _own;
    _source = config.accentSource;
    _theme = config.theme;
    _custom = config.customColor;
    _contrast = config.highContrast;
    _own = own;
    _observe();
    if (moved) _watch();
    unawaited(_find());
  }

  /// The game that is looked at. Only asked for when [followsGames].
  void showGame(String? art) {
    if (art == null || art.isEmpty || art == _art) return;
    _art = art;
    if (followsGames) unawaited(_find());
  }

  Future<void> _find() async {
    final asked = ++_asked;
    Color? found;
    try {
      found = switch (_source) {
        accentFromWallpaper => _own.isNotEmpty
            ? parseCssColor(_own)
            : await _wallpaperSeed(),
        accentFromGame => _art.isEmpty ? _seed : await _artSeed(_art),
        accentCustom => parseCssColor(_custom),
        _ => null,
      };
    } catch (_) {
      // It could not be read: what there is stays.
      found = _seed;
    }
    if (asked != _asked) return;
    _seed = found;
    _apply();
  }

  Future<Color?> _wallpaperSeed() async {
    final paper = await _desktop.read();
    if (paper == null) return _seed;
    if (paper.picture case final picture?) {
      final small = await _desktop.small(picture);
      final seed =
          await pictureSeed(await ui.ImmutableBuffer.fromFilePath(small.path));
      if (small.path == picture.path) unawaited(releaseFreedMemory());
      return seed ?? _seed;
    }
    return parseCssColor(paper.color) ?? _seed;
  }

  Future<Color?> _artSeed(String url) async {
    final buffer = await ArtCache.open(url);
    return buffer == null ? _seed : await pictureSeed(buffer) ?? _seed;
  }

  void _watch() {
    for (final watch in _watches) {
      unawaited(watch.cancel());
    }
    _watches.clear();
    _soon?.cancel();
    if (_source != accentFromWallpaper || _own.isNotEmpty) return;
    for (final dir in _desktop.watched) {
      try {
        _watches.add(dir.watch().listen(
          (event) {
            final path = event is FileSystemMoveEvent
                ? event.destination ?? event.path
                : event.path;
            if (_desktop.about(path)) _again();
          },
          onError: (_) {},
        ));
      } on FileSystemException {
        // It is read again at the next start.
      }
    }
  }

  void _again() {
    _soon?.cancel();
    _soon = Timer(const Duration(milliseconds: 1500), _find);
  }

  @override
  void didChangePlatformBrightness() {
    // Some desktops have another picture then.
    if (_watches.isNotEmpty) _again();
    if (_theme == 'System') _apply();
  }

  void _apply() {
    final next = _colors(light);
    final overlay = _colors(false);
    if (mapEquals(next, basePalette) && mapEquals(overlay, overlayPalette)) {
      return;
    }
    // Never while widgets are built, and with the old look still on screen.
    SchedulerBinding.instance
      ..addPostFrameCallback((_) => LookFade.change(() {
            basePalette = next;
            overlayPalette = overlay;
            css.refresh();
          }))
      ..ensureVisualUpdate();
    unawaited(_save());
  }

  Future<void> _save() async {
    try {
      await file().parent.create(recursive: true);
      await file().writeAsString(jsonEncode({
        'light': light,
        if (_contrast) 'contrast': true,
        if (_seed case final seed?) 'seed': colorHex(seed),
      }));
    } on FileSystemException {
      // Then it starts in Tintcade's own colours.
    }
  }

  void dispose() {
    _soon?.cancel();
    for (final watch in _watches) {
      unawaited(watch.cancel());
    }
    _watches.clear();
    if (_observing) WidgetsBinding.instance.removeObserver(this);
    _observing = false;
  }
}

/// Lets one look go over into the next. The old one is a picture on top that
/// fades, so the app is only built once for it.
class LookFade extends StatefulWidget {
  const LookFade({super.key, required this.child});

  final Widget child;

  static _LookFadeState? _shown;

  static void change(VoidCallback apply) {
    final shown = _shown;
    shown == null ? apply() : shown._change(apply);
  }

  @override
  State<LookFade> createState() => _LookFadeState();
}

class _LookFadeState extends State<LookFade>
    with SingleTickerProviderStateMixin {
  final _app = GlobalKey();
  late final _fade = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 520),
  )..addStatusListener((status) {
      if (status == AnimationStatus.completed) _forget();
    });
  ui.Image? _old;

  @override
  void initState() {
    super.initState();
    LookFade._shown = this;
  }

  void _forget() {
    final old = _old;
    if (old == null) return;
    setState(() => _old = null);
    old.dispose();
  }

  void _change(VoidCallback apply) {
    ui.Image? old;
    if (!MediaQuery.disableAnimationsOf(context)) {
      try {
        final boundary = _app.currentContext?.findRenderObject();
        if (boundary is RenderRepaintBoundary && boundary.hasSize) {
          old = boundary.toImageSync(
            pixelRatio: MediaQuery.devicePixelRatioOf(context),
          );
        }
      } catch (_) {
        // Then it changes at once.
      }
    }
    apply();
    if (old == null) return;
    _old?.dispose();
    setState(() => _old = old);
    _fade.forward(from: 0);
  }

  @override
  void dispose() {
    if (LookFade._shown == this) LookFade._shown = null;
    _old?.dispose();
    _fade.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Stack(
        fit: StackFit.expand,
        children: [
          RepaintBoundary(key: _app, child: widget.child),
          if (_old case final old?)
            IgnorePointer(
              child: FadeTransition(
                opacity: _fade.drive(
                  Tween<double>(begin: 1, end: 0)
                      .chain(CurveTween(curve: M.emphasized)),
                ),
                child: RawImage(image: old, fit: BoxFit.fill),
              ),
            ),
        ],
      );
}
