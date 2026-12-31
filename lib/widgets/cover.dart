import 'package:flutter/foundation.dart' show listEquals;
import 'package:material_ui/material_ui.dart';

import '../css.dart';
import '../art_cache.dart';
import '../easings.dart';
import '../game_library.dart';
import '../tokens.dart';

class Cover extends StatefulWidget {
  const Cover({
    super.key,
    required this.game,
    this.wide = false,
    this._radius,
    this.labelSize = 26,
    this.hovered = false,
    this.pressed = false,
  });

  final Game game;
  final bool wide;
  final double? _radius;
  double get radius => _radius ?? S.l;
  final double labelSize;
  final bool hovered;
  final bool pressed;

  @override
  State<Cover> createState() => _CoverState();
}

class _CoverState extends State<Cover> {
  /// How many of the pictures could not be shown.
  int _failed = 0;
  late bool _grown = widget.hovered;

  /// The other one is better than none.
  static List<String> _picturesOf(Game game, bool wide) => {
        if (wide) game.art.wide,
        game.art.cover,
        game.art.wide,
      }.whereType<String>().where((url) => url.isNotEmpty).toList();

  @override
  void didUpdateWidget(covariant Cover oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.hovered) _grown = true;
    if (!listEquals(
      _picturesOf(oldWidget.game, oldWidget.wide),
      _picturesOf(widget.game, widget.wide),
    )) {
      _failed = 0;
    }
  }

  @override
  Widget build(BuildContext context) {
    final index = (widget.game.id - 1).abs() % 4;
    final (baseBg, fg) = switch (index) {
      0 => (C.primaryContainer, C.onPrimaryContainer),
      1 => (C.secondaryContainer, C.onSecondaryContainer),
      2 => (C.tertiaryContainer, C.onTertiaryContainer),
      _ => (C.surfaceContainerHighest, C.onSurfaceVariant),
    };
    final bg = widget.pressed
        ? mix(fg, 0.12, baseBg)
        : widget.hovered
            ? mix(fg, 0.08, baseBg)
            : baseBg;
    final trimmed = widget.game.name.trim();
    final initials = trimmed.isEmpty
        ? '?'
        : String.fromCharCodes(trimmed.runes.take(2)).toUpperCase();
    final src =
        _picturesOf(widget.game, widget.wide).skip(_failed).firstOrNull;
    // Cut to the shape of a cover, only its middle would be left.
    final whole = !widget.wide &&
        widget.game.art.cover != src &&
        widget.game.art.wide == src;

    return ClipRRect(
      borderRadius: BorderRadius.circular(widget.radius),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        curve: M.emphasized,
        color: bg,
        child: src != null
            ? Stack(
                fit: StackFit.expand,
                children: [
                  AnimatedScale(
                    scale: widget.hovered && !widget.pressed ? 1.05 : 1,
                    duration: MediaQuery.disableAnimationsOf(context)
                        ? Duration.zero
                        : const Duration(milliseconds: 420),
                    curve: easeOutQuint,
                    onEnd: () {
                      if (!widget.hovered && _grown) setState(() => _grown = false);
                    },
                    child: ArtImage(
                      url: src,
                      scaled: _grown,
                      fit: whole ? BoxFit.contain : BoxFit.cover,
                      onFailed: () {
                        if (mounted) setState(() => _failed++);
                      },
                    ),
                  ),
                ],
              )
            : Center(
                child: CssText(
                  initials,
                  style: gs(widget.labelSize,
                      weight: 700,
                      letterSpacingEm: -0.02,
                      color: fg),
                ),
              ),
      ),
    );
  }
}
