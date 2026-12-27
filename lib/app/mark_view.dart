import 'dart:async';
import 'dart:ui' show lerpDouble;

import 'package:material_ui/material_ui.dart';

import '../logo.dart';
import '../tokens.dart';
import 'brand.dart';

class MarkView extends StatefulWidget {
  const MarkView({
    super.key,
    required this.phase,
    required this.coverScale,
    required this.shrinkScale,
    required this.screenHeight,
    required this.reducedMotion,
    required this.onPhaseEnd,
  });

  final Phase phase;
  final double coverScale;
  final double shrinkScale;
  final double screenHeight;
  final bool reducedMotion;
  final ValueChanged<String> onPhaseEnd;

  @override
  State<MarkView> createState() => _MarkViewState();
}

class _MarkViewState extends State<MarkView> with TickerProviderStateMixin {
  late final AnimationController _land = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 900),
  );
  late final AnimationController _reveal = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 280),
  );
  late final AnimationController _playFade = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 240),
    value: 1,
  );
  late final AnimationController _drop = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1),
  );
  Timer? _revealTimer;
  Phase _dropPhase = Phase.welcome;
  bool _reported = false;

  @override
  void initState() {
    super.initState();
    _drop.addStatusListener(_onDropStatus);
    if (!widget.reducedMotion) {
      _land.forward();
      _revealTimer = Timer(const Duration(milliseconds: 900), () {
        if (mounted) _reveal.forward();
      });
    } else {
      _land.value = 1;
      _reveal.value = 1;
    }
    _configureDrop(widget.phase);
  }

  @override
  void didUpdateWidget(covariant MarkView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.phase != widget.phase) {
      _configureDrop(widget.phase);
      final suppress = widget.phase == Phase.expanding ||
          widget.phase == Phase.dimming ||
          widget.phase == Phase.setup;
      final target = suppress ? 0.0 : 1.0;
      if (widget.reducedMotion) {
        _playFade.value = target;
      } else if (_playFade.value != target) {
        _playFade.animateTo(
          target,
          duration: widget.phase == Phase.restoring
              ? const Duration(milliseconds: 650)
              : const Duration(milliseconds: 240),
          curve: M.easeOut,
        );
      }
    }
  }

  void _configureDrop(Phase phase) {
    _dropPhase = phase;
    _reported = false;
    _drop.stop();
    Duration? duration;
    switch (phase) {
      case Phase.expanding:
        duration = const Duration(milliseconds: 850);
      case Phase.dimming:
        duration = const Duration(milliseconds: 1000);
      case Phase.restoring:
        duration = const Duration(milliseconds: 700);
      case Phase.shrinking:
        duration = const Duration(milliseconds: 800);
      default:
        duration = null;
    }
    if (duration == null) {
      _drop.value = 0;
      return;
    }
    if (widget.reducedMotion) duration = const Duration(milliseconds: 1);
    _drop.duration = duration;
    _drop.forward(from: 0);
  }

  void _onDropStatus(AnimationStatus status) {
    if (status != AnimationStatus.completed || _reported) return;
    final name = switch (_dropPhase) {
      Phase.expanding => 'cover',
      Phase.dimming => 'soften-fill',
      Phase.restoring => 'restore-fill',
      Phase.shrinking => 'uncover',
      _ => '',
    };
    if (name.isEmpty) return;
    _reported = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) widget.onPhaseEnd(name);
    });
  }

  @override
  void dispose() {
    _revealTimer?.cancel();
    _land.dispose();
    _reveal.dispose();
    _playFade.dispose();
    _drop.dispose();
    super.dispose();
  }

  (double, double, double) _landAt(double t, double markSize) {
    if (t <= 0.72) {
      final k = M.land.transform((t / 0.72).clamp(0.0, 1.0));
      return (
        lerpDouble(-0.85 * widget.screenHeight, 0.03 * markSize, k)!,
        lerpDouble(0.84, 1.06, k)!,
        lerpDouble(1.14, 0.94, k)!,
      );
    }
    if (t <= 0.88) {
      final k = M.easeOut.transform(((t - 0.72) / 0.16).clamp(0.0, 1.0));
      return (
        lerpDouble(0.03 * markSize, -0.01 * markSize, k)!,
        lerpDouble(1.06, 0.99, k)!,
        lerpDouble(0.94, 1.01, k)!,
      );
    }
    final k = Curves.ease.transform(((t - 0.88) / 0.12).clamp(0.0, 1.0));
    return (
      lerpDouble(-0.01 * markSize, 0, k)!,
      lerpDouble(0.99, 1, k)!,
      lerpDouble(1.01, 1, k)!,
    );
  }

  double _uncoverScale(double v) {
    if (v <= 0.1) {
      return lerpDouble(
          widget.coverScale, widget.shrinkScale, (v / 0.1).clamp(0.0, 1.0))!;
    }
    final k = M.emphasized.transform(((v - 0.1) / 0.9).clamp(0.0, 1.0));
    return lerpDouble(widget.shrinkScale, 1, k)!;
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final markWidth = constraints.maxWidth;
        final markSize = constraints.maxHeight;
        return AnimatedBuilder(
          animation: Listenable.merge([_land, _reveal, _playFade, _drop]),
          builder: (context, _) {
            final (ty, sx, sy) = _landAt(
              widget.reducedMotion ? 1.0 : _land.value,
              markSize,
            );
            final v = _drop.value;
            double dropScale = 1;
            double dropOpacity = 1;
            switch (_dropPhase) {
              case Phase.expanding:
                dropScale = lerpDouble(
                    1, widget.coverScale, M.cover.transform(v))!;
              case Phase.dimming:
                dropScale = widget.coverScale;
                dropOpacity = lerpDouble(1, L.setupFillOpacity,
                    M.easeInOut.transform(v))!;
              case Phase.setup:
                dropScale = widget.coverScale;
                dropOpacity = L.setupFillOpacity;
              case Phase.restoring:
                dropScale = widget.coverScale;
                dropOpacity = lerpDouble(L.setupFillOpacity, 1,
                    M.easeInOut.transform(v))!;
              case Phase.shrinking:
                dropScale = _uncoverScale(v);
                dropOpacity = 1;
              default:
                dropScale = 1;
                dropOpacity = 1;
            }
            final revealValue = widget.reducedMotion
                ? 1.0
                : M.easeOut.transform(_reveal.value);
            final playOpacity =
                (revealValue * _playFade.value).clamp(0.0, 1.0);
            final landing = widget.reducedMotion && _land.value == 1
                ? (ty == 0 && sx == 1 && sy == 1)
                : false;

            Widget drop = Transform.scale(
              scale: dropScale,
              alignment: const Alignment(0, 0.26),
              child: Opacity(
                opacity: dropOpacity.clamp(0.0, 1.0),
                child: LogoMark(
                  width: markWidth,
                  height: markSize,
                  droplet: true,
                  play: false,
                ),
              ),
            );
            if (!landing) {
              drop = Transform.translate(
                offset: Offset(0, ty),
                child: Transform.scale(
                  scaleX: sx,
                  scaleY: sy,
                  child: drop,
                ),
              );
            }
            return Stack(
              clipBehavior: Clip.none,
              children: [
                drop,
                Positioned.fill(
                  child: Opacity(
                    opacity: playOpacity,
                    child: LogoMark(
                      width: markWidth,
                      height: markSize,
                      droplet: false,
                      play: true,
                    ),
                  ),
                ),
              ],
            );
          },
        );
      },
    );
  }
}

