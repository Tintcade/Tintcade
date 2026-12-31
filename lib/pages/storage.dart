import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../css.dart';
import '../download_queue.dart';
import '../game_library.dart';
import '../notifications.dart';
import '../paths.dart';
import '../platform.dart';
import '../steam.dart';
import '../storage.dart';
import '../store_install.dart';
import '../tokens.dart';
import '../uninstall_games.dart';
import '../widgets.dart';
import 'backup.dart';
import 'dialogs/picker_dialog.dart';
import 'dialogs/sheet_dialog.dart';
import 'dialogs/steam_loader.dart' show SteamHint;
import 'reader.dart' show openSheet;

typedef GamesJob = void Function(List<Game> games, InstallJob job);
typedef UninstallGames = Future<List<Game>> Function(
  BuildContext context,
  List<Game> games, {
  String size,
});

/// What is on which disk. [games] is asked again when something changed,
/// [onJobs] hands jobs to the download queue and [onRemoved] is told when games
/// were uninstalled.
Future<void> openStorage(
  BuildContext context, {
  required List<Game> Function() games,
  required DownloadQueue queue,
  required GamesJob onJobs,
  VoidCallback? onRemoved,
}) =>
    openSheet(
      context,
      'Storage',
      (_) => StoragePage(
        games: games,
        queue: queue,
        onJobs: onJobs,
        onRemoved: onRemoved,
      ),
    );

class StoragePage extends StatefulWidget {
  const StoragePage({
    super.key,
    required this.games,
    required this.queue,
    required this.onJobs,
    this.onRemoved,
    this.read = readStorage,
    this.measure = folderSize,
    this.space = diskSpace,
    this.uninstall = uninstallGames,
    this.places = _places,
    this.restore = askRestore,
  });

  final List<Game> Function() games;
  final DownloadQueue queue;
  final GamesJob onJobs;
  final VoidCallback? onRemoved;
  final Future<List<StorageFolder>> Function(List<Game> games) read;
  final Future<int?> Function(String path) measure;
  final Future<DiskSpace?> Function(String path) space;
  final UninstallGames uninstall;

  /// The folders games of Steam can be moved to, or of the other stores.
  final Future<List<MovePlace>> Function({required bool steam}) places;
  final Future<(Game, InstallJob)?> Function(
    BuildContext context,
    List<Game> games,
  ) restore;

  static Future<List<MovePlace>> _places({required bool steam}) async {
    if (!steam) {
      final path = tintcadeAppsDir().path;
      return [(folder: null, path: path, free: await freeBytes(path) ?? -1)];
    }
    final downloads = await steamApps.downloads();
    if (downloads == null) {
      throw PlatformExceptionText('Open Steam and try again.');
    }
    return [
      for (final folder in downloads.folders)
        (folder: folder.index, path: folder.path, free: folder.free),
    ];
  }

  @override
  State<StoragePage> createState() => _StoragePageState();
}

/// Somewhere games can go: one of Steam's libraries has a number.
/// [free] is less than nothing while it is not known.
typedef MovePlace = ({int? folder, String path, int free});

class _StoragePageState extends State<StoragePage> {
  List<StorageFolder>? _folders;
  final _picked = <int>{};
  bool _busy = false;

  /// So that only the last reading counts.
  int _reading = 0;
  late int _done = widget.queue.completed.length;

  @override
  void initState() {
    super.initState();
    widget.queue.addListener(_onQueue);
    unawaited(_read());
  }

  @override
  void dispose() {
    widget.queue.removeListener(_onQueue);
    super.dispose();
  }

  void _onQueue() {
    final done = widget.queue.completed.length;
    if (done == _done) return;
    _done = done;
    unawaited(_read());
  }

  Future<void> _read() async {
    final reading = ++_reading;
    try {
      final before = {
        for (final folder in _folders ?? const <StorageFolder>[])
          for (final game in folder.games) game.path: game.size,
      };
      final folders = await widget.read(widget.games());
      if (!mounted || reading != _reading) return;
      for (final folder in folders) {
        for (final game in folder.games) {
          game.size ??= before[game.path];
        }
        folder.sort();
      }
      final there = {
        for (final folder in folders)
          for (final game in folder.games) game.game.id,
      };
      setState(() {
        _folders = folders;
        _picked.retainAll(there);
      });
      // Only games of other stores, one at a time.
      for (final folder in folders) {
        for (final game in folder.games.toList()) {
          if (game.size != null) continue;
          final size = await widget.measure(game.path);
          if (!mounted || reading != _reading) return;
          setState(() {
            game.size = size;
            folder.sort();
          });
        }
      }
    } catch (error) {
      if (mounted && reading == _reading) {
        setState(() => _folders ??= const []);
        _tell(error);
      }
    }
  }

  void _tell(Object error) => notifications.notify(
        title: 'Storage',
        body: errorText(error),
        icon: 'error',
      );

  List<StoredGame> get _chosen => [
        for (final folder in _folders ?? const <StorageFolder>[])
          for (final game in folder.games)
            if (_picked.contains(game.game.id)) game,
      ];

  static int _sum(Iterable<StoredGame> games) =>
      games.fold(0, (sum, game) => sum + (game.size ?? 0));

  Future<void> _do(Future<void> Function() work) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await work();
    } catch (error) {
      _tell(error);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _uninstall() => _do(() async {
        final chosen = _chosen;
        final size = _sum(chosen);
        final gone = await widget.uninstall(
          context,
          [for (final item in chosen) item.game],
          size: size > 0 ? formatSizeBytes(size) : '',
        );
        if (gone.isEmpty) return;
        widget.onRemoved?.call();
        if (!mounted) return;
        final ids = {for (final game in gone) game.id};
        setState(() {
          _picked.removeAll(ids);
          for (final folder in _folders ?? const <StorageFolder>[]) {
            folder.games.removeWhere((item) => ids.contains(item.game.id));
          }
        });
        for (final folder in _folders ?? const <StorageFolder>[]) {
          final space = await widget.space(folder.path);
          if (!mounted) return;
          setState(() => folder.space = space ?? folder.space);
        }
      });

  Future<void> _move() => _do(() async {
        final chosen = _chosen;
        for (final steam in [true, false]) {
          final games = [
            for (final item in chosen)
              if ((installedStore(item.game) == 'Steam') == steam &&
                  installedStore(item.game) != null)
                item,
          ];
          if (games.isEmpty) continue;
          final places = await widget.places(steam: steam);
          if (!mounted) return;
          final place = await showDialog<MovePlace>(
            context: context,
            barrierColor: fade(C.scrim, .65),
            builder: (_) => _MoveDialog(
              games: games,
              places: places,
              steam: steam,
            ),
          );
          if (!mounted) return;
          if (place == null) continue;
          widget.onJobs(
            [
              for (final item in games)
                if (!item.path.startsWith('${place.path}/')) item.game,
            ],
            InstallJob(
              JobKind.move,
              folder: place.folder,
              path: place.folder == null ? place.path : null,
            ),
          );
        }
      });

  Future<void> _restore() => _do(() async {
        final job = await widget.restore(context, widget.games());
        if (job != null) widget.queue.install(job.$1, 'Steam', job.$2);
      });

  void _toggle(StoredGame item) => setState(() {
        if (!_picked.remove(item.game.id)) _picked.add(item.game.id);
      });

  @override
  Widget build(BuildContext context) {
    final folders = _folders;
    final chosen = _chosen;
    final size = _sum(chosen);
    final movable = chosen.any((item) => installedStore(item.game) != null);
    final rows = <Object>[
      for (final folder in folders ?? const <StorageFolder>[]) ...[
        folder,
        ...folder.games,
      ],
    ];
    return SheetDialog(
      title: 'Storage',
      width: 760,
      actions: [
        if (chosen.isEmpty)
          CssButton(
            label: 'Restore a backup',
            icon: 'refresh',
            kind: CssButtonKind.tonal,
            enabled: !_busy,
            onTap: () => unawaited(_restore()),
          )
        else ...[
          CssText(
            chosen.length == 1
                ? '1 game · ${formatSizeBytes(size)}'
                : '${chosen.length} games · ${formatSizeBytes(size)}',
            style: gs(14, color: C.onSurfaceVariant),
          ),
          if (movable)
            CssButton(
              label: 'Move',
              icon: 'folder_open',
              kind: CssButtonKind.tonal,
              enabled: !_busy,
              onTap: () => unawaited(_move()),
            ),
          CssButton(
            label: 'Uninstall',
            icon: 'delete',
            enabled: !_busy,
            onTap: () => unawaited(_uninstall()),
          ),
        ],
      ],
      children: [
        Expanded(
          child: folders == null
              ? SingleChildScrollView(
                  physics: const NeverScrollableScrollPhysics(),
                  child: Skeleton.rows(6),
                )
              : rows.isEmpty
                  ? const Center(
                      child: SteamHint('No installed games were found.'),
                    )
                  : ListView.builder(
                      itemCount: rows.length,
                      itemBuilder: (context, at) => switch (rows[at]) {
                        final StorageFolder folder =>
                          _Folder(folder, first: at == 0),
                        final StoredGame item => _GameRow(
                            item,
                            picked: _picked.contains(item.game.id),
                            onTap: () => _toggle(item),
                          ),
                        _ => const SizedBox.shrink(),
                      },
                    ),
        ),
      ],
    );
  }
}

/// A folder with how full its disk is.
class _Folder extends StatelessWidget {
  const _Folder(this.folder, {required this.first});

  final StorageFolder folder;
  final bool first;

  @override
  Widget build(BuildContext context) {
    final space = folder.space;
    final games = folder.size;
    final total = space?.total ?? 0;
    final used = space == null ? 0 : (space.total - space.free);
    double part(int bytes) => total > 0 ? (bytes / total).clamp(0, 1) : 0;
    return CssBox(
      'storage-folder',
      margin: EdgeInsets.only(top: first ? 0 : 18, bottom: 8),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: C.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(S.l),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            spacing: 10,
            children: [
              SymbolIcon('storage', size: 20, color: C.onSurfaceVariant),
              Expanded(
                child: CssText.raw(
                  folder.path,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: gs(16, weight: 600, color: C.onSurface),
                ),
              ),
              if (space != null)
                CssText(
                  '${formatSizeBytes(space.free)} free of '
                  '${formatSizeBytes(space.total)}',
                  style: gs(14, color: C.onSurfaceVariant),
                ),
            ],
          ),
          const SizedBox(height: 12),
          ClipRRect(
            borderRadius: BorderRadius.circular(S.full),
            child: SizedBox(
              height: 10,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  ColoredBox(color: C.surfaceContainerHighest),
                  FractionallySizedBox(
                    alignment: Alignment.centerLeft,
                    widthFactor: part(used),
                    child: ColoredBox(color: C.outline),
                  ),
                  FractionallySizedBox(
                    alignment: Alignment.centerLeft,
                    widthFactor: part(games),
                    child: ColoredBox(color: C.primary),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 8),
          CssText(
            folder.games.isEmpty
                ? 'No games are in here.'
                : folder.games.length == 1
                    ? 'One game takes ${formatSizeBytes(games)}.'
                    : '${folder.games.length} games take ${formatSizeBytes(games)}.',
            style: gs(14, color: C.onSurfaceVariant),
          ),
        ],
      ),
    );
  }
}

class _GameRow extends StatelessWidget {
  const _GameRow(this.item, {required this.picked, required this.onTap});

  final StoredGame item;
  final bool picked;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 4),
        child: Pressable(
          onTap: onTap,
          focusRadius: S.m,
          focusInside: true,
          semanticLabel: item.game.name,
          builder: (context, state) => CssBox(
            'storage-game',
            checked: picked,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              color: picked
                  ? C.secondaryContainer
                  : fade(C.onSurface, state.hovered || state.focused ? .08 : 0),
              borderRadius: BorderRadius.circular(S.m),
            ),
            child: Row(
              spacing: 12,
              children: [
                SymbolIcon(
                  picked ? 'check_circle' : 'circle',
                  size: 20,
                  color: picked ? C.primary : C.onSurfaceVariant,
                ),
                SizedBox(width: 32, height: 32, child: GameIcon(item.game)),
                Expanded(
                  child: CssText.raw(
                    item.game.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: gs(15,
                        weight: 500,
                        color: picked ? C.onSecondaryContainer : C.onSurface),
                  ),
                ),
                CssText(
                  item.size == null ? '…' : formatSizeBytes(item.size!),
                  style: gs(14, color: C.onSurfaceVariant),
                ),
              ],
            ),
          ),
        ),
      );
}

class _MoveDialog extends StatefulWidget {
  const _MoveDialog({
    required this.games,
    required this.places,
    required this.steam,
  });

  final List<StoredGame> games;
  final List<MovePlace> places;
  final bool steam;

  @override
  State<_MoveDialog> createState() => _MoveDialogState();
}

class _MoveDialogState extends State<_MoveDialog> {
  late final _places = [...widget.places];

  /// What has to be copied to get everything to [place].
  int _size(MovePlace place) => _StoragePageState._sum(widget.games.where(
        (item) => !item.path.startsWith('${place.path}/'),
      ));

  /// Whether something would go to [place], and not be there already.
  bool _moves(MovePlace place) =>
      widget.games.any((item) => !item.path.startsWith('${place.path}/'));

  Future<void> _other() async {
    final String? path;
    final int? free;
    try {
      path = await pickFolder(title: 'Choose a folder for games');
      if (path == null) return;
      free = await freeBytes(path);
    } catch (error) {
      notifications.notify(
        title: 'Could not choose a folder',
        body: errorText(error),
        icon: 'error',
      );
      return;
    }
    if (!mounted) return;
    setState(() {
      _places
        ..removeWhere((place) => place.path == path)
        ..add((folder: null, path: path!, free: free ?? -1));
    });
  }

  @override
  Widget build(BuildContext context) {
    final count = widget.games.length;
    final store = widget.steam ? 'Steam' : 'Epic Games';
    return PickerDialog(
      title: count == 1 ? 'Move ${widget.games.first.game.name}' : 'Move $count games',
      description: count == 1
          ? 'Where should this game from $store go?'
          : 'Where should these games from $store go? '
              'They are moved one after the other.',
      children: [
        if (widget.steam && !_places.any(_moves))
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: CssText(
              'Steam has no other folder for games yet. The page of a game can '
              'add one, with “Move to another folder” under “Manage”.',
              style: gs(14, lineHeight: 20 / 14, color: C.onSurface),
            ),
          ),
        for (final place in _places)
          if (_size(place) case final size)
            if (_moves(place))
              PickerOption(
                label: place.path,
                leading:
                    SymbolIcon('storage', size: 22, color: C.onSurfaceVariant),
                trailing: CssText(
                  place.free < 0
                      ? ''
                      : size > place.free
                          ? 'Not enough space'
                          : '${formatSizeBytes(place.free)} free',
                  style: gs(13,
                      color: place.free >= 0 && size > place.free
                          ? C.error
                          : C.onSurfaceVariant),
                ),
                onTap: place.free >= 0 && size > place.free
                    ? () {}
                    : () => Navigator.pop(context, place),
              ),
        if (!widget.steam)
          PickerOption(
            label: 'Another folder…',
            leading: SymbolIcon('add', size: 22, color: C.onSurfaceVariant),
            onTap: () => unawaited(_other()),
          ),
      ],
    );
  }
}
