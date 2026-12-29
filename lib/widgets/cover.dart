import 'package:material_ui/material_ui.dart';

import '../art_cache.dart';
import '../easings.dart';
import '../game_library.dart';
import '../tokens.dart';

class Cover extends StatefulWidget {
  const Cover({
    super.key,
    required this.game,
    this.wide = false,
    this.radius = S.l,
    this.labelSize = 26,
    this.hovered = false,
    this.pressed = false,
  });

  final Game game;
  final bool wide;
  final double radius;
  final double labelSize;
  final bool hovered;
  final bool pressed;

  @override
  State<Cover> createState() => _CoverState();
}

class _CoverState extends State<Cover> {
  bool _failed = false;

  String? get _src {
    final art = widget.game.art;
    if (widget.wide && art.wide != null && art.wide!.isNotEmpty) {
      return art.wide;
    }
    return art.cover;
  }

  static String? _srcOf(Game game, bool wide) {
    final art = game.art;
    if (wide && art.wide != null && art.wide!.isNotEmpty) return art.wide;
    return art.cover;
  }

  @override
  void didUpdateWidget(covariant Cover oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_srcOf(oldWidget.game, oldWidget.wide) != _src) {
      _failed = false;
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
    final src = _src;
    final showImage = src != null && src.isNotEmpty && !_failed;

    return ClipRRect(
      borderRadius: BorderRadius.circular(widget.radius),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        curve: M.emphasized,
        color: bg,
        child: showImage
            ? Stack(
                fit: StackFit.expand,
                children: [
                  AnimatedScale(
                    scale: widget.hovered && !widget.pressed ? 1.05 : 1,
                    duration: MediaQuery.disableAnimationsOf(context)
                        ? Duration.zero
                        : const Duration(milliseconds: 420),
                    curve: easeOutQuint,
                    child: ArtImage(
                      url: src,
                      fit: BoxFit.cover,
                      onFailed: () {
                        if (mounted) setState(() => _failed = true);
                      },
                    ),
                  ),
                ],
              )
            : Center(
                child: Text(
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
