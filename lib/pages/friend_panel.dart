import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../art_cache.dart';
import '../css.dart';
import '../friends.dart';
import '../steam.dart';
import '../tokens.dart';
import '../widgets.dart';
import 'friends.dart' show steamPersonName;
import 'reader.dart';
import 'steam_profile.dart' show FramedAvatar;

/// The one the user talks with, beside the conversation.
class FriendPanel extends StatefulWidget {
  const FriendPanel({super.key, required this.model, required this.person});

  final FriendsModel model;
  final SteamPerson person;

  @override
  State<FriendPanel> createState() => _FriendPanelState();
}

class _FriendPanelState extends State<FriendPanel> {
  static final _known = <String, Map<String, dynamic>>{};

  Map<String, dynamic>? get _profile => _known[widget.person.id];

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  /// Only the few things that are shown here are kept.
  Future<void> _load() async {
    final id = widget.person.id;
    if (_known.containsKey(id)) return;
    try {
      final all = await readerLinks.profile(id);
      if (_known.length >= 20) _known.remove(_known.keys.first);
      _known[id] = {
        for (final key in const [
          'avatar',
          'frame',
          'level',
          'location',
          'background',
          'badge',
        ])
          key: ?all[key],
      };
    } catch (_) {
      // What Steam's friends list tells is enough.
      return;
    }
    if (mounted) setState(() {});
  }

  String _text(String key) => _profile?[key]?.toString() ?? '';

  Widget _game(int appid) => Pressable(
        onTap: () => unawaited(openInside(
          context,
          'https://store.steampowered.com/app/$appid/',
        )),
        focusRadius: S.m,
        semanticLabel: 'The game they play',
        builder: (context, state) => AnimatedScale(
          scale: state.hovered ? 1.02 : 1,
          duration: const Duration(milliseconds: 180),
          curve: M.emphasized,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(S.m),
            child: AspectRatio(
              aspectRatio: 460 / 215,
              child: ArtImage(url: wideUrl(appid), fit: BoxFit.cover),
            ),
          ),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final model = widget.model;
    final person = widget.person;
    final invite = FriendsModel.inviteOf(person);
    final level = _profile?['level'] as int? ?? 0;
    final background = _text('background');
    final badge = _profile?['badge'];
    return RiseIn(
      child: CssBox(
        'friend-panel',
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          color: C.surfaceContainer,
          borderRadius: BorderRadius.circular(S.xl),
        ),
        child: SingleChildScrollView(
          child: Stack(
            children: [
              if (background.isNotEmpty)
                Positioned(
                  left: 0,
                  right: 0,
                  top: 0,
                  height: 132,
                  child: Opacity(
                    opacity: .5,
                    child: ArtImage(
                      url: background,
                      alignment: Alignment.topCenter,
                    ),
                  ),
                ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 28, 16, 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Center(
                      child: FramedAvatar(
                        url: _text('avatar').isEmpty
                            ? model.avatar(person.id)
                            : _text('avatar'),
                        frame: _text('frame'),
                        size: 88,
                      ),
                    ),
                    const SizedBox(height: 14),
                    CssText.raw(
                      steamPersonName(person),
                      textAlign: TextAlign.center,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: gs(18, weight: 700, color: C.onSurface),
                    ),
                    if (person.nickname.isNotEmpty)
                      CssText.raw(
                        person.name,
                        textAlign: TextAlign.center,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: gs(13, color: C.onSurfaceVariant),
                      ),
                    const SizedBox(height: 4),
                    CssText(
                      model.status(person),
                      textAlign: TextAlign.center,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: gs(
                        13,
                        weight: 600,
                        color: person.playing || person.status != 'Offline'
                            ? C.online
                            : C.onSurfaceVariant,
                      ),
                    ),
                    if (level > 0 || _text('location').isNotEmpty) ...[
                      const SizedBox(height: 6),
                      CssText(
                        [
                          if (level > 0) 'Level $level',
                          if (_text('location').isNotEmpty) _text('location'),
                        ].join(' · '),
                        textAlign: TextAlign.center,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: gs(13, color: C.onSurfaceVariant),
                      ),
                    ],
                    if (person.app case final appid? when person.playing) ...[
                      const SizedBox(height: 14),
                      _game(appid),
                    ],
                    if (badge is Map && badge['title'] != null) ...[
                      const SizedBox(height: 14),
                      Row(
                        spacing: 10,
                        children: [
                          SizedBox.square(
                            dimension: 40,
                            child: ArtImage(
                              url: badge['image']?.toString(),
                              fit: BoxFit.contain,
                            ),
                          ),
                          Expanded(
                            child: CssText(
                              '${badge['title']}',
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: gs(13, color: C.onSurfaceVariant),
                            ),
                          ),
                        ],
                      ),
                    ],
                    const SizedBox(height: 16),
                    CssButton(
                      label: 'View profile',
                      icon: 'account_circle',
                      iconSize: 18,
                      horizontalPadding: 8,
                      kind: CssButtonKind.tonal,
                      onTap: () =>
                          unawaited(openSteamProfile(context, person.id)),
                    ),
                    if (invite != null) ...[
                      const SizedBox(height: 8),
                      CssButton(
                        label: 'Join game',
                        icon: 'play_arrow',
                        iconSize: 18,
                        onTap: () => unawaited(model.join(invite, person.id)),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The conversations that are open, one click away from each other.
class ChatTabs extends StatelessWidget {
  const ChatTabs({super.key, required this.model, required this.tabs});

  final FriendsModel model;
  final List<String> tabs;

  @override
  Widget build(BuildContext context) => SizedBox(
        height: 40,
        child: ListView.separated(
          scrollDirection: Axis.horizontal,
          itemCount: tabs.length,
          separatorBuilder: (_, _) => const SizedBox(width: 6),
          itemBuilder: (context, index) => _ChatTab(
            key: ValueKey(tabs[index]),
            model: model,
            id: tabs[index],
          ),
        ),
      );
}

class _ChatTab extends StatelessWidget {
  const _ChatTab({super.key, required this.model, required this.id});

  final FriendsModel model;
  final String id;

  @override
  Widget build(BuildContext context) {
    final on = model.chatWith == id;
    final person = model.find(id);
    final name = model.findRoom(id)?.$2.name ??
        (person == null ? 'Steam friend' : steamPersonName(person));
    return Pressable(
      onTap: () => model.open(id),
      focusRadius: S.full,
      semanticLabel: 'Chat with $name',
      builder: (context, state) => CssBox(
        'chat-tab',
        checked: on,
        duration: const Duration(milliseconds: 200),
        curve: M.emphasized,
        padding: const EdgeInsets.only(left: 14, right: 6),
        decoration: BoxDecoration(
          color: on
              ? C.secondaryContainer
              : fade(C.onSurface, state.hovered ? .1 : .05),
          borderRadius: BorderRadius.circular(S.full),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            // A message that was not read yet.
            AnimatedSize(
              duration: const Duration(milliseconds: 200),
              curve: M.emphasized,
              child: model.isUnread(id)
                  ? Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: Container(
                        width: 8,
                        height: 8,
                        decoration: BoxDecoration(
                          color: C.primary,
                          shape: BoxShape.circle,
                        ),
                      ),
                    )
                  : const SizedBox.shrink(),
            ),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 140),
              child: CssText.raw(
                name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: gs(
                  13,
                  weight: 600,
                  color: on ? C.onSecondaryContainer : C.onSurfaceVariant,
                ),
              ),
            ),
            const SizedBox(width: 4),
            CssTip(
              message: '${tr('Close')} $name',
              raw: true,
              child: Pressable(
                onTap: () => model.closeTab(id),
                focusRadius: S.full,
                semanticLabel: 'Close $name',
                builder: (context, state) => Padding(
                  padding: const EdgeInsets.all(5),
                  child: SymbolIcon(
                    'close',
                    size: 16,
                    color: state.hovered ? C.onSurface : C.onSurfaceVariant,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
