import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show SynchronousFuture;
import 'package:material_ui/material_ui.dart';

import 'css.dart';
import 'easings.dart';
import 'paths.dart';
import 'steam.dart' show steamArt;
import 'web.dart';

typedef ArtSize = ({int width, int height});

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
  bool grow = false,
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
  final grows = grow &&
      scale < 2 &&
      sourceWidth * scale * sourceHeight * scale <= 2 * 1920 * 1080;
  if (scale <= 0 || scale >= 1 && !grows) return none;
  final targetWidth = math.max(1, (sourceWidth * scale).round());
  final targetHeight = math.max(1, (sourceHeight * scale).round());
  return limitWidth
      ? DecodeSize(targetWidth, null)
      : DecodeSize(null, targetHeight);
}

/// Pictures on disk. None is kept in memory: they are unpacked straight from
/// their file, and Flutter keeps the unpacked ones for a while.
class ArtCache {
  static const maxDiskBytes = 128 * 1024 * 1024;

  /// For the pictures of people and achievements, which are a few kilobytes
  /// each. Covers would push them out of the other folder.
  static const maxKeptBytes = 32 * 1024 * 1024;

  static final _small = RegExp(
    r'^https://(?:avatars\.|[\w.-]+/(?:steamcommunity/public/images/avatars/|'
    r'(?:community_assets|steamcommunity/public)/images/apps/\d+/[0-9a-f]{40}\.))',
  );

  static bool keeps(String url) => _small.hasMatch(url);

  static Directory _folder(String url) =>
      keeps(url) ? keptArtDir() : artCacheDir();

  /// Enough for some pages of covers. More are quickly unpacked again.
  static const maxMemoryBytes = 16 * 1024 * 1024;
  static const _maxDownload = 24 * 1024 * 1024;

  /// How much of what is no longer shown stays unpacked.
  static set limit(int bytes) =>
      PaintingBinding.instance.imageCache.maximumSizeBytes = bytes;

  static final Map<String, ArtSize> _sizes = {};
  static final Map<String, Future<Uint8List?>> _downloads = {};
  static final Map<String, Future<ArtBounds?>> _bounds = {};
  static bool _trimming = false;

  /// What nobody has a picture for, until Tintcade is started again.
  static final Set<String> _missing = {};

  /// How large the picture is, once it was read.
  static ArtSize? sizeOf(String? url) => _sizes[url];

  static Future<ArtSize?> measure(String url) async {
    if (_sizes[url] case final size?) return size;
    try {
      final buffer = await open(url);
      if (buffer == null) return null;
      final descriptor = await ui.ImageDescriptor.encoded(buffer);
      final size = (width: descriptor.width, height: descriptor.height);
      descriptor.dispose();
      buffer.dispose();
      return _sizes[url] = size;
    } catch (_) {
      return null;
    }
  }

  /// Pictures on screen keep their own data, so nothing changes visibly.
  static void releaseMemory() {
    PaintingBinding.instance.imageCache.clear();
  }

  static Future<ArtBounds?> trimBounds(String url) {
    if (url.isEmpty) return Future.value(null);
    return _bounds.putIfAbsent(url, () async {
      try {
        final size = await measure(url);
        final buffer = size == null ? null : await open(url);
        if (size == null || buffer == null) return null;
        return await _alphaBounds(buffer, size);
      } catch (_) {
        return null;
      }
    });
  }

  static Future<ArtBounds?> _alphaBounds(
    ui.ImmutableBuffer buffer,
    ArtSize size,
  ) async {
    final (width: sourceWidth, height: sourceHeight) = size;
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
      codec = await ui.instantiateImageCodecFromBuffer(
        buffer,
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

  static File _file(String url) => File('${_folder(url).path}/${_hash(url)}');

  /// The packed picture, outside of Dart's memory.
  static Future<ui.ImmutableBuffer?> open(String url) async {
    if (url.startsWith('data:')) {
      final comma = url.indexOf(',');
      if (comma < 0) return null;
      final payload = url.substring(comma + 1);
      return ui.ImmutableBuffer.fromUint8List(
        url.substring(0, comma).contains(';base64')
            ? base64Decode(payload)
            : Uint8List.fromList(utf8.encode(Uri.decodeComponent(payload))),
      );
    }
    if (url.startsWith('file://')) {
      return ui.ImmutableBuffer.fromFilePath(
        File.fromUri(Uri.parse(url)).path,
      );
    }
    if (_missing.contains(url)) return null;
    if (await steamArt.onDisk(url) case final file?) {
      return ui.ImmutableBuffer.fromFilePath(file.path);
    }
    if (!url.startsWith('http://') &&
        !url.startsWith('https://') &&
        !url.startsWith('steam-icon:')) {
      return null;
    }
    final file = _file(url);
    if (!_downloads.containsKey(url) && file.existsSync()) {
      try {
        final buffer = await ui.ImmutableBuffer.fromFilePath(file.path);
        // The least recently used are deleted first.
        unawaited(file.setLastModified(DateTime.now()).catchError((_) {}));
        return buffer;
      } catch (_) {
        // It was deleted just now.
      }
    }
    final bytes = await _download(url);
    return bytes == null ? null : ui.ImmutableBuffer.fromUint8List(bytes);
  }

  /// The same answer for everyone who asks before it is on disk.
  static Future<Uint8List?> _download(String url) =>
      _downloads.putIfAbsent(url, () {
        final bytes = _fetch(url);
        unawaited(bytes
            .then((bytes) async {
              if (bytes != null) await _writeDisk(url, bytes);
            })
            .catchError((_) {})
            .whenComplete(() {
              unawaited(_downloads.remove(url));
            }));
        return bytes;
      });

  static Future<Uint8List?> _fetch(String url) async {
    Future<WebReply> get(String url) => webGet(
          Uri.parse(url),
          timeout: const Duration(seconds: 12),
          most: _maxDownload,
        );
    var reply = url.startsWith('http')
        ? await get(url)
        : (status: 404, bytes: Uint8List(0));
    if (reply.status == 404) {
      final other = await steamArt.elsewhere(url);
      if (other != null) reply = await get(other);
    }
    // Not asked for again each time it scrolls into view.
    if (reply.status == 404) _missing.add(url);
    return reply.status == 200 ? reply.bytes : null;
  }

  /// Downloads a picture for later without keeping it in memory. [stored] are
  /// the names of the files that are there.
  static Future<void> _store(String url, Set<String> stored) async {
    if (!url.startsWith('http')) return;
    try {
      if (stored.contains(_hash(url)) || await steamArt.onDisk(url) != null) {
        return;
      }
      await _download(url);
    } catch (_) {
      // It is tried again when it is shown.
    }
  }

  /// For what another program reads, such as a video. It goes straight to the
  /// disk.
  static Future<File?> localFile(String url) async {
    if (!url.startsWith('https://')) return null;
    final file = _file(url);
    final fresh = File('${file.path}.$pid.new');
    try {
      if (await file.exists()) {
        await file.setLastModified(DateTime.now());
        return file;
      }
      await fresh.parent.create(recursive: true);
      final client = HttpClient()..connectionTimeout = const Duration(seconds: 12);
      final sink = fresh.openWrite();
      var size = 0;
      try {
        final request = await client.getUrl(Uri.parse(url));
        request.headers.set('User-Agent', 'Tintcade/0.1');
        final response =
            await request.close().timeout(const Duration(seconds: 12));
        if (response.statusCode != 200) return null;
        await for (final chunk
            in response.timeout(const Duration(seconds: 12))) {
          size += chunk.length;
          if (size > _maxDownload) return null;
          sink.add(chunk);
        }
      } finally {
        client.close(force: true);
        await sink.close();
      }
      await fresh.rename(file.path);
      unawaited(_trimDisk());
      return file;
    } catch (_) {
      return null;
    } finally {
      if (await fresh.exists()) await fresh.delete();
    }
  }

  static String _hash(String value) {
    var hash = 0xcbf29ce484222325;
    for (final byte in utf8.encode(value)) {
      hash ^= byte;
      hash = (hash * 0x100000001b3) & 0x7fffffffffffffff;
    }
    return hash.toRadixString(16);
  }

  static Future<void> _writeDisk(String url, Uint8List bytes) async {
    try {
      final dir = _folder(url);
      await dir.create(recursive: true);
      // A half written picture would never be downloaded again.
      final file = File('${dir.path}/${_hash(url)}');
      final fresh = File('${file.path}.$pid.new');
      await fresh.writeAsBytes(bytes, flush: false);
      await fresh.rename(file.path);
      _trimSoon();
    } catch (_) {}
  }

  static String _fileName(File file) => file.uri.pathSegments.last;

  static Set<String> _pendingNames() =>
      {for (final url in _downloads.keys) _hash(url)};

  static Timer? _trimTimer;

  /// Once for all pictures that arrive together.
  static void _trimSoon() {
    _trimTimer ??= Timer(const Duration(seconds: 10), () {
      _trimTimer = null;
      unawaited(_trimDisk());
    });
  }

  static Future<void> _trimDisk() async {
    if (_trimming) return;
    _trimming = true;
    try {
      await _trimFolder(artCacheDir(), maxDiskBytes);
      await _trimFolder(keptArtDir(), maxKeptBytes);
    } finally {
      _trimming = false;
    }
  }

  static Future<void> _trimFolder(Directory dir, int most) async {
    try {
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
      if (total <= most) return;
      files.sort((a, b) => a.used.compareTo(b.used));
      final target = (most * 0.9).round();
      for (final entry in files) {
        if (total <= target) break;
        if (pending.contains(_fileName(entry.file))) continue;
        try {
          await entry.file.delete();
          total -= entry.size;
        } catch (_) {}
      }
    } catch (_) {
      // It is tried again after the next pictures.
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
    // Asking for each of thousands of files takes much longer.
    final stored = <String>{};
    for (final dir in {for (final url in queue) _folder(url).path}) {
      try {
        await for (final entry in Directory(dir).list()) {
          stored.add(entry.uri.pathSegments.last);
        }
      } catch (_) {
        // Nothing is there yet.
      }
    }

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
        _store(url, stored).whenComplete(() {
          active--;
          next();
        });
      }
    }

    next();
    await done.future;
    unawaited(_trimDisk());
  }
}

/// A picture that is unpacked in the size it is drawn in: [width] and [height]
/// are the pixels of its place.
@immutable
class ArtPicture extends ImageProvider<ArtPicture> {
  const ArtPicture(
    this.url, {
    this.width,
    this.height,
    this.cover = true,
    this.grow = false,
  });

  final String url;
  final double? width;
  final double? height;
  final bool cover;
  final bool grow;

  DecodeSize _target(int width, int height) => decodeSize(
        sourceWidth: width,
        sourceHeight: height,
        boxWidth: this.width,
        boxHeight: this.height,
        dpr: 1,
        cover: cover,
        grow: grow,
      );

  /// Whether it has exactly as many pixels as its place.
  bool get fits {
    final size = ArtCache.sizeOf(url);
    if (size == null) return false;
    final target = _target(size.width, size.height);
    return target.width != null || target.height != null;
  }

  @override
  Future<ArtPicture> obtainKey(ImageConfiguration configuration) =>
      SynchronousFuture(this);

  @override
  ImageStreamCompleter loadImage(ArtPicture key, ImageDecoderCallback decode) =>
      MultiFrameImageStreamCompleter(codec: _load(decode), scale: 1);

  Future<ui.Codec> _load(ImageDecoderCallback decode) async {
    try {
      final buffer = await ArtCache.open(url);
      if (buffer == null) throw StateError('There is no such picture');
      return await decode(buffer, getTargetSize: (width, height) {
        ArtCache._sizes[url] = (width: width, height: height);
        final target = _target(width, height);
        return ui.TargetImageSize(width: target.width, height: target.height);
      });
    } catch (_) {
      // So that it is tried again the next time.
      scheduleMicrotask(
        () => PaintingBinding.instance.imageCache.evict(this),
      );
      rethrow;
    }
  }

  @override
  bool operator ==(Object other) =>
      other is ArtPicture &&
      other.url == url &&
      other.width == width &&
      other.height == height &&
      other.cover == cover &&
      other.grow == grow;

  @override
  int get hashCode => Object.hash(url, width, height, cover, grow);
}

/// Whether the pictures below are unpacked. Those of a page that was left some
/// time ago are not, and are back at once when it is opened again.
class PicturesAwake extends InheritedWidget {
  const PicturesAwake({super.key, required this.awake, required super.child});

  final bool awake;

  static bool of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<PicturesAwake>()?.awake ??
      true;

  @override
  bool updateShouldNotify(PicturesAwake oldWidget) => oldWidget.awake != awake;
}

/// A picture from the web or a file, called `picture` in style sheets.
class ArtImage extends StatelessWidget {
  const ArtImage({
    super.key,
    required this.url,
    this.fit = BoxFit.cover,
    this.alignment = Alignment.center,
    this.onFailed,
    this.trimTransparent = false,
    this.scaled = true,
  });

  final String? url;
  final BoxFit fit;
  final Alignment alignment;
  final VoidCallback? onFailed;
  final bool trimTransparent;

  /// Whether something around it can draw it in another size. If not, it is
  /// drawn pixel by pixel as it was unpacked, which takes half the time.
  final bool scaled;

  @override
  Widget build(BuildContext context) {
    final picture = _ArtPicture(
      url: url,
      fit: fit,
      alignment: alignment,
      onFailed: onFailed,
      trimTransparent: trimTransparent,
      scaled: scaled,
    );
    if (!css.active) return picture;
    final style = css.of(
      CssNode('picture', parent: CssScope.of(context)?.node),
    );
    if (style['display'] == 'none') return const SizedBox.expand();
    if (style.isEmpty) return picture;
    // Only the first picture of those that move is ever unpacked then.
    return TickerMode(
      enabled: style['animation'] != 'none',
      child: Opacity(
        opacity: (double.tryParse(style['opacity'] ?? '') ?? 1).clamp(0, 1),
        child: picture,
      ),
    );
  }
}

class _ArtPicture extends StatefulWidget {
  const _ArtPicture({
    required this.url,
    required this.fit,
    required this.alignment,
    required this.onFailed,
    required this.trimTransparent,
    required this.scaled,
  });

  final String? url;
  final BoxFit fit;
  final Alignment alignment;
  final VoidCallback? onFailed;
  final bool trimTransparent;
  final bool scaled;

  @override
  State<_ArtPicture> createState() => _ArtPictureState();
}

class _ArtPictureState extends State<_ArtPicture> {
  ArtSize? _source;
  ArtBounds? _trimBounds;
  bool _failed = false;
  int _request = 0;

  /// The size it was unpacked for. While its place changes, that one is drawn
  /// larger or smaller instead of unpacking it for every step.
  Size? _size;
  Size? _nextSize;
  Timer? _settle;

  /// Whether some of it was shown, which then stays until there is better.
  bool _seen = false;

  @override
  void initState() {
    super.initState();
    _resolve();
  }

  @override
  void dispose() {
    _settle?.cancel();
    super.dispose();
  }

  Size _steady(Size wanted) {
    bool same(Size? size) =>
        size != null &&
        (size == wanted || (size - wanted as Offset).distance < 1);
    final size = _size;
    if (size == null || same(size)) {
      _settle?.cancel();
      _nextSize = null;
      return _size ??= wanted;
    }
    if (!same(_nextSize)) {
      _nextSize = wanted;
      _settle?.cancel();
      _settle = Timer(const Duration(milliseconds: 160), () {
        if (mounted) setState(() => _size = _nextSize = null);
      });
    }
    return size;
  }

  @override
  void didUpdateWidget(covariant _ArtPicture oldWidget) {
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
    _source = null;
    _trimBounds = null;
    _size = _nextSize = null;
    _settle?.cancel();
    _seen = false;
    if (url == null || url.isEmpty || !widget.trimTransparent) return;
    ArtCache.measure(url).then((source) async {
      if (!mounted || request != _request) return;
      if (source == null) {
        setState(() => _failed = true);
        widget.onFailed?.call();
        return;
      }
      final bounds = await ArtCache.trimBounds(url);
      if (!mounted || request != _request) return;
      setState(() {
        _source = source;
        _trimBounds = bounds;
      });
    });
  }

  Widget _onError(BuildContext context, Object error, StackTrace? stack) {
    final request = _request;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _failed || request != _request) return;
      setState(() => _failed = true);
      widget.onFailed?.call();
    });
    return const SizedBox.expand();
  }

  @override
  Widget build(BuildContext context) {
    final url = widget.url;
    if (_failed || url == null || url.isEmpty) return const SizedBox.expand();
    if (!PicturesAwake.of(context)) {
      _seen = false;
      return const SizedBox.expand();
    }
    if (widget.trimTransparent) {
      final source = _source;
      if (source == null) return const SizedBox.expand();
      return TrimmedArt(
        url: url,
        size: source,
        bounds: _trimBounds,
        alignment: widget.alignment,
        errorBuilder: _onError,
      );
    }
    final dpr = MediaQuery.devicePixelRatioOf(context);
    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth == 0 || constraints.maxHeight == 0) {
          return const SizedBox.expand();
        }
        final size = _steady(constraints.biggest);
        // Unpacked near the size it is shown in to keep memory low.
        final picture = ArtPicture(
          url,
          width: size.width.isFinite ? size.width * dpr : null,
          height: size.height.isFinite ? size.height * dpr : null,
          cover: widget.fit == BoxFit.cover,
          grow: !widget.scaled,
        );
        final sharp = !widget.scaled && _nextSize == null && picture.fits;
        return Image(
          key: ValueKey(url),
          image: picture,
          fit: widget.fit,
          alignment: widget.alignment,
          width: double.infinity,
          height: double.infinity,
          gaplessPlayback: true,
          filterQuality: sharp ? FilterQuality.none : FilterQuality.low,
          frameBuilder: (context, child, frame, ready) {
            if (!_seen && (ready || frame != null)) {
              _seen = true;
              if (!widget.scaled && !sharp) {
                // Only now it is known how large it is.
                WidgetsBinding.instance.addPostFrameCallback((_) {
                  if (mounted) setState(() {});
                });
              }
            }
            return ready
                ? child
                : AnimatedOpacity(
                    opacity: _seen ? 1 : 0,
                    duration: MediaQuery.disableAnimationsOf(context)
                        ? Duration.zero
                        : const Duration(milliseconds: 260),
                    curve: easeOutCubic,
                    child: child,
                  );
          },
          errorBuilder: _onError,
        );
      },
    );
  }
}

class TrimmedArt extends StatelessWidget {
  const TrimmedArt({
    super.key,
    required this.url,
    required this.size,
    required this.bounds,
    this.alignment = Alignment.center,
    this.errorBuilder,
  });

  final String url;
  final ArtSize size;
  final ArtBounds? bounds;
  final Alignment alignment;
  final ImageErrorWidgetBuilder? errorBuilder;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final rect = bounds ?? ArtBounds.full;
        final sourceWidth = size.width * rect.width;
        final sourceHeight = size.height * rect.height;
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
        final fullWidth = size.width * scale;
        final fullHeight = size.height * scale;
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
                  child: Image(
                    image: ArtPicture(
                      url,
                      width: fullWidth * dpr,
                      height: fullHeight * dpr,
                    ),
                    fit: BoxFit.fill,
                    gaplessPlayback: true,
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
