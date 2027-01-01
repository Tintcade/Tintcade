import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../css.dart';
import '../../game_library.dart';
import '../../notifications.dart';
import '../../paths.dart';
import '../../platform.dart';
import '../../steam.dart';
import '../../steam_deck.dart' show device;
import '../../store_install.dart';
import '../../tokens.dart';
import '../../widgets.dart';
import 'picker_dialog.dart';

/// Somewhere a game can go: one of Steam's folders, or any for Epic.
typedef InstallPlace = ({int? folder, String path, int free});

/// Lets the user choose a folder for [game] and see whether it fits. With
/// [move] the one it is in now is left out. Null when they changed their mind,
/// or [InstallJob.install] when the store does not say what there is.
Future<InstallJob?> chooseInstallPlace(
  BuildContext context,
  Game game,
  String store, {
  bool move = false,
}) async {
  final steam = store == 'Steam';
  final downloads = steam ? await steamApps.downloads() : null;
  if (!context.mounted) return null;
  if (steam && (downloads == null || downloads.folders.isEmpty)) {
    if (!move) return InstallJob.install;
    throw PlatformExceptionText('Open Steam and try again.');
  }
  return showDialog<InstallJob>(
    context: context,
    barrierColor: fade(C.scrim, 0.65),
    builder: (_) => _InstallDialog(
      game: game,
      steam: steam,
      move: move,
      folders: downloads?.folders ?? const [],
    ),
  );
}

class _InstallDialog extends StatefulWidget {
  const _InstallDialog({
    required this.game,
    required this.steam,
    required this.move,
    required this.folders,
  });

  final Game game;
  final bool steam;
  final bool move;
  final List<SteamFolder> folders;

  @override
  State<_InstallDialog> createState() => _InstallDialogState();
}

class _InstallDialogState extends State<_InstallDialog> {
  late List<InstallPlace> _places = _steamPlaces(widget.folders);
  InstallPlace? _picked;

  /// Null until it is known, 0 when the store does not say.
  int? _size;

  /// The folder the game is in now.
  int? _here;
  bool _adding = false;

  static List<InstallPlace> _steamPlaces(List<SteamFolder> folders) => [
        for (final folder in folders)
          (folder: folder.index, path: folder.path, free: folder.free),
      ];

  @override
  void initState() {
    super.initState();
    if (!widget.steam) unawaited(_epicPlaces());
    unawaited(_measure());
    if (!widget.move) _picked = _places.firstOrNull;
  }

  Future<void> _epicPlaces() async {
    final now = widget.game.epic?.installPath;
    final path = tintcadeAppsDir().path;
    if (widget.move && now != null && now.startsWith('$path/')) {
      for (final card in device.value.cards) {
        await _addPlace('$card/Tintcade', on: card);
      }
      return;
    }
    for (final card in device.value.cards) {
      if (widget.move && now != null && now.startsWith('$card/')) continue;
      await _addPlace('$card/Tintcade', on: card);
    }
    await _addPlace(path);
  }

  Future<void> _addPlace(String path, {String? on}) async {
    final free = await freeBytes(on ?? path);
    if (!mounted) return;
    final place = (folder: null, path: path, free: free ?? -1);
    setState(() {
      _places = [..._places.where((other) => other.path != path), place];
      _picked = place;
    });
  }

  Future<void> _measure() async {
    int? size;
    if (widget.steam) {
      final info = await steamApps.info(widget.game.steamId!);
      size = info?.size;
      if (widget.move && mounted) {
        setState(() {
          _here = info?.status.folder;
          _picked = _shown.firstOrNull;
        });
      }
    } else {
      try {
        size = await widget.game.epic?.size();
      } catch (_) {
        // It can go somewhere without it.
      }
    }
    if (mounted) setState(() => _size = size ?? 0);
  }

  List<InstallPlace> get _shown => [
        for (final place in _places)
          if (!widget.move || !widget.steam || place.folder != _here) place,
      ];

  Future<void> _add() async {
    if (_adding) return;
    setState(() => _adding = true);
    try {
      final path = await pickFolder(title: 'Choose a folder for games');
      if (path == null || !mounted) return;
      if (!widget.steam) return await _addPlace(path);
      final before = {for (final place in _places) place.folder};
      // Steam makes a folder of its own in there.
      await steamApps.addFolder(path);
      final now = await steamApps.downloads();
      if (!mounted || now == null) return;
      setState(() {
        _places = _steamPlaces(now.folders);
        _picked = _places
                .where((place) => !before.contains(place.folder))
                .firstOrNull ??
            _picked;
      });
    } catch (error) {
      notifications.notify(
        title: 'Could not add the folder',
        body: errorText(error),
        icon: 'error',
      );
    } finally {
      if (mounted) setState(() => _adding = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final size = _size;
    final picked = _picked;
    final shown = _shown;
    final short =
        picked != null && size != null && picked.free >= 0 && size > picked.free;
    return PickerDialog(
      title: '${widget.move ? 'Move' : 'Install'} ${widget.game.name}',
      description: switch (size) {
        null => 'Looking up its size…',
        0 => 'The store does not say how big it is.',
        _ => 'It takes ${formatSizeBytes(size)} on the disk.',
      },
      children: [
        for (final place in shown)
          PickerOption(
            label: place.path,
            selected: place == picked,
            leading: SymbolIcon('storage', size: 22, color: C.onSurfaceVariant),
            trailing: CssText(
              place.free >= 0 ? '${formatSizeBytes(place.free)} free' : '',
              style: gs(13, color: C.onSurfaceVariant),
            ),
            onTap: () => setState(() => _picked = place),
          ),
        PickerOption(
          label: _adding ? 'Choosing…' : 'Another folder…',
          leading: SymbolIcon('add', size: 22, color: C.onSurfaceVariant),
          onTap: () => unawaited(_add()),
        ),
        if (short)
          Padding(
            padding: const EdgeInsets.only(top: 4, bottom: 8),
            child: CssText(
              'It does not fit there.',
              style: gs(14, color: C.error),
            ),
          ),
        const SizedBox(height: 4),
        CssButton(
          label: widget.move ? 'Move' : 'Install',
          icon: widget.move ? 'folder_open' : 'download',
          enabled: picked != null && !short,
          onTap: picked == null || short
              ? null
              : () => Navigator.pop(
                    context,
                    InstallJob(
                      widget.move ? JobKind.move : JobKind.install,
                      folder: picked.folder,
                      path: widget.steam ? null : picked.path,
                    ),
                  ),
        ),
      ],
    );
  }
}
