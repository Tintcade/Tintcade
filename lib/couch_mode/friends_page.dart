import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../art_cache.dart';
import '../css.dart';
import '../friends.dart';
import '../game_library.dart';
import '../pages/dialogs/add_friend_dialog.dart';
import '../pages/dialogs/friend_lists_dialog.dart';
import '../pages/dialogs/picker_dialog.dart';
import '../pages/friends.dart';
import '../steam.dart';
import '../tokens.dart';
import '../widgets.dart';
import 'tile.dart';

Future<void> showChat(
  BuildContext context,
  FriendsModel model,
  String id,
) async {
  model.open(id);
  await showDialog<void>(
    context: context,
    barrierColor: fade(C.scrim, .7),
    builder: (_) => ChatDialog(model: model, id: id),
  );
  if (model.chatWith == id) model.open('');
}

/// Which friends are there. One who plays a game of the user leads to it.
class FriendsPage extends StatefulWidget {
  const FriendsPage({
    super.key,
    required this.model,
    required this.games,
    required this.onOpen,
    required this.first,
  });

  final FriendsModel model;
  final List<Game> games;
  final ValueChanged<Game> onOpen;
  final FocusNode first;

  @override
  State<FriendsPage> createState() => _FriendsPageState();
}

class _FriendsPageState extends State<FriendsPage> {
  FriendsModel get _model => widget.model;

  @override
  void initState() {
    super.initState();
    _model.addListener(_keepFocus);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _model.open('');
    });
  }

  @override
  void dispose() {
    _model.removeListener(_keepFocus);
    super.dispose();
  }

  void _keepFocus() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !(ModalRoute.of(context)?.isCurrent ?? true)) return;
      final scope = FocusScope.of(context);
      if (scope.hasFocus && scope.focusedChild == null) {
        widget.first.requestFocus();
      }
    });
  }

  static int _rank(SteamPerson person) => person.playing
      ? 0
      : person.state == 0 || person.state == 7
          ? 2
          : 1;

  Future<void> _dialog(Widget dialog) => showDialog<void>(
        context: context,
        barrierColor: fade(C.scrim, .7),
        builder: (_) => dialog,
      );

  Future<void> _chat(String id) => showChat(context, _model, id);

  void _menu(SteamPerson person, {bool request = false}) {
    final game = _gameOf(person);
    FriendActions(context, _model, onOpen: (id) => unawaited(_chat(id))).menu(
      person,
      Offset.zero,
      request: request,
      extras: [
        if (game != null)
          ('sports_esports', 'See their game', () => widget.onOpen(game)),
      ],
    );
  }

  Game? _gameOf(SteamPerson person) {
    final app = person.playing ? person.app : null;
    return app == null || app == 0
        ? null
        : widget.games.where((game) => game.steamId == app).firstOrNull;
  }

  Future<void> _status() async {
    final now = _model.ownState;
    final state = await showDialog<int>(
      context: context,
      barrierColor: fade(C.scrim, .7),
      builder: (context) => PickerDialog(
        title: 'Your status',
        description: '',
        close: 'Close',
        children: [
          for (final (at, MapEntry(key: state, value: name))
              in steamOwnStates.entries.indexed)
            PickerOption(
              label: name,
              leading: SymbolIcon(state == now ? 'check' : 'person',
                  size: 24, color: C.onSurfaceVariant),
              selected: state == now,
              autofocus: now == null ? at == 0 : state == now,
              onTap: () => Navigator.pop(context, state),
            ),
        ],
      ),
    );
    if (state != null) await _model.setOwnState(state);
  }

  Widget _tools() => Wrap(
        spacing: 12,
        runSpacing: 12,
        children: [
          CssButton(
            label: steamOwnStates[_model.ownState] ?? 'Your status',
            icon: 'person',
            kind: CssButtonKind.tonal,
            focusNode: widget.first,
            onTap: () => unawaited(_status()),
          ),
          CssButton(
            label: 'Add a friend',
            icon: 'person_add',
            kind: CssButtonKind.tonal,
            onTap: () =>
                unawaited(_dialog(AddFriendDialog(ownId: _model.user))),
          ),
          CssButton(
            label: 'New group chat',
            icon: 'forum',
            kind: CssButtonKind.tonal,
            onTap: () => unawaited(_dialog(GroupChatDialog(model: _model))),
          ),
        ],
      );

  List<Widget> _section(String title, List<Widget> tiles) => [
        if (tiles.isNotEmpty) ...[
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(56, 20, 56, 12),
            sliver: SliverToBoxAdapter(
              child: CssText(title,
                  style: gs(20, weight: 600, color: C.onSurface)),
            ),
          ),
          SliverPadding(
            padding: const EdgeInsets.symmetric(horizontal: 56),
            sliver: SliverGrid.builder(
              gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                maxCrossAxisExtent: 400,
                mainAxisExtent: 84,
                mainAxisSpacing: 14,
                crossAxisSpacing: 14,
              ),
              itemCount: tiles.length,
              itemBuilder: (context, index) => tiles[index],
            ),
          ),
        ],
      ];

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: _model,
        builder: (context, _) {
          if (_model.people == null) {
            return Center(
              child: CssText(
                'Your friends show up here while Steam is open.',
                style: gs(20, color: C.onSurfaceVariant),
              ),
            );
          }
          int unread(SteamPerson person) => _model.isUnread(person.id) ? 0 : 1;
          final friends = [..._model.people!.friends]..sort((a, b) {
              for (final order in [
                unread(a).compareTo(unread(b)),
                _rank(a).compareTo(_rank(b)),
              ]) {
                if (order != 0) return order;
              }
              return steamPersonName(a)
                  .toLowerCase()
                  .compareTo(steamPersonName(b).toLowerCase());
            });
          return CustomScrollView(
            slivers: [
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(56, 12, 56, 0),
                sliver: SliverToBoxAdapter(child: _tools()),
              ),
              ..._section('Friend requests', [
                for (final person in _model.requests)
                  _Tile(
                    key: ValueKey('request-${person.id}'),
                    name: steamPersonName(person),
                    status: 'Wants to be your friend',
                    avatar: _model.avatar(person.id),
                    marked: true,
                    onTap: () => _menu(person, request: true),
                  ),
              ]),
              ..._section('Friends', [
                for (final person in friends)
                  _Tile(
                    key: ValueKey(person.id),
                    name: steamPersonName(person),
                    status: _model.status(person),
                    avatar: _model.avatar(person.id),
                    marked: _model.isUnread(person.id),
                    playing: person.playing,
                    there: _rank(person) < 2,
                    onTap: () => _menu(person),
                  ),
              ]),
              ..._section('Group chats', [
                for (final group in _model.groups)
                  for (final room in group.rooms)
                    if (SteamGroups.key(room) case final key)
                      _Tile(
                        key: ValueKey(key),
                        name: room.name,
                        status: room.name == group.name
                            ? '${group.members} members'
                            : group.name,
                        avatar: '',
                        icon: 'forum',
                        marked: _model.isUnread(key),
                        onTap: () => FriendActions(context, _model).groupMenu(
                          group,
                          Offset.zero,
                          onMessage: () => unawaited(_chat(key)),
                        ),
                      ),
              ]),
              if (friends.isEmpty)
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(56, 28, 56, 0),
                  sliver: SliverToBoxAdapter(
                    child: CssText(
                      'Nobody is on your friends list yet.',
                      style: gs(20, color: C.onSurfaceVariant),
                    ),
                  ),
                ),
              const SliverToBoxAdapter(child: SizedBox(height: 24)),
            ],
          );
        },
      );
}

class ChatDialog extends StatefulWidget {
  const ChatDialog({super.key, required this.model, required this.id});

  final FriendsModel model;
  final String id;

  @override
  State<ChatDialog> createState() => _ChatDialogState();
}

class _ChatDialogState extends State<ChatDialog> {
  @override
  void initState() {
    super.initState();
    widget.model.addListener(_follow);
  }

  @override
  void dispose() {
    widget.model.removeListener(_follow);
    super.dispose();
  }

  void _follow() {
    if (widget.model.chatWith == widget.id || !mounted) return;
    if (ModalRoute.of(context) case final route? when route.isActive) {
      Navigator.of(context).removeRoute(route);
    }
  }

  @override
  Widget build(BuildContext context) {
    final model = widget.model;
    return PopDialog(
      backgroundColor: C.surfaceContainer,
      elevation: 0,
      shadowColor: Colors.transparent,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(S.xl)),
      insetPadding: const EdgeInsets.all(32),
      child: SizedBox(
        width: 860,
        height: 656,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: ListenableBuilder(
            listenable: model,
            builder: (context, _) {
              final person = model.find(widget.id);
              final room = model.findRoom(widget.id);
              final actions = FriendActions(context, model);
              return FriendChat(
                model: model,
                id: widget.id,
                person: person,
                room: room,
                onMenu: switch ((person, room)) {
                  (final person?, _) => (at) => actions.menu(person, at),
                  (_, (final group, _)) => (at) => actions.groupMenu(group, at),
                  _ => null,
                },
                onClose: () => Navigator.pop(context),
              );
            },
          ),
        ),
      ),
    );
  }
}

class _Tile extends StatelessWidget {
  const _Tile({
    super.key,
    required this.name,
    required this.status,
    required this.avatar,
    required this.onTap,
    this.icon = 'person',
    this.marked = false,
    this.playing = false,
    this.there = true,
  });

  final String name;
  final String status;
  final String avatar;
  final String icon;
  final bool marked;
  final bool playing;
  final bool there;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => OnFocus(
        onFocus: bringIntoView,
        child: Pressable(
          onTap: onTap,
          focusRadius: S.m,
          semanticLabel: name,
          builder: (context, state) => CssBox(
            'big-friend',
            padding: const EdgeInsets.symmetric(horizontal: 14),
            decoration: BoxDecoration(
              color: C.surfaceContainerHigh,
              borderRadius: BorderRadius.circular(S.m),
            ),
            child: Opacity(
              opacity: there || marked ? 1 : .55,
              child: Row(
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(S.s),
                    child: Container(
                      width: 54,
                      height: 54,
                      alignment: Alignment.center,
                      color: C.surfaceContainerHighest,
                      child: avatar.isEmpty
                          ? SymbolIcon(icon,
                              size: 28, color: C.onSurfaceVariant)
                          : ArtImage(url: avatar),
                    ),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        CssText.raw(
                          name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: gs(18,
                              weight: 600, lineHeight: 1.3, color: C.onSurface),
                        ),
                        CssText(
                          status,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: gs(15,
                              lineHeight: 1.3,
                              color: playing ? C.primary : C.onSurfaceVariant),
                        ),
                      ],
                    ),
                  ),
                  if (marked)
                    Container(
                      width: 12,
                      height: 12,
                      margin: const EdgeInsets.only(left: 10),
                      decoration: BoxDecoration(
                        color: C.primary,
                        shape: BoxShape.circle,
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      );
}
