import 'package:material_ui/material_ui.dart';

import '../art_cache.dart';
import '../steam.dart';
import '../tokens.dart';
import '../widgets.dart';

class ProfileAvatar extends StatelessWidget {
  const ProfileAvatar({
    super.key,
    required this.url,
    required this.size,
    required this.iconSize,
    this.background = C.primaryContainer,
    this.foreground = C.onPrimaryContainer,
  });

  final String url;
  final double size;
  final double iconSize;
  final Color background;
  final Color foreground;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(color: background, shape: BoxShape.circle),
      child: Stack(
        fit: StackFit.expand,
        children: [
          Center(
            child: SymbolIcon('person', size: iconSize, color: foreground),
          ),
          if (url.isNotEmpty)
            ClipOval(
              child: ArtImage(url: url, fit: BoxFit.cover),
            ),
        ],
      ),
    );
  }
}

class ProfileIconButton extends StatelessWidget {
  const ProfileIconButton({
    super.key,
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final String icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: label,
      excludeFromSemantics: true,
      child: Pressable(
        onTap: onTap,
        focusRadius: S.full,
        semanticLabel: label,
        builder: (context, state) {
          final bg = state.pressed
              ? fade(C.onSurface, 0.12)
              : state.hovered
                  ? fade(C.onSurface, 0.08)
                  : Colors.transparent;
          return AnimatedContainer(
            duration: const Duration(milliseconds: 160),
            curve: M.emphasized,
            width: 40,
            height: 40,
            alignment: Alignment.center,
            decoration: BoxDecoration(color: bg, shape: BoxShape.circle),
            child: SymbolIcon(
              icon,
              size: 24,
              color: state.hovered || state.pressed
                  ? C.onSurface
                  : C.onSurfaceVariant,
            ),
          );
        },
      ),
    );
  }
}

class ProfileStatsRow extends StatelessWidget {
  const ProfileStatsRow({
    super.key,
    required this.games,
    required this.played,
    required this.trophies,
  });

  final int games;
  final String played;
  final int trophies;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(child: _StatCard(value: '$games', label: 'Games')),
        const SizedBox(width: 8),
        Expanded(child: _StatCard(value: played, label: 'Played')),
        const SizedBox(width: 8),
        Expanded(child: _StatCard(value: '$trophies', label: 'Trophies')),
      ],
    );
  }
}

class _StatCard extends StatelessWidget {
  const _StatCard({required this.value, required this.label});

  final String value;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 68,
      alignment: Alignment.center,
      padding: const EdgeInsets.symmetric(horizontal: 6),
      decoration: BoxDecoration(
        color: C.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(S.l),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: gs(20,
                weight: 700,
                lineHeight: 24 / 20,
                letterSpacingEm: -0.01,
                color: C.primary),
          ),
          const SizedBox(height: 2),
          Text(
            label,
            maxLines: 1,
            style: gs(12, lineHeight: 16 / 12, color: C.onSurfaceVariant),
          ),
        ],
      ),
    );
  }
}

class ProfileSectionLabel extends StatelessWidget {
  const ProfileSectionLabel(this.label, {super.key});

  final String label;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(left: 4, bottom: 8),
      child: Text(
        label,
        style: gs(13, weight: 500, lineHeight: 18 / 13, color: C.onSurfaceVariant),
      ),
    );
  }
}

class ProfileAccountRow extends StatelessWidget {
  const ProfileAccountRow({
    super.key,
    required this.label,
    required this.name,
    required this.connected,
  });

  final String label;
  final String name;
  final bool connected;

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 58,
      padding: const EdgeInsets.symmetric(horizontal: 16),
      decoration: BoxDecoration(
        color: C.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(S.l),
      ),
      child: Row(
        children: [
          SymbolIcon(
            'sports_esports',
            size: 24,
            color: connected ? C.primary : C.onSurfaceVariant,
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: gs(15, lineHeight: 20 / 15, color: C.onSurface),
                ),
                Text(
                  name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style:
                      gs(12, lineHeight: 16 / 12, color: C.onSurfaceVariant),
                ),
              ],
            ),
          ),
          if (connected)
            const Padding(
              padding: EdgeInsets.only(left: 10),
              child: SymbolIcon('check_circle', size: 20, color: C.online),
            ),
        ],
      ),
    );
  }
}

class ProfileFriendRow extends StatelessWidget {
  const ProfileFriendRow({super.key, required this.friend});

  final SteamOverlayFriend friend;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 44,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 2),
        child: Row(
          children: [
            ProfileAvatar(
              url: friend.avatar,
              size: 32,
              iconSize: 18,
              background: C.secondaryContainer,
              foreground: C.onSecondaryContainer,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    friend.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: gs(14, lineHeight: 18 / 14, color: C.onSurface),
                  ),
                  Text(
                    friend.group ? 'Steam group' : 'Steam friend',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style:
                        gs(12, lineHeight: 16 / 12, color: C.onSurfaceVariant),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class ProfileActionRow extends StatelessWidget {
  const ProfileActionRow({
    super.key,
    required this.icon,
    required this.label,
    required this.onTap,
    this.error = false,
    this.enabled = true,
  });

  final String icon;
  final String label;
  final VoidCallback? onTap;
  final bool error;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final labelColor = error ? C.error : C.onSurface;
    final iconColor = error ? C.error : C.onSurfaceVariant;
    return Pressable(
      onTap: enabled ? onTap : null,
      enabled: enabled,
      focusRadius: S.m,
      semanticLabel: label,
      builder: (context, state) {
        final bg = !enabled
            ? Colors.transparent
            : state.pressed
                ? fade(C.onSurface, 0.12)
                : state.hovered
                    ? fade(C.onSurface, 0.08)
                    : Colors.transparent;
        return AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          curve: M.emphasized,
          height: 40,
          padding: const EdgeInsets.symmetric(horizontal: 16),
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(S.m),
          ),
          child: Row(
            children: [
              SymbolIcon(
                icon,
                size: 22,
                color: enabled ? iconColor : fade(iconColor, 0.38),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: gs(
                    15,
                    lineHeight: 20 / 15,
                    color: enabled ? labelColor : fade(labelColor, 0.38),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}
