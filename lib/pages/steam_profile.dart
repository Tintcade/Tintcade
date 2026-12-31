import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../css.dart';
import '../art_cache.dart';
import '../friends.dart';
import '../platform.dart' show errorText;
import '../profile_sidebar/parts.dart';
import '../steam.dart';
import '../tokens.dart';
import '../widgets.dart';
import '../widgets/moving_picture.dart';
import 'dialogs/cards_dialog.dart';
import 'dialogs/points_dialog.dart';
import 'dialogs/profile_look_dialog.dart';
import 'player_stats.dart';
import 'reader.dart';

/// Everything Steam shows of a profile, or at least the little it always tells.
Future<Map<String, dynamic>> loadSteamProfile(String id) async {
  final page = await fetchSteamProfilePage(id);
  if (page != null) return page;
  final little = await fetchSteamOverlayProfile(id);
  return {
    'name': little.name,
    'avatar': little.avatar,
    'status': little.status,
    'summary': little.summary,
  };
}

List<Map<String, dynamic>> _items(Object? value) =>
    value is List ? value.whereType<Map<String, dynamic>>().toList() : const [];

String _text(Map<String, dynamic>? from, String key) =>
    from?[key]?.toString() ?? '';

List<String> _pictures(Object? value) =>
    value is List ? value.whereType<String>().toList() : const [];

/// Text with little pictures where U+FFFC is.
class _Words extends StatelessWidget {
  const _Words(this.text, this.pictures, {this.maxLines});

  final String text;
  final List<String> pictures;
  final int? maxLines;

  @override
  Widget build(BuildContext context) {
    final style = gs(14, lineHeight: 1.5, color: C.onSurfaceVariant);
    if (pictures.isEmpty) {
      return LinkText.raw(text, style: style, maxLines: maxLines);
    }
    var next = 0;
    return Text.rich(
      TextSpan(children: [
        for (final (index, part) in text.split('\uFFFC').indexed) ...[
          if (index > 0 && next < pictures.length)
            WidgetSpan(
              alignment: PlaceholderAlignment.middle,
              child: SizedBox.square(
                dimension: 20,
                child: ArtImage(url: pictures[next++], fit: BoxFit.contain),
              ),
            ),
          TextSpan(text: part),
        ],
      ]),
      style: style,
      maxLines: maxLines,
    );
  }
}

/// A Steam avatar with the frame around it. Both may move.
class FramedAvatar extends StatelessWidget {
  const FramedAvatar({
    super.key,
    required this.url,
    required this.frame,
    required this.size,
  });

  final String url;
  final String frame;
  final double size;

  @override
  Widget build(BuildContext context) => SizedBox.square(
        dimension: size,
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            Positioned.fill(
              child: ClipRRect(
                borderRadius: BorderRadius.circular(S.s),
                child: ColoredBox(
                  color: C.primaryContainer,
                  child: url.isEmpty
                      ? Center(
                          child: SymbolIcon('person',
                              size: size * .5, color: C.onPrimaryContainer),
                        )
                      : ArtImage(url: url),
                ),
              ),
            ),
            if (frame.isNotEmpty)
              Positioned.fill(
                left: size * -.11,
                top: size * -.11,
                right: size * -.11,
                bottom: size * -.11,
                child: IgnorePointer(
                  child: ArtImage(url: frame, fit: BoxFit.contain),
                ),
              ),
          ],
        ),
      );
}

class _Card extends StatelessWidget {
  const _Card({this.title = '', this.note = '', required this.children});

  final String title;
  final String note;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => CssBox('card',
        margin: const EdgeInsets.only(bottom: 14),
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: C.surfaceContainerHigh,
          borderRadius: BorderRadius.circular(S.l),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 12,
          children: [
            if (title.isNotEmpty)
              Row(
                children: [
                  Expanded(
                    child: CssText(title,
                        style: gs(16, weight: 700, color: C.onSurface)),
                  ),
                  if (note.isNotEmpty)
                    CssText(note, style: gs(13, color: C.onSurfaceVariant)),
                ],
              ),
            ...children,
          ],
        ),
      );
}

class _Picture extends StatelessWidget {
  const _Picture(
    this.item, {
    required this.width,
    required this.height,
    this.fit = BoxFit.contain,
  });

  final Map<String, dynamic> item;
  final double width;
  final double height;
  final BoxFit fit;

  @override
  Widget build(BuildContext context) {
    final url = _text(item, 'url');
    final about = [
      _text(item, 'title'),
      _text(item, 'text'),
    ].where((line) => line.isNotEmpty).join('\n');
    final picture = SizedBox(
      width: width,
      height: height,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(S.s),
        child: ArtImage(url: _text(item, 'image'), fit: fit),
      ),
    );
    final framed = url.isEmpty
        ? picture
        : Pressable(
            onTap: () => unawaited(openInside(context, url)),
            cursor: SystemMouseCursors.click,
            focusRadius: S.s,
            semanticLabel: _text(item, 'title'),
            builder: (context, state) => Opacity(
              opacity: state.pressed
                  ? .7
                  : state.hovered
                      ? .85
                      : 1,
              child: picture,
            ),
          );
    return about.isEmpty ? framed : CssTip(message: about, child: framed);
  }
}

class _Game extends StatelessWidget {
  const _Game(this.game);

  final Map<String, dynamic> game;

  @override
  Widget build(BuildContext context) {
    final done = game['done'] as int? ?? 0;
    final total = game['total'] as int? ?? 0;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 8,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _Picture(game, width: 152, height: 57, fit: BoxFit.cover),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  CssText.raw(
                    _text(game, 'title'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: gs(15, weight: 600, color: C.onSurface),
                  ),
                  CssText.raw(
                    _text(game, 'text'),
                    style: gs(13, color: C.onSurfaceVariant),
                  ),
                  if (_text(game, 'more') case final more when more.isNotEmpty)
                    CssText(more, style: gs(13, color: C.onSurfaceVariant)),
                ],
              ),
            ),
          ],
        ),
        if (total > 0) ...[
          Row(
            children: [
              CssText('$done of $total achievements',
                  style: gs(13, color: C.onSurfaceVariant)),
              const SizedBox(width: 12),
              Expanded(
                child: LinearProgressIndicator(
                  value: done / total,
                  minHeight: 6,
                  borderRadius: BorderRadius.circular(S.full),
                  color: C.primary,
                  backgroundColor: C.surfaceContainerHighest,
                ),
              ),
            ],
          ),
        ],
        if (_items(game['icons']) case final icons when icons.isNotEmpty)
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final icon in icons) _Picture(icon, width: 32, height: 32),
            ],
          ),
      ],
    );
  }
}

class SteamProfileView extends StatefulWidget {
  const SteamProfileView({
    super.key,
    required this.id,
    required this.profile,
    required this.controller,
  });

  final String id;
  final Map<String, dynamic> profile;
  final ScrollController controller;

  @override
  State<SteamProfileView> createState() => _SteamProfileViewState();
}

/// How many cards of a column rise when a profile opens.
const _risen = 5;

class _SteamProfileViewState extends State<SteamProfileView> {
  final _opened = DateTime.now();

  // The field itself is gone whenever it is out of view.
  final _text = TextEditingController();
  final _focus = FocusNode();
  String _error = '';
  bool _sending = false;

  /// The comment that is about to be deleted.
  String _asked = '';

  @override
  void dispose() {
    _text.dispose();
    _focus.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    final text = _text.text.trim();
    if (text.isEmpty || _sending) return;
    setState(() {
      _sending = true;
      _error = '';
    });
    try {
      widget.profile['comments'] =
          await readerLinks.comment(widget.id, text, known: widget.profile);
      if (mounted) _text.clear();
    } catch (error) {
      _error = errorText(error);
    }
    if (mounted) setState(() => _sending = false);
  }

  Future<void> _delete(String gid) async {
    setState(() {
      _asked = '';
      _error = '';
    });
    try {
      widget.profile['comments'] = await readerLinks
          .deleteComment(widget.id, gid, known: widget.profile);
    } catch (error) {
      _error = errorText(error);
    }
    if (mounted) setState(() {});
  }

  /// Deleting is asked about once more, right where it was clicked.
  Widget _deletion(String gid) => _asked == gid
      ? Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            CssButton(
              label: 'Delete',
              kind: CssButtonKind.tonal,
              onTap: () => unawaited(_delete(gid)),
            ),
            CssButton(
              label: 'Keep',
              kind: CssButtonKind.text,
              onTap: () => setState(() => _asked = ''),
            ),
          ],
        )
      : ProfileIconButton(
          icon: 'delete',
          label: 'Delete comment',
          onTap: () => setState(() => _asked = gid),
        );

  /// What went wrong, also where there is no field.
  Widget _field() => Padding(
        padding: const EdgeInsets.only(bottom: 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (widget.profile['canComment'] == true)
              Row(
                children: [
                  Expanded(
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
                        readOnly: _sending,
                        maxLength: 1000,
                        style: gs(15, color: C.onSurface),
                        cursorColor: C.primary,
                        onEditingComplete: () {},
                        onSubmitted: (_) => unawaited(_send()),
                        decoration: InputDecoration.collapsed(
                          hintText: tr('Write a comment'),
                          hintStyle: gs(15, color: C.onSurfaceVariant),
                        ).copyWith(counterText: ''),
                      ),
                    ),
                  ),
                  const SizedBox(width: 4),
                  ProfileIconButton(
                    icon: 'send',
                    label: _sending ? 'Sending…' : 'Send',
                    onTap: () => unawaited(_send()),
                  ),
                ],
              ),
            if (_error.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 8, left: 20),
                child: CssText(_error, style: gs(13, color: C.error)),
              ),
          ],
        ),
      );

  @override
  Widget build(BuildContext context) => _ProfilePage(
        opened: _opened,
        id: widget.id,
        profile: widget.profile,
        controller: widget.controller,
        commentField: _field,
        deletion: _deletion,
        failed: _error.isNotEmpty,
      );
}

class _ProfilePage extends StatelessWidget {
  const _ProfilePage({
    required this.opened,
    required this.id,
    required this.profile,
    required this.controller,
    required this.commentField,
    required this.deletion,
    required this.failed,
  });

  final DateTime opened;

  /// The first cards rise one after the other, but not again when they were
  /// only scrolled away.
  Widget _rise(int index, Widget card) => index < _risen
      ? RiseIn(
          order: index + 1,
          risen: DateTime.now().difference(opened).inMilliseconds > 900,
          child: card,
        )
      : card;

  final Widget Function() commentField;
  final Widget Function(String gid) deletion;
  final bool failed;

  final String id;
  final Map<String, dynamic> profile;
  final ScrollController controller;

  Widget _section(Map<String, dynamic> section) {
    final group = section['group'] as Map<String, dynamic>?;
    final large = _items(section['large']);
    final text = _text(section, 'text');
    return _Card(
      title: _text(section, 'title'),
      note: _text(section, 'note'),
      children: [
        if (group != null)
          PageRow(
            block: OverlayBlock(
              'row',
              _text(group, 'title'),
              image: _text(group, 'image'),
              url: _text(group, 'url'),
            ),
          ),
        if (text.isNotEmpty) _Words(text, _pictures(section['pictures'])),
        if (large.isNotEmpty)
          LayoutBuilder(
            builder: (context, box) => Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final (index, item) in large.indexed)
                  index == 0 || large.length < 3
                      ? _Picture(item, width: box.maxWidth, height: 320)
                      : _Picture(
                          item,
                          width: (box.maxWidth - 16) / 3,
                          height: 110,
                          fit: BoxFit.cover,
                        ),
              ],
            ),
          ),
        for (final (key, width, height) in [
          ('wide', 138.0, 52.0),
          ('small', 58.0, 58.0),
        ])
          if (_items(section[key]) case final list when list.isNotEmpty)
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final item in list)
                  _Picture(item, width: width, height: height),
              ],
            ),
        for (final game in _items(section['games'])) _Game(game),
        if (_items(section['stats']) case final stats when stats.isNotEmpty)
          Wrap(
            spacing: 28,
            runSpacing: 10,
            children: [
              for (final stat in stats)
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    CssText(_text(stat, 'value'),
                        style: gs(20, weight: 700, color: C.onSurface)),
                    CssText(_text(stat, 'label'),
                        style: gs(12, color: C.onSurfaceVariant)),
                  ],
                ),
            ],
          ),
      ],
    );
  }

  Widget _comment(Map<String, dynamic> comment) => Builder(
        builder: (context) => Padding(
          padding: const EdgeInsets.only(bottom: 14),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _Picture(
                {
                  'image': _text(comment, 'image'),
                  'title': _text(comment, 'name'),
                  'url': steamProfileUrl(_text(comment, 'id')),
                },
                width: 40,
                height: 40,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    CssText.raw(_text(comment, 'name'),
                        style: gs(14, weight: 700, color: C.onSurface)),
                    _Words(
                      _text(comment, 'text'),
                      _pictures(comment['pictures']),
                    ),
                  ],
                ),
              ),
              if (comment['canDelete'] == true)
                deletion(_text(comment, 'gid')),
            ],
          ),
        ),
      );

  List<Widget> _side() {
    final badge = profile['badge'] as Map<String, dynamic>?;
    Widget grid(String title, Object? list, double size) => _Card(
          title: title,
          children: [
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final item in _items(list))
                  _Picture(item, width: size, height: size),
              ],
            ),
          ],
        );
    Widget rows(String title, Iterable<OverlayBlock> blocks) => _Card(
          title: title,
          children: [
            Column(children: [for (final block in blocks) PageRow(block: block)]),
          ],
        );
    final counts = _items(profile['counts']);
    final groups = _items(profile['groups']);
    final friends = _items(profile['friends']);
    return [
      if (badge != null)
        rows('Badge', [
          OverlayBlock(
            'row',
            _text(badge, 'title'),
            detail: _text(badge, 'text'),
            image: _text(badge, 'image'),
            url: '${steamProfileUrl(id)}/badges/',
          ),
        ]),
      if (counts.isNotEmpty)
        rows('', [
          for (final count in counts)
            OverlayBlock(
              'row',
              _text(count, 'label'),
              detail: _text(count, 'value'),
              url: _text(count, 'url'),
            ),
        ]),
      if (_items(profile['awards']).isNotEmpty)
        grid('Awards', profile['awards'], 40),
      if (_items(profile['badges']).isNotEmpty)
        grid('Badges', profile['badges'], 48),
      if (groups.isNotEmpty)
        rows('Groups', [
          for (final group in groups)
            OverlayBlock(
              'row',
              _text(group, 'title'),
              detail: _text(group, 'text'),
              image: _text(group, 'image'),
              url: _text(group, 'url'),
            ),
        ]),
      if (friends.isNotEmpty)
        rows('Friends', [
          for (final friend in friends)
            OverlayBlock(
              'row',
              _text(friend, 'name'),
              detail: _text(friend, 'text').replaceAll('\n', ' '),
              image: _text(friend, 'image'),
              url: steamProfileUrl(_text(friend, 'id')),
            ),
        ]),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final private = _text(profile, 'private');
    final main = <Widget Function()>[
      if (private.isNotEmpty)
        () => _Card(children: [
              CssText(private, style: gs(14, color: C.onSurfaceVariant)),
            ]),
      () => PlayerStatsCard(id: id),
      for (final section in _items(profile['sections']))
        () => _section(section),
      if (_items(profile['comments']).isNotEmpty ||
          profile['canComment'] == true) ...[
        () => Padding(
              padding: const EdgeInsets.only(bottom: 12, top: 4),
              child: CssText('Comments',
                  style: gs(16, weight: 700, color: C.onSurface)),
            ),
        if (profile['canComment'] == true || failed) commentField,
        if (_text(profile, 'commentHint') case final hint
            when hint.isNotEmpty && profile['canComment'] != true)
          () => Padding(
                padding: const EdgeInsets.only(bottom: 14),
                child: CssText(hint,
                    style: gs(13, color: C.onSurfaceVariant)),
              ),
        for (final comment in _items(profile['comments']))
          () => _comment(comment),
      ],
    ];
    final side = _side();
    return CustomScrollView(
      controller: controller,
      slivers: [
        SliverToBoxAdapter(child: _Hero(id: id, profile: profile)),
        const SliverPadding(padding: EdgeInsets.only(top: 16)),
        SliverPadding(
          padding: const EdgeInsets.symmetric(horizontal: 20),
          sliver: SliverCrossAxisGroup(
            slivers: [
              // Only what is in view is built, and with it its pictures.
              if (main.isNotEmpty)
                SliverCrossAxisExpanded(
                  flex: 1,
                  sliver: SliverList.builder(
                    itemCount: main.length,
                    itemBuilder: (context, index) => _rise(index, main[index]()),
                  ),
                ),
              if (side.isNotEmpty)
                SliverConstrainedCrossAxis(
                  maxExtent: main.isEmpty ? 960 : 312,
                  sliver: SliverPadding(
                    padding: EdgeInsets.only(left: main.isEmpty ? 0 : 16),
                    sliver: SliverList.builder(
                      itemCount: side.length,
                      itemBuilder: (context, index) => _rise(index, side[index]),
                    ),
                  ),
                ),
            ],
          ),
        ),
        SliverPadding(
          padding: EdgeInsets.only(bottom: InsideScope.bottomOf(context)),
        ),
      ],
    );
  }
}

/// Grows into its place with a small bounce.
class _Landing extends StatelessWidget {
  const _Landing({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => MediaQuery.disableAnimationsOf(context)
      ? child
      : TweenAnimationBuilder<double>(
          tween: Tween(begin: .8, end: 1),
          duration: const Duration(milliseconds: 520),
          curve: M.dock,
          builder: (context, scale, child) =>
              Transform.scale(scale: scale, child: child),
          child: child,
        );
}

class _Hero extends StatelessWidget {
  const _Hero({required this.id, required this.profile});

  final String id;
  final Map<String, dynamic> profile;

  List<Widget> _actions(BuildContext context, FriendsModel model) {
    final person = model.people == null ? null : model.find(id);
    final invite = person == null ? null : FriendsModel.inviteOf(person);
    final friend = model.isFriend(id);
    final request = model.requests.any((other) => other.id == id);
    Widget button(
      String label,
      String icon,
      CssButtonKind kind,
      VoidCallback onTap,
    ) =>
        CssButton(
          label: label,
          icon: icon,
          iconSize: 18,
          kind: kind,
          onTap: onTap,
        );
    void show(String name, Widget sheet) =>
        unawaited(openSheet(context, name, (context) => sheet));
    return [
      if (id == model.user) ...[
        button('Edit profile', 'edit', CssButtonKind.filled,
            () => show(
                  'Edit profile',
                  // Afterwards the profile is read again.
                  ProfileLookDialog(
                    user: id,
                    onChanged: () => InsideEntry.changed(id),
                  ),
                )),
        button('Points Shop', 'loyalty', CssButtonKind.tonal,
            () => show('Points Shop', PointsDialog(user: id))),
        button('Cards and badges', 'style', CssButtonKind.tonal,
            () => show('Cards and badges', CardsDialog(user: id))),
      ],
      if (friend && readerLinks.onChat != null)
        button('Message', 'chat', CssButtonKind.filled, () {
          if (!InsideScope.has(context)) Navigator.of(context).pop();
          readerLinks.onChat!(id);
        }),
      if (friend && invite != null)
        button('Join game', 'play_arrow', CssButtonKind.tonal,
            () => unawaited(model.join(invite, id))),
      if (friend && person != null && SteamOverlaySession.canInvite)
        button('Invite', 'sports_esports', CssButtonKind.tonal,
            () => unawaited(model.invite(person))),
      if (!friend && model.people != null && id != model.user)
        button(
          request ? 'Accept' : 'Add friend',
          'person_add',
          CssButtonKind.filled,
          () => unawaited(model.answer(
            person ?? SteamPerson(id: id, name: _text(profile, 'name')),
            accept: true,
          )),
        ),
      if (request && person != null)
        button('Ignore', 'close', CssButtonKind.text,
            () => unawaited(model.answer(person, accept: false))),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final about = [
      _text(profile, 'realName'),
      _text(profile, 'location'),
    ].where((part) => part.isNotEmpty).join(' · ');
    final status = [
      _text(profile, 'status'),
      _text(profile, 'game'),
    ].where((part) => part.isNotEmpty).join(' · ');
    final level = profile['level'] as int? ?? 0;
    final summary = _text(profile, 'summary');
    final background = _text(profile, 'background');
    final friends = readerLinks.friends;
    return Stack(
      children: [
        if (background.isNotEmpty) ...[
          Positioned.fill(
            child: ArtImage(url: background, alignment: Alignment.topCenter),
          ),
          if (_text(profile, 'backgroundVideo') case final video
              when video.isNotEmpty)
            Positioned.fill(child: MovingPicture(url: video)),
          Positioned.fill(
            child: CssBox('profile-shade',
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    fade(C.surfaceContainer, .55),
                    fade(C.surfaceContainer, .96),
                  ],
                ),
              ),
            ),
          ),
        ],
        Padding(
          padding: const EdgeInsets.fromLTRB(36, 32, 28, 20),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _Landing(
                child: FramedAvatar(
                  url: _text(profile, 'avatar'),
                  frame: _text(profile, 'frame'),
                  size: 128,
                ),
              ),
              const SizedBox(width: 32),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 6,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: CssText.raw(
                            _text(profile, 'name'),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: gs(30, weight: 700, color: C.onSurface),
                          ),
                        ),
                        if (level > 0) ...[
                          const SizedBox(width: 14),
                          CssBox('level',
                            padding: const EdgeInsets.symmetric(
                                horizontal: 12, vertical: 4),
                            decoration: BoxDecoration(
                              color: C.primaryContainer,
                              borderRadius: BorderRadius.circular(S.full),
                            ),
                            child: CssText('Level $level',
                                style: gs(13,
                                    weight: 700,
                                    color: C.onPrimaryContainer)),
                          ),
                        ],
                      ],
                    ),
                    if (about.isNotEmpty)
                      CssText.raw(about, style: gs(14, color: C.onSurfaceVariant)),
                    if (status.isNotEmpty)
                      CssText(
                        status,
                        style: gs(
                          14,
                          weight: 600,
                          color: _text(profile, 'state') == 'offline'
                              ? C.onSurfaceVariant
                              : C.online,
                        ),
                      ),
                    if (summary.isNotEmpty)
                      _Words(
                        summary,
                        _pictures(profile['summaryPictures']),
                        maxLines: 10,
                      ),
                    if (friends != null)
                      ListenableBuilder(
                        listenable: friends,
                        builder: (context, _) => Padding(
                          padding: const EdgeInsets.only(top: 8),
                          child: Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: _actions(context, friends),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
        if (InsideScope.has(context))
          Positioned(
            top: 10,
            right: 10,
            child: BrowserLink(url: steamProfileUrl(id)),
          ),
      ],
    );
  }
}
