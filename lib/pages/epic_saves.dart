import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../background.dart';
import '../css.dart';
import '../epic.dart';
import '../game_library.dart';
import '../notifications.dart';
import '../platform.dart';
import '../tokens.dart';
import '../widgets.dart';
import 'dialogs/picker_dialog.dart';
import 'dialogs/sheet_dialog.dart';
import 'reader.dart' show openSheet;

/// Whether Epic can keep the saves of [game] from here.
bool hasEpicSaves(Game game) =>
    game.epic?.cloudSaves == true &&
    game.epic?.installPath != null &&
    !startsThroughSteam(game);

Future<void> showEpicSaves(BuildContext context, Game game) =>
    openSheet(context, 'Cloud saves', (_) => EpicSavesDialog(game: game));

String _when(int time) => time == 0
    ? 'None'
    : '${DateTime.fromMillisecondsSinceEpoch(time * 1000)}'.substring(0, 16);

/// Asks which saves to keep: true for those here, null when undecided.
Future<bool?> _askWhich(
  BuildContext context,
  String title,
  EpicSaveCheck found,
) =>
    showDialog<bool>(
      context: context,
      barrierColor: fade(C.scrim, .65),
      builder: (context) => PickerDialog(
        title: 'Which saves do you want?',
        description: 'The saves of $title changed on this computer and in '
            'Epic’s cloud. Tintcade keeps a copy of the ones you do not pick.',
        children: [
          for (final (label, icon, time, value) in [
            ('This computer', 'storage', found.here, true),
            ('Epic’s cloud', 'cloud', found.cloud, false),
          ])
            if (time > 0)
              PickerOption(
                label: label,
                leading:
                    SymbolIcon(icon, size: 22, color: C.onSurfaceVariant),
                trailing: CssText(_when(time),
                    style: gs(13, color: C.onSurfaceVariant)),
                onTap: () => Navigator.pop(context, value),
              ),
        ],
      ),
    );

/// Gets the newest saves before a game starts. False when the user was asked
/// which to keep and did not say.
Future<bool> settleEpicSaves(
  BuildContext context,
  Game game, {
  EpicSaves? saves,
}) async {
  final app = game.epic?.app;
  if (app == null || !hasEpicSaves(game)) return true;
  final cloud = saves ?? epicSaves;
  if (!(await cloud.setup(app)).on) return true;
  try {
    final found = await cloud.sync(app);
    if (found.state != EpicSaveState.conflict) return true;
    if (!context.mounted) return false;
    final here = await _askWhich(context, game.name, found);
    if (here == null) return false;
    await cloud.keep(app, found, here: here);
  } catch (error) {
    notifications.notify(
      title: game.name,
      body: 'Started without the cloud saves. ${errorText(error)}',
      icon: 'cloud_off',
    );
  }
  return true;
}

/// Uploads the saves once a game was closed.
Future<void> uploadEpicSaves(
  Game game, {
  EpicSaves? saves,
  Duration wait = const Duration(seconds: 3),
}) async {
  final app = game.epic?.app;
  if (app == null || !hasEpicSaves(game)) return;
  final cloud = saves ?? epicSaves;
  final work = Object();
  backgroundWork.set(work, true);
  try {
    if (!(await cloud.setup(app)).on) return;
    // Some games write a last time on their way out.
    await Future<void>.delayed(wait);
    final found = await cloud.sync(app);
    if (found.state == EpicSaveState.conflict) {
      notifications.notify(
        title: game.name,
        body: 'The saves in Epic’s cloud changed too. '
            'You are asked which to keep when you play again.',
        icon: 'cloud_off',
      );
    }
  } catch (error) {
    notifications.notify(
      title: game.name,
      body: 'The saves were not uploaded. ${errorText(error)}',
      icon: 'cloud_off',
    );
  } finally {
    backgroundWork.set(work, false);
  }
}

/// Where a game keeps its saves, and whether Epic's cloud gets them.
class EpicSavesDialog extends StatefulWidget {
  const EpicSavesDialog({
    super.key,
    required this.game,
    this.saves,
    this.pick = _pickFolder,
  });

  final Game game;
  final EpicSaves? saves;
  final Future<String?> Function() pick;

  static Future<String?> _pickFolder() => pickFolder(title: 'Saves folder');

  @override
  State<EpicSavesDialog> createState() => _EpicSavesDialogState();
}

class _EpicSavesDialogState extends State<EpicSavesDialog> {
  EpicSaveSetup? _setup;
  List<EpicSaveBackup> _backups = const [];

  /// A folder that was found or picked, and not agreed to yet.
  String _path = '';
  String _error = '';
  String _said = '';
  bool _busy = true;

  /// The copy that is about to be put back.
  EpicSaveBackup? _asked;

  EpicSaves get _saves => widget.saves ?? epicSaves;
  String get _app => widget.game.epic!.app;

  @override
  void initState() {
    super.initState();
    unawaited(_do(() async {
      final setup = await _saves.setup(_app);
      if (mounted) setState(() => _setup = setup);
      if (setup.path.isEmpty) _path = await _saves.findPath(_app);
      return '';
    }));
  }

  Future<void> _do(Future<String> Function() work) async {
    setState(() {
      _busy = true;
      _error = _said = '';
    });
    try {
      _said = await work();
    } catch (error) {
      _error = errorText(error);
    }
    try {
      final setup = await _saves.setup(_app);
      final backups = await _saves.backups(_app);
      if (!mounted) return;
      _setup = setup;
      _backups = backups;
    } catch (error) {
      if (_error.isEmpty) _error = errorText(error);
    }
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _pick() async {
    try {
      final path = await widget.pick();
      if (path != null && mounted) setState(() => _path = path);
    } catch (error) {
      if (mounted) setState(() => _error = errorText(error));
    }
  }

  void _accept() {
    final path = _path;
    unawaited(_do(() async {
      await _saves.usePath(_app, path);
      await _saves.turn(_app, true);
      _path = '';
      return 'On from now on. Sync now, or just play.';
    }));
  }

  Future<String> _sync() async {
    final found = await _saves.sync(_app);
    switch (found.state) {
      case EpicSaveState.none:
        return 'There are no saves yet.';
      case EpicSaveState.same:
        return 'Everything is up to date.';
      case EpicSaveState.hereNewer:
        return 'Uploaded the saves of this computer.';
      case EpicSaveState.cloudNewer:
        return 'Got the newer saves from the cloud.';
      case EpicSaveState.conflict:
        if (!mounted) return '';
        final here = await _askWhich(context, widget.game.name, found);
        if (here == null) return 'Nothing was changed.';
        await _saves.keep(_app, found, here: here);
        return here
            ? 'Uploaded the saves of this computer.'
            : 'Got the saves from the cloud.';
    }
  }

  Widget _note(String text, {Color? color}) => CssText(text,
      style: gs(14, lineHeight: 20 / 14, color: color ?? C.onSurfaceVariant));

  Widget _folder(String path) => CssBox(
        'saves-folder',
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: C.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(S.l),
        ),
        child: Row(
          spacing: 12,
          children: [
            SymbolIcon('folder_open', size: 22, color: C.onSurfaceVariant),
            Expanded(
              child: CssText.raw(
                path.isEmpty ? tr('Not known') : path,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: gs(14, color: C.onSurface),
              ),
            ),
            CssButton(
              label: path.isEmpty ? 'Choose folder' : 'Change',
              kind: CssButtonKind.text,
              enabled: !_busy,
              onTap: () => unawaited(_pick()),
            ),
          ],
        ),
      );

  Widget _backup(EpicSaveBackup backup) => Row(
        spacing: 8,
        children: [
          Expanded(
            child: _note('Copy from ${'${backup.at}'.substring(0, 16)}'),
          ),
          if (_asked == backup) ...[
            CssButton(
              label: 'Keep mine',
              kind: CssButtonKind.text,
              onTap: () => setState(() => _asked = null),
            ),
            CssButton(
              label: 'Replace mine',
              kind: CssButtonKind.tonal,
              enabled: !_busy,
              onTap: () {
                _asked = null;
                unawaited(_do(() async {
                  await _saves.restore(_app, backup);
                  return 'The old saves are back.';
                }));
              },
            ),
          ] else
            CssButton(
              label: 'Put back',
              kind: CssButtonKind.text,
              enabled: !_busy,
              onTap: () => setState(() => _asked = backup),
            ),
        ],
      );

  @override
  Widget build(BuildContext context) {
    final setup = _setup;
    final known = setup != null && setup.path.isNotEmpty;
    return SheetDialog(
      title: 'Cloud saves of ${widget.game.name}',
      actions: [
        if (_path.isNotEmpty)
          CssButton(
            label: 'Use this folder',
            enabled: !_busy,
            onTap: _accept,
          )
        else if (known)
          CssButton(
            label: 'Sync now',
            enabled: !_busy,
            onTap: () => unawaited(_do(_sync)),
          ),
      ],
      children: [
        Expanded(
          child: ListView(
            children: [
              if (setup != null) ...[
                if (known && _path.isEmpty) ...[
                  ToggleRow(
                    label: 'Sync the saves',
                    title: 'Sync the saves',
                    detail: 'Before the game starts and after it is closed. '
                        '${setup.syncedAt == 0 ? 'Never synced yet.' : 'Last synced ${_when(setup.syncedAt)}.'}',
                    checked: setup.on,
                    onChanged: (_) => unawaited(_do(() async {
                      await _saves.turn(_app, !setup.on);
                      return '';
                    })),
                  ),
                  const SizedBox(height: 12),
                ],
                _folder(_path.isEmpty ? setup.path : _path),
                const SizedBox(height: 10),
                if (_path.isNotEmpty)
                  _note('Is this where the game keeps its saves? They are only '
                      'synced once you say so.')
                else if (!known && !_busy)
                  _note('Tintcade cannot tell where the saves are. Start the '
                      'game once, or choose the folder yourself.'),
              ],
              if (_busy) _note('Asking Epic…'),
              if (_said.isNotEmpty) _note(_said, color: C.primary),
              if (_error.isNotEmpty) _note(_error, color: C.error),
              if (_backups.isNotEmpty) ...[
                const SizedBox(height: 16),
                CssText('Saves that were replaced',
                    style: gs(16, weight: 600, color: C.onSurface)),
                const SizedBox(height: 4),
                for (final backup in _backups) _backup(backup),
              ],
            ],
          ),
        ),
      ],
    );
  }
}
