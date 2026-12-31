import 'package:material_ui/material_ui.dart';

import '../css.dart';
import '../tokens.dart';
import '../widgets.dart';

class AccountGrid extends StatelessWidget {
  const AccountGrid({super.key, required this.stores, required this.onToggle});

  final List<String> stores;
  final ValueChanged<String> onToggle;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        var columns =
            ((width + 8) / (160 + 8)).floor().clamp(1, 6);
        if (columns > 2) columns = 2;
        final itemWidth = (width - 8 * (columns - 1)) / columns;
        return Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final name in ['Steam', 'Epic'])
              SizedBox(
                width: itemWidth,
                child: _AccountCard(
                  name: name,
                  connected: stores.contains(name),
                  onTap: () => onToggle(name),
                ),
              ),
          ],
        );
      },
    );
  }
}

class _AccountCard extends StatelessWidget {
  const _AccountCard({
    required this.name,
    required this.connected,
    required this.onTap,
  });

  final String name;
  final bool connected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Pressable(
      onTap: onTap,
      focusRadius: S.l,
      builder: (context, state) {
        final bg = connected
            ? C.secondaryContainer
            : state.pressed
                ? mix(C.onSurface, 0.12, C.surfaceContainerLow)
                : state.hovered
                    ? mix(C.onSurface, 0.08, C.surfaceContainerLow)
                    : C.surfaceContainerLow;
        final fg = connected ? C.onSecondaryContainer : C.onSurface;
        final smallFg = connected
            ? C.onSecondaryContainer.withValues(alpha: 0.8)
            : C.onSurfaceVariant;
        return CssBox('account-card',
          duration: const Duration(milliseconds: 200),
          curve: M.emphasized,
          padding: const EdgeInsets.all(20),
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(S.l),
            border: Border.all(
              color: connected ? Colors.transparent : C.outlineVariant,
              width: 1,
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              StoreIcon(name, size: 32),
              const SizedBox(height: 16),
              TweenColor(
                color: fg,
                duration: const Duration(milliseconds: 200),
                child: CssText(
                  name == 'Epic' ? 'Epic Games' : connected ? '$name connected' : 'Connect $name',
                  style: gs(16, weight: 700),
                ),
              ),
              const SizedBox(height: 6),
              TweenColor(
                color: smallFg,
                duration: const Duration(milliseconds: 200),
                child: CssText(
                  name == 'Epic' ? (connected ? 'Library sync enabled' : 'Enable library sync') : connected
                      ? 'Uses the account in your Steam'
                      : 'No login in Tintcade',
                  style: gs(13.33),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}
