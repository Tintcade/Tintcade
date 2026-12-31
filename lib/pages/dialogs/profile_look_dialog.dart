import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../art_cache.dart';
import '../../css.dart';
import '../../steam.dart';
import '../../tokens.dart';
import '../../widgets.dart';
import 'sheet_dialog.dart';
import 'steam_loader.dart';

/// Picks what the user's own Steam profile looks like.
class ProfileLookDialog extends StatefulWidget {
  const ProfileLookDialog({
    super.key,
    required this.user,
    this.load = steamProfileLook,
    this.loadBadges = steamOwnBadges,
    this.set = setSteamProfilePart,
    this.setTheme = setSteamProfileTheme,
    this.setBadge = setSteamFavoriteBadge,
    this.onChanged,
  });

  final String user;
  final Future<ProfileLook> Function(String user) load;
  final Future<List<OwnBadge>> Function() loadBadges;
  final Future<void> Function(ProfilePart part, String id) set;
  final Future<void> Function(String id) setTheme;
  final Future<void> Function(String item) setBadge;
  final VoidCallback? onChanged;

  @override
  State<ProfileLookDialog> createState() => _ProfileLookDialogState();
}

class _ProfileLookDialogState extends State<ProfileLookDialog> {
  static const _theme = 'Theme';
  static const _badge = 'Badge';

  String _tab = ProfilePart.avatar.label;
  final _used = <ProfilePart, String>{};
  String? _usedTheme;
  String? _usedBadge;
  bool _busy = false;

  /// Shows the choice at once, and takes it back when Steam refuses.
  Future<void> _choose(
    Future<void> Function() change,
    VoidCallback show,
    VoidCallback undo,
  ) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      show();
    });
    final done = await steamChange('Steam profile', change);
    if (done) widget.onChanged?.call();
    if (!mounted) return;
    setState(() {
      _busy = false;
      if (!done) undo();
    });
  }

  Widget _tile({
    required String name,
    required Widget picture,
    required bool used,
    required VoidCallback onTap,
  }) =>
      CssTip(
        message: name,
        child: Pressable(
          onTap: onTap,
          focusRadius: S.m,
          semanticLabel: name,
          builder: (context, state) => CssBox(
            'profile-item',
            checked: used,
            clipBehavior: Clip.antiAlias,
            decoration: BoxDecoration(
              color: C.surfaceContainerHighest,
              borderRadius: BorderRadius.circular(S.m),
            ),
            child: DecoratedBox(
              position: DecorationPosition.foreground,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(S.m),
                border: Border.all(
                  width: used ? 3 : 1,
                  color: used
                      ? C.primary
                      : fade(C.outline, state.hovered ? .8 : .25),
                ),
              ),
              child: picture,
            ),
          ),
        ),
      );

  Widget _none() => Center(
        child: CssText('None', style: gs(14, color: C.onSurfaceVariant)),
      );

  Widget _grid(int columns, double ratio, List<Widget> tiles) => GridView(
        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: columns,
          childAspectRatio: ratio,
          mainAxisSpacing: 10,
          crossAxisSpacing: 10,
        ),
        children: tiles,
      );

  Widget _part(ProfileLook look, ProfilePart part) {
    final items = look.owned[part]!;
    if (items.isEmpty) {
      return const Center(
        child: SteamHint('You have none yet. The Points Shop has many.'),
      );
    }
    final now = _used[part] ?? look.used[part]!;
    final wide =
        part == ProfilePart.background || part == ProfilePart.miniBackground;
    void pick(String id) => unawaited(_choose(
          () => widget.set(part, id),
          () => _used[part] = id,
          () => _used[part] = now,
        ));
    return _grid(wide ? 4 : 6, wide ? 16 / 10 : 1, [
      _tile(
        name: 'None',
        picture: _none(),
        used: now.isEmpty,
        onTap: () => pick(''),
      ),
      for (final item in items)
        _tile(
          name: item.name,
          picture: ArtImage(
            url: item.image,
            fit: wide ? BoxFit.cover : BoxFit.contain,
          ),
          used: item.id == now,
          onTap: () => pick(item.id),
        ),
    ]);
  }

  Widget _themes(ProfileLook look) => ListView(
        children: [
          const Padding(
            padding: EdgeInsets.only(bottom: 12),
            child: SteamHint('The colors of your profile page on Steam.'),
          ),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final theme in look.themes)
                ChipButton(
                  label: theme.name,
                  selected: theme.id == _usedTheme,
                  onTap: () {
                    final before = _usedTheme;
                    unawaited(_choose(
                      () => widget.setTheme(theme.id),
                      () => _usedTheme = theme.id,
                      () => _usedTheme = before,
                    ));
                  },
                ),
            ],
          ),
        ],
      );

  Widget _badges() => SteamLoader(
        load: widget.loadBadges,
        builder: (context, badges, _) => badges.isEmpty
            ? const Center(child: SteamHint('You have no badges yet.'))
            : GridView.builder(
                gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: 7,
                  mainAxisSpacing: 10,
                  crossAxisSpacing: 10,
                ),
                itemCount: badges.length,
                itemBuilder: (context, index) {
                  final badge = badges[index];
                  return _tile(
                    name: 'Level ${badge.level}',
                    picture: BadgePicture(badge),
                    used: badge.item == _usedBadge,
                    onTap: () {
                      final before = _usedBadge;
                      unawaited(_choose(
                        () => widget.setBadge(badge.item),
                        () => _usedBadge = badge.item,
                        () => _usedBadge = before,
                      ));
                    },
                  );
                },
              ),
      );

  @override
  Widget build(BuildContext context) => SheetDialog(
        title: 'Edit profile',
        width: 760,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final label in [
                for (final part in ProfilePart.values) part.label,
                _theme,
                _badge,
              ])
                ChipButton(
                  label: label,
                  selected: _tab == label,
                  onTap: () => setState(() => _tab = label),
                ),
            ],
          ),
          const SizedBox(height: 14),
          Expanded(
            child: SteamLoader(
              load: () => widget.load(widget.user),
              builder: (context, look, _) => switch (_tab) {
                _theme => _themes(look),
                _badge => _badges(),
                _ => _part(
                    look,
                    ProfilePart.values.firstWhere((part) => part.label == _tab),
                  ),
              },
            ),
          ),
        ],
      );
}

/// The picture of a badge, asked for when it is shown.
class BadgePicture extends StatefulWidget {
  const BadgePicture(this.badge, {super.key});

  final OwnBadge badge;

  @override
  State<BadgePicture> createState() => _BadgePictureState();
}

class _BadgePictureState extends State<BadgePicture> {
  /// They stay the same, and there are few.
  static final _known = <(int, int), Future<({String name, String image})?>>{};

  String _image = '';

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    final badge = widget.badge;
    final key = (badge.appid, badge.level);
    try {
      final face = await (_known[key] ??=
          steamBadgeFace(badge.appid, badge.level));
      if (mounted && face != null) setState(() => _image = face.image);
    } catch (_) {
      _known.remove(key)?.ignore();
    }
  }

  @override
  Widget build(BuildContext context) => _image.isEmpty
      ? Center(
          child: SymbolIcon('emoji_events',
              size: 26, color: C.onSurfaceVariant),
        )
      : Padding(
          padding: const EdgeInsets.all(8),
          child: ArtImage(url: _image, fit: BoxFit.contain),
        );
}
