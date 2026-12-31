import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import '../art_cache.dart';
import '../css.dart';

/// Where the helper that decodes videos is. Null: there is none.
String? videoPlayer() {
  final bundle = File(Platform.resolvedExecutable).parent.path;
  final path = '$bundle/libexec/tintcade-video';
  return File(path).existsSync() ? path : null;
}

/// A short silent video, over and over. A small program decodes it, which only
/// runs while the video can be seen, and one picture is kept here. Nothing is
/// drawn where it cannot be played.
class MovingPicture extends StatefulWidget {
  const MovingPicture({
    super.key,
    required this.url,
    this.player = videoPlayer,
    this.load = ArtCache.localFile,
  });

  final String url;
  final String? Function() player;
  final Future<File?> Function(String url) load;

  @override
  State<MovingPicture> createState() => _MovingPictureState();
}

class _MovingPictureState extends State<MovingPicture> {
  static const _fps = 24;

  /// Backgrounds lie behind a shade, so more would not be seen.
  static const _maxWidth = 800;

  ui.Image? _image;
  Process? _process;
  StreamSubscription<List<int>>? _pictures;
  Timer? _clock;
  Size _size = Size.zero;
  bool _wanted = false;
  int _run = 0;

  /// The picture that is being read. The helper waits until it is asked.
  Uint8List _bytes = Uint8List(0);
  int _filled = 0;
  bool _due = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _check();
  }

  @override
  void didUpdateWidget(MovingPicture oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.url != widget.url) _stop();
    _check();
  }

  @override
  void dispose() {
    _stop();
    _image?.dispose();
    super.dispose();
  }

  void _check() {
    final wanted =
        TickerMode.valuesOf(context).enabled &&
        !MediaQuery.disableAnimationsOf(context) &&
        !css.hidden('picture') &&
        !_size.isEmpty;
    if (wanted == _wanted) return;
    wanted ? unawaited(_start()) : _stop();
    _wanted = wanted;
  }

  void _stop() {
    _run++;
    _wanted = false;
    _clock?.cancel();
    unawaited(_pictures?.cancel());
    _process?.kill(ProcessSignal.sigkill);
    _process = null;
    _pictures = null;
    _bytes = Uint8List(0);
  }

  Future<void> _start() async {
    final run = ++_run;
    final player = widget.player();
    if (player == null) return;
    final file = await widget.load(widget.url);
    if (file == null || run != _run) return;
    final scale = (_maxWidth / _size.width).clamp(0.0, 1.0);
    final width = (_size.width * scale).round();
    final height = (_size.height * scale).round();
    final Process process;
    try {
      process = await Process.start(player, [
        file.path,
        '$width',
        '$height',
        '$_fps',
      ]);
    } on ProcessException {
      return;
    }
    if (run != _run) {
      process.kill(ProcessSignal.sigkill);
      return;
    }
    unawaited(process.stderr.drain<void>());
    unawaited(process.stdin.close().catchError((_) {}));
    _process = process;
    _bytes = Uint8List(width * height * 4);
    _filled = 0;
    _due = true;
    _pictures = process.stdout.listen(
      (chunk) => _read(chunk, width, height, run),
      onDone: () => _clock?.cancel(),
      onError: (_) {},
    );
    _clock = Timer.periodic(const Duration(microseconds: 1000000 ~/ _fps), (_) {
      _due = true;
      if (_pictures case final pictures? when pictures.isPaused) {
        pictures.resume();
      }
    });
  }

  void _read(List<int> chunk, int width, int height, int run) {
    if (run != _run) return;
    var at = 0;
    while (at < chunk.length) {
      final count = (chunk.length - at).clamp(0, _bytes.length - _filled);
      _bytes.setRange(_filled, _filled + count, chunk, at);
      _filled += count;
      at += count;
      if (_filled < _bytes.length) return;
      _filled = 0;
      if (!_due) continue;
      _due = false;
      // The engine copies the pixels, so the next picture can go to the same
      // place once it has.
      _pictures?.pause();
      ui.decodeImageFromPixels(
        _bytes,
        width,
        height,
        ui.PixelFormat.bgra8888,
        (image) {
          if (run != _run || !mounted) {
            image.dispose();
            return;
          }
          final before = _image;
          setState(() => _image = image);
          before?.dispose();
        },
      );
    }
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final size = constraints.biggest;
      if (_size.isEmpty && !size.isEmpty && size.isFinite) {
        _size = size;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _check();
        });
      }
      return RepaintBoundary(
        child: RawImage(image: _image, fit: BoxFit.cover),
      );
    },
  );
}
