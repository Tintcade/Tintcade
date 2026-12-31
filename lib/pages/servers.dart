import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../css.dart';
import '../game_action.dart';
import '../game_library.dart';
import '../notifications.dart';
import '../platform.dart' show errorText;
import '../steam.dart';
import '../tokens.dart';
import '../widgets.dart';
import 'dialogs/picker_dialog.dart';
import 'dialogs/sheet_dialog.dart';
import 'dialogs/steam_loader.dart' show SteamHint;
import 'reader.dart' show openSheet;

typedef JoinServer = Future<void> Function(
  BuildContext context,
  Game game,
  String address,
  String password,
);

Future<void> openServers(BuildContext context, Game game) =>
    openSheet(context, 'Servers', (_) => ServersPage(game: game));

/// Has Steam start [game] and connect it to a server, or connects the one that
/// runs.
Future<void> joinServer(
  BuildContext context,
  Game game,
  String address,
  String password,
) async {
  final appid = game.steamId!;
  final url = serverUrl(address, password: password);
  if (isGameActive(game)) {
    await steamClient.launchGame(appid, url: url);
    return;
  }
  await playGame(
    context,
    game,
    launch: (game) async {
      if (game.steamOwner case final owner?) await useSteamAccount(owner);
      return launchSteamGame(
        appid,
        gameInfo: steamOverlayGameInfo(game),
        url: url,
      );
    },
  );
}

/// The servers of one game: a search, those kept here and in Steam, those
/// played on and those in the same network.
class ServersPage extends StatefulWidget {
  const ServersPage({
    super.key,
    required this.game,
    this.find = steamServers,
    this.ask = askServer,
    this.favorites,
    this.join = joinServer,
  });

  final Game game;
  final FindServers find;
  final Future<GameServer?> Function(String address) ask;
  final ServerFavorites? favorites;
  final JoinServer join;

  @override
  State<ServersPage> createState() => _ServersPageState();
}

class _ServersPageState extends State<ServersPage> {
  late final _favorites = widget.favorites ?? ServerFavorites();
  final _text = TextEditingController();
  var _list = ServerList.internet;
  final _servers = <String, GameServer>{};

  /// Kept by the user, with the name they had.
  var _kept = <String, String>{};
  StreamSubscription<GameServer>? _finding;
  Timer? _typing;
  Timer? _drawing;
  bool _busy = false;
  bool _joining = false;
  bool _players = true;
  bool _byPlayers = false;
  String _error = '';

  /// So that an answer to an older question is left out.
  int _asked = 0;

  int get _appid => widget.game.steamId!;

  @override
  void initState() {
    super.initState();
    unawaited(_loadKept());
    _find();
  }

  @override
  void dispose() {
    _typing?.cancel();
    _drawing?.cancel();
    unawaited(_finding?.cancel());
    _text.dispose();
    super.dispose();
  }

  Future<void> _loadKept() async {
    final kept = await _favorites.of(_appid);
    if (!mounted) return;
    setState(() => _kept = {for (final item in kept) item.address: item.name});
  }

  void _found(GameServer server) {
    if (server.appid != 0 && server.appid != _appid) return;
    _servers[server.address] = server;
    // Many can answer at once.
    _drawing ??= Timer(const Duration(milliseconds: 250), () {
      _drawing = null;
      if (mounted) setState(() {});
    });
  }

  void _find() {
    final asked = ++_asked;
    unawaited(_finding?.cancel());
    setState(() {
      _servers.clear();
      _busy = true;
      _error = '';
    });
    final words = _text.text.trim();
    final search = _list == ServerList.internet;
    void end([Object? error]) {
      if (!mounted || asked != _asked) return;
      setState(() {
        _busy = false;
        if (error != null) _error = errorText(error);
      });
    }

    _finding = widget.find(
      _list,
      _appid,
      filters: search
          ? {
              if (words.isNotEmpty) 'name_match': '*$words*',
              if (_players) 'hasplayers': '1',
            }
          : const {},
    ).listen(
      (server) {
        if (asked == _asked) _found(server);
      },
      onError: end,
      onDone: end,
    );
    if (_list == ServerList.favorites) unawaited(_askKept(asked));
  }

  Future<void> _askKept(int asked) async {
    final kept = await _favorites.of(_appid);
    await Future.wait([
      for (final item in kept)
        widget.ask(item.address).then((server) {
          if (server != null && mounted && asked == _asked) _found(server);
        }),
    ]);
  }

  void _typed(String _) {
    _typing?.cancel();
    if (_list != ServerList.internet) return setState(() {});
    _typing = Timer(const Duration(milliseconds: 700), _find);
  }

  Future<void> _keep(GameServer server) async {
    final on = !_kept.containsKey(server.address);
    setState(() => on
        ? _kept[server.address] = server.name
        : _kept.remove(server.address));
    try {
      await _favorites.put(_appid, server.address, server.name, on);
    } catch (_) {
      notifications.notify(
        title: server.name,
        body: 'Could not save your favorite servers.',
        icon: 'error',
      );
      await _loadKept();
    }
  }

  Future<void> _join(String address, {bool locked = false}) async {
    if (_joining) return;
    var password = '';
    if (locked) {
      final typed = await showDialog<String>(
        context: context,
        barrierColor: fade(C.scrim, .65),
        builder: (_) => const _PasswordDialog(),
      );
      if (typed == null || !mounted) return;
      password = typed;
    }
    _joining = true;
    try {
      await widget.join(context, widget.game, address, password);
    } catch (error) {
      notifications.notify(
        title: widget.game.name,
        body: errorText(error),
        icon: 'error',
      );
    } finally {
      _joining = false;
    }
  }

  List<GameServer> _shown() {
    final words = _text.text.trim().toLowerCase();
    return [
      for (final server in _servers.values)
        if (_list == ServerList.internet ||
            words.isEmpty ||
            server.name.toLowerCase().contains(words) ||
            server.map.toLowerCase().contains(words))
          server,
    ]..sort((a, b) {
        final players = (b.players - b.bots).compareTo(a.players - a.bots);
        final ping = a.ping.compareTo(b.ping);
        return _byPlayers
            ? (players != 0 ? players : ping)
            : (ping != 0 ? ping : players);
      });
  }

  Widget _row(GameServer server) {
    final kept = _kept.containsKey(server.address);
    return CssBox(
      'server-row',
      padding: const EdgeInsets.fromLTRB(14, 8, 8, 8),
      margin: const EdgeInsets.only(bottom: 4),
      decoration: BoxDecoration(
        color: C.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(S.m),
      ),
      child: Row(
        spacing: 12,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                CssText.raw(
                  server.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: gs(15, weight: 500, color: C.onSurface),
                ),
                CssText(
                  [
                    if (server.map.isNotEmpty) server.map,
                    if (!server.secure) 'Without VAC',
                    if (server.bots == 1) '1 bot',
                    if (server.bots > 1) '${server.bots} bots',
                  ].join(' · '),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: gs(13, color: C.onSurfaceVariant),
                ),
              ],
            ),
          ),
          if (server.password)
            SymbolIcon('lock', size: 18, color: C.onSurfaceVariant),
          SizedBox(
            width: 70,
            child: CssText(
              '${server.players} / ${server.most}',
              textAlign: TextAlign.end,
              style: gs(14, color: C.onSurface),
            ),
          ),
          SizedBox(
            width: 60,
            child: CssText(
              '${server.ping} ms',
              textAlign: TextAlign.end,
              style: gs(14, color: C.onSurfaceVariant),
            ),
          ),
          CssTip(
            message: kept ? 'Remove from favorites' : 'Add to favorites',
            child: Pressable(
              onTap: () => unawaited(_keep(server)),
              focusRadius: S.full,
              semanticLabel: kept ? 'Remove from favorites' : 'Add to favorites',
              builder: (context, state) => Padding(
                padding: const EdgeInsets.all(8),
                child: SymbolIcon(
                  'favorite',
                  size: 20,
                  color: kept
                      ? C.primary
                      : fade(C.onSurfaceVariant,
                          state.hovered || state.focused ? 1 : .5),
                ),
              ),
            ),
          ),
          CssButton(
            label: 'Join',
            kind: CssButtonKind.tonal,
            onTap: () =>
                unawaited(_join(server.address, locked: server.password)),
          ),
        ],
      ),
    );
  }

  /// A favorite that does not answer stays in the list.
  Widget _silent(String address, String name) => CssBox(
        'server-row',
        padding: const EdgeInsets.fromLTRB(14, 8, 8, 8),
        margin: const EdgeInsets.only(bottom: 4),
        decoration: BoxDecoration(
          color: C.surfaceContainerHigh,
          borderRadius: BorderRadius.circular(S.m),
        ),
        child: Row(
          spacing: 12,
          children: [
            Expanded(
              child: CssText(
                '$name does not answer.',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: gs(15, color: C.onSurfaceVariant),
              ),
            ),
            CssButton(
              label: 'Remove',
              kind: CssButtonKind.text,
              onTap: () {
                setState(() => _kept.remove(address));
                unawaited(_favorites.put(_appid, address, name, false));
              },
            ),
          ],
        ),
      );

  @override
  Widget build(BuildContext context) {
    final shown = _shown();
    final silent = _list == ServerList.favorites && !_busy
        ? [
            for (final MapEntry(key: address, value: name) in _kept.entries)
              if (!_servers.containsKey(address)) (address, name),
          ]
        : const <(String, String)>[];
    final typed = _text.text.contains(RegExp(r'[.:]'))
        ? serverAddress(_text.text)
        : null;
    return SheetDialog(
      title: 'Servers of ${widget.game.name}',
      width: 900,
      actions: [
        CssButton(
          label: 'Refresh',
          icon: 'refresh',
          kind: CssButtonKind.tonal,
          onTap: _find,
        ),
      ],
      children: [
        PageTabs(
          tabs: [for (final list in ServerList.values) list.label],
          current: _list.label,
          onPick: (label) {
            _list = ServerList.values.firstWhere((list) => list.label == label);
            _find();
          },
        ),
        const SizedBox(height: 12),
        Row(
          spacing: 8,
          children: [
            Expanded(
              child: SearchField(
                controller: _text,
                hintText: 'Name or address of a server',
                onChanged: _typed,
              ),
            ),
            if (typed != null)
              CssButton(
                label: 'Join this address',
                onTap: () => unawaited(_join(typed)),
              ),
            if (_list == ServerList.internet)
              ChipButton(
                label: 'With players',
                selected: _players,
                onTap: () {
                  _players = !_players;
                  _find();
                },
              ),
            ChipButton(
              label: 'Most players first',
              selected: _byPlayers,
              onTap: () => setState(() => _byPlayers = !_byPlayers),
            ),
          ],
        ),
        const SizedBox(height: 10),
        CssText(
          _busy
              ? 'Looking for servers… ${shown.length} answered so far.'
              : shown.length == 1
                  ? '1 server answered.'
                  : '${shown.length} servers answered.',
          style: gs(13, color: C.onSurfaceVariant),
        ),
        const SizedBox(height: 8),
        Expanded(
          child: shown.isEmpty && silent.isEmpty
              ? Center(
                  child: SteamHint(
                    _error.isNotEmpty
                        ? _error
                        : _busy
                            ? 'Steam is asking the servers.'
                            : switch (_list) {
                                ServerList.internet =>
                                  'No server was found. Try another name.',
                                ServerList.favorites =>
                                  'You have no favorite servers of this game.',
                                ServerList.history =>
                                  'Steam knows no server you played on.',
                                ServerList.lan =>
                                  'Nobody in your network runs a server.',
                              },
                  ),
                )
              : ListView.builder(
                  itemCount: shown.length + silent.length,
                  itemBuilder: (context, at) => at < shown.length
                      ? _row(shown[at])
                      : _silent(
                          silent[at - shown.length].$1,
                          silent[at - shown.length].$2,
                        ),
                ),
        ),
      ],
    );
  }
}

class _PasswordDialog extends StatefulWidget {
  const _PasswordDialog();

  @override
  State<_PasswordDialog> createState() => _PasswordDialogState();
}

class _PasswordDialogState extends State<_PasswordDialog> {
  final _text = TextEditingController();

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _done() {
    if (_text.text.isNotEmpty) Navigator.pop(context, _text.text);
  }

  @override
  Widget build(BuildContext context) => PickerDialog(
        title: 'This server has a password',
        description: 'Tintcade gives it to the game and does not keep it.',
        children: [
          TextField(
            controller: _text,
            autofocus: true,
            obscureText: true,
            style: gs(15, color: C.onSurface),
            onSubmitted: (_) => _done(),
            decoration: InputDecoration(
              hintText: tr('Password of the server'),
              hintStyle: gs(15, color: C.onSurfaceVariant),
            ),
          ),
          const SizedBox(height: 12),
          CssButton(label: 'Join', onTap: _done),
        ],
      );
}
