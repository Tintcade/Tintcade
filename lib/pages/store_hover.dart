import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../art_cache.dart';
import '../css.dart';
import '../easings.dart';
import '../storefront.dart';
import '../tokens.dart';
import 'steam_panel.dart' show thousands;

/// Lets the games below it be looked at without opening them.
class StoreHovers extends InheritedWidget {
  const StoreHovers({super.key, required this.ask, required super.child});

  final Future<StorePreview?> Function(int appid) ask;

  static StoreHovers? maybeOf(BuildContext context) =>
      context.getInheritedWidgetOfExactType<StoreHovers>();

  @override
  bool updateShouldNotify(StoreHovers oldWidget) => false;
}

/// Shows pictures and reviews of a game beside [child] while it is pointed at.
class StoreHover extends StatefulWidget {
  const StoreHover({super.key, required this.offer, required this.child});

  final StoreOffer offer;
  final Widget child;

  @override
  State<StoreHover> createState() => _StoreHoverState();
}

class _StoreHoverState extends State<StoreHover> {
  static const _width = 316.0;
  static const _height = 356.0;

  final _portal = OverlayPortalController();
  Timer? _wait;
  StorePreview? _preview;
  Offset _place = Offset.zero;
  ScrollPosition? _position;

  @override
  void dispose() {
    _wait?.cancel();
    _position?.removeListener(_hide);
    super.dispose();
  }

  void _enter() {
    final appid = widget.offer.steamAppId;
    final hovers = StoreHovers.maybeOf(context);
    if (appid == null || hovers == null) return;
    _wait?.cancel();
    _wait = Timer(
      const Duration(milliseconds: 420),
      () => unawaited(_show(appid, hovers)),
    );
  }

  Future<void> _show(int appid, StoreHovers hovers) async {
    final wait = _wait;
    final StorePreview? preview;
    try {
      preview = await hovers.ask(appid);
    } catch (_) {
      return;
    }
    // The pointer may be somewhere else by now.
    if (!mounted || preview == null || _wait != wait) return;
    final box = context.findRenderObject();
    final overlay = Overlay.of(context).context.findRenderObject();
    if (box is! RenderBox || !box.hasSize || overlay is! RenderBox) return;
    final at = box.localToGlobal(Offset.zero, ancestor: overlay);
    final right = at.dx + box.size.width + 10;
    final fits = right + _width + 8 < overlay.size.width;
    final left = at.dx - _width - 10;
    _position = Scrollable.maybeOf(context)?.position?..addListener(_hide);
    setState(() {
      _preview = preview;
      _place = Offset(
        fits
            ? right
            // A row can be as wide as the window: then over its end.
            : left >= 8
                ? left
                : overlay.size.width - _width - 24,
        math.max(8, math.min(at.dy - 8, overlay.size.height - _height - 8)),
      );
      _portal.show();
    });
  }

  void _hide() {
    _wait?.cancel();
    _wait = null;
    _position?.removeListener(_hide);
    _position = null;
    if (_portal.isShowing) {
      setState(() {
        _portal.hide();
        _preview = null;
      });
    }
  }

  @override
  Widget build(BuildContext context) => MouseRegion(
        onEnter: (_) => _enter(),
        onExit: (_) => _hide(),
        child: Listener(
          onPointerDown: (_) => _hide(),
          child: OverlayPortal(
            controller: _portal,
            overlayChildBuilder: (context) => Positioned(
              left: _place.dx,
              top: _place.dy,
              width: _width,
              child: IgnorePointer(
                child: _HoverCard(widget.offer, _preview!),
              ),
            ),
            child: widget.child,
          ),
        ),
      );
}

class _HoverCard extends StatefulWidget {
  const _HoverCard(this.offer, this.preview);

  final StoreOffer offer;
  final StorePreview preview;

  @override
  State<_HoverCard> createState() => _HoverCardState();
}

class _HoverCardState extends State<_HoverCard> {
  int _shot = 0;
  late final Timer _next;

  @override
  void initState() {
    super.initState();
    _next = Timer.periodic(const Duration(milliseconds: 1600), (_) {
      if (widget.preview.screenshots.length < 2 ||
          MediaQuery.disableAnimationsOf(context)) {
        return;
      }
      setState(() => _shot++);
    });
  }

  @override
  void dispose() {
    _next.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final StorePreview(:info, :screenshots, :description) = widget.preview;
    final still = MediaQuery.disableAnimationsOf(context);
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: still ? 1 : 0, end: 1),
      duration: const Duration(milliseconds: 180),
      curve: easeOutCubic,
      builder: (context, shown, child) =>
          Opacity(opacity: shown, child: child),
      child: Material(
        type: MaterialType.transparency,
        child: CssBox(
          'store-hover',
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: C.surfaceContainerHighest,
            borderRadius: BorderRadius.circular(S.l),
            boxShadow: [
              BoxShadow(
                color: fade(C.scrim, .45),
                blurRadius: 26,
                offset: const Offset(0, 8),
              ),
            ],
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 10,
            children: [
              CssText.raw(
                widget.offer.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: gs(16, weight: 600, lineHeight: 1.3, color: C.onSurface),
              ),
              if (screenshots.isNotEmpty)
                AspectRatio(
                  aspectRatio: 16 / 9,
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(S.s),
                    child: AnimatedSwitcher(
                      duration: const Duration(milliseconds: 420),
                      child: SizedBox.expand(
                        key: ValueKey(_shot % screenshots.length),
                        child: ArtImage(
                          url: screenshots[_shot % screenshots.length],
                        ),
                      ),
                    ),
                  ),
                ),
              if (info.rating.isNotEmpty)
                CssText(
                  info.reviews < 10
                      ? info.rating
                      : '${info.rating} · ${info.positive}% of '
                          '${thousands(info.reviews)} reviews',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: gs(13,
                      lineHeight: 1.4, color: ratingColor(info.positive)),
                ),
              if (info.tags.isNotEmpty)
                CssText(
                  info.tags.take(5).map((tag) => tag.name).join(' · '),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: gs(12, lineHeight: 1.4, color: C.onSurface),
                ),
              if (description.isNotEmpty)
                CssText.raw(
                  description,
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: gs(12, lineHeight: 1.5, color: C.onSurfaceVariant),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The color Steam gives a share of good reviews: blue, brown or red.
Color ratingColor(int positive) => positive >= 70
    ? C.primary
    : positive >= 40
        ? readable(const Color(0xFFC6A574))
        : C.error;
