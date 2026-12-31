import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart' show RenderImage;
import 'package:material_ui/material_ui.dart';

import '../game_library.dart';
import '../tokens.dart';
import 'cover.dart';
import 'motion.dart';

/// The two places a cover flies between.
enum CoverPlace { library, page }

/// A cover on its way from one place to the other.
class CoverFlight {
  CoverFlight._(
    this.game,
    this._to,
    this._from,
    this._radius,
    this._zoom,
    this._image,
    this._fit,
  ) : _rect = _from;

  final Game game;
  final CoverPlace _to;

  /// On the screen, as all of them.
  final Rect _from;
  final double _radius;

  /// How much larger than its frame the picture was, below the mouse.
  final double _zoom;

  /// What was already unpacked there. Null draws the cover without a picture.
  final ui.Image? _image;
  final BoxFit _fit;

  /// Where it is now.
  Rect _rect;
  _CoverSpotState? _target;

  static CoverFlight? _current;
  static final _spots = <(CoverPlace, int), _CoverSpotState>{};

  /// Whether a cover is about to come back to the library.
  static bool get returning =>
      _current?._to == CoverPlace.library && _current?._target == null;

  /// Takes the cover of [game] from where it is, right before that is replaced
  /// by the other place. Null when it cannot be seen inside [view].
  static CoverFlight? start(Game game, CoverPlace to, Rect view) {
    final from = to == CoverPlace.page ? CoverPlace.library : CoverPlace.page;
    final before = _current;
    final spot = _spots[(from, game.id)];
    final place = spot?._place;
    if (spot == null || place == null || !place.overlaps(view)) {
      before?._end();
      return null;
    }
    // Turned around on its way.
    final onWay = before?.game.id == game.id && before?._target == spot;
    final picture = spot._picture(place);
    final flight = CoverFlight._(
      game,
      to,
      onWay ? before!._rect : place,
      spot.widget.radius,
      onWay ? 1 : picture?.zoom ?? 1,
      picture?.image ?? (onWay ? before!._image?.clone() : null),
      picture?.fit ?? BoxFit.cover,
    );
    before?._end();
    return _current = flight;
  }

  void _end() {
    if (_current == this) _current = null;
    _target?._show();
    _target = null;
  }
}

/// A place where covers take off and land.
class CoverSpot extends StatefulWidget {
  const CoverSpot({
    super.key,
    required this.game,
    required this.place,
    required this.radius,
    this.rises = false,
    required this.child,
  });

  final Game game;
  final CoverPlace place;
  final double radius;

  /// Whether it rises into place when no cover comes flying.
  final bool rises;
  final Widget child;

  @override
  State<CoverSpot> createState() => _CoverSpotState();
}

class _CoverSpotState extends State<CoverSpot> {
  late bool _awaited;
  late final bool _rises;

  (CoverPlace, int) get _key => (widget.place, widget.game.id);

  @override
  void initState() {
    super.initState();
    CoverFlight._spots[_key] = this;
    final flight = CoverFlight._current;
    _awaited = flight != null &&
        flight._target == null &&
        flight._to == widget.place &&
        flight.game.id == widget.game.id;
    if (_awaited) flight!._target = this;
    _rises = widget.rises && !_awaited;
  }

  @override
  void didUpdateWidget(covariant CoverSpot oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.game.id == widget.game.id) return;
    CoverFlight._spots.remove((oldWidget.place, oldWidget.game.id));
    CoverFlight._spots[_key] = this;
  }

  @override
  void dispose() {
    if (CoverFlight._spots[_key] == this) CoverFlight._spots.remove(_key);
    super.dispose();
  }

  void _show() {
    if (mounted && _awaited) setState(() => _awaited = false);
  }

  Rect? get _place {
    final box = mounted ? context.findRenderObject() : null;
    if (box is! RenderBox || !box.attached || !box.hasSize) return null;
    return MatrixUtils.transformRect(
      box.getTransformTo(null),
      Offset.zero & box.size,
    );
  }

  /// The picture that is drawn here, without unpacking it again.
  ({ui.Image image, double zoom, BoxFit fit})? _picture(Rect place) {
    final own = context.findRenderObject()! as RenderBox;
    RenderImage? found;
    void look(RenderObject object) {
      if (found != null) return;
      if (object is RenderImage &&
          object.image != null &&
          // Not the small ones on top of it.
          object.size.width > own.size.width * .9) {
        found = object;
        return;
      }
      object.visitChildren(look);
    }

    look(own);
    final picture = found;
    if (picture == null) return null;
    final drawn = MatrixUtils.transformRect(
      picture.getTransformTo(null),
      Offset.zero & picture.size,
    );
    return (
      image: picture.image!.clone(),
      zoom: drawn.width / place.width,
      fit: picture.fit ?? BoxFit.cover,
    );
  }

  @override
  Widget build(BuildContext context) {
    final child = Opacity(opacity: _awaited ? 0 : 1, child: widget.child);
    return _rises ? RiseIn(child: child) : child;
  }
}

/// Draws [flight] above the pages it goes between.
class CoverFlightLayer extends StatefulWidget {
  const CoverFlightLayer({super.key, required this.flight});

  final CoverFlight? flight;

  @override
  State<CoverFlightLayer> createState() => _CoverFlightLayerState();
}

class _CoverFlightLayerState extends State<CoverFlightLayer>
    with TickerProviderStateMixin {
  late final _way = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 520),
  );
  late final _leave = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 160),
  );
  CoverFlight? _flight;

  /// Where it lands can be out of view.
  Timer? _wait;

  @override
  void initState() {
    super.initState();
    _way.addStatusListener((status) {
      if (status != AnimationStatus.completed) return;
      // The place below shows its own cover again, sharp and with its badges.
      _flight?._end();
      _leave.forward(from: 0);
    });
    _leave.addStatusListener((status) {
      if (status == AnimationStatus.completed) setState(_clear);
    });
    _take(widget.flight);
  }

  @override
  void didUpdateWidget(covariant CoverFlightLayer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.flight, widget.flight)) _take(widget.flight);
  }

  void _clear() {
    _wait?.cancel();
    final flight = _flight;
    _flight = null;
    if (flight == null) return;
    if (CoverFlight._current == flight) CoverFlight._current = null;
    // Still drawn in this frame.
    WidgetsBinding.instance
        .addPostFrameCallback((_) => flight._image?.dispose());
  }

  void _take(CoverFlight? flight) {
    _clear();
    _way.reset();
    _leave.reset();
    _flight = flight;
    if (flight == null) return;
    // Nothing is laid out yet where it goes.
    WidgetsBinding.instance.addPostFrameCallback((_) => _depart(flight));
    _wait = Timer(const Duration(milliseconds: 140), () {
      if (_flight == flight && flight._target == null) {
        flight._end();
        _leave.forward(from: 0);
      }
    });
  }

  void _depart(CoverFlight flight) {
    if (!mounted || _flight != flight || _leave.isAnimating) return;
    if (flight._target != null) {
      _way.forward(from: 0);
      return;
    }
    WidgetsBinding.instance
      ..addPostFrameCallback((_) => _depart(flight))
      ..scheduleFrame();
  }

  @override
  void dispose() {
    _wait?.cancel();
    final flight = _flight;
    _flight = null;
    if (CoverFlight._current == flight) CoverFlight._current = null;
    flight?._image?.dispose();
    _way.dispose();
    _leave.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final flight = _flight;
    // Always there, so that it knows where it is when a flight begins.
    return IgnorePointer(
      child: flight == null
          ? null
          : ClipRect(
              child: AnimatedBuilder(
                animation: Listenable.merge([_way, _leave]),
                builder: (context, _) => Stack(
                  children: [
                    Positioned.fromRect(
                      rect: _now(flight),
                      child: Opacity(
                        opacity: 1 - _leave.value,
                        child: _cover(flight),
                      ),
                    ),
                  ],
                ),
              ),
            ),
    );
  }

  /// Where it is in this layer. The place it lands on may move itself, and is
  /// known from the frame before, which is close enough.
  Rect _now(CoverFlight flight) {
    final to = flight._target?._place;
    if (to != null) {
      flight._rect = Rect.lerp(
        flight._from,
        to,
        M.emphasized.transform(_way.value),
      )!;
    }
    final box = context.findRenderObject();
    if (box is! RenderBox || !box.attached || !box.hasSize) {
      return flight._rect;
    }
    final back = Matrix4.tryInvert(box.getTransformTo(null));
    return back == null
        ? flight._rect
        : MatrixUtils.transformRect(back, flight._rect);
  }

  Widget _cover(CoverFlight flight) {
    final t = M.emphasized.transform(_way.value);
    final radius = ui.lerpDouble(
      flight._radius,
      flight._target?.widget.radius ?? flight._radius,
      t,
    )!;
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(radius),
        boxShadow: [
          BoxShadow(
            color: fade(C.scrim, .4 * (1 - _way.value)),
            blurRadius: 28,
            offset: const Offset(0, 12),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(radius),
        child: flight._image == null
            ? FittedBox(
                fit: BoxFit.cover,
                child: SizedBox.fromSize(
                  size: flight._from.size,
                  child: Cover(game: flight.game, radius: 0),
                ),
              )
            : ColoredBox(
                color: C.surfaceContainerHighest,
                child: Transform.scale(
                  scale: ui.lerpDouble(flight._zoom, 1, t),
                  child: RawImage(
                    image: flight._image,
                    fit: flight._fit,
                    filterQuality: FilterQuality.low,
                  ),
                ),
              ),
      ),
    );
  }
}
