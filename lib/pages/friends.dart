import 'dart:async';
import 'dart:io' show File, FileSystemException;
import 'dart:typed_data';

import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';

import '../css.dart';
import '../art_cache.dart';
import '../couch_mode/scale.dart';
import '../couch_mode/tile.dart' show OnFocus, bringIntoView;
import '../friends.dart';
import '../open_files.dart';
import '../notifications.dart';
import '../platform.dart' show errorText, pickFile;
import '../profile_sidebar/parts.dart' show ProfileAvatar, ProfileFriendRow, ProfileIconButton;
import '../smooth_scroll.dart';
import '../steam.dart';
import '../tokens.dart';
import '../widgets.dart';
import 'dialogs/activity_dialog.dart';
import 'dialogs/family_dialog.dart';
import 'dialogs/add_friend_dialog.dart';
import 'dialogs/friend_lists_dialog.dart';
import 'friend_panel.dart';
import 'reader.dart';

String steamPersonName(SteamPerson person) =>
    person.nickname.isEmpty ? person.name : person.nickname;

/// What a right click on someone offers.
Future<void> showFriendMenu(
  BuildContext context,
  Offset at, {
  required String id,
  String title = '',
  List<(String, String, VoidCallback)> extras = const [],
  VoidCallback? onMessage,
  VoidCallback? onJoin,
  VoidCallback? onInvite,
  VoidCallback? onTogether,
  VoidCallback? onFavorite,
  bool favorite = false,
  VoidCallback? onCategories,
  bool trade = false,
  VoidCallback? onAccept,
  VoidCallback? onIgnore,
  VoidCallback? onAdd,
  VoidCallback? onRename,
  VoidCallback? onRemove,
  VoidCallback? onBlock,
  bool blocked = false,
}) =>
    showPopMenu(context, at, title: title, [
      if (onMessage != null) ('chat', 'Message', onMessage),
      ...extras,
      if (onJoin != null) ('play_arrow', 'Join game', onJoin),
      if (onInvite != null)
        ('sports_esports', 'Invite to game', onInvite),
      if (onTogether != null)
        ('computer', 'Invite to Remote Play Together', onTogether),
      if (trade)
        (
          'swap_horiz',
          'Trade items in the browser',
          () => unawaited(showInBrowser(steamTradeUrl(id))),
        ),
      if (onAccept != null) ('check', 'Accept request', onAccept),
      if (onIgnore != null) ('close', 'Ignore request', onIgnore),
      if (onAdd != null) ('person_add', 'Add as friend', onAdd),
      (
        'account_circle',
        'View profile',
        () => unawaited(openSteamProfile(context, id)),
      ),
      if (onFavorite != null)
        (
          'favorite',
          favorite ? 'Remove from favourites' : 'Add to favourites',
          onFavorite,
        ),
      if (onCategories != null) ('sell', 'Categories', onCategories),
      if (onRename != null) ('edit', 'Change nickname', onRename),
      if (onRemove != null) ('delete', 'Remove friend', onRemove),
      if (onBlock != null)
        ('block', blocked ? 'Unblock' : 'Block', onBlock),
    ]);

class FriendActions {
  FriendActions(this.context, this.model, {ValueChanged<String>? onOpen})
      : onOpen = onOpen ?? model.open;

  final BuildContext context;
  final FriendsModel model;
  final ValueChanged<String> onOpen;

  Future<bool> sure(String title, String text, String action) =>
      sureTo(context, title, text, action);

  Future<void> _remove(SteamPerson person) async {
    if (await sure(
      'Remove ${steamPersonName(person)}?',
      'You will no longer be friends on Steam. They are not told.',
      'Remove',
    )) {
      await model.remove(person);
    }
  }

  Future<void> _block(SteamPerson person, bool blocked) async {
    if (blocked ||
        await sure(
          'Block ${steamPersonName(person)}?',
          'They can no longer message or invite you on Steam, and you are no '
              'longer friends.',
          'Block',
        )) {
      await model.block(person, on: !blocked);
    }
  }

  Future<void> _rename(SteamPerson person) async {
    final name = await askName(
      context,
      title: 'Nickname for ${person.name}',
      name: person.nickname,
      hint: 'Only you see it. Empty removes it.',
      empty: true,
    );
    if (name != null) await model.rename(person, name);
  }

  Future<void> _together(int appid, SteamPerson person) async {
    final off = await steamBrowserOff();
    if (!context.mounted) return;
    if (await sure(
      'Play together with ${steamPersonName(person)}?',
      off
          ? 'They see and play the game that runs here, without owning it. '
              'Steam’s web helper starts for a moment to send the invite.'
          : 'They see and play the game that runs here, without owning it. '
              'Steam sends them an invite.',
      'Invite',
    )) {
      await model.playTogether(appid, person);
    }
  }

  void groupMenu(SteamGroup group, Offset at, {VoidCallback? onMessage}) {
    unawaited(showPopMenu(context, at, title: group.name, [
      if (onMessage != null) ('chat', 'Message', onMessage),
      (
        'person_add',
        'Invite friends',
        () => unawaited(showDialog<void>(
              context: context,
              builder: (context) => GroupChatDialog(model: model, group: group),
            )),
      ),
      (
        'edit',
        'Rename group',
        () async {
          final name = await askName(
            context,
            title: 'Rename ${group.name}',
            name: group.name,
          );
          if (name != null) await model.renameGroup(group, name);
        },
      ),
      (
        'forum',
        'Rooms',
        () => unawaited(showDialog<void>(
              context: context,
              builder: (context) =>
                  GroupRoomsDialog(model: model, group: group.id),
            )),
      ),
      ('logout', 'Leave group', () => unawaited(_leave(group))),
    ]));
  }

  Future<void> _leave(SteamGroup group) async {
    if (await sure(
      'Leave ${group.name}?',
      'You need an invite to come back.',
      'Leave',
    )) {
      await model.leaveGroup(group);
    }
  }

  void menu(SteamPerson person, Offset at, {
    bool request = false,
    List<(String, String, VoidCallback)> extras = const [],
  }) {
    final friend = model.isFriend(person.id);
    final blocked = model.isBlocked(person.id);
    final invite = FriendsModel.inviteOf(person);
    unawaited(showFriendMenu(
      context,
      at,
      title: steamPersonName(person),
      id: person.id,
      extras: extras,
      onMessage: friend ? () => onOpen(person.id) : null,
      onJoin: friend && invite != null
          ? () => unawaited(model.join(invite, person.id))
          : null,
      onInvite: friend && SteamOverlaySession.canInvite
          ? () => unawaited(model.invite(person))
          : null,
      onTogether: switch (steamPlayingApp) {
        final appid? when friend && person.status != 'Offline' =>
          () => unawaited(_together(appid, person)),
        _ => null,
      },
      favorite: model.isFavorite(person.id),
      onFavorite: friend
          ? () => unawaited(
              model.setFavorite(person, !model.isFavorite(person.id)))
          : null,
      onCategories: friend
          ? () => unawaited(showDialog<void>(
                context: context,
                builder: (context) =>
                    FriendCategoriesDialog(model: model, person: person),
              ))
          : null,
      trade: friend && !couchMode.value,
      onAccept: request
          ? () => unawaited(model.answer(person, accept: true))
          : null,
      onIgnore: request
          ? () => unawaited(model.answer(person, accept: false))
          : null,
      onRename: friend ? () => unawaited(_rename(person)) : null,
      onRemove: friend ? () => unawaited(_remove(person)) : null,
      onBlock: () => unawaited(_block(person, blocked)),
      blocked: blocked,
      onAdd: !request && !friend && !blocked
          ? () => unawaited(model.answer(person, accept: true))
          : null,
    ));
  }
}

/// The friends on Steam, and the conversation with one of them.
class FriendsView extends StatefulWidget {
  const FriendsView({
    super.key,
    required this.model,
    required this.connected,
    required this.steamSource,
    required this.onStores,
    this.activity = _activity,
  });

  static Widget _activity(FriendsModel model) => ActivityList(model: model);

  /// What friends did lately.
  final Widget Function(FriendsModel model) activity;

  final FriendsModel model;

  /// Whether the user has Steam connected.
  final bool connected;
  final String steamSource;
  final VoidCallback onStores;

  @override
  State<FriendsView> createState() => _FriendsViewState();
}

/// How friends see the user, and the way to change it.
class _OwnStatus extends StatelessWidget {
  const _OwnStatus({required this.state, required this.onChange});

  final int state;
  final ValueChanged<int> onChange;

  Future<void> _choose(BuildContext context) async {
    final overlay = Overlay.of(context).context.findRenderObject()! as RenderBox;
    final button = context.findRenderObject()! as RenderBox;
    final place = button.localToGlobal(Offset(0, button.size.height + 4),
        ancestor: overlay);
    final picked = await showMenu<int>(
      context: context,
      position:
          RelativeRect.fromRect(place & button.size, Offset.zero & overlay.size),
      color: C.surfaceContainerHighest,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(S.l)),
      items: [
        for (final MapEntry(key: value, value: name) in steamOwnStates.entries)
          PopupMenuItem(
            value: value,
            height: 40,
            child: CssText(
              name,
              style: gs(14,
                  weight: value == state ? 700 : 400, color: C.onSurface),
            ),
          ),
      ],
    );
    if (picked != null && picked != state) onChange(picked);
  }

  @override
  Widget build(BuildContext context) => CssButton(
        label: steamOwnStates[state] ?? 'Online',
        icon: 'keyboard_arrow_down',
        iconSize: 20,
        kind: CssButtonKind.tonal,
        onTap: () => unawaited(_choose(context)),
      );
}

typedef _Entry = ({
  /// The part of the list it is in, and what that is called.
  String heading,
  String title,
  int count,
  SteamPerson? person,
  (SteamGroup, SteamRoom)? room,
});

class _FriendsViewState extends State<FriendsView> {
  FriendActions get _actions => FriendActions(context, widget.model);

  final _search = TextEditingController();
  final _scroll = SmoothScrollController();
  final _folded = {'Offline', 'Recently played with', 'Blocked'};
  bool _opening = false;

  /// What the headings of the user's own categories start with.
  static const _category = 'category:';

  @override
  void dispose() {
    _search.dispose();
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _openSteam() async {
    setState(() => _opening = true);
    try {
      await steamClient.openWindow(source: widget.steamSource, silent: true);
      // Until it is ready the page looks again by itself.
      await Future<void>.delayed(const Duration(seconds: 15));
    } catch (error) {
      notifications.notify(
        title: 'Could not open Steam',
        body: errorText(error),
        icon: 'error',
      );
    } finally {
      if (mounted) setState(() => _opening = false);
    }
  }

  List<_Entry> _entries() {
    final model = widget.model;
    final people = model.people!;
    int byName(SteamPerson a, SteamPerson b) => steamPersonName(a)
        .toLowerCase()
        .compareTo(steamPersonName(b).toLowerCase());
    final query = _search.text.trim().toLowerCase();
    if (query.isNotEmpty) {
      return [
        for (final person in people.friends.toList()..sort(byName))
          if (person.name.toLowerCase().contains(query) ||
              person.nickname.toLowerCase().contains(query))
            (heading: '', title: '', count: 0, person: person, room: null),
      ];
    }
    final friends = {for (final person in people.friends) person.id: person};
    final chats = <SteamPerson>[];
    for (final id in model.recentChats) {
      final person = friends[id];
      if (person != null && (chats.length < 4 || model.isUnread(id))) {
        chats.add(person);
      }
    }
    int around(SteamPerson person) => person.playing
        ? 0
        : person.status == 'Offline'
            ? 2
            : 1;
    int byState(SteamPerson a, SteamPerson b) {
      final state = around(a).compareTo(around(b));
      return state != 0 ? state : byName(a, b);
    }

    final categories = model.categories;
    // Those who are in a place of their own are not repeated below.
    final placed = {for (final group in categories) ...group.members};
    final sorted = [
      for (final person in people.friends)
        if (!model.isFavorite(person.id) && !placed.contains(person.id)) person,
    ]..sort(byName);
    final parts = <(String, String, List<SteamPerson>)>[
      ('Friend requests', 'Friend requests', model.requests),
      ('Chats', 'Chats', chats),
      (
        'Favourites',
        'Favourites',
        [
          for (final person in people.friends)
            if (model.isFavorite(person.id)) person,
        ]..sort(byState),
      ),
      for (final group in categories)
        (
          '$_category${group.id}',
          group.name,
          [
            for (final id in group.members) ?friends[id],
          ]..sort(byState),
        ),
      for (final (state, name) in const ['Playing', 'Online', 'Offline'].indexed)
        (name, name, [
          for (final person in sorted)
            if (around(person) == state) person,
        ]),
      (
        'Recently played with',
        'Recently played with',
        people.recent.take(20).toList(),
      ),
      ('Blocked', 'Blocked', people.blocked.toList()..sort(byName)),
    ];
    final rooms = [
      for (final group in model.groups)
        for (final room in group.rooms) (group, room),
    ];
    const chatting = 'Group chats';
    return [
      if (rooms.isNotEmpty) ...[
        (
          heading: chatting,
          title: chatting,
          count: rooms.length,
          person: null,
          room: null,
        ),
        if (!_folded.contains(chatting))
          for (final room in rooms)
            (
              heading: chatting,
              title: chatting,
              count: 0,
              person: null,
              room: room,
            ),
      ],
      for (final (key, title, members) in parts)
        // An empty category can still be renamed or deleted.
        if (members.isNotEmpty || key.startsWith(_category)) ...[
          (
            heading: key,
            title: title,
            count: members.length,
            person: null,
            room: null,
          ),
          if (!_folded.contains(key))
            for (final person in members)
              (heading: key, title: title, count: 0, person: person, room: null),
        ],
    ];
  }

  void _categoryMenu(int id, Offset at) {
    final model = widget.model;
    final group = model.categories.where((group) => group.id == id).firstOrNull;
    if (group == null) return;
    unawaited(showPopMenu(context, at, [
      (
        'edit',
        'Rename category',
        () async {
          final name = await askName(
            context,
            title: 'Rename ${group.name}',
            name: group.name,
          );
          if (name != null) await model.renameCategory(group, name);
        },
      ),
      (
        'delete',
        'Delete category',
        () async {
          if (await _actions.sure(
            'Delete ${group.name}?',
            'The friends in it stay your friends.',
            'Delete',
          )) {
            await model.deleteCategory(group);
          }
        },
      ),
    ]));
  }

  Widget _row(_Entry entry) {
    final model = widget.model;
    if (entry.room case (final group, final room)?) {
      final key = SteamGroups.key(room);
      return ProfileFriendRow(
        name: room.name,
        status: room.name == group.name
            ? '${group.members} members'
            : group.name,
        avatar: '',
        selected: key == model.chatWith,
        unread: model.isUnread(key),
        onTap: () => model.open(key),
        onMenu: (at) => _actions.groupMenu(group, at),
      );
    }
    final person = entry.person;
    if (person == null) {
      final folded = _folded.contains(entry.heading);
      final heading = Pressable(
        onTap: () => setState(() {
          if (!_folded.remove(entry.heading)) _folded.add(entry.heading);
        }),
        focusRadius: S.s,
        semanticLabel: '${entry.title}, ${entry.count}',
        builder: (context, state) => SizedBox(
          height: 36,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: Row(
              children: [
                Expanded(
                  child: CssText(
                    '${entry.title} · ${entry.count}',
                    style: gs(13,
                        weight: 700,
                        color:
                            state.hovered ? C.onSurface : C.onSurfaceVariant),
                  ),
                ),
                SymbolIcon(
                  folded ? 'keyboard_arrow_down' : 'keyboard_arrow_up',
                  size: 20,
                  color: C.onSurfaceVariant,
                ),
              ],
            ),
          ),
        ),
      );
      if (!entry.heading.startsWith(_category)) return heading;
      final id = int.parse(entry.heading.substring(_category.length));
      return GestureDetector(
        onSecondaryTapUp: (tap) => _categoryMenu(id, tap.globalPosition),
        child: heading,
      );
    }
    final request = entry.heading == 'Friend requests';
    final friend = model.isFriend(person.id);
    return ProfileFriendRow(
      name: steamPersonName(person),
      status: request ? 'Wants to be your friend' : model.status(person),
      avatar: model.avatar(person.id),
      selected: friend && person.id == model.chatWith,
      unread: friend && model.isUnread(person.id),
      onTap: friend
          ? () => model.open(person.id)
          : () => unawaited(openSteamProfile(context, person.id)),
      onMenu: (at) => _actions.menu(person, at, request: entry.heading == 'Friend requests'),
      onAccept: request
          ? () => unawaited(model.answer(person, accept: true))
          : null,
      onIgnore: request
          ? () => unawaited(model.answer(person, accept: false))
          : null,
    );
  }

  Widget _message(String text, {String? action, VoidCallback? onAction}) =>
      Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SymbolIcon('group', size: 48, color: C.outline),
            const SizedBox(height: 16),
            CssText(
              text,
              textAlign: TextAlign.center,
              style: gs(16, lineHeight: 24 / 16, color: C.onSurfaceVariant),
            ),
            if (action != null) ...[
              const SizedBox(height: 16),
              CssButton(
                label: action,
                kind: CssButtonKind.tonal,
                onTap: onAction,
              ),
            ],
          ],
        ),
      );

  Widget _body() {
    final model = widget.model;
    if (!widget.connected) {
      return _message(
        'Connect Steam to see your friends.',
        action: 'Open Stores',
        onAction: widget.onStores,
      );
    }
    if (model.people == null) {
      if (!model.loaded || _opening) return _message('Waiting for Steam…');
      return _message(
        'Steam is closed. Open it to see your friends and chat.',
        action: 'Open Steam',
        onAction: _openSteam,
      );
    }
    final entries = _entries();
    final list = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SearchField(
          controller: _search,
          hintText: tr('Search friends'),
          onChanged: (_) => setState(() {}),
        ),
        const SizedBox(height: 8),
        Expanded(
          child: entries.isEmpty
              ? Padding(
                  padding: const EdgeInsets.all(16),
                  child: CssText(
                    _search.text.trim().isEmpty
                        ? 'Friends you add on Steam show up here.'
                        : 'Nobody matches that name.',
                    style: gs(14, color: C.onSurfaceVariant),
                  ),
                )
              : ListView.builder(
                  controller: _scroll,
                  itemCount: entries.length,
                  itemBuilder: (context, index) => _row(entries[index]),
                ),
        ),
      ],
    );
    final open = model.chatWith;
    final person = open.isEmpty ? null : model.find(open);
    return LayoutBuilder(
      builder: (context, constraints) => Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            width: (constraints.maxWidth * (person == null ? .36 : .27))
                .clamp(220.0, 340.0),
            child: _Card(
              padding: const EdgeInsets.fromLTRB(12, 12, 12, 4),
              child: list,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: open.isEmpty ||
                    SteamGroups.isRoom(open) && model.findRoom(open) == null
                ? _quiet()
                : Column(
                    children: [
                      if (model.tabs.length > 1) ...[
                        ChatTabs(model: model, tabs: [...model.tabs]),
                        const SizedBox(height: 8),
                      ],
                      Expanded(child: _Card(child: FriendChat(
                      key: ValueKey(open),
                      model: model,
                      id: open,
                      person: person,
                      room: model.findRoom(open),
                      onMenu: switch ((person, model.findRoom(open))) {
                        (final person?, _) => (at) => _actions.menu(person, at),
                        (_, (final group, _)) =>
                          (at) => _actions.groupMenu(group, at),
                        _ => null,
                      },
                    ))),
                    ],
                  ),
          ),
          if (person != null &&
              constraints.maxWidth >= 1000 &&
              !css.hidden('friend-panel')) ...[
            const SizedBox(width: 12),
            SizedBox(
              width: 248,
              child: FriendPanel(
                key: ValueKey('panel-$open'),
                model: model,
                person: person,
              ),
            ),
          ],
        ],
      ),
    );
  }

  /// What friends did, while no conversation is open.
  Widget _quiet() => _Card(
        padding: const EdgeInsets.fromLTRB(20, 14, 20, 0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            CssText(
              'Pick a friend to chat with.',
              style: gs(14, color: C.onSurfaceVariant),
            ),
            const SizedBox(height: 4),
            CssText(
              'Friend activity',
              style: gs(20, weight: 500, lineHeight: 1.4, color: C.onSurface),
            ),
            const SizedBox(height: 8),
            Expanded(child: widget.activity(widget.model)),
          ],
        ),
      );

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          height: 40,
          child: Row(
            children: [
              Expanded(
                child: CssText(
                  'Friends',
                  style: gs(32,
                      weight: 500,
                      lineHeight: 40 / 32,
                      letterSpacingEm: -0.035,
                      color: C.onSurface),
                ),
              ),
              if (widget.connected)
                ListenableBuilder(
                  listenable: widget.model,
                  builder: (context, _) => switch (widget.model.ownState) {
                    null => const SizedBox.shrink(),
                    final state => _OwnStatus(
                        state: state,
                        onChange: (state) =>
                            unawaited(widget.model.setOwnState(state)),
                      ),
                  },
                ),
              if (widget.connected)
                ListenableBuilder(
                  listenable: widget.model,
                  builder: (context, _) => switch (widget.model.trades) {
                    0 => ProfileIconButton(
                        icon: 'swap_horiz',
                        label: 'Trade offers on Steam\'s page',
                        onTap: () =>
                            unawaited(showInBrowser(steamTradeOffersUrl)),
                      ),
                    final count => CssButton(
                        label: count == 1
                            ? '1 trade offer'
                            : '$count trade offers',
                        icon: 'swap_horiz',
                        iconSize: 20,
                        kind: CssButtonKind.tonal,
                        onTap: () =>
                            unawaited(showInBrowser(steamTradeOffersUrl)),
                      ),
                  },
                ),
              if (widget.connected) ...[
                ProfileIconButton(
                  icon: 'timeline',
                  label: 'Friend activity',
                  onTap: () => unawaited(openSheet(
                    context,
                    'Friend activity',
                    (context) => ActivityDialog(model: widget.model),
                  )),
                ),
                ProfileIconButton(
                  icon: 'family_restroom',
                  label: 'Steam family',
                  onTap: () => unawaited(openSheet(
                    context,
                    'Steam family',
                    (context) => FamilyDialog(model: widget.model),
                  )),
                ),
              ],
              if (widget.connected)
                ProfileIconButton(
                  icon: 'forum',
                  label: 'New group chat',
                  onTap: () => unawaited(showDialog<void>(
                    context: context,
                    builder: (context) => GroupChatDialog(model: widget.model),
                  )),
                ),
              if (widget.connected)
                ProfileIconButton(
                  icon: 'person_add',
                  label: 'Add a friend',
                  onTap: () => unawaited(showDialog<void>(
                    context: context,
                    builder: (context) =>
                        AddFriendDialog(ownId: widget.model.user),
                  )),
                ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        Expanded(
          child: ListenableBuilder(
            listenable: widget.model,
            builder: (context, _) => _body(),
          ),
        ),
      ],
    );
  }
}

class _Card extends StatelessWidget {
  const _Card({required this.child, this.padding = const EdgeInsets.all(12)});

  final Widget child;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) => Material(
        color: C.surfaceContainer,
        borderRadius: BorderRadius.circular(S.xl),
        clipBehavior: Clip.antiAlias,
        child: Padding(padding: padding, child: child),
      );
}

class FriendChat extends StatefulWidget {
  const FriendChat({
    super.key,
    required this.model,
    required this.id,
    required this.person,
    required this.onMenu,
    this.room,
    this.onClose,
  });

  final FriendsModel model;

  /// Set when it is one of a group's.
  final (SteamGroup, SteamRoom)? room;
  final String id;
  final SteamPerson? person;
  final ValueChanged<Offset>? onMenu;
  final VoidCallback? onClose;

  @override
  State<FriendChat> createState() => _FriendChatState();
}

class _FriendChatState extends State<FriendChat> {
  late final _text =
      TextEditingController(text: widget.model.drafts[widget.id] ?? '');
  final _focus = FocusNode();
  final _menuKey = GlobalKey();
  bool _picking = false;
  bool _sending = false;

  @override
  void initState() {
    super.initState();
    _text.addListener(_keepDraft);
    _focus.requestFocus();
  }

  @override
  void dispose() {
    _text.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _keepDraft() => widget.model.drafts[widget.id] = _text.text;

  Future<void> _send([String? sticker]) async {
    final text = sticker ?? _text.text.trim();
    if (text.isEmpty || _sending) return;
    setState(() {
      _sending = true;
      _picking = false;
    });
    if (sticker == null) _text.clear();
    final sent = await widget.model.send(widget.id, text);
    if (!mounted) return;
    setState(() => _sending = false);
    if (!sent && sticker == null && _text.text.isEmpty) _text.text = text;
    _focus.requestFocus();
  }

  Future<void> _sendPicture() async {
    if (_sending) return;
    final Uint8List bytes;
    try {
      final path = await pickFile(
        title: 'Choose a picture',
        extensions: ['png', 'jpg', 'jpeg', 'gif', 'webp'],
      );
      if (path == null) return;
      bytes = await File(path).readAsBytes();
    } on FileSystemException {
      notifications.notify(
        title: 'Could not read the picture',
        icon: 'error',
      );
      return;
    } catch (error) {
      notifications.notify(
        title: 'Could not choose a picture',
        body: errorText(error),
        icon: 'error',
      );
      return;
    }
    if (!mounted) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const CssText('Send this picture?'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 280, maxWidth: 420),
              child: Image.memory(
                bytes,
                cacheWidth: 840,
                errorBuilder: (_, _, _) =>
                    const CssText('It cannot be shown here.'),
              ),
            ),
            const SizedBox(height: 12),
            CssText(
              'Steam keeps it, and anyone who has its address can see it.',
              style: gs(14, color: C.onSurfaceVariant),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const CssText('Cancel'),
          ),
          TextButton(
            autofocus: true,
            onPressed: () => Navigator.pop(context, true),
            child: const CssText('Send'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => _sending = true);
    await widget.model.sendPicture(widget.id, bytes);
    if (!mounted) return;
    setState(() => _sending = false);
    _focus.requestFocus();
  }

  void _togglePicker() {
    setState(() => _picking = !_picking);
    if (_picking) unawaited(widget.model.loadStickers());
  }

  void _addEmoticon(String name) {
    _text.text += ':$name:';
    _text.selection = TextSelection.collapsed(offset: _text.text.length);
    _focus.requestFocus();
  }

  Widget _header() {
    final person = widget.person;
    final room = widget.room;
    final name = room?.$2.name ??
        (person == null ? 'Steam friend' : steamPersonName(person));
    final invite = person == null ? null : FriendsModel.inviteOf(person);
    return Row(
      children: [
        const SizedBox(width: 4),
        ProfileAvatar(
          url: widget.model.avatar(widget.id),
          size: 40,
          iconSize: 22,
          background: C.secondaryContainer,
          foreground: C.onSecondaryContainer,
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              CssText.raw(
                name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: gs(16, weight: 500, color: C.onSurface),
              ),
              if (person != null || room != null)
                CssText(
                  person == null
                      ? '${room!.$1.name} · ${room.$1.members} members'
                      : widget.model.status(person),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: gs(13, color: C.onSurfaceVariant),
                ),
            ],
          ),
        ),
        if (invite != null) ...[
          CssButton(
            label: 'Join game',
            kind: CssButtonKind.tonal,
            height: 36,
            onTap: () => unawaited(widget.model.join(invite, widget.id)),
          ),
          const SizedBox(width: 4),
        ],
        if (widget.onMenu case final open?)
          ProfileIconButton(
            key: _menuKey,
            icon: 'more_horiz',
            label: 'More',
            onTap: () {
              final box =
                  _menuKey.currentContext!.findRenderObject()! as RenderBox;
              open(box.localToGlobal(box.size.bottomLeft(Offset.zero)));
            },
          ),
        ProfileIconButton(
          icon: 'close',
          label: 'Close chat',
          onTap: widget.onClose ?? () => widget.model.closeTab(widget.id),
        ),
      ],
    );
  }

  Widget _messages() {
    final lines = widget.model.lines;
    if (lines == null || lines.isEmpty) {
      return Center(
        child: CssText(
          lines != null
              ? 'No messages yet. Say hello!'
              : widget.model.chatError.isEmpty
                  ? 'Loading…'
                  : '',
          style: gs(14, color: C.onSurfaceVariant),
        ),
      );
    }
    final authors = widget.model.authors;
    String? author(int index) =>
        authors != null && index >= 0 && index < authors.length
            ? authors[index]
            : null;
    final now = DateTime.now();
    final invited = lines.lastIndexWhere(steamInviteOpen);
    final list = ListView.builder(
      reverse: true,
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
      itemCount: lines.length,
      itemBuilder: (context, back) {
        final index = lines.length - 1 - back;
        final line = lines[index];
        final at = DateTime.fromMillisecondsSinceEpoch(line.time * 1000);
        final before = index == 0
            ? null
            : DateTime.fromMillisecondsSinceEpoch(
                lines[index - 1].time * 1000,
              );
        final next = index + 1 < lines.length ? lines[index + 1] : null;
        final ends = next == null ||
            next.mine != line.mine ||
            author(index + 1) != author(index) ||
            next.time - line.time > 300;
        return Column(
          crossAxisAlignment:
              line.mine ? CrossAxisAlignment.end : CrossAxisAlignment.start,
          children: [
            if (before == null || !DateUtils.isSameDay(before, at))
              Center(
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  child: CssText(
                    chatDay(at, now),
                    style: gs(12, weight: 500, color: C.onSurfaceVariant),
                  ),
                ),
              ),
            if (author(index) case final from?
                when !line.mine && author(index - 1) != from)
              Padding(
                padding: const EdgeInsets.fromLTRB(6, 4, 6, 4),
                child: CssText.raw(
                  widget.model.nameOf(from),
                  style: gs(12, weight: 600, color: C.onSurfaceVariant),
                ),
              ),
            _Bubble(
              key: ValueKey('${line.time}:${line.text}'),
              line: line,
            ),
            if (index == invited)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: CssButton(
                  label: 'Join',
                  kind: CssButtonKind.tonal,
                  height: 36,
                  onTap: () => unawaited(
                    widget.model.join(steamInvite(line.text)!, widget.id),
                  ),
                ),
              ),
            if (ends)
              Padding(
                padding: const EdgeInsets.fromLTRB(6, 4, 6, 8),
                child: CssText(
                  '${at.hour.toString().padLeft(2, '0')}:'
                  '${at.minute.toString().padLeft(2, '0')}',
                  style: gs(11, color: C.outline),
                ),
              )
            else
              const SizedBox(height: 4),
          ],
        );
      },
    );
    return couchMode.value ? list : SelectionArea(child: list);
  }

  Widget _picker() {
    final owned = widget.model.stickers;
    if (owned == null || owned.stickers.isEmpty && owned.emoticons.isEmpty) {
      return Center(
        child: CssText(
          owned != null
              ? 'You have no stickers yet. Steam\'s Points Shop has some.'
              : widget.model.stickersError.isEmpty
                  ? 'Loading…'
                  : widget.model.stickersError,
          textAlign: TextAlign.center,
          style: gs(14, color: C.onSurfaceVariant),
        ),
      );
    }
    Widget grid(
      List<String> names,
      String kind,
      double size,
      ValueChanged<String> onPick,
    ) =>
        Wrap(
          spacing: 4,
          runSpacing: 4,
          children: [
            for (final name in names)
              CssTip(
                message: name,
                child: Pressable(
                  onTap: () => onPick(name),
                  focusRadius: S.s,
                  semanticLabel: name,
                  builder: (context, state) => CssBox('sticker',
                    width: size + 12,
                    height: size + 12,
                    padding: const EdgeInsets.all(6),
                    decoration: BoxDecoration(
                      color: state.hovered ? fade(C.onSurface, 0.1) : null,
                      borderRadius: BorderRadius.circular(S.s),
                    ),
                    child: ArtImage(
                      url: steamEconomyUrl(kind, name),
                      fit: BoxFit.contain,
                    ),
                  ),
                ),
              ),
          ],
        );
    return ListView(
      padding: const EdgeInsets.all(8),
      children: [
        if (owned.stickers.isNotEmpty) ...[
          CssText('Stickers', style: gs(14, weight: 700, color: C.onSurface)),
          const SizedBox(height: 8),
          grid(owned.stickers, 'stickerstatic', 72,
              (name) => unawaited(_send('/sticker $name'))),
          const SizedBox(height: 16),
        ],
        if (owned.emoticons.isNotEmpty) ...[
          CssText('Emoticons', style: gs(14, weight: 700, color: C.onSurface)),
          const SizedBox(height: 8),
          grid(owned.emoticons, 'emoticonlarge', 28, _addEmoticon),
        ],
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final error = widget.model.chatError;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _header(),
        const SizedBox(height: 8),
        Expanded(child: _picking ? _picker() : _messages()),
        if (error.isNotEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            child: CssText(error, style: gs(13, color: C.error)),
          ),
        const SizedBox(height: 4),
        Row(
          children: [
            Expanded(
              child: FieldArea(
                focusNode: _focus,
                child: CssBox('message-field',
                  height: 48,
                  padding: const EdgeInsets.symmetric(horizontal: 20),
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: C.surfaceContainerLowest,
                    borderRadius: BorderRadius.circular(S.full),
                  ),
                  child: TextField(
                    controller: _text,
                    focusNode: _focus,
                    maxLength: 2000,
                    style: gs(15, color: C.onSurface),
                    cursorColor: C.primary,
                    // Otherwise it loses the focus with every message.
                    onEditingComplete: () {},
                    onSubmitted: (_) => unawaited(_send()),
                    decoration: InputDecoration.collapsed(
                      hintText: tr('Message '
                          '${widget.room?.$2.name ?? (widget.person == null ? tr('your friend') : steamPersonName(widget.person!))}'),
                      hintStyle: gs(15, color: C.onSurfaceVariant),
                    ).copyWith(counterText: ''),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 4),
            if (!couchMode.value)
              ProfileIconButton(
                icon: 'image',
                label: 'Send a picture',
                onTap: () => unawaited(_sendPicture()),
              ),
            ProfileIconButton(
              icon: 'face',
              label: 'Stickers',
              onTap: _togglePicker,
            ),
            ProfileIconButton(
              icon: 'send',
              label: 'Send',
              onTap: () => unawaited(_send()),
            ),
          ],
        ),
      ],
    );
  }
}

/// Where Steam keeps the pictures of stickers and emoticons.
String steamEconomyUrl(String kind, String name) =>
    'https://community.fastly.steamstatic.com/economy/$kind/'
    '${Uri.encodeComponent(name)}';

String chatDay(DateTime day, DateTime now) {
  if (DateUtils.isSameDay(day, now)) return 'Today';
  if (DateUtils.isSameDay(day, DateTime(now.year, now.month, now.day - 1))) {
    return 'Yesterday';
  }
  const months = [
    'January', 'February', 'March', 'April', 'May', 'June', 'July', //
    'August', 'September', 'October', 'November', 'December',
  ];
  final date = '${day.day} ${months[day.month - 1]}';
  return day.year == now.year ? date : '$date ${day.year}';
}

final _link = RegExp(r'https?://[^\s<>"]+[^\s<>".,;:!?)\]]');

class _Bubble extends StatefulWidget {
  const _Bubble({super.key, required this.line});

  final SteamChatLine line;

  @override
  State<_Bubble> createState() => _BubbleState();
}

class _BubbleState extends State<_Bubble> {
  late final _content = steamChatContent(widget.line.text);
  late final _pictures = steamChatPictures(_content.text);
  final _links = <TapGestureRecognizer>[];
  late final List<InlineSpan> _spans = _build();

  @override
  void dispose() {
    for (final link in _links) {
      link.dispose();
    }
    super.dispose();
  }

  List<InlineSpan> _build() {
    final spans = <InlineSpan>[];
    var emoticon = 0;
    void text(String part) {
      final pieces = part.split('\uFFFC');
      for (final (index, piece) in pieces.indexed) {
        if (index > 0) {
          final name = _content.emoticons[emoticon++];
          spans.add(WidgetSpan(
            alignment: PlaceholderAlignment.middle,
            child: CssTip(
              message: ':$name:',
              child: SizedBox.square(
                dimension: 22,
                child: ArtImage(
                  url: steamEconomyUrl('emoticonlarge', name),
                  fit: BoxFit.contain,
                ),
              ),
            ),
          ));
        }
        if (piece.isNotEmpty) spans.add(TextSpan(text: piece));
      }
    }

    var end = 0;
    for (final match in _link.allMatches(_content.text)) {
      text(_content.text.substring(end, match.start));
      final url = match[0]!;
      final tap = TapGestureRecognizer()
        ..onTap = () => unawaited(openInside(context, url));
      _links.add(tap);
      spans.add(TextSpan(
        text: url,
        recognizer: tap,
        style: TextStyle(
          color: C.primary,
          decoration: TextDecoration.underline,
          decorationColor: C.primary,
        ),
      ));
      end = match.end;
    }
    text(_content.text.substring(end));
    return spans;
  }

  void _open() {
    if (_pictures.firstOrNull case final url?) return _enlarge(url);
    if (_link.firstMatch(_content.text)?[0] case final url?) {
      unawaited(openInside(context, url));
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!couchMode.value) return _message();
    final mine = widget.line.mine;
    return OnFocus(
      onFocus: bringIntoView,
      child: Pressable(
        onTap: _open,
        focusRadius: S.l,
        builder: (context, _) => Padding(
          padding: const EdgeInsets.all(4),
          child: Align(
            alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
            child: _message(),
          ),
        ),
      ),
    );
  }

  Widget _message() {
    if (_content.sticker.isNotEmpty) {
      return CssTip(
        message: _content.sticker,
        child: SizedBox.square(
          dimension: 128,
          child: ArtImage(
            url: steamEconomyUrl('stickerstatic', _content.sticker),
            fit: BoxFit.contain,
          ),
        ),
      );
    }
    final mine = widget.line.mine;
    // A picture alone needs no address next to it.
    if (_pictures.length == 1 && _content.text == _pictures.single) {
      return _picture(_pictures.single);
    }
    if (_pictures.isNotEmpty) {
      return Column(
        crossAxisAlignment:
            mine ? CrossAxisAlignment.end : CrossAxisAlignment.start,
        children: [
          _words(mine),
          for (final url in _pictures.take(4))
            Padding(padding: const EdgeInsets.only(top: 4), child: _picture(url)),
        ],
      );
    }
    return _words(mine);
  }

  void _enlarge(String url) => unawaited(showDialog<void>(
    context: context,
    builder: (context) => GestureDetector(
      onTap: () => Navigator.pop(context),
      child: Padding(
        padding: const EdgeInsets.all(48),
        child: ArtImage(
          url: overlayImageUrl(url, width: 1600),
          fit: BoxFit.contain,
        ),
      ),
    ),
  ));

  Widget _picture(String url) {
    final small = overlayImageUrl(url, width: 480);
    return Pressable(
      onTap: () => _enlarge(url),
      focusable: couchMode.value ? false : null,
      focusRadius: S.m,
      semanticLabel: 'Picture',
      builder: (context, _) => ClipRRect(
        borderRadius: BorderRadius.circular(S.m),
        child: SizedBox(
          width: 260,
          height: 180,
          child: ColoredBox(
            color: C.surfaceContainerHighest,
            child: ArtImage(url: small, fit: BoxFit.contain),
          ),
        ),
      ),
    );
  }

  Widget _words(bool mine) {
    return FractionallySizedBox(
      widthFactor: 0.78,
      alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
      child: Align(
        alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
        child: CssBox('bubble',
          classes: {mine ? 'mine' : 'theirs'},
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          decoration: BoxDecoration(
            color: mine ? C.primaryContainer : C.surfaceContainerHighest,
            borderRadius: BorderRadius.circular(18),
          ),
          child: Text.rich(
            TextSpan(children: _spans),
            style: gs(
              15,
              lineHeight: 21 / 15,
              color: mine ? C.onPrimaryContainer : C.onSurface,
            ),
          ),
        ),
      ),
    );
  }
}
