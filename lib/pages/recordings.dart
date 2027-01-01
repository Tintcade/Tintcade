import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';

import '../couch_mode/scale.dart';
import '../css.dart';
import '../game_library.dart' show Game, formatSizeBytes;
import '../open_files.dart';
import '../recordings.dart';
import '../tokens.dart';
import '../trailer.dart';
import '../widgets.dart';
import '../widgets/moving_picture.dart' show videoPlayer;
import '../widgets/trailer_view.dart';
import 'dialogs/sheet_dialog.dart';
import 'reader.dart' show openSheet;

/// Everything that was recorded, or only what was in [game].
Future<void> showRecordings(BuildContext context, {Game? game}) => openSheet(
      context,
      'Recordings',
      (_) => RecordingsPage(game: game),
    );

String _time(int ms) {
  final seconds = ms ~/ 1000;
  final rest = '${seconds % 60}'.padLeft(2, '0');
  if (seconds < 3600) return '${seconds ~/ 60}:$rest';
  return '${seconds ~/ 3600}:${'${seconds ~/ 60 % 60}'.padLeft(2, '0')}:$rest';
}

String _day(DateTime day) => '$day'.substring(0, 16);

/// Asks before something is deleted.
Future<bool> _sure(BuildContext context, String title, String text) async =>
    await showDialog<bool>(
      context: context,
      barrierColor: fade(C.scrim, .65),
      builder: (context) => AlertDialog(
        elevation: 0,
        shadowColor: Colors.transparent,
        surfaceTintColor: Colors.transparent,
        backgroundColor: C.surfaceContainerHigh,
        title: CssText(title),
        content: CssText(text),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const CssText('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const CssText('Delete'),
          ),
        ],
      ),
    ) ??
    false;

class RecordingsPage extends StatefulWidget {
  const RecordingsPage({super.key, this.game, this.load, this.stills});

  final Game? game;
  final Future<Recordings> Function()? load;
  final RecordingStills? stills;

  @override
  State<RecordingsPage> createState() => _RecordingsPageState();
}

class _RecordingsPageState extends State<RecordingsPage> {
  static const _tabs = ['Recordings', 'Clips'];
  static const _across = 3;
  static const _gap = 12.0;

  late final _stills = widget.stills ?? RecordingStills();
  Recordings? _all;
  String _tab = _tabs.first;
  bool _picked = false;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void dispose() {
    _stills.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final game = widget.game;
    final all = await (widget.load ??
        () => loadRecordings(name: game?.name, id: game?.steamId))();
    if (!mounted) return;
    setState(() {
      _all = all;
      if (!_picked && all.sessions.isEmpty && all.clips.isNotEmpty) {
        _tab = 'Clips';
      }
    });
  }

  Future<void> _open(BuildContext context, String name, Widget page) async {
    await openSheet(context, name, (_) => page);
  }

  Widget _session(BuildContext context, RecordingSession session) =>
      _RecordingCard(
        stills: _stills,
        picture: session.pieceAt(session.start + session.length ~/ 2).path,
        title: widget.game == null && session.game.isNotEmpty
            ? session.game
            : _day(session.started),
        detail: [
          if (widget.game == null && session.game.isNotEmpty)
            _day(session.started),
          formatSizeBytes(session.bytes),
        ].join(' · '),
        length: _time(session.length),
        running: session.running,
        onTap: () => unawaited(_open(
          context,
          'Recording',
          SessionPage(session: session, onChanged: _load),
        )),
      );

  Widget _clip(BuildContext context, RecordingClip clip) => _RecordingCard(
        stills: _stills,
        picture: clip.path,
        title: clip.name.replaceFirst(RegExp(r'\.mp4$'), ''),
        detail: [
          if (widget.game == null) clip.game,
          _day(clip.saved),
          formatSizeBytes(clip.bytes),
        ].join(' · '),
        onTap: () => unawaited(_open(
          context,
          'Clip',
          ClipPage(clip: clip, onChanged: _load),
        )),
      );

  @override
  Widget build(BuildContext context) {
    final all = _all;
    final sessions = _tab == _tabs.first;
    final count = sessions ? all?.sessions.length : all?.clips.length;
    final bytes = sessions
        ? all?.sessions.fold(0, (sum, one) => sum + one.bytes)
        : all?.clips.fold(0, (sum, one) => sum + one.bytes);
    return SheetDialog(
      title: widget.game == null
          ? 'Recordings'
          : 'Recordings of ${widget.game!.name}',
      width: 960,
      children: [
        PageTabs(
          tabs: _tabs,
          current: _tab,
          onPick: (tab) => setState(() {
            _tab = tab;
            _picked = true;
          }),
        ),
        const SizedBox(height: 14),
        Expanded(
          child: count == null || count == 0
              ? CssText(
                  count == null
                      ? 'Looking for your recordings…'
                      : sessions
                          ? 'There are no recordings yet. Choose “The whole '
                              'session” under Settings, Recording to keep '
                              'everything you play.'
                          : 'You have no clips yet. Save the last moments with '
                              'the clip shortcut of the overlay, or cut one out '
                              'of a recording.',
                  style: gs(15, lineHeight: 1.5, color: C.onSurfaceVariant),
                )
              : LayoutBuilder(
                  builder: (context, box) {
                    final width =
                        ((box.maxWidth - (_across - 1) * _gap) / _across)
                            .floorToDouble();
                    return ListView.builder(
                      itemCount: (count / _across).ceil() + 1,
                      itemBuilder: (context, row) {
                        if (row == 0) {
                          return Padding(
                            padding: const EdgeInsets.only(bottom: 10),
                            child: CssText(
                              'They use ${formatSizeBytes(bytes!)}.',
                              style: gs(14, color: C.onSurfaceVariant),
                            ),
                          );
                        }
                        final from = (row - 1) * _across;
                        return Padding(
                          padding: const EdgeInsets.only(bottom: _gap),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            spacing: _gap,
                            children: [
                              for (var at = from;
                                  at < math.min(from + _across, count);
                                  at++)
                                SizedBox(
                                  width: width,
                                  child: sessions
                                      ? _session(context, all!.sessions[at])
                                      : _clip(context, all!.clips[at]),
                                ),
                            ],
                          ),
                        );
                      },
                    );
                  },
                ),
        ),
      ],
    );
  }
}

/// A picture of a recording that is made when it comes into view.
class _Still extends StatefulWidget {
  const _Still({required this.stills, required this.path});

  final RecordingStills stills;
  final String path;

  @override
  State<_Still> createState() => _StillState();
}

class _StillState extends State<_Still> {
  ui.Image? _image;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void didUpdateWidget(_Still old) {
    super.didUpdateWidget(old);
    if (old.path == widget.path) return;
    widget.stills.forget(old.path);
    unawaited(_load());
  }

  Future<void> _load() async {
    final path = widget.path;
    final image = await widget.stills.of(path);
    if (!mounted || path != widget.path) return image?.dispose();
    if (image == null) return;
    final before = _image;
    setState(() => _image = image);
    before?.dispose();
  }

  @override
  void dispose() {
    widget.stills.forget(widget.path);
    _image?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ColoredBox(
        color: C.surfaceContainerHighest,
        child: _image == null
            ? Center(child: SymbolIcon('movie', color: C.onSurfaceVariant))
            : RawImage(image: _image, fit: BoxFit.cover),
      );
}

class _RecordingCard extends StatelessWidget {
  const _RecordingCard({
    required this.stills,
    required this.picture,
    required this.title,
    required this.detail,
    required this.onTap,
    this.length = '',
    this.running = false,
  });

  final RecordingStills stills;
  final String picture;
  final String title;
  final String detail;
  final String length;
  final bool running;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Pressable(
        onTap: onTap,
        focusRadius: S.m,
        semanticLabel: '$title, $detail',
        builder: (context, state) => CssBox(
          'recording',
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(
            color: state.hovered
                ? C.surfaceContainerHighest
                : C.surfaceContainerHigh,
            borderRadius: BorderRadius.circular(S.m),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              AspectRatio(
                aspectRatio: 16 / 9,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    _Still(stills: stills, path: picture),
                    if (length.isNotEmpty)
                      Align(
                        alignment: Alignment.bottomRight,
                        child: Container(
                          margin: const EdgeInsets.all(8),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: fade(Colors.black, .7),
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Text(
                            length,
                            style: gs(12, weight: 600, color: Colors.white),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    CssText.raw(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: gs(15, weight: 600, color: C.onSurface),
                    ),
                    CssText.raw(
                      detail,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: gs(13, color: C.onSurfaceVariant),
                    ),
                    if (running)
                      CssText(
                        'Still recording',
                        style: gs(13, weight: 600, color: C.primary),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      );
}

/// Plays [player], or says that this computer cannot.
class _Screen extends StatelessWidget {
  const _Screen({required this.player});

  final TrailerPlayer? player;

  @override
  Widget build(BuildContext context) {
    final player = this.player;
    Widget text(String words) => Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: CssText(
              words,
              textAlign: TextAlign.center,
              style: gs(15, lineHeight: 1.5, color: Colors.white),
            ),
          ),
        );
    return CssBox(
      'recording-screen',
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: Colors.black,
        borderRadius: BorderRadius.circular(S.m),
      ),
      child: player == null
          ? text('The video player of Tintcade is missing.')
          : ListenableBuilder(
              listenable: player,
              builder: (context, view) => player.failed
                  ? text('This video cannot be played. GStreamer may lack the '
                      'plugin for its codec.')
                  : view!,
              child: TrailerView(
                player: player,
                onLarge: () => unawaited(showTrailer(context, player)),
              ),
            ),
    );
  }
}

/// A saved clip.
class ClipPage extends StatefulWidget {
  const ClipPage({
    super.key,
    required this.clip,
    this.onChanged,
    this.program = videoPlayer,
  });

  final RecordingClip clip;
  final VoidCallback? onChanged;
  final String? Function() program;

  @override
  State<ClipPage> createState() => _ClipPageState();
}

class _ClipPageState extends State<ClipPage> {
  TrailerPlayer? _player;
  String _problem = '';
  bool _gone = false;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    final facts = await widget.clip.facts();
    if (!mounted) return;
    final program = widget.program();
    setState(() {
      if (facts == null) {
        _problem = 'This file is not a whole video.';
      } else if (program == null) {
        _problem = 'The video player of Tintcade is missing.';
      } else {
        _player = TrailerPlayer.file(
          path: widget.clip.path,
          width: facts.width,
          height: facts.height,
          length: facts.length,
          program: program,
        );
      }
    });
  }

  @override
  void dispose() {
    _player?.dispose();
    super.dispose();
  }

  Future<void> _delete() async {
    if (!await _sure(
      context,
      'Delete this clip?',
      '“${widget.clip.name}” goes into the trash.',
    )) {
      return;
    }
    if (!mounted) return;
    final player = _player;
    setState(() {
      _player = null;
      _gone = true;
      _problem = 'The clip was deleted.';
    });
    player?.dispose();
    try {
      await widget.clip.delete();
    } on IOException {
      if (mounted) {
        setState(() {
          _problem = 'The clip could not be deleted.';
          _gone = false;
        });
      }
    }
    widget.onChanged?.call();
  }

  @override
  Widget build(BuildContext context) => SheetDialog(
        title: widget.clip.name,
        width: 960,
        actions: [
          if (!couchMode.value)
            CssButton(
              label: 'Open folder',
              icon: 'folder_open',
              kind: CssButtonKind.tonal,
              onTap: () => unawaited(showInFiles(widget.clip.path)),
            ),
          CssButton(
            label: 'Delete',
            icon: 'delete',
            kind: CssButtonKind.text,
            enabled: !_gone,
            onTap: () => unawaited(_delete()),
          ),
        ],
        children: [
          Expanded(
            child: _problem.isNotEmpty
                ? CssText(
                    _problem,
                    style: gs(15, lineHeight: 1.5, color: C.onSurfaceVariant),
                  )
                : _player == null
                    ? const SizedBox()
                    : _Screen(player: _player),
          ),
          const SizedBox(height: 12),
          CssText.raw(
            '${widget.clip.game} · ${_day(widget.clip.saved)} · '
            '${formatSizeBytes(widget.clip.bytes)}',
            style: gs(14, color: C.onSurfaceVariant),
          ),
        ],
      );
}

/// A recorded session: watching it, and cutting clips out of it.
class SessionPage extends StatefulWidget {
  const SessionPage({
    super.key,
    required this.session,
    this.onChanged,
    this.program = videoPlayer,
    this.save = saveClip,
    this.stills,
  });

  final RecordingSession session;
  final VoidCallback? onChanged;
  final String? Function() program;
  final Future<String> Function(RecordingSession session, int from, int to)
      save;
  final RecordingStills? stills;

  @override
  State<SessionPage> createState() => _SessionPageState();
}

class _SessionPageState extends State<SessionPage> {
  /// How much of it is chosen at first, in milliseconds.
  static const _usual = 30000;

  /// So much before a moment shows how it came about.
  static const _before = 5000;

  late final _stills = widget.stills ?? RecordingStills();
  TrailerPlayer? _player;
  late int _from, _to;
  late int _viewFrom = _session.start, _viewTo = _session.end;
  bool _saving = false;
  bool _gone = false;
  String _said = '';
  String _saved = '';

  RecordingSession get _session => widget.session;

  @override
  void initState() {
    super.initState();
    _to = _session.end;
    _from = _session.snap(math.max(_session.start, _to - _usual));
    final program = widget.program();
    if (program == null) return;
    _player = TrailerPlayer.file(
      path: _session.folder,
      width: _session.width,
      height: _session.height,
      length: _session.end,
      program: program,
    );
  }

  @override
  void dispose() {
    _player?.dispose();
    _stills.dispose();
    super.dispose();
  }

  int get _position => (_player?.position ?? _session.start)
      .clamp(_session.start, _session.end);

  void _seek(int to) => _player
      ?.seek(to.clamp(_session.start, math.max(_session.start, _session.end)));

  /// Moves one end of the clip, which always holds at least one piece.
  void _choose({int? from, int? to}) => setState(() {
        _said = _saved = '';
        if (from != null) {
          _from = math.min(_session.snap(from), _session.pieces.last.from);
          if (_from >= _to) _to = _session.pieceAt(_from).to;
        }
        if (to != null) {
          _to = math.max(_session.snap(to), _session.pieces.first.to);
          if (_to <= _from) _from = _session.pieceAt(_to - 1).from;
        }
      });

  void _pick(RecordingMark mark) {
    _choose(from: mark.at - 3 * _before, to: mark.at + _before);
    if (_viewTo - _viewFrom < _session.length) _show(mark.at, 1);
    _seek(mark.at - _before);
  }

  /// Shows a part around [middle] that is [factor] times as long as now.
  void _show(int middle, double factor) {
    final least = math.min(20000, _session.length);
    final length = ((_viewTo - _viewFrom) * factor)
        .round()
        .clamp(least, _session.length);
    // What the pointer is on stays under it.
    final part = _viewTo == _viewFrom
        ? .5
        : ((middle - _viewFrom) / (_viewTo - _viewFrom)).clamp(0.0, 1.0);
    final from = (middle - (factor == 1 ? .5 : part) * length)
        .round()
        .clamp(_session.start, _session.end - length);
    setState(() {
      _viewFrom = from;
      _viewTo = from + length;
    });
  }

  Future<void> _save() async {
    setState(() {
      _saving = true;
      _said = _saved = '';
    });
    var said = '', saved = '';
    try {
      saved = await widget.save(_session, _from, _to);
      said = 'The clip was saved as “${saved.split('/').last}”.';
    } on String catch (problem) {
      said = problem;
    } catch (_) {
      said = 'The clip could not be saved.';
    }
    widget.onChanged?.call();
    if (!mounted) return;
    setState(() {
      _saving = false;
      _said = said;
      _saved = saved;
    });
  }

  Future<void> _delete() async {
    if (!await _sure(
      context,
      'Delete this recording?',
      'It frees ${formatSizeBytes(_session.bytes)}. Clips you saved from it '
          'stay.',
    )) {
      return;
    }
    if (!mounted) return;
    final player = _player;
    setState(() {
      _player = null;
      _gone = true;
      _said = 'The recording was deleted.';
      _saved = '';
    });
    player?.dispose();
    try {
      await _session.delete();
    } on IOException {
      if (mounted) setState(() => _said = 'The recording could not be deleted.');
    }
    widget.onChanged?.call();
  }

  Widget _tool(String icon, String label, VoidCallback onTap) => CssTip(
        message: label,
        child: Pressable(
          onTap: onTap,
          semanticLabel: label,
          builder: (context, state) => Container(
            width: 36,
            height: 36,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: state.hovered ? fade(C.onSurface, .1) : null,
              shape: BoxShape.circle,
            ),
            child: SymbolIcon(icon, color: C.onSurfaceVariant),
          ),
        ),
      );

  Widget _timeline() {
    Widget line(int at) => RecordingTimeline(
          session: _session,
          viewFrom: _viewFrom,
          viewTo: _viewTo,
          from: _from,
          to: _to,
          position: at,
          stills: _stills,
          onSeek: _seek,
          onFrom: (at) => _choose(from: at),
          onTo: (at) => _choose(to: at),
          onMark: _pick,
          onZoom: _show,
        );
    final player = _player;
    return player == null
        ? line(_position)
        : ListenableBuilder(
            listenable: player,
            builder: (context, _) => line(_position),
          );
  }

  @override
  Widget build(BuildContext context) {
    if (_gone) {
      return SheetDialog(
        title: 'Recording',
        children: [
          CssText(
            _said,
            style: gs(15, lineHeight: 1.5, color: C.onSurfaceVariant),
          ),
        ],
      );
    }
    return SheetDialog(
      title: _session.game.isEmpty ? 'Recording' : _session.game,
      width: 1040,
      actions: [
        if (!couchMode.value)
          CssButton(
            label: 'Open folder',
            icon: 'folder_open',
            kind: CssButtonKind.tonal,
            onTap: () => unawaited(showInFiles(_session.folder)),
          ),
        // The overlay would go on writing into it.
        if (!_session.running)
          CssButton(
            label: 'Delete',
            icon: 'delete',
            kind: CssButtonKind.text,
            onTap: () => unawaited(_delete()),
          ),
      ],
      children: [
        Expanded(child: _Screen(player: _player)),
        const SizedBox(height: 10),
        _timeline(),
        const SizedBox(height: 8),
        Row(
          spacing: 4,
          children: [
            _tool('first_page', 'Start the clip here',
                () => _choose(from: _position)),
            _tool('last_page', 'End the clip here',
                () => _choose(to: _position)),
            _tool('zoom_in', 'Show less of the recording',
                () => _show(_position, .5)),
            _tool('zoom_out', 'Show more of the recording',
                () => _show(_position, 2)),
            const SizedBox(width: 8),
            Expanded(
              child: CssText(
                _said.isNotEmpty
                    ? _said
                    : 'From ${_time(_from)} to '
                        '${_time(_to)}, '
                        '${((_to - _from) / 1000).round()} seconds. Clips are '
                        'cut to about a second, without losing quality.',
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: gs(13, lineHeight: 1.4, color: C.onSurfaceVariant),
              ),
            ),
            if (_saved.isNotEmpty && !couchMode.value)
              CssButton(
                label: 'Show the clip',
                icon: 'folder_open',
                kind: CssButtonKind.text,
                onTap: () => unawaited(showInFiles(_saved)),
              ),
            CssButton(
              label: _saving ? 'Saving…' : 'Save clip',
              icon: 'content_cut',
              enabled: !_saving,
              onTap: () => unawaited(_save()),
            ),
          ],
        ),
      ],
    );
  }
}

/// A part of a recording with its moments, and the two ends of a clip.
class RecordingTimeline extends StatefulWidget {
  const RecordingTimeline({
    super.key,
    required this.session,
    required this.viewFrom,
    required this.viewTo,
    required this.from,
    required this.to,
    required this.position,
    required this.stills,
    required this.onSeek,
    required this.onFrom,
    required this.onTo,
    required this.onMark,
    required this.onZoom,
  });

  final RecordingSession session;
  final int viewFrom, viewTo, from, to, position;
  final RecordingStills stills;
  final ValueChanged<int> onSeek, onFrom, onTo;
  final ValueChanged<RecordingMark> onMark;
  final void Function(int middle, double factor) onZoom;

  @override
  State<RecordingTimeline> createState() => _RecordingTimelineState();
}

class _RecordingTimelineState extends State<RecordingTimeline> {
  static const _height = 34.0;
  static const _marks = 26.0;
  static const _picture = Size(192, 108);
  static const _handle = 14.0;

  /// Below the pointer, in milliseconds.
  int? _under;
  final _place = OverlayPortalController();
  final _link = LayerLink();
  double _width = 1;

  int _at(double x) => (widget.viewFrom +
          (x / _width).clamp(0.0, 1.0) * (widget.viewTo - widget.viewFrom))
      .round();

  double _x(int at) =>
      (at - widget.viewFrom) / (widget.viewTo - widget.viewFrom) * _width;

  void _look(int? at) {
    if (at == _under) return;
    setState(() => _under = at);
    at == null ? _place.hide() : _place.show();
  }

  double _local(Offset global) =>
      (context.findRenderObject()! as RenderBox).globalToLocal(global).dx;

  static String _icon(String kind) => switch (kind) {
        'achievement' => 'emoji_events',
        'screenshot' => 'image',
        _ => 'bookmark',
      };

  static String _name(RecordingMark mark) => mark.text.isNotEmpty
      ? mark.text
      : switch (mark.kind) {
          'achievement' => 'Achievement',
          'screenshot' => 'Screenshot',
          _ => 'Moment',
        };

  Widget _end(String label, int at, ValueChanged<int> onMove) => Positioned(
        left: _x(at) - _handle / 2,
        top: _marks,
        width: _handle,
        height: _height,
        child: Semantics(
          slider: true,
          label: label,
          value: _time(at),
          increasedValue: _time(at + 1000),
          decreasedValue: _time(at - 1000),
          onIncrease: () => onMove(at + 1000),
          onDecrease: () => onMove(at - 1000),
          child: MouseRegion(
            cursor: SystemMouseCursors.resizeColumn,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              excludeFromSemantics: true,
              dragStartBehavior: DragStartBehavior.down,
              onHorizontalDragUpdate: (details) {
                final to = _at(_local(details.globalPosition));
                _look(to);
                onMove(to);
              },
              onHorizontalDragEnd: (_) => _look(null),
              onHorizontalDragCancel: () => _look(null),
              child: CssBox(
                'recording-end',
                margin: const EdgeInsets.symmetric(horizontal: 3),
                decoration: BoxDecoration(
                  color: C.primary,
                  borderRadius: BorderRadius.circular(4),
                ),
              ),
            ),
          ),
        ),
      );

  Widget _bubble(BuildContext context) {
    final at = _under;
    if (at == null) return const SizedBox();
    final left = (_x(at) - _picture.width / 2)
        .clamp(0.0, math.max<double>(0.0, _width - _picture.width));
    return Positioned(
      width: _picture.width,
      child: CompositedTransformFollower(
        link: _link,
        followerAnchor: Alignment.bottomLeft,
        offset: Offset(left, -4),
        child: IgnorePointer(
          child: CssBox(
            'recording-peek',
            height: _picture.height,
            clipBehavior: Clip.antiAlias,
            decoration: BoxDecoration(
              color: C.surfaceContainerHighest,
              borderRadius: BorderRadius.circular(S.s),
              border: Border.all(color: fade(C.onSurface, .2)),
            ),
            child: Stack(
              fit: StackFit.expand,
              children: [
                _Still(
                  stills: widget.stills,
                  path: widget.session.pieceAt(at).path,
                ),
                Align(
                  alignment: Alignment.bottomCenter,
                  child: Container(
                    margin: const EdgeInsets.all(6),
                    padding:
                        const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                    decoration: BoxDecoration(
                      color: fade(Colors.black, .7),
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Text(
                      _time(at),
                      style: gs(12, weight: 600, color: Colors.white),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => CompositedTransformTarget(
        link: _link,
        child: OverlayPortal(
          controller: _place,
          overlayChildBuilder: _bubble,
          child: LayoutBuilder(
            builder: (context, box) {
              _width = math.max(1, box.maxWidth);
              final left = _x(widget.from).clamp(0.0, _width);
              final right = _x(widget.to).clamp(0.0, _width);
              bool seen(int at) =>
                  at >= widget.viewFrom && at <= widget.viewTo;
              return SizedBox(
                height: _marks + _height,
                child: Listener(
                  onPointerSignal: (event) {
                    if (event is! PointerScrollEvent) return;
                    GestureBinding.instance.pointerSignalResolver.register(
                      event,
                      (_) => widget.onZoom(
                        _at(event.localPosition.dx),
                        event.scrollDelta.dy < 0 ? .7 : 1 / .7,
                      ),
                    );
                  },
                  child: Stack(
                    clipBehavior: Clip.none,
                    children: [
                      Positioned.fill(
                        top: _marks,
                        child: MouseRegion(
                          cursor: SystemMouseCursors.click,
                          onHover: (event) => _look(_at(event.localPosition.dx)),
                          onExit: (_) => _look(null),
                          child: GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onTapUp: (details) =>
                                widget.onSeek(_at(details.localPosition.dx)),
                            onHorizontalDragUpdate: (details) =>
                                _look(_at(details.localPosition.dx)),
                            onHorizontalDragEnd: (_) {
                              if (_under case final at?) widget.onSeek(at);
                              _look(null);
                            },
                            child: CssBox(
                              'recording-line',
                              clipBehavior: Clip.antiAlias,
                              decoration: BoxDecoration(
                                color: C.surfaceContainerHighest,
                                borderRadius: BorderRadius.circular(S.s),
                              ),
                              child: Stack(
                                children: [
                                  Positioned(
                                    left: left,
                                    width: math.max(0, right - left),
                                    top: 0,
                                    bottom: 0,
                                    child: CssBox(
                                      'recording-part',
                                      decoration: BoxDecoration(
                                        color: fade(C.primary, .3),
                                      ),
                                    ),
                                  ),
                                  if (seen(widget.position))
                                    Positioned(
                                      left: _x(widget.position) - 1,
                                      width: 2,
                                      top: 0,
                                      bottom: 0,
                                      child: ColoredBox(color: C.onSurface),
                                    ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                      for (final mark in widget.session.marks)
                        if (seen(mark.at))
                          Positioned(
                            left: (_x(mark.at) - 11).clamp(0.0, math.max<double>(0.0, _width - 22)),
                            top: 0,
                            width: 22,
                            height: 22,
                            child: CssTip(
                              message: _name(mark),
                              child: Pressable(
                                onTap: () => widget.onMark(mark),
                                semanticLabel: '${_name(mark)}, '
                                    '${_time(mark.at)}',
                                builder: (context, state) => SymbolIcon(
                                  _icon(mark.kind),
                                  size: state.hovered ? 22 : 18,
                                  color: C.primary,
                                ),
                              ),
                            ),
                          ),
                      if (seen(widget.from))
                        _end('Start of the clip', widget.from, widget.onFrom),
                      if (seen(widget.to))
                        _end('End of the clip', widget.to, widget.onTo),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
      );
}
