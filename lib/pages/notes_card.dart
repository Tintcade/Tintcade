import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../css.dart';
import '../game_action.dart' show gameSessions;
import '../game_library.dart';
import '../notifications.dart';
import '../steam.dart';
import '../tokens.dart';
import '../widgets.dart';
import 'store_extras.dart' show StoreCard;

typedef GameNote = ({String id, String text});

/// A note as it is read, without the marks the overlay writes it with. Its
/// pictures are left out.
String noteText(String markdown) => markdown
    .replaceAll(RegExp(r'!\[[^\]]*\]\([^)]*\)'), '')
    .split('\n')
    .map((line) => line
        .replaceFirst(RegExp(r'^\s*- \[[xX]\] '), '☑ ')
        .replaceFirst(RegExp(r'^\s*- \[ \] '), '☐ ')
        .replaceFirst(RegExp(r'^#{1,6} '), '')
        .replaceAllMapped(RegExp(r'\*\*(.+?)\*\*'), (match) => match[1]!)
        .replaceAllMapped(RegExp(r'\*(.+?)\*'), (match) => match[1]!))
    .join('\n')
    .trim();

/// The pictures of a note, which the overlay put there.
List<String> notePictures(String markdown) => [
      for (final match
          in RegExp(r'!\[[^\]]*\]\((/[^)]*)\)').allMatches(markdown))
        match[1]!,
    ];

/// The notes of a game. They are the ones of the overlay's Notes panel.
class NotesCard extends StatefulWidget {
  const NotesCard({
    super.key,
    required this.game,
    this.store,
    this.steamNotes = steamGameNotes,
  });

  final Game game;
  final OverlayStore? store;

  /// Those written in Steam's own overlay, which are only shown.
  final Future<List<({String title, String text})>> Function(int appid)
      steamNotes;

  @override
  State<NotesCard> createState() => _NotesCardState();
}

class _NotesCardState extends State<NotesCard> {
  late final _store = widget.store ?? OverlayStore();
  late final int _appid = steamOverlayGameInfo(widget.game).appid;
  final _text = TextEditingController();
  final _focus = FocusNode();
  var _notes = const <GameNote>[];
  var _fromSteam = const <({String title, String text})>[];

  /// The note that is written on.
  String? _open;

  /// The note that is about to be deleted.
  String? _asked;
  Timer? _saving;

  @override
  void initState() {
    super.initState();
    _notes = _store.readNotes(_appid);
    gameSessions.addListener(_reload);
    unawaited(_loadSteam());
  }

  @override
  void dispose() {
    gameSessions.removeListener(_reload);
    _save();
    _text.dispose();
    _focus.dispose();
    super.dispose();
  }

  Future<void> _loadSteam() async {
    final appid = widget.game.steamId;
    if (appid == null) return;
    final notes = await widget.steamNotes(appid);
    if (mounted && notes.isNotEmpty) setState(() => _fromSteam = notes);
  }

  /// The overlay may have written something while the game was running.
  void _reload() {
    if (!mounted || _open != null) return;
    setState(() => _notes = _store.readNotes(_appid));
  }

  void _write(String id) {
    _save();
    setState(() {
      _asked = null;
      _open = id;
      _text.text =
          _notes.where((note) => note.id == id).firstOrNull?.text ?? '';
    });
    _focus.requestFocus();
  }

  void _add() {
    // Counted like in the overlay, where the first one has no number.
    var last = 1;
    for (final note in _notes) {
      final number = int.tryParse(note.id) ?? 1;
      if (number > last) last = number;
    }
    _write(_notes.isEmpty ? '' : '${last + 1}');
  }

  void _changed(String _) {
    _saving?.cancel();
    _saving = Timer(const Duration(milliseconds: 800), _save);
  }

  /// Whether it was said already that notes cannot be saved.
  bool _told = false;

  void _keep(Future<bool> writing) => unawaited(writing.then((saved) {
        if (!saved && !_told) {
          notifications.notify(
            title: widget.game.name,
            body: 'Could not save the note. The disk may be full.',
            icon: 'error',
          );
        }
        _told = !saved;
      }));

  void _save() {
    _saving?.cancel();
    final id = _open;
    if (id == null) return;
    final text = _text.text.trim().isEmpty ? '' : _text.text;
    final before = _notes.where((note) => note.id == id).firstOrNull?.text;
    if (text == (before ?? '')) return;
    _notes = [
      if (text.isNotEmpty) (id: id, text: text),
      for (final note in _notes)
        if (note.id != id) note,
    ];
    _keep(_store.writeNote(_appid, text, id: id));
  }

  void _close() {
    _save();
    setState(() => _open = null);
  }

  void _delete(String id) {
    _saving?.cancel();
    _keep(_store.writeNote(_appid, '', id: id));
    setState(() {
      _open = _asked = null;
      _notes = [
        for (final note in _notes)
          if (note.id != id) note,
      ];
    });
  }

  Widget _box({required Widget child, Color? color}) => CssBox(
        'game-note',
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        decoration: BoxDecoration(
          color: color ?? C.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(S.m),
        ),
        child: child,
      );

  Widget _editor(String id) => _box(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              controller: _text,
              focusNode: _focus,
              minLines: 3,
              maxLines: 12,
              maxLength: 20000,
              onChanged: _changed,
              style: gs(15, lineHeight: 1.45, color: C.onSurface),
              decoration: InputDecoration(
                hintText: tr('Write a note…'),
                hintStyle: gs(15, color: C.onSurfaceVariant),
                border: InputBorder.none,
                counterText: '',
                isDense: true,
              ),
            ),
            const SizedBox(height: 6),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              spacing: 8,
              children: [
                CssButton(
                  label: 'Delete',
                  kind: CssButtonKind.text,
                  onTap: () => _delete(id),
                ),
                CssButton(
                  label: 'Done',
                  kind: CssButtonKind.tonal,
                  onTap: _close,
                ),
              ],
            ),
          ],
        ),
      );

  Widget _note(GameNote note) {
    final text = noteText(note.text);
    final pictures = notePictures(note.text);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 4,
      children: [
        Expanded(
          child: Pressable(
            onTap: () => _write(note.id),
            focusRadius: S.m,
            semanticLabel: 'Edit the note',
            builder: (context, state) => _box(
              color: state.hovered || state.focused
                  ? mix(C.onSurface, .08, C.surfaceContainerHighest)
                  : null,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: 10,
                children: [
                  if (text.isNotEmpty)
                    CssText(
                      text,
                      maxLines: 12,
                      overflow: TextOverflow.ellipsis,
                      style: gs(15, lineHeight: 1.45, color: C.onSurface),
                    ),
                  if (pictures.isNotEmpty)
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        for (final path in pictures.take(6))
                          ClipRRect(
                            borderRadius: BorderRadius.circular(S.s),
                            child: Image.file(
                              File(path),
                              height: 90,
                              cacheHeight: 180,
                              errorBuilder: (_, _, _) =>
                                  const SizedBox.shrink(),
                            ),
                          ),
                      ],
                    ),
                ],
              ),
            ),
          ),
        ),
        CssButton(
          label: _asked == note.id ? 'Delete it?' : 'Delete',
          kind: CssButtonKind.text,
          onTap: _asked == note.id
              ? () => _delete(note.id)
              : () => setState(() => _asked = note.id),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final open = _open;
    final fresh = open != null && !_notes.any((note) => note.id == open);
    return StoreCard(
      'game-notes',
      title: 'Notes',
      end: open == null
          ? CssButton(
              label: 'New note',
              icon: 'add',
              kind: CssButtonKind.tonal,
              onTap: _add,
            )
          : null,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 8,
        children: [
          if (fresh) _editor(open),
          for (final note in _notes)
            note.id == open ? _editor(note.id) : _note(note),
          if (_notes.isEmpty && !fresh && _fromSteam.isEmpty)
            CssText(
              'Keep what you want to remember about this game. The overlay '
              'shows the same notes while you play.',
              style: gs(14, lineHeight: 1.45, color: C.onSurfaceVariant),
            ),
          for (final note in _fromSteam)
            _box(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: 4,
                children: [
                  CssText(
                    'From Steam · ${note.title}',
                    style: gs(13, weight: 600, color: C.onSurfaceVariant),
                  ),
                  CssText.raw(
                    note.text,
                    maxLines: 12,
                    overflow: TextOverflow.ellipsis,
                    style: gs(15, lineHeight: 1.45, color: C.onSurface),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}
