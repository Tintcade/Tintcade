import 'package:material_ui/material_ui.dart';

import '../css.dart';
import '../art_cache.dart';
import '../game_library.dart';
import '../steam.dart';
import '../steamgriddb.dart';
import '../tokens.dart';
import '../widgets.dart';

Map<String, String> steamArtSource(Game game) {
  final appid = game.steamId;
  if (appid == null) return const {};
  final currentLogo = game.art.logo;
  final logo = currentLogo != null &&
          currentLogo.contains('steamstatic.com') &&
          currentLogo.contains('/$appid/')
      ? currentLogo
      : '$steamFastly/$appid/logo.png';
  final icon = game.art.icon;
  return {
    'cover': coverUrl(appid),
    'background': heroUrl(appid),
    'wide': wideUrl(appid),
    'logo': logo,
    if (icon != null && icon.contains('steam') && icon.contains('/$appid/'))
      'icon': icon,
  };
}

Map<String, String> epicArtSource(Game game) {
  final epic = game.epic;
  if (epic == null) return const {};
  final background = epic.background ?? epic.wide;
  return {
    'cover': ?epic.cover,
    'background': ?background,
    'wide': ?epic.wide,
    'logo': ?epic.logo,
  };
}

(double, double) _thumbSize(String key) {
  switch (key) {
    case 'cover':
      return (40, 60);
    case 'background':
      return (86, 28);
    case 'icon':
      return (40, 40);
    default:
      return (86, 40);
  }
}

Widget _thumbBox(String key, String? url) {
  final (thumbW, thumbH) = _thumbSize(key);
  final hasUrl = url != null && url.isNotEmpty;
  return SizedBox(
    width: 90,
    child: Center(
      child: CssBox('art-thumb',
        width: thumbW,
        height: thumbH,
        decoration: BoxDecoration(
          color: C.surfaceContainerLow,
          borderRadius: BorderRadius.circular(S.s),
        ),
        clipBehavior: Clip.antiAlias,
        child: hasUrl
            ? ArtImage(
                url: url,
                fit: BoxFit.contain,
                trimTransparent: key == 'logo',
              )
            : Center(
                child: SymbolIcon('image', size: 22, color: C.onSurface),
              ),
      ),
    ),
  );
}

Widget _rowFrame(Widget child) {
  return CssBox('art-row',
    margin: const EdgeInsets.only(top: 6),
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
    decoration: BoxDecoration(
      color: C.surfaceContainerHigh,
      borderRadius: BorderRadius.circular(S.m),
    ),
    child: child,
  );
}

class CustomArtList extends StatelessWidget {
  const CustomArtList({
    super.key,
    required this.art,
    required this.busy,
    required this.onChange,
    required this.onReset,
  });

  final GameArt art;
  final bool busy;
  final ValueChanged<String> onChange;
  final ValueChanged<String> onReset;

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      padding: const EdgeInsets.symmetric(horizontal: 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final slot in artSlots) _row(slot.$1, slot.$2, slot.$3),
        ],
      ),
    );
  }

  Widget _row(String key, String label, String size) {
    final value = art[key];
    final hasArt = value != null && value.isNotEmpty;
    final resetEnabled = hasArt && !busy;
    return _rowFrame(
      Row(
        children: [
          _thumbBox(key, value),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                CssText(label,
                    style: gs(16, weight: 700, color: C.onSurface)),
                CssText(size,
                    style: gs(13.33, color: C.onSurfaceVariant)),
              ],
            ),
          ),
          const SizedBox(width: 12),
          CssButton(
            label: 'Change',
            kind: CssButtonKind.tonal,
            onTap: busy ? null : () => onChange(key),
            focusable: true,
          ),
          const SizedBox(width: 12),
          Opacity(
            opacity: resetEnabled ? 1 : 0.45,
            child: CssButton(
              label: 'Reset',
              kind: CssButtonKind.text,
              onTap: resetEnabled ? () => onReset(key) : null,
            ),
          ),
        ],
      ),
    );
  }
}

class ArtSourceList extends StatelessWidget {
  const ArtSourceList({
    super.key,
    required this.source,
    required this.art,
    required this.onUse,
  });

  final Map<String, String> source;
  final GameArt art;
  final void Function(String slot, String url) onUse;

  @override
  Widget build(BuildContext context) {
    final slots = [
      for (final slot in artSlots)
        if ((source[slot.$1] ?? '').isNotEmpty) slot,
    ];
    return SingleChildScrollView(
      padding: const EdgeInsets.symmetric(horizontal: 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final slot in slots) _row(slot.$1, slot.$2, slot.$3),
        ],
      ),
    );
  }

  Widget _row(String key, String label, String size) {
    final url = source[key]!;
    final inUse = art[key] == url;
    return _rowFrame(
      Row(
        children: [
          _thumbBox(key, url),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                CssText(label,
                    style: gs(16, weight: 700, color: C.onSurface)),
                CssText(size,
                    style: gs(13.33, color: C.onSurfaceVariant)),
              ],
            ),
          ),
          const SizedBox(width: 12),
          CssButton(
            label: inUse ? 'In use' : 'Use',
            kind: CssButtonKind.tonal,
            enabled: !inUse,
            onTap: inUse ? null : () => onUse(key, url),
            focusable: true,
          ),
        ],
      ),
    );
  }
}

class SgdbArtList extends StatelessWidget {
  const SgdbArtList({
    super.key,
    required this.images,
    required this.collapsed,
    required this.onToggle,
    required this.art,
    required this.onUse,
  });

  final Map<String, List<SgdbImage>> images;
  final Set<String> collapsed;
  final void Function(String slot) onToggle;
  final GameArt art;
  final void Function(String slot, String url) onUse;

  @override
  Widget build(BuildContext context) {
    final sections = [
      for (final slot in artSlots)
        if ((images[slot.$1] ?? const []).isNotEmpty) slot,
    ];
    return SingleChildScrollView(
      padding: const EdgeInsets.symmetric(horizontal: 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var i = 0; i < sections.length; i++) ...[
            if (i > 0) const SizedBox(height: 10),
            _section(sections[i], images[sections[i].$1]!),
          ],
          const SizedBox(height: 8),
        ],
      ),
    );
  }

  Widget _section((String, String, String) slot, List<SgdbImage> list) {
    final key = slot.$1;
    final label = slot.$2;
    final size = slot.$3;
    final isCollapsed = collapsed.contains(key);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Pressable(
          onTap: () => onToggle(key),
          focusRadius: S.m,
          semanticLabel: isCollapsed ? 'Show $label' : 'Hide $label',
          builder: (context, state) {
            final bg = state.pressed
                ? fade(C.onSurface, 0.12)
                : state.hovered
                    ? fade(C.onSurface, 0.08)
                    : Colors.transparent;
            return CssBox('art-tab',
              duration: const Duration(milliseconds: 160),
              curve: M.emphasized,
              padding: const EdgeInsets.fromLTRB(8, 8, 4, 8),
              decoration: BoxDecoration(
                color: bg,
                borderRadius: BorderRadius.circular(S.m),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        CssText(label,
                            style: gs(16, weight: 700, color: C.onSurface)),
                        CssText(size,
                            style: gs(13.33, color: C.onSurfaceVariant)),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  AnimatedRotation(
                    turns: isCollapsed ? -0.25 : 0,
                    duration: const Duration(milliseconds: 160),
                    curve: M.emphasized,
                    child: SymbolIcon('keyboard_arrow_down',
                        size: 22, color: C.onSurfaceVariant),
                  ),
                ],
              ),
            );
          },
        ),
        if (!isCollapsed)
          Padding(
            padding: const EdgeInsets.only(top: 8, left: 4, right: 4, bottom: 2),
            child: Wrap(
              spacing: 10,
              runSpacing: 10,
              children: [
                for (final image in list) _tile(key, image),
              ],
            ),
          ),
      ],
    );
  }

  Widget _tile(String slot, SgdbImage image) {
    final (width, height, fit, pad) = _tileSpec(slot);
    final selected = art[slot] == image.url;
    return Pressable(
      onTap: () => onUse(slot, image.url),
      focusRadius: S.m,
      semanticLabel:
          selected ? 'Selected SteamGridDB $slot' : 'Use SteamGridDB $slot',
      builder: (context, state) {
        final bg = state.pressed
            ? mix(C.primary, 0.18, C.surfaceContainerHigh)
            : state.hovered
                ? mix(C.primary, 0.1, C.surfaceContainerHigh)
                : C.surfaceContainerHigh;
        return CssBox('art-option',
          duration: const Duration(milliseconds: 160),
          curve: M.emphasized,
          width: width,
          height: height,
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(S.m),
          ),
          clipBehavior: Clip.antiAlias,
          child: Stack(
            fit: StackFit.expand,
            children: [
              if (pad > 0)
                Padding(
                  padding: EdgeInsets.all(pad),
                  child: ArtImage(
                    url: image.thumb,
                    fit: fit,
                    trimTransparent: slot == 'logo',
                  ),
                )
              else
                ArtImage(
                  url: image.thumb,
                  fit: fit,
                  trimTransparent: slot == 'logo',
                ),
              if (selected) ...[
                IgnorePointer(
                  child: CssBox('art-option-ring',
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(S.m),
                      border: Border.all(color: C.primary, width: 3),
                    ),
                  ),
                ),
                Positioned(
                  top: 6,
                  right: 6,
                  child: CssBox('art-option-mark',
                    width: 24,
                    height: 24,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: C.primary,
                      shape: BoxShape.circle,
                    ),
                    child: SymbolIcon('check',
                        size: 16, color: C.onPrimary),
                  ),
                ),
              ],
            ],
          ),
        );
      },
    );
  }
}

(double, double, BoxFit, double) _tileSpec(String slot) {
  switch (slot) {
    case 'cover':
      return (100, 150, BoxFit.cover, 0);
    case 'background':
      return (270, 87, BoxFit.cover, 0);
    case 'wide':
      return (270, 126, BoxFit.cover, 0);
    case 'logo':
      return (180, 90, BoxFit.contain, 8);
    case 'icon':
      return (96, 96, BoxFit.contain, 6);
    default:
      return (180, 90, BoxFit.cover, 0);
  }
}
