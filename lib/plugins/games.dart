import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';

import '../files.dart';
import '../game_library.dart';
import '../game_mode.dart';
import '../game_process.dart';
import '../paths.dart';
import '../platform.dart' show PlatformExceptionText;
import '../store_install.dart';
import 'plugins.dart';

/// A game a plugin knows about.
class PluginGame {
  PluginGame._(this.plugin, this.store, this.raw);

  static PluginGame? parse(String plugin, String store, Object? raw) {
    if (raw is! Map) return null;
    final game = PluginGame._(plugin, store, Map<String, dynamic>.from(raw));
    return game.id.isEmpty || game.id.length > 200 || game.name.isEmpty
        ? null
        : game;
  }

  /// The plugin it is from.
  final String plugin;
  final String store;
  final Map<String, dynamic> raw;

  String _text(String key, [int most = 300]) {
    final value = raw[key];
    if (value is! String) return '';
    return value.length > most ? value.substring(0, most) : value.trim();
  }

  int _number(String key) {
    final value = raw[key];
    return value is num && value.isFinite && value > 0 ? value.toInt() : 0;
  }

  String get id => raw['id'] is String ? raw['id'] as String : '';
  String get name => _text('name', 200);
  String get folder {
    final path = _text('folder', 1000);
    return path.startsWith('/') ? path : '';
  }

  bool get installed => raw['installed'] == true;
  bool get canInstall => raw['canInstall'] == true;
  bool get canUninstall => raw['canUninstall'] == true;

  /// Pictures come from https or from a file on this computer.
  String? _picture(String key) {
    final value = _text(key, 2000);
    if (value.startsWith('https://')) return value;
    return value.startsWith('/') ? '${File(value).uri}' : null;
  }

  /// Far from the numbers of all other stores, and always the same.
  late final int number = () {
    final hash = sha256.convert(utf8.encode('$plugin\n$id')).bytes;
    var value = 1;
    for (final byte in hash.take(6)) {
      value = value * 256 + byte;
    }
    return value;
  }();

  Game toGame() => Game(
        id: number,
        name: name,
        store: store,
        installed: installed,
        installPath: installed && folder.isNotEmpty ? folder : null,
        favorite: false,
        art: GameArt(
          cover: _picture('cover'),
          background: _picture('background'),
          logo: _picture('logo'),
          wide: _picture('wide'),
          icon: _picture('icon'),
        ),
        description: _text('description', 4000),
        genres: [
          if (raw['genres'] is List)
            for (final genre in (raw['genres'] as List).take(8))
              if (genre is String && genre.isNotEmpty) genre,
        ],
        playtime: _number('playtime') > 0
            ? formatPlaytime(_number('playtime'))
            : null,
        lastPlayed: _number('lastPlayed') > 0
            ? formatLastPlayed(_number('lastPlayed'))
            : null,
        lastPlayedAt: _number('lastPlayed'),
        size: _number('size') > 0 ? formatSizeBytes(_number('size')) : null,
      );
}

const _mostGames = 5000;
var _known = <int, PluginGame>{};
DateTime? _asked;
Future<void>? _asking;

/// Counts up when the plugins have other games than before.
final pluginGamesChanged = ValueNotifier(0);

/// The game as its plugin knows it, or null for the games of others.
PluginGame? pluginGame(Game game) => _known[game.id];

/// Whether [store] is one a plugin made.
bool isPluginStore(String store) =>
    plugins.which('library').any((plugin) => plugin.manifest!.store == store);

File _cache(String plugin) =>
    File('${configDir().path}/plugin-games/$plugin.json');

/// The games of all plugins that are on, as they were seen last. The plugins
/// are asked again behind that, and [pluginGamesChanged] tells of news.
Future<List<Game>> pluginGames({bool fresh = false}) async {
  await plugins.load();
  if (plugins.which('library').isEmpty) {
    _known = {};
    return const [];
  }
  if (fresh) {
    await refreshPluginGames();
  } else {
    final asked = _asked;
    if (asked == null ||
        DateTime.now().difference(asked) > const Duration(seconds: 20)) {
      unawaited(refreshPluginGames());
    }
  }
  await _remember();
  return [for (final game in _known.values) game.toGame()];
}

Future<void> _remember() async {
  final known = <int, PluginGame>{};
  for (final plugin in plugins.which('library').toList()) {
    try {
      final list = jsonDecode(await _cache(plugin.id).readAsString());
      if (list is! List) continue;
      for (final item in list.take(_mostGames)) {
        final game = PluginGame.parse(plugin.id, plugin.manifest!.store, item);
        if (game != null) known[game.number] = game;
      }
    } catch (_) {
      // It was not asked yet.
    }
  }
  _known = known;
}

Future<void> refreshPluginGames() => _asking ??= () async {
      _asked = DateTime.now();
      var changed = false;
      try {
        for (final plugin in plugins.which('library').toList()) {
          try {
            final result = await plugins.call(
              plugin,
              'games',
              const {},
              limit: const Duration(seconds: 30),
            );
            final list = result is Map ? result['games'] : null;
            if (list is! List) {
              throw PlatformExceptionText('${plugin.name} sent no games.');
            }
            final text = jsonEncode(list.take(_mostGames).toList());
            final file = _cache(plugin.id);
            String? before;
            try {
              before = await file.readAsString();
            } on FileSystemException {
              // The first time.
            }
            if (before == text) continue;
            await replaceFile(file, text);
            changed = true;
          } catch (_) {
            // The plugin keeps the reason, and its games stay as they were.
          }
        }
      } finally {
        _asking = null;
      }
      if (!changed) return;
      await _remember();
      pluginGamesChanged.value++;
    }();

Plugin _pluginOf(PluginGame game) =>
    plugins.all.where((plugin) => plugin.id == game.plugin).firstOrNull ??
    (throw PlatformExceptionText('The plugin of this game is gone.'));

/// Starts it. The plugin only says how, so that the game goes on without it.
Future<GameProcess> launchPluginGame(
  PluginGame game,
  Map<String, String> environment,
) async {
  final plugin = _pluginOf(game);
  final result = await plugins.call(
    plugin,
    'launch',
    {'id': game.id},
    limit: const Duration(seconds: 60),
    asked: true,
  );
  if (result case {'opened': true}) {
    throw PlatformExceptionText('Opened by ${plugin.name}. Use it to stop this game.');
  }
  final command = result is Map ? result['command'] : null;
  if (command is! List ||
      command.isEmpty ||
      command.any((part) => part is! String || part.contains('\x00'))) {
    throw PlatformExceptionText('${plugin.name} did not say how to start it.');
  }
  final folder = (result as Map)['folder'];
  final extra = result['environment'];
  try {
    return GameProcess.child(await GameMode.start(
      command.first as String,
      [for (final part in command.skip(1)) part as String],
      workingDirectory: folder is String && folder.startsWith('/')
          ? folder
          : game.folder.isNotEmpty
              ? game.folder
              : Platform.environment['HOME'] ?? '/',
      environment: {
        if (extra is Map)
          for (final MapEntry(:key, :value) in extra.entries)
            if (key is String && value is String) key: value,
        ...environment,
      },
    ));
  } on ProcessException catch (error) {
    throw PlatformExceptionText('Could not start the game: ${error.message}');
  }
}

Future<void> uninstallPluginGame(PluginGame game) async {
  await plugins.call(
    _pluginOf(game),
    'uninstall',
    {'id': game.id},
    limit: const Duration(minutes: 5),
    asked: true,
  );
  await refreshPluginGames();
}

/// An install the plugin does, in the queue with all others.
class PluginInstall extends StoreInstall {
  PluginInstall(super.game, super.destination, this.own);

  static Future<StoreInstall> prepare(Game game, Directory folder) async {
    final own = pluginGame(game);
    if (own == null || !own.canInstall) {
      throw PlatformExceptionText('This game is unavailable for installation.');
    }
    await folder.create(recursive: true);
    return PluginInstall(game, folder, own);
  }

  final PluginGame own;
  bool _stopped = false;

  @override
  Future<Game?> run(void Function() onProgress) async {
    final plugin = _pluginOf(own);
    progress.phase = 'Preparing';
    onProgress();
    final Object? result;
    try {
      result = await plugins.call(
        plugin,
        'install',
        {'id': own.id, 'folder': destination.path},
        // For as long as it tells how far it is.
        limit: const Duration(minutes: 5),
        asked: true,
        onProgress: (fraction, text) {
          progress
            ..fraction = fraction
            ..phase = text.isEmpty ? 'Downloading' : text;
          onProgress();
        },
      );
    } catch (_) {
      if (_stopped) return null;
      rethrow;
    }
    if (_stopped) return null;
    await refreshPluginGames();
    final folder = result is Map ? result['folder'] : null;
    return game.copyWith(
      installed: true,
      installPath: folder is String && folder.startsWith('/') ? folder : null,
    );
  }

  @override
  Future<void> stop({required bool pause}) async {
    _stopped = true;
    // A plugin has to find by itself what it had already.
    _pluginOf(own).stop();
  }

  @override
  Future<void> leave() => stop(pause: true);
}

typedef PluginCard = ({
  Plugin plugin,
  String title,
  String text,
  List<(String, String)> rows,
  List<(String, String)> links,
});

/// What the plugins have to say about a game. Empty without any that do.
Future<List<PluginCard>> pluginCards(Game game) async {
  await plugins.load();
  final asking = [
    for (final plugin in plugins.which('card').toList())
      () async {
        try {
          final raw = await plugins.call(plugin, 'card', {
            'game': {
              'name': game.name,
              'store': game.store,
              'installed': game.installed,
              if (game.steamId case final appid? when appid > 0)
                'steamAppId': appid,
              if (pluginGame(game) case final own? when own.plugin == plugin.id)
                'id': own.id,
            },
          });
          return _card(plugin, raw);
        } catch (_) {
          return null;
        }
      }(),
  ];
  return [
    for (final card in await Future.wait(asking)) ?card,
  ];
}

PluginCard? _card(Plugin plugin, Object? raw) {
  if (raw is! Map) return null;
  String text(Object? value, int most) {
    if (value is! String && value is! num) return '';
    final text = '$value'.trim();
    return text.length > most ? text.substring(0, most) : text;
  }

  List<(String, String)> pairs(String key, String second) => [
        if (raw[key] is List)
          for (final item in (raw[key] as List).take(20))
            if (item is Map &&
                text(item['label'], 80).isNotEmpty &&
                text(item[second], 500).isNotEmpty)
              (text(item['label'], 80), text(item[second], 500)),
      ];

  final card = (
    plugin: plugin,
    title: text(raw['title'], 80),
    text: text(raw['text'], 2000),
    rows: pairs('rows', 'value'),
    links: [
      for (final link in pairs('links', 'url'))
        if (link.$2.startsWith('https://')) link,
    ],
  );
  return card.text.isEmpty && card.rows.isEmpty && card.links.isEmpty
      ? null
      : card;
}

typedef PluginAnswer = ({String message, String url});

/// Something the quick search can do.
class PluginCommand {
  const PluginCommand(this.plugin, this.id, this.title, this.detail);

  final Plugin plugin;
  final String id;
  final String title;
  final String detail;

  /// What to tell the user, and a page to open, both empty most of the time.
  Future<PluginAnswer> run() async {
    final raw = await plugins.call(
      plugin,
      'command',
      {'id': id},
      limit: const Duration(seconds: 30),
      asked: true,
    );
    final message = raw is Map ? raw['message'] : null;
    final url = raw is Map ? raw['open'] : null;
    return (
      message: message is String
          ? message.length > 300
              ? message.substring(0, 300)
              : message
          : '',
      url: url is String && url.startsWith('https://') ? url : '',
    );
  }
}

/// Known from their manifests, so that none has to run for the list.
List<PluginCommand> pluginCommands() => [
      for (final plugin in plugins.which('command'))
        for (final (:id, :title, :detail) in plugin.manifest!.commands)
          PluginCommand(plugin, id, title, detail.isEmpty ? plugin.name : detail),
    ];
