import 'dart:async' show unawaited;

import 'package:flutter/gestures.dart' show kBackMouseButton;
import 'package:material_ui/material_ui.dart';

import '../css.dart';
import '../easings.dart';

/// A dialog that grows into place and goes a little too far.
class PopDialog extends StatelessWidget {
  const PopDialog({
    super.key,
    this.backgroundColor,
    this.elevation,
    this.shadowColor,
    this.surfaceTintColor,
    this.insetPadding,
    this.clipBehavior,
    this.shape,
    this.child,
  });

  final Color? backgroundColor;
  final double? elevation;
  final Color? shadowColor;
  final Color? surfaceTintColor;
  final EdgeInsets? insetPadding;
  final Clip? clipBehavior;
  final ShapeBorder? shape;
  final Widget? child;

  @override
  Widget build(BuildContext context) {
    final plain = CssScope.of(context)?.plain ?? false;
    final style = css.active && !plain
        ? css.of(const CssNode('dialog'))
        : const <String, String>{};
    final decoration = style.isEmpty
        ? null
        : cssDecoration(
            BoxDecoration(
              color: backgroundColor,
              borderRadius: switch (shape) {
                RoundedRectangleBorder(:final borderRadius) =>
                  borderRadius.resolve(TextDirection.ltr),
                _ => null,
              },
            ),
            style,
          );
    var child = this.child;
    if (css.active && !plain && child != null) {
      child = CssScope(
        node: const CssNode('dialog'),
        style: style,
        child: child,
      );
    }
    if (decoration != null) {
      child = DecoratedBox(
        decoration: decoration,
        child: ClipRRect(
          borderRadius: decoration.borderRadius ?? BorderRadius.zero,
          child: child,
        ),
      );
    }
    final dialog = Dialog(
      backgroundColor: decoration == null
          ? backgroundColor
          : Colors.transparent,
      elevation: elevation,
      shadowColor: shadowColor,
      surfaceTintColor: surfaceTintColor,
      insetPadding: insetPadding,
      clipBehavior: clipBehavior,
      shape: shape,
      child: child == null
          ? null
          : Listener(
              // The back button of the mouse. Next to the dialog it closes it
              // already.
              onPointerDown: (event) {
                if (event.buttons & kBackMouseButton == 0) return;
                unawaited(Navigator.of(context).maybePop());
              },
              child: child,
            ),
    );
    if (MediaQuery.disableAnimationsOf(context)) return dialog;
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0.9, end: 1),
      duration: const Duration(milliseconds: 340),
      curve: easeOutBack,
      builder: (context, scale, child) =>
          Transform.scale(scale: scale, child: child),
      child: dialog,
    );
  }
}

/// Fades in while it rises to its place, once. Those with a higher [order]
/// follow a moment later.
class RiseIn extends StatelessWidget {
  const RiseIn({
    super.key,
    this.order = 0,
    this.risen = false,
    required this.child,
  });

  final int order;

  /// Whether it is there already, as when it was only scrolled away.
  final bool risen;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (MediaQuery.disableAnimationsOf(context)) return child;
    final wait = 55 * order;
    final total = wait + 480;
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: risen ? 1 : 0, end: 1),
      duration: Duration(milliseconds: total),
      curve: Interval(wait / total, 1, curve: easeOutQuint),
      builder: (context, value, child) => Opacity(
        opacity: value.clamp(0, 1),
        child: Transform.translate(
          offset: Offset(0, 22 * (1 - value)),
          child: child,
        ),
      ),
      child: child,
    );
  }
}

class Arrive extends StatefulWidget {
  const Arrive({
    super.key,
    required this.on,
    this.atFirst = true,
    this.from = Offset.zero,
    this.time = const Duration(milliseconds: 240),
    required this.child,
  });

  final Object? on;
  final bool atFirst;
  final Offset from;
  final Duration time;
  final Widget child;

  @override
  State<Arrive> createState() => _ArriveState();
}

class _ArriveState extends State<Arrive> with SingleTickerProviderStateMixin {
  late final _in = AnimationController(vsync: this, duration: widget.time);
  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context) ||
        !_started && !widget.atFirst) {
      _in.value = 1;
    } else if (!_started) {
      _in.forward();
    }
    _started = true;
  }

  @override
  void didUpdateWidget(covariant Arrive oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.on != widget.on && !MediaQuery.disableAnimationsOf(context)) {
      _in.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _in.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
        animation: _in,
        builder: (context, child) {
          final at = easeOutCubic.transform(_in.value);
          return Opacity(
            opacity: at,
            child: Transform.translate(
              offset: widget.from * (1 - at),
              child: child,
            ),
          );
        },
        child: RepaintBoundary(child: widget.child),
      );
}

/// Changes its size with a small spring, for buttons and icons.
class Springy extends StatelessWidget {
  const Springy({super.key, required this.scale, required this.child});

  final double scale;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return AnimatedScale(
      scale: scale,
      duration: MediaQuery.disableAnimationsOf(context)
          ? Duration.zero
          : const Duration(milliseconds: 280),
      curve: easeOutBack,
      child: child,
    );
  }
}
