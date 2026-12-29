import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import 'easings.dart';
import 'paths.dart';

class ArtData {
  const ArtData(this.bytes, this.width, this.height);

  final Uint8List bytes;
  final int? width;
  final int? height;
}

class ArtBounds {
  const ArtBounds(this.left, this.top, this.right, this.bottom);

  static const full = ArtBounds(0, 0, 1, 1);

  final double left;
  final double top;
  final double right;
  final double bottom;

  double get width => right - left;
  double get height => bottom - top;
}

class DecodeSize {
  const DecodeSize(this.width, this.height);

  final int? width;
  final int? height;
}

DecodeSize decodeSize({
  required int? sourceWidth,
  required int? sourceHeight,
  required double? boxWidth,
  required double? boxHeight,
  required double dpr,
  required bool cover,
}) {
  const none = DecodeSize(null, null);
  if (sourceWidth == null || sourceHeight == null) return none;
  if (sourceWidth <= 0 || sourceHeight <= 0) return none;
  final w = boxWidth == null ? null : boxWidth * dpr;
  final h = boxHeight == null ? null : boxHeight * dpr;
  if (w == null && h == null) return none;
  final widthRatio = w == null ? null : w / sourceWidth;
  final heightRatio = h == null ? null : h / sourceHeight;
  double scale;
  bool limitWidth;
  if (widthRatio != null && heightRatio != null) {
    if (cover) {
      scale = math.max(widthRatio, heightRatio);
      limitWidth = widthRatio >= heightRatio;
    } else {
      scale = math.min(widthRatio, heightRatio);
      limitWidth = widthRatio <= heightRatio;
    }
  } else if (widthRatio != null) {
    scale = widthRatio;
    limitWidth = true;
  } else {
    scale = heightRatio!;
    limitWidth = false;
  }
  if (scale <= 0 || scale >= 1) return none;
  final targetWidth = math.max(1, (sourceWidth * scale).round());
  final targetHeight = math.max(1, (sourceHeight * scale).round());
  return limitWidth
      ? DecodeSize(targetWidth, null)
      : DecodeSize(null, targetHeight);
}

class ArtCache {
  static const maxDiskBytes = 128 * 1024 * 1024;
  /// Enough for a page of covers. More are quickly read from disk again.
  static const maxMemoryBytes = 12 * 1024 * 1024;
  static final Map<String, ArtData> _memory = {};
  static int _memoryBytes = 0;
  static final Map<String, Future<ArtData?>> _pending = {};
  static final Map<String, Future<ArtBounds?>> _bounds = {};
  static bool _trimming = false;

  static ArtData? peek(String? url) {
    if (url == null || url.isEmpty) return null;
    // Moves it to the end, the least recently used is dropped first.
    final data = _memory.remove(url);
    if (data != null) _memory[url] = data;
    return data;
  }

  static void _remember(String url, ArtData data) {
    _memoryBytes -= _memory.remove(url)?.bytes.length ?? 0;
    _memory[url] = data;
    _memoryBytes += data.bytes.length;
    while (_memoryBytes > maxMemoryBytes && _memory.length > 1) {
      _memoryBytes -= _memory.remove(_memory.keys.first)!.bytes.length;
    }
  }

  /// Pictures on screen keep their own data, so nothing changes visibly.
  static void releaseMemory() {
    _memory.clear();
    _memoryBytes = 0;
    PaintingBinding.instance.imageCache.clear();
  }

  static Future<ArtData?> load(String url) {
    final cached = peek(url);
    if (cached != null) return Future.value(cached);
    return _pending.putIfAbsent(url, () async {
      try {
        final data = await _fetch(url);
        if (data != null) _remember(url, data);
        return data;
      } catch (_) {
        return null;
      } finally {
        _pending.remove(url);
      }
    });
  }

  static Future<ArtBounds?> trimBounds(String url) {
    if (url.isEmpty) return Future.value(null);
    return _bounds.putIfAbsent(url, () async {
      try {
        final data = await load(url);
        if (data == null) return null;
        return await _alphaBounds(data);
      } catch (_) {
        return null;
      }
    });
  }

  static Future<ArtBounds?> _alphaBounds(ArtData data) async {
    final sourceWidth = data.width;
    final sourceHeight = data.height;
    if (sourceWidth == null || sourceHeight == null) return null;
    if (sourceWidth <= 0 || sourceHeight <= 0) return null;
    const maxDim = 256;
    int? targetWidth;
    int? targetHeight;
    if (sourceWidth >= sourceHeight && sourceWidth > maxDim) {
      targetWidth = maxDim;
    } else if (sourceHeight > sourceWidth && sourceHeight > maxDim) {
      targetHeight = maxDim;
    }
    ui.Codec? codec;
    ui.Image? image;
    try {
      codec = await ui.instantiateImageCodec(
        data.bytes,
        targetWidth: targetWidth,
        targetHeight: targetHeight,
      );
      final frame = await codec.getNextFrame();
      image = frame.image;
      final byteData =
          await image.toByteData(format: ui.ImageByteFormat.rawRgba);
      if (byteData == null) return null;
      final pixels = byteData.buffer.asUint8List(
        byteData.offsetInBytes,
        byteData.lengthInBytes,
      );
      final width = image.width;
      final height = image.height;
      var minX = width;
      var minY = height;
      var maxX = -1;
      var maxY = -1;
      for (var y = 0; y < height; y++) {
        final row = y * width * 4;
        for (var x = 0; x < width; x++) {
          if (pixels[row + x * 4 + 3] <= 16) continue;
          if (x < minX) minX = x;
          if (x > maxX) maxX = x;
          if (y < minY) minY = y;
          if (y > maxY) maxY = y;
        }
      }
      if (maxX < minX || maxY < minY) return null;
      final left = minX / width;
      final top = minY / height;
      final right = (maxX + 1) / width;
      final bottom = (maxY + 1) / height;
      if (left <= 0.01 && top <= 0.01 && right >= 0.99 && bottom >= 0.99) {
        return null;
      }
      return ArtBounds(left, top, right, bottom);
    } finally {
      image?.dispose();
      codec?.dispose();
    }
  }

  static Future<ArtData?> _fetch(String url) async {
    final bytes = await _bytes(url);
    if (bytes == null) return null;
    final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
    final descriptor = await ui.ImageDescriptor.encoded(buffer);
    final width = descriptor.width;
    final height = descriptor.height;
    descriptor.dispose();
    buffer.dispose();
    return ArtData(bytes, width, height);
  }

  /// Downloads a picture for later without keeping it in memory.
  static Future<void> _store(String url) async {
    if (!url.startsWith('http')) return;
    try {
      if (await File('${artCacheDir().path}/${_hash(url)}').exists()) return;
      await _bytes(url);
    } catch (_) {
      // It is tried again when it is shown.
    }
  }

  static Future<Uint8List?> _bytes(String url) async {
    Uint8List bytes;
    if (url.startsWith('data:')) {
      final comma = url.indexOf(',');
      if (comma < 0) return null;
      final meta = url.substring(0, comma);
      final payload = url.substring(comma + 1);
      if (meta.contains(';base64')) {
        bytes = base64Decode(payload);
      } else {
        bytes = Uint8List.fromList(utf8.encode(Uri.decodeComponent(payload)));
      }
    } else if (url.startsWith('file://')) {
      bytes = await File.fromUri(Uri.parse(url)).readAsBytes();
    } else if (url.startsWith('http://') || url.startsWith('https://')) {
      final cached = await _readDisk(url);
      if (cached != null) {
        bytes = cached;
      } else {
        final client = HttpClient()..connectionTimeout = const Duration(seconds: 12);
        try {
          final request = await client.getUrl(Uri.parse(url));
          request.headers.set('User-Agent', 'Tintcade/0.1');
          final response = await request.close();
          if (response.statusCode != 200) return null;
          final builder = BytesBuilder(copy: false);
          await for (final chunk in response) {
            builder.add(chunk);
          }
          bytes = builder.takeBytes();
          unawaited(_writeDisk(url, bytes));
        } finally {
          client.close(force: true);
        }
      }
    } else {
      return null;
    }
    return bytes;
  }

  static String _hash(String value) {
    var hash = 0xcbf29ce484222325;
    for (final byte in utf8.encode(value)) {
      hash ^= byte;
      hash = (hash * 0x100000001b3) & 0x7fffffffffffffff;
    }
    return hash.toRadixString(16);
  }

  static Future<Uint8List?> _readDisk(String url) async {
    try {
      final file = File('${artCacheDir().path}/${_hash(url)}');
      if (!await file.exists()) return null;
      final bytes = await file.readAsBytes();
      try {
        await file.setLastModified(DateTime.now());
      } catch (_) {}
      return bytes;
    } catch (_) {
      return null;
    }
  }

  static Future<void> _writeDisk(String url, Uint8List bytes) async {
    try {
      final dir = artCacheDir();
      await dir.create(recursive: true);
      await File('${dir.path}/${_hash(url)}').writeAsBytes(bytes, flush: false);
      unawaited(_trimDisk());
    } catch (_) {}
  }

  static String _fileName(File file) => file.uri.pathSegments.last;

  static Set<String> _pendingNames() =>
      {for (final url in _pending.keys) _hash(url)};

  static Future<void> _trimDisk() async {
    if (_trimming) return;
    _trimming = true;
    try {
      final dir = artCacheDir();
      if (!await dir.exists()) return;
      final pending = _pendingNames();
      final files = <({File file, DateTime used, int size})>[];
      var total = 0;
      await for (final entity in dir.list()) {
        if (entity is! File) continue;
        try {
          final stat = await entity.stat();
          total += stat.size;
          files.add((file: entity, used: stat.modified, size: stat.size));
        } catch (_) {}
      }
      if (total <= maxDiskBytes) return;
      files.sort((a, b) => a.used.compareTo(b.used));
      final target = (maxDiskBytes * 0.9).round();
      for (final entry in files) {
        if (total <= target) break;
        if (pending.contains(_fileName(entry.file))) continue;
        try {
          await entry.file.delete();
          total -= entry.size;
        } catch (_) {}
      }
    } catch (_) {
    } finally {
      _trimming = false;
    }
  }

  static Future<void> preloadAll(Iterable<String?> urls) async {
    final queue = <String>[];
    final seen = <String>{};
    for (final url in urls) {
      if (url == null || url.isEmpty || url.startsWith('data:')) continue;
      if (seen.add(url)) queue.add(url);
    }
    if (queue.isEmpty) return;

    var index = 0;
    var active = 0;
    final done = Completer<void>();
    void finish() {
      if (!done.isCompleted) done.complete();
    }

    void next() {
      if (done.isCompleted) return;
      if (index >= queue.length && active == 0) {
        finish();
        return;
      }
      while (active < 6 && index < queue.length) {
        final url = queue[index++];
        active++;
        _store(url).whenComplete(() {
          active--;
          next();
        });
      }
    }

    final timer = Timer(const Duration(milliseconds: 1500), finish);
    next();
    await done.future;
    timer.cancel();
    unawaited(_trimDisk());
  }
}

class ArtImage extends StatefulWidget {
  const ArtImage({
    super.key,
    required this.url,
    this.fit = BoxFit.cover,
    this.alignment = Alignment.center,
    this.onFailed,
    this.trimTransparent = false,
  });

  final String? url;
  final BoxFit fit;
  final Alignment alignment;
  final VoidCallback? onFailed;
  final bool trimTransparent;

  @override
  State<ArtImage> createState() => _ArtImageState();
}

class _ArtImageState extends State<ArtImage> {
  ArtData? _data;
  ArtBounds? _trimBounds;
  bool _failed = false;
  int _request = 0;

  @override
  void initState() {
    super.initState();
    _resolve();
  }

  @override
  void didUpdateWidget(covariant ArtImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.url != widget.url ||
        oldWidget.trimTransparent != widget.trimTransparent) {
      _resolve();
    }
  }

  void _resolve() {
    final url = widget.url;
    final request = ++_request;
    _failed = false;
    _trimBounds = null;
    if (url == null || url.isEmpty) {
      _data = null;
      return;
    }
    if (!widget.trimTransparent) {
      final cached = ArtCache.peek(url);
      if (cached != null) {
        _data = cached;
        return;
      }
      _data = null;
      ArtCache.load(url).then((data) {
        if (!mounted || request != _request) return;
        if (data == null) {
          setState(() {
            _failed = true;
          });
          widget.onFailed?.call();
        } else {
          setState(() {
            _data = data;
          });
        }
      });
      return;
    }
    _data = null;
    ArtCache.load(url).then((data) async {
      if (!mounted || request != _request) return;
      if (data == null) {
        setState(() {
          _failed = true;
        });
        widget.onFailed?.call();
        return;
      }
      final bounds = await ArtCache.trimBounds(url);
      if (!mounted || request != _request) return;
      setState(() {
        _data = data;
        _trimBounds = bounds;
      });
    });
  }

  @override
  Widget build(BuildContext context) {
    final data = _failed ? null : _data;
    if (data == null) return const SizedBox.expand();
    if (widget.trimTransparent) {
      return TrimmedArt(
        data: data,
        bounds: _trimBounds,
        alignment: widget.alignment,
        errorBuilder: (context, error, stack) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (!mounted) return;
            setState(() {
              _failed = true;
            });
            widget.onFailed?.call();
          });
          return const SizedBox.expand();
        },
      );
    }
    // Decode near the display size to keep memory low.
    final dpr = MediaQuery.devicePixelRatioOf(context);
    return LayoutBuilder(
      builder: (context, constraints) {
        final boxWidth = constraints.hasBoundedWidth ? constraints.maxWidth : null;
        final boxHeight =
            constraints.hasBoundedHeight ? constraints.maxHeight : null;
        final target = decodeSize(
          sourceWidth: data.width,
          sourceHeight: data.height,
          boxWidth: boxWidth,
          boxHeight: boxHeight,
          dpr: dpr,
          cover: widget.fit == BoxFit.cover,
        );
        Widget onError(BuildContext context, Object error, StackTrace? stack) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (!mounted) return;
            setState(() {
              _failed = true;
            });
            widget.onFailed?.call();
          });
          return const SizedBox.expand();
        }

        return Image.memory(
          data.bytes,
          fit: widget.fit,
          alignment: widget.alignment,
          width: double.infinity,
          height: double.infinity,
          gaplessPlayback: true,
          cacheWidth: target.width,
          cacheHeight: target.height,
          filterQuality: FilterQuality.low,
          frameBuilder: (context, child, frame, ready) => ready
              ? child
              : AnimatedOpacity(
                  opacity: frame == null ? 0 : 1,
                  duration: MediaQuery.disableAnimationsOf(context)
                      ? Duration.zero
                      : const Duration(milliseconds: 260),
                  curve: easeOutCubic,
                  child: child,
                ),
          errorBuilder: onError,
        );
      },
    );
  }
}

class TrimmedArt extends StatelessWidget {
  const TrimmedArt({
    super.key,
    required this.data,
    required this.bounds,
    this.alignment = Alignment.center,
    this.errorBuilder,
  });

  final ArtData data;
  final ArtBounds? bounds;
  final Alignment alignment;
  final ImageErrorWidgetBuilder? errorBuilder;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final rect = bounds ?? ArtBounds.full;
        final sourceWidth = (data.width ?? 1) * rect.width;
        final sourceHeight = (data.height ?? 1) * rect.height;
        if (sourceWidth <= 0 || sourceHeight <= 0) {
          return const SizedBox.expand();
        }
        final boxWidth =
            constraints.hasBoundedWidth ? constraints.maxWidth : sourceWidth;
        final boxHeight =
            constraints.hasBoundedHeight ? constraints.maxHeight : sourceHeight;
        final fitted = applyBoxFit(
          BoxFit.contain,
          Size(sourceWidth, sourceHeight),
          Size(boxWidth, boxHeight),
        ).destination;
        final cropLeft = (boxWidth - fitted.width) * (alignment.x + 1) / 2;
        final cropTop = (boxHeight - fitted.height) * (alignment.y + 1) / 2;
        final scale = fitted.width / sourceWidth;
        final fullWidth = (data.width ?? 1) * scale;
        final fullHeight = (data.height ?? 1) * scale;
        final fullLeft = cropLeft - rect.left * fullWidth;
        final fullTop = cropTop - rect.top * fullHeight;
        final dpr = MediaQuery.devicePixelRatioOf(context);
        return SizedBox(
          width: boxWidth,
          height: boxHeight,
          child: ClipRect(
            child: Stack(
              clipBehavior: Clip.hardEdge,
              children: [
                Positioned(
                  left: fullLeft,
                  top: fullTop,
                  width: fullWidth,
                  height: fullHeight,
                  child: Image.memory(
                    data.bytes,
                    fit: BoxFit.fill,
                    gaplessPlayback: true,
                    cacheWidth: math.max(1, (fullWidth * dpr).round()),
                    cacheHeight: math.max(1, (fullHeight * dpr).round()),
                    filterQuality: FilterQuality.low,
                    errorBuilder: errorBuilder,
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
