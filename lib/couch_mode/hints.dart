import 'package:material_ui/material_ui.dart';

import '../css.dart';
import '../steam_deck.dart';
import '../tokens.dart';
import 'pad.dart';

/// The key on whatever is in the user's hands: a letter or a sign on a
/// controller, a name on the keyboard.
class KeyGlyph extends StatelessWidget {
  const KeyGlyph(this.keyName, {super.key, this.size = 24});

  final PadKey keyName;
  final double size;

  static const _keyboard = {
    PadKey.accept: 'Enter',
    PadKey.back: 'Esc',
    PadKey.west: 'F2',
    PadKey.north: 'F3',
    PadKey.menu: 'F10',
    PadKey.view: 'F4',
    PadKey.l1: 'PgUp',
    PadKey.r1: 'PgDn',
    PadKey.l2: 'F7',
    PadKey.r2: 'F8',
  };

  static const _signs = {
    PadKey.accept: Icons.close_rounded,
    PadKey.back: Icons.circle_outlined,
    PadKey.west: Icons.crop_square_rounded,
    PadKey.north: Icons.change_history_rounded,
  };

  static const _letters = {
    PadKey.accept: 'A',
    PadKey.back: 'B',
    PadKey.west: 'X',
    PadKey.north: 'Y',
    PadKey.l1: 'LB',
    PadKey.r1: 'RB',
    PadKey.l2: 'LT',
    PadKey.r2: 'RT',
  };

  static const _others = {
    PadKey.l1: ('L1', 'L'),
    PadKey.r1: ('R1', 'R'),
    PadKey.l2: ('L2', 'ZL'),
    PadKey.r2: ('R2', 'ZR'),
    PadKey.west: ('', 'Y'),
    PadKey.north: ('', 'X'),
  };

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: Listenable.merge([pads, device]),
        builder: (context, _) {
          final sign =
              pads.kind == PadKind.playstation ? _signs[keyName] : null;
          final text = switch (pads.kind) {
            PadKind.keyboard => _keyboard[keyName],
            PadKind.xbox when inHands =>
              _others[keyName]?.$1.nullIfEmpty ?? _letters[keyName],
            PadKind.xbox => _letters[keyName],
            PadKind.playstation => _others[keyName]?.$1,
            PadKind.nintendo => _others[keyName]?.$2 ?? _letters[keyName],
          };
          return CssBox(
            'pad-key',
            height: size,
            constraints: BoxConstraints(minWidth: size),
            padding: EdgeInsets.symmetric(
              horizontal: (text?.length ?? 0) > 1 ? 7 : 0,
            ),
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: C.onSurface,
              borderRadius: BorderRadius.circular(S.full),
            ),
            child: sign != null || text == null
                ? Icon(
                    sign ??
                        switch ((keyName, pads.kind)) {
                          (PadKey.view, PadKind.nintendo) =>
                            Icons.remove_rounded,
                          (PadKey.view, _) => Icons.filter_none_rounded,
                          _ => Icons.menu_rounded,
                        },
                    size: size * .64, color: C.surface)
                : Text(
                    text,
                    style: gs(size * .52,
                        weight: 700, lineHeight: 1, color: C.surface),
                  ),
          );
        },
      );
}

extension on String {
  String? get nullIfEmpty => isEmpty ? null : this;
}

typedef Hint = (PadKey key, String label);

/// What the keys do here, at the bottom of the screen.
class HintBar extends StatelessWidget {
  const HintBar(this.hints, {super.key, required this.onKey});

  final List<Hint> hints;

  /// They can be clicked as well.
  final ValueChanged<PadKey> onKey;

  @override
  Widget build(BuildContext context) => CssBox(
        'big-hints',
        height: 48,
        padding: const EdgeInsets.symmetric(horizontal: 56),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            for (final (key, label) in hints)
              Padding(
                padding: const EdgeInsets.only(left: 26),
                child: MouseRegion(
                  cursor: SystemMouseCursors.click,
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => onKey(key),
                    child: Row(
                      children: [
                        KeyGlyph(key),
                        const SizedBox(width: 9),
                        CssText(label,
                            style: gs(15,
                                weight: 500, color: C.onSurfaceVariant)),
                      ],
                    ),
                  ),
                ),
              ),
          ],
        ),
      );
}
