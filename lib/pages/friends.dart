import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';

import '../art_cache.dart';
import '../friends.dart';
import '../notifications.dart';
import '../platform.dart' show errorText, openExternalUrl;
import '../profile_sidebar/parts.dart' show ProfileAvatar, ProfileFriendRow, ProfileIconButton;
import '../smooth_scroll.dart';
import '../steam.dart';
import '../tokens.dart';
import '../widgets.dart';

const _addFriendUrl = 'https://steamcommunity.com/my/friends/add';

String steamPersonName(SteamPerson person) =>
    person.nickname.isEmpty ? person.name : person.nickname;

/// What a right click on someone offers.
Future<void> showFriendMenu(
  BuildContext context,
  Offset at, {
  required String id,
  VoidCallback? onMessage,
  VoidCallback? onJoin,
  VoidCallback? onAccept,
  VoidCallback? onIgnore,
  VoidCallback? onAdd,
}) async {
  final overlay = Overlay.of(context).context.findRenderObject()! as RenderBox;
  final point = overlay.globalToLocal(at);
  PopupMenuItem<VoidCallback> item(
    String icon,
    String label,
    VoidCallback action,
  ) =>
      PopupMenuItem(
        value: action,
        height: 40,
        child: Row(
          children: [
            SymbolIcon(icon, size: 20, color: C.onSurfaceVariant),
            const SizedBox(width: 12),
            Flexible(
              child: Text(label, style: gs(14, color: C.onSurface)),
            ),
          ],
        ),
      );
  final picked = await showMenu<VoidCallback>(
    context: context,
    position: RelativeRect.fromRect(point & Size.zero, Offset.zero & overlay.size),
    color: C.surfaceContainerHighest,
    surfaceTintColor: Colors.transparent,
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(S.l)),
    items: [
      if (onMessage != null) item('chat', 'Message', onMessage),
      if (onJoin != null) item('play_arrow', 'Join game', onJoin),
      if (onAccept != null) item('check', 'Accept request', onAccept),
      if (onIgnore != null) item('close', 'Ignore request', onIgnore),
      if (onAdd != null) item('person_add', 'Add as friend', onAdd),
      item(
        'open_in_new',
        'View Steam profile',
        () => unawaited(openExternalUrl(steamProfileUrl(id))),
      ),
    ],
  );
  picked?.call();
}

/// The friends on Steam, and the conversation with one of them.
class FriendsView extends StatefulWidget {
  const FriendsView({
    super.key,
    required this.model,
    required this.connected,
    required this.steamSource,
    required this.onStores,
  });

  final FriendsModel model;

  /// Whether the user has Steam connected.
  final bool connected;
  final String steamSource;
  final VoidCallback onStores;

  @override
  State<FriendsView> createState() => _FriendsViewState();
}

typedef _Entry = ({String heading, int count, SteamPerson? person});

class _FriendsViewState extends State<FriendsView> {
  final _search = TextEditingController();
  final _scroll = SmoothScrollController();
  final _folded = {'Offline', 'Recently played with'};
  bool _opening = false;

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
            (heading: '', count: 0, person: person),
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
    final sorted = people.friends.toList()..sort(byName);
    final groups = {
      'Friend requests': model.requests,
      'Chats': chats,
      'Playing': sorted.where((person) => person.playing).toList(),
      'Online': sorted
          .where((person) => !person.playing && person.status != 'Offline')
          .toList(),
      'Offline': sorted
          .where((person) => !person.playing && person.status == 'Offline')
          .toList(),
      'Recently played with': people.recent.take(20).toList(),
    };
    return [
      for (final MapEntry(key: name, value: members) in groups.entries)
        if (members.isNotEmpty) ...[
          (heading: name, count: members.length, person: null),
          if (!_folded.contains(name))
            for (final person in members)
              (heading: name, count: 0, person: person),
        ],
    ];
  }

  void _menu(SteamPerson person, Offset at, String group) {
    final model = widget.model;
    final request = group == 'Friend requests';
    final friend = model.isFriend(person.id);
    final invite = FriendsModel.inviteOf(person);
    unawaited(showFriendMenu(
      context,
      at,
      id: person.id,
      onMessage: friend ? () => model.open(person.id) : null,
      onJoin: friend && invite != null
          ? () => unawaited(model.join(invite, person.id))
          : null,
      onAccept: request
          ? () => unawaited(model.answer(person, accept: true))
          : null,
      onIgnore: request
          ? () => unawaited(model.answer(person, accept: false))
          : null,
      onAdd: !request && !friend
          ? () => unawaited(model.answer(person, accept: true))
          : null,
    ));
  }

  Widget _row(_Entry entry) {
    final model = widget.model;
    final person = entry.person;
    if (person == null) {
      final folded = _folded.contains(entry.heading);
      return Pressable(
        onTap: () => setState(() {
          if (!_folded.remove(entry.heading)) _folded.add(entry.heading);
        }),
        focusRadius: S.s,
        semanticLabel: '${entry.heading}, ${entry.count}',
        builder: (context, state) => SizedBox(
          height: 36,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    '${entry.heading} · ${entry.count}',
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
          : () => unawaited(openExternalUrl(steamProfileUrl(person.id))),
      onMenu: (at) => _menu(person, at, entry.heading),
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
            const SymbolIcon('group', size: 48, color: C.outline),
            const SizedBox(height: 16),
            Text(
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
          hintText: 'Search friends',
          onChanged: (_) => setState(() {}),
        ),
        const SizedBox(height: 8),
        Expanded(
          child: entries.isEmpty
              ? Padding(
                  padding: const EdgeInsets.all(16),
                  child: Text(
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
            width: (constraints.maxWidth * 0.36).clamp(220.0, 340.0),
            child: _Card(
              padding: const EdgeInsets.fromLTRB(12, 12, 12, 4),
              child: list,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: _Card(
              child: open.isEmpty
                  ? _message('Pick a friend to chat with.')
                  : _Chat(
                      key: ValueKey(open),
                      model: model,
                      id: open,
                      person: person,
                      onMenu: person == null
                          ? null
                          : (at) => _menu(person, at, ''),
                    ),
            ),
          ),
        ],
      ),
    );
  }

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
                child: Text(
                  'Friends',
                  style: gs(32, lineHeight: 40 / 32, color: C.onSurface),
                ),
              ),
              if (widget.connected)
                ProfileIconButton(
                  icon: 'person_add',
                  label: 'Add a friend on Steam\'s page',
                  onTap: () => unawaited(openExternalUrl(_addFriendUrl)),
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

class _Chat extends StatefulWidget {
  const _Chat({
    super.key,
    required this.model,
    required this.id,
    required this.person,
    required this.onMenu,
  });

  final FriendsModel model;
  final String id;
  final SteamPerson? person;
  final ValueChanged<Offset>? onMenu;

  @override
  State<_Chat> createState() => _ChatState();
}

class _ChatState extends State<_Chat> {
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
    final name = person == null ? 'Steam friend' : steamPersonName(person);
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
              Text(
                name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: gs(16, weight: 500, color: C.onSurface),
              ),
              if (person != null)
                Text(
                  widget.model.status(person),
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
          onTap: () => widget.model.open(''),
        ),
      ],
    );
  }

  Widget _messages() {
    final lines = widget.model.lines;
    if (lines == null || lines.isEmpty) {
      return Center(
        child: Text(
          lines != null
              ? 'No messages yet. Say hello!'
              : widget.model.chatError.isEmpty
                  ? 'Loading…'
                  : '',
          style: gs(14, color: C.onSurfaceVariant),
        ),
      );
    }
    final now = DateTime.now();
    // Older ones are for lobbies that are most likely gone.
    final invited = lines.lastIndexWhere(
      (line) =>
          !line.mine &&
          now.millisecondsSinceEpoch ~/ 1000 - line.time <
              const Duration(hours: 2).inSeconds &&
          steamInvite(line.text) != null,
    );
    return SelectionArea(
      child: ListView.builder(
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
              next.time - line.time > 300;
          return Column(
            crossAxisAlignment:
                line.mine ? CrossAxisAlignment.end : CrossAxisAlignment.start,
            children: [
              if (before == null || !DateUtils.isSameDay(before, at))
                Center(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    child: Text(
                      chatDay(at, now),
                      style: gs(12, weight: 500, color: C.onSurfaceVariant),
                    ),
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
                  child: Text(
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
      ),
    );
  }

  Widget _picker() {
    final owned = widget.model.stickers;
    if (owned == null || owned.stickers.isEmpty && owned.emoticons.isEmpty) {
      return Center(
        child: Text(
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
              Tooltip(
                message: name,
                child: Pressable(
                  onTap: () => onPick(name),
                  focusRadius: S.s,
                  semanticLabel: name,
                  builder: (context, state) => Container(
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
          Text('Stickers', style: gs(14, weight: 700, color: C.onSurface)),
          const SizedBox(height: 8),
          grid(owned.stickers, 'stickerstatic', 72,
              (name) => unawaited(_send('/sticker $name'))),
          const SizedBox(height: 16),
        ],
        if (owned.emoticons.isNotEmpty) ...[
          Text('Emoticons', style: gs(14, weight: 700, color: C.onSurface)),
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
            child: Text(error, style: gs(13, color: C.error)),
          ),
        const SizedBox(height: 4),
        Row(
          children: [
            Expanded(
              child: Container(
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
                    hintText: 'Message '
                        '${widget.person == null ? 'your friend' : steamPersonName(widget.person!)}',
                    hintStyle: gs(15, color: C.onSurfaceVariant),
                  ).copyWith(counterText: ''),
                ),
              ),
            ),
            const SizedBox(width: 4),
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
            child: Tooltip(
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
        ..onTap = () => unawaited(openExternalUrl(url));
      _links.add(tap);
      spans.add(TextSpan(
        text: url,
        recognizer: tap,
        style: const TextStyle(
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

  @override
  Widget build(BuildContext context) {
    if (_content.sticker.isNotEmpty) {
      return Tooltip(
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
    return FractionallySizedBox(
      widthFactor: 0.78,
      alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
      child: Align(
        alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
        child: Container(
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
