import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';

import 'background.dart';
import 'paths.dart';
import 'web.dart';

/// Some seconds of a trailer. [end] counts from its start, in milliseconds.
typedef TrailerPiece = ({Uri video, Uri? sound, int start, int end});

typedef TrailerFetch = Future<Uint8List> Function(Uri url);

/// Where the pieces of a trailer are, and how large its pictures are.
class TrailerStream {
  const TrailerStream({
    required this.width,
    required this.height,
    required this.videoHead,
    required this.soundHead,
    required this.pieces,
  });

  final int width;
  final int height;
  final Uri videoHead;
  final Uri? soundHead;
  final List<TrailerPiece> pieces;

  int get length => pieces.last.end;

  /// Reads the lists behind [url] (HLS). Of the sizes there are it takes the
  /// smallest that fills [height].
  static Future<TrailerStream> open(
    Uri url,
    double height,
    TrailerFetch fetch,
  ) async {
    Future<List<String>> lines(Uri url) async =>
        const LineSplitter().convert(utf8.decode(await fetch(url)));
    final main = await lines(url);
    final sizes = <({int width, int height, Uri list})>[];
    Uri? sound;
    for (var i = 0; i < main.length; i++) {
      final line = main[i];
      if (line.startsWith('#EXT-X-MEDIA:') && line.contains('TYPE=AUDIO')) {
        if (_quoted(line, 'URI') case final uri?) sound ??= url.resolve(uri);
      } else if (line.startsWith('#EXT-X-STREAM-INF:')) {
        final size = RegExp(r'RESOLUTION=(\d+)x(\d+)').firstMatch(line);
        if (size == null || i + 1 >= main.length) continue;
        sizes.add((
          width: int.parse(size[1]!),
          height: int.parse(size[2]!),
          list: url.resolve(main[i + 1].trim()),
        ));
      }
    }
    if (sizes.isEmpty) throw const FormatException('No video in the list');
    sizes.sort((a, b) => a.height.compareTo(b.height));
    // A little smaller cannot be told apart.
    final size = sizes.firstWhere(
      (size) => size.height >= height * .9,
      orElse: () => sizes.last,
    );
    final (videoList, soundList) = await (
      lines(size.list),
      sound == null ? Future.value(const <String>[]) : lines(sound),
    ).wait;
    final (videoHead, videos) = _pieces(size.list, videoList);
    final (soundHead, sounds) =
        sound == null ? (null, null) : _pieces(sound, soundList);
    if (videoHead == null || videos.isEmpty) {
      throw const FormatException('No pieces in the list');
    }
    // Both are cut at the same places.
    final heard = soundHead != null && sounds!.length == videos.length;
    var at = 0;
    return TrailerStream(
      width: size.width,
      height: size.height,
      videoHead: videoHead,
      soundHead: heard ? soundHead : null,
      pieces: [
        for (final (index, (piece, length)) in videos.indexed)
          (
            video: piece,
            sound: heard ? sounds[index].$1 : null,
            start: at,
            end: at += length,
          ),
      ],
    );
  }

  static String? _quoted(String line, String name) =>
      RegExp('$name="([^"]*)"').firstMatch(line)?[1];

  static (Uri?, List<(Uri, int)>) _pieces(Uri list, List<String> lines) {
    Uri? head;
    var length = 0;
    final pieces = <(Uri, int)>[];
    for (final line in lines.map((line) => line.trim())) {
      if (line.startsWith('#EXT-X-MAP:')) {
        if (_quoted(line, 'URI') case final uri?) head = list.resolve(uri);
      } else if (line.startsWith('#EXTINF:')) {
        final seconds =
            double.tryParse(line.substring(8).split(',').first) ?? 0;
        length = (seconds * 1000).round();
      } else if (line.isNotEmpty && !line.startsWith('#')) {
        if (length > 0) pieces.add((list.resolve(line), length));
        length = 0;
      }
    }
    return (head, pieces);
  }
}

/// How loud trailers are, remembered for the next one.
class TrailerVolume extends ChangeNotifier {
  int _percent = 70;
  bool _muted = false;
  bool _read = false;
  Timer? _save;

  int get percent => _muted ? 0 : _percent;

  void load() {
    if (_read) return;
    _read = true;
    try {
      final known = trailerVolumeFile().readAsStringSync().trim().split(' ');
      _percent = int.parse(known.first).clamp(1, 100);
      _muted = known.length > 1;
    } catch (_) {
      // Never changed.
    }
  }

  void set(int percent) {
    _muted = percent <= 0;
    if (!_muted) _percent = percent.clamp(1, 100);
    _changed();
  }

  void toggle() {
    _muted = !_muted;
    _changed();
  }

  void _changed() {
    notifyListeners();
    _save?.cancel();
    _save = Timer(const Duration(milliseconds: 500), () async {
      try {
        final file = trailerVolumeFile();
        await file.parent.create(recursive: true);
        await file.writeAsString(_muted ? '$_percent muted' : '$_percent');
      } on IOException {
        // It only counts until Tintcade is closed then.
      }
    });
  }
}

final trailerVolume = TrailerVolume();

/// Plays one trailer with its sound. The pieces are downloaded here, some
/// seconds ahead, and a small program decodes them. It is only there while the
/// trailer plays, and one picture is kept here.
class TrailerPlayer extends ChangeNotifier {
  TrailerPlayer({
    required this.url,
    required this.program,
    TrailerFetch? fetch,
  }) : _fetch = fetch ?? _download {
    trailerVolume
      ..load()
      ..addListener(_sendVolume);
  }

  /// Plays a clip or a recording of the user, [length] milliseconds long.
  TrailerPlayer.file({
    required String path,
    required int width,
    required int height,
    required int length,
    required this.program,
  }) : url = Uri.file(path),
       _file = path,
       _fetch = _download {
    _stream = TrailerStream(
      width: width,
      height: height,
      videoHead: url,
      soundHead: null,
      pieces: [(video: url, sound: null, start: 0, end: length)],
    );
    trailerVolume
      ..load()
      ..addListener(_sendVolume);
  }

  final Uri url;

  /// The program reads it by itself.
  String? _file;

  /// The helper that decodes videos.
  final String program;
  final TrailerFetch _fetch;

  static Future<Uint8List> _download(Uri url) async {
    final reply = await webGet(url, most: 32 << 20);
    if (reply.status != 200) throw HttpException('${reply.status}', uri: url);
    return reply.bytes;
  }

  /// What is seen of it. Everything else tells its own listeners.
  ValueListenable<ui.Image?> get picture => _picture;
  final _picture = ValueNotifier<ui.Image?>(null);

  TrailerStream? _stream;
  double _streamFor = 0;

  /// The length in milliseconds, 0 until it is known.
  int get length => _stream?.length ?? 0;

  /// Where it is, in milliseconds.
  int get position => _position;
  int _position = 0;

  /// The user wants it to play.
  bool get playing => _playing;
  bool _playing = true;

  /// It is hidden, and goes on once it is not.
  bool _held = false;

  bool get waiting => _waiting;
  bool _waiting = true;

  bool get ended => _ended;
  bool _ended = false;

  /// It cannot be played at all.
  bool get failed => _failed;
  bool _failed = false;

  /// There is nothing to play the sound with.
  bool get silent => _silent;
  bool _silent = false;

  ui.Size _place = ui.Size.zero;
  Process? _process;
  StreamSubscription<List<int>>? _output;
  int _run = 0;
  bool _active = false;
  bool _disposed = false;

  /// The program does not stay for something that stands still.
  Timer? _rest;
  static const _restAfter = Duration(seconds: 20);

  /// Shows it in [place], in pixels. Another size starts it again where it is.
  void fit(ui.Size place) {
    if (place.isEmpty || _disposed || _failed) return;
    final before = _place;
    _place = place;
    if (before.isEmpty) {
      if (!_held) unawaited(_start(_position));
      return;
    }
    if ((before.width - place.width).abs() < 24 &&
        (before.height - place.height).abs() < 24) {
      return;
    }
    if (_active) unawaited(_start(_position));
  }

  void toggle() {
    if (_failed) return;
    if (_ended) {
      _playing = true;
      seek(0);
      return;
    }
    _playing = !_playing;
    _goOn();
  }

  /// Stops for as long as nobody can see it.
  void hold(bool held) {
    if (held == _held) return;
    _held = held;
    _goOn();
  }

  void _goOn() {
    if (_disposed) return;
    final stands = !_playing || _held;
    _rest?.cancel();
    _tellPause();
    if (stands) {
      _rest = Timer(_restAfter, _stop);
    } else if (!_active && !_ended && !_failed && !_place.isEmpty) {
      unawaited(_start(_position));
    }
    _changed();
  }

  void seek(int to) {
    if (_failed || _place.isEmpty) return;
    // The very end has no picture.
    final last = length == 0 ? 0 : length - 200;
    unawaited(_start(to.clamp(0, last < 0 ? 0 : last)));
  }

  void _tellPause() => _send('S', !_playing || _held ? 1 : 0);

  void _sendVolume() {
    _send('L', trailerVolume.percent);
    _changed();
  }

  void _changed() {
    if (_disposed) return;
    otherSound.set(
      this,
      _playing && !_held && !_ended && !_failed && trailerVolume.percent > 0,
    );
    notifyListeners();
  }

  void _stop() {
    _run++;
    _active = false;
    unawaited(_output?.cancel());
    _output = null;
    _process?.kill(ProcessSignal.sigkill);
    _process = null;
  }

  void _give(int run) {
    if (run != _run || _disposed) return;
    _stop();
    // What was seen of it stays, but nothing more comes.
    if (_picture.value == null) {
      _failed = true;
    } else {
      _ended = true;
    }
    _waiting = false;
    _changed();
  }

  void _send(String what, int value, [List<Uint8List> bytes = const []]) {
    final process = _process;
    if (process == null) return;
    process.stdin.add(
      Uint32List.fromList([what.codeUnitAt(0), value]).buffer.asUint8List(),
    );
    bytes.forEach(process.stdin.add);
  }

  Future<void> _start(int from) async {
    _stop();
    _active = true;
    final run = _run;
    _position = from;
    _ended = false;
    _waiting = true;
    _changed();
    try {
      var stream = _stream;
      if (stream == null ||
          (_file == null && _streamFor != _place.height)) {
        final height = _place.height;
        stream = await TrailerStream.open(url, height, _fetch);
        if (run != _run) return;
        _stream = stream;
        _streamFor = height;
      }
      final scale = [
        _place.width / stream.width,
        _place.height / stream.height,
        1.0,
      ].reduce((a, b) => a < b ? a : b);
      final width = (stream.width * scale).round();
      final height = (stream.height * scale).round();
      final process = await Process.start(program, [
        _file == null ? '--trailer' : '--file',
        '$width',
        '$height',
        '$from',
        '${trailerVolume.percent}',
        ?_file,
      ]);
      if (run != _run) {
        process.kill(ProcessSignal.sigkill);
        return;
      }
      _process = process;
      unawaited(process.stderr.drain<void>());
      // It may already be gone.
      unawaited(process.stdin.done.catchError((_) {}));
      if (!_playing || _held) _tellPause();
      var next = stream.pieces.indexWhere((piece) => piece.end > from);
      if (next < 0) next = stream.pieces.length - 1;
      _read(process, stream, width, height, next, run);
    } catch (_) {
      _give(run);
    }
  }

  void _read(
    Process process,
    TrailerStream stream,
    int width,
    int height,
    int next,
    int run,
  ) {
    final head = Uint8List(8);
    final numbers = head.buffer.asUint32List();
    final picture = Uint8List(width * height * 4);
    var first = true;
    var filled = 0;
    var inPicture = false;
    var shown = -1;
    Future<void> more = Future.value();

    void handle() {
      switch (String.fromCharCode(numbers[0])) {
        case 'P':
          inPicture = true;
          _position = numbers[1];
        case 'N':
          final index = next++;
          final heads = first;
          first = false;
          more = more.then((_) => _sendPiece(stream, index, heads, run));
        case 'B':
          _waiting = numbers[1] == 1;
          _changed();
        case 'Q':
          _silent = true;
          _changed();
        case 'E':
          _stop();
          _position = stream.length;
          _ended = true;
          _waiting = false;
          _changed();
      }
    }

    void show() {
      _output?.pause();
      final reading = _output;
      ui.decodeImageFromPixels(
        picture,
        width,
        height,
        ui.PixelFormat.bgra8888,
        (image) {
          // The engine has its own copy now.
          reading?.resume();
          if (run != _run || _disposed) {
            image.dispose();
            return;
          }
          final before = _picture.value;
          _picture.value = image;
          before?.dispose();
          // The time needs no more than that.
          final step = _position ~/ 250;
          if (_waiting || step != shown) {
            shown = step;
            _waiting = false;
            _changed();
          }
        },
      );
    }

    _output = process.stdout.listen(
      (chunk) {
        var at = 0;
        while (at < chunk.length && run == _run) {
          final target = inPicture ? picture : head;
          final left = target.length - filled;
          final count = left < chunk.length - at ? left : chunk.length - at;
          target.setRange(filled, filled + count, chunk, at);
          filled += count;
          at += count;
          if (filled < target.length) return;
          filled = 0;
          if (inPicture) {
            inPicture = false;
            show();
          } else {
            handle();
          }
        }
      },
      onDone: () => _give(run),
      onError: (_) => _give(run),
    );
  }

  Future<void> _sendPiece(
    TrailerStream stream,
    int index,
    bool heads,
    int run,
  ) async {
    if (run != _run) return;
    if (index >= stream.pieces.length) {
      _send('X', 0);
      return;
    }
    final piece = stream.pieces[index];
    Future<Uint8List> get(Uri url) async {
      try {
        return await _fetch(url);
      } catch (_) {
        // Once more, since a connection is lost now and then.
        await Future<void>.delayed(const Duration(seconds: 1));
        if (run != _run) rethrow;
        return _fetch(url);
      }
    }

    try {
      final (video, sound) = await (
        Future.wait([if (heads) get(stream.videoHead), get(piece.video)]),
        Future.wait([
          if (piece.sound case final sound?) ...[
            if (heads) get(stream.soundHead!),
            get(sound),
          ],
        ]),
      ).wait;
      if (run != _run) return;
      int size(List<Uint8List> parts) =>
          parts.fold(0, (sum, part) => sum + part.length);
      _send('V', size(video), video);
      if (sound.isNotEmpty) _send('A', size(sound), sound);
      _send('T', piece.end);
    } catch (_) {
      _give(run);
    }
  }

  @override
  void dispose() {
    _stop();
    _rest?.cancel();
    _disposed = true;
    trailerVolume.removeListener(_sendVolume);
    otherSound.set(this, false);
    _picture.value?.dispose();
    _picture.dispose();
    super.dispose();
  }
}
