import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:material_ui/material_ui.dart';

import '../art_cache.dart';
import '../couch_mode/scale.dart';
import '../css.dart';
import '../game_library.dart';
import '../open_files.dart';
import '../steam.dart';
import '../tokens.dart';
import '../widgets.dart';
import '../widgets/picture_viewer.dart';
import 'dialogs/sheet_dialog.dart';
import 'reader.dart' show openSheet;
import 'recordings.dart' show showRecordings;
import 'store_extras.dart' show LoadsNear;

/// The screenshots of one game.
typedef ShotGroup = ({String name, List<OverlayScreenshot> shots});

/// Where the overlay saves its own: a folder for every game.
Directory tintcadePictures([Map<String, String>? environment]) {
  final env = environment ?? Platform.environment;
  final home = env['HOME'] ?? '.';
  var base = '$home/Pictures';
  try {
    final dirs = File(
      '${env['XDG_CONFIG_HOME'] ?? '$home/.config'}/user-dirs.dirs',
    ).readAsStringSync();
    final chosen = RegExp(r'^\s*XDG_PICTURES_DIR="([^"]+)"', multiLine: true)
        .firstMatch(dirs)?[1];
    base = chosen?.replaceFirst(r'$HOME', home) ?? base;
  } on IOException {
    // The usual folder then.
  }
  return Directory('$base/Tintcade');
}

/// The overlay cannot use every name for a folder.
String _folderName(String game) {
  final name = game.trim().replaceAll(RegExp(r'[/\x00-\x1f]'), ' ');
  return name.isEmpty || name.startsWith('.') ? 'Game' : name;
}

Future<List<OverlayScreenshot>> _own(Directory folder) async {
  final shots = <OverlayScreenshot>[];
  final env = Platform.environment;
  final cache = env['XDG_CACHE_HOME'] ?? '${env['HOME']}/.cache';
  try {
    await for (final entry in folder.list()) {
      if (entry is! File || !RegExp(r'\.(jpg|png)$').hasMatch(entry.path)) {
        continue;
      }
      final at = (await entry.lastModified()).millisecondsSinceEpoch ~/ 1000;
      // The overlay made a small one with each.
      final small = File(
        '$cache/tintcade/overlay-thumbnails/'
        '${md5.convert(utf8.encode(entry.path))}.jpg',
      );
      shots.add((
        path: entry.path,
        thumbnail: await small.exists() ? small.path : entry.path,
        created: at,
      ));
    }
  } on IOException {
    // None were taken yet.
  }
  return shots;
}

/// The user's screenshots from Steam and Tintcade, the latest first. Only of
/// [only] when one is given.
Future<List<ShotGroup>> loadScreenshots(
  List<Game> games, {
  Game? only,
  Future<List<GameScreenshots>> Function({int? appid}) steam =
      steamScreenshots,
  Directory? pictures,
}) async {
  final folder = pictures ?? tintcadePictures();
  final groups = <String, List<OverlayScreenshot>>{};
  if (only == null || only.steamId != null) {
    final names = {
      for (final game in games)
        if (game.steamId case final id?) id: game.name,
    };
    for (final game in await steam(appid: only?.steamId)) {
      (groups[only?.name ?? names[game.appid] ?? 'Game ${game.appid}'] ??= [])
          .addAll(game.shots);
    }
  }
  if (only != null) {
    final own = await _own(Directory('${folder.path}/${_folderName(only.name)}'));
    if (own.isNotEmpty) (groups[only.name] ??= []).addAll(own);
  } else {
    final names = {for (final game in games) _folderName(game.name): game.name};
    try {
      await for (final entry in folder.list()) {
        if (entry is! Directory) continue;
        final own = await _own(entry);
        if (own.isEmpty) continue;
        final name = entry.path.split('/').last;
        (groups[names[name] ?? name] ??= []).addAll(own);
      }
    } on IOException {
      // None were taken yet.
    }
  }
  for (final shots in groups.values) {
    shots.sort((a, b) => b.created.compareTo(a.created));
  }
  return [
    for (final MapEntry(key: name, value: shots) in groups.entries)
      (name: name, shots: shots),
  ]..sort((a, b) => b.shots.first.created.compareTo(a.shots.first.created));
}

Future<void> _view(BuildContext context, List<OverlayScreenshot> shots, int at) =>
    showPictures(
      context,
      [
        for (final shot in shots)
          (
            small: '${File(shot.thumbnail).uri}',
            large: '${File(shot.path).uri}',
          ),
      ],
      first: at,
      actions: [
        if (!couchMode.value)
          (
            'folder_open',
            'Open folder',
            (at) => unawaited(showInFiles(shots[at].path)),
          ),
      ],
    );

class _Shot extends StatelessWidget {
  const _Shot({required this.shots, required this.at, required this.width});

  final List<OverlayScreenshot> shots;
  final int at;
  final double width;

  @override
  Widget build(BuildContext context) {
    final shot = shots[at];
    final day = DateTime.fromMillisecondsSinceEpoch(shot.created * 1000)
        .toString()
        .substring(0, 16);
    return CssTip(
      message: day,
      child: Pressable(
        onTap: () => unawaited(_view(context, shots, at)),
        focusRadius: S.m,
        semanticLabel: 'Screenshot of $day',
        builder: (context, state) => CssBox(
          'screenshot',
          width: width,
          height: width * 9 / 16,
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(
            color: C.surfaceContainerHighest,
            borderRadius: BorderRadius.circular(S.m),
          ),
          child: Springy(
            scale: state.hovered ? 1.04 : 1,
            child: ArtImage(url: '${File(shot.thumbnail).uri}'),
          ),
        ),
      ),
    );
  }
}

/// The latest screenshots of a game, on its page.
class ScreenshotsCard extends StatelessWidget {
  const ScreenshotsCard({super.key, required this.game, this.load});

  final Game game;
  final Future<List<ShotGroup>> Function()? load;

  static const _gap = 10.0;

  @override
  Widget build(BuildContext context) => LoadsNear(
        load: load ?? () => loadScreenshots(const [], only: game),
        builder: (context, groups) {
          final shots = groups.first.shots;
          return CssBox(
            'screenshots',
            margin: const EdgeInsets.only(top: 12),
            padding: const EdgeInsets.all(20),
            decoration: BoxDecoration(
              color: C.surfaceContainerHigh,
              borderRadius: BorderRadius.circular(S.l),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: CssText('Your screenshots',
                          style: gs(18, weight: 500, lineHeight: 24 / 18)),
                    ),
                    CssButton(
                      label: 'All ${shots.length}',
                      kind: CssButtonKind.text,
                      onTap: () => unawaited(showScreenshots(
                        context,
                        () async => groups,
                      )),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                LayoutBuilder(
                  builder: (context, box) {
                    final width = ((box.maxWidth - 3 * _gap) / 4)
                        .floorToDouble();
                    return Row(
                      spacing: _gap,
                      children: [
                        for (var at = 0; at < shots.length && at < 4; at++)
                          _Shot(shots: shots, at: at, width: width),
                      ],
                    );
                  },
                ),
              ],
            ),
          );
        },
      );
}

Future<void> showScreenshots(
  BuildContext context,
  Future<List<ShotGroup>> Function() load,
) =>
    openSheet(
      context,
      'Screenshots',
      (_) => ScreenshotsDialog(load: load),
    );

/// All screenshots by game. Only those in view are loaded.
class ScreenshotsDialog extends StatefulWidget {
  const ScreenshotsDialog({super.key, required this.load});

  final Future<List<ShotGroup>> Function() load;

  @override
  State<ScreenshotsDialog> createState() => _ScreenshotsDialogState();
}

class _ScreenshotsDialogState extends State<ScreenshotsDialog> {
  static const _across = 3;
  static const _gap = 10.0;

  List<ShotGroup>? _groups;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    var groups = const <ShotGroup>[];
    try {
      groups = await widget.load();
    } catch (_) {
      // There is nothing to show then.
    }
    if (mounted) setState(() => _groups = groups);
  }

  @override
  Widget build(BuildContext context) {
    final groups = _groups;
    return SheetDialog(
      title: 'Screenshots',
      width: 860,
      actions: [
        CssButton(
          label: 'Recordings',
          icon: 'movie',
          kind: CssButtonKind.tonal,
          onTap: () => unawaited(showRecordings(context)),
        ),
      ],
      children: [
        Expanded(
          child: groups == null || groups.isEmpty
              ? CssText(
                  groups == null
                      ? 'Looking for your screenshots…'
                      : 'You have no screenshots yet. Press F12 in a game to '
                          'take one.',
                  style: gs(15, lineHeight: 1.5, color: C.onSurfaceVariant),
                )
              : LayoutBuilder(
                  builder: (context, box) {
                    final width =
                        ((box.maxWidth - (_across - 1) * _gap) / _across)
                            .floorToDouble();
                    return CustomScrollView(
                      slivers: [
                        for (final group in groups) ...[
                          SliverPadding(
                            padding: const EdgeInsets.only(top: 6, bottom: 10),
                            sliver: SliverToBoxAdapter(
                              child: CssText(
                                '${group.name}  ·  ${group.shots.length}',
                                style:
                                    gs(16, weight: 600, color: C.onSurface),
                              ),
                            ),
                          ),
                          SliverList.builder(
                            itemCount: (group.shots.length / _across).ceil(),
                            itemBuilder: (context, row) => Padding(
                              padding: const EdgeInsets.only(bottom: _gap),
                              child: Row(
                                spacing: _gap,
                                children: [
                                  for (var at = row * _across;
                                      at < (row + 1) * _across &&
                                          at < group.shots.length;
                                      at++)
                                    _Shot(
                                      shots: group.shots,
                                      at: at,
                                      width: width,
                                    ),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ],
                    );
                  },
                ),
        ),
      ],
    );
  }
}
