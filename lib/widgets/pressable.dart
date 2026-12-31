import 'package:material_ui/material_ui.dart';

import '../css.dart';
import '../tokens.dart';

class PressState {
  const PressState({
    required this.hovered,
    required this.pressed,
    required this.focused,
  });

  final bool hovered;
  final bool pressed;
  final bool focused;
}

class Pressable extends StatefulWidget {
  const Pressable({
    super.key,
    required this.builder,
    this.onTap,
    this.enabled = true,
    this.focusable,
    this.cursor,
    this.focusOutlineWidth = 3,
    this.focusOutlineOffset = 2,
    this._focusRadius,
    this.focusInside = false,
    this.semanticLabel,
    this.semanticButton = true,
    this.autofocus = false,
    this.focusNode,
    this.shortcuts,
    this.extraActions,
  });

  final Widget Function(BuildContext context, PressState state) builder;
  final VoidCallback? onTap;
  final bool enabled;
  final bool? focusable;
  final MouseCursor? cursor;
  final double focusOutlineWidth;
  final double focusOutlineOffset;
  final double? _focusRadius;
  double get focusRadius => _focusRadius ?? S.full;
  final bool focusInside;
  final String? semanticLabel;
  final bool semanticButton;
  final bool autofocus;
  final FocusNode? focusNode;
  final Map<ShortcutActivator, Intent>? shortcuts;
  final Map<Type, Action<Intent>>? extraActions;

  @override
  State<Pressable> createState() => _PressableState();
}

class _PressableState extends State<Pressable> {
  bool _hovered = false;
  bool _pressed = false;
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final enabled = widget.enabled;
    final clickable = widget.onTap != null;
    final canFocus = widget.focusable ?? clickable;
    final focusEnabled = canFocus && enabled;

    Widget child = widget.builder(
      context,
      PressState(
        hovered: _hovered && enabled,
        pressed: _pressed && enabled,
        focused: _focused && focusEnabled,
      ),
    );

    if (css.active) {
      child = CssPress(
        states: {
          if (_hovered && enabled) 'hover',
          if (_pressed && enabled) 'active',
          if (_focused && focusEnabled) 'focus',
          if (!enabled) 'disabled',
        },
        child: child,
      );
    }

    if (_focused && focusEnabled) {
      child = CustomPaint(
        foregroundPainter: FocusRingPainter(
          width: widget.focusOutlineWidth,
          offset: widget.focusOutlineOffset,
          radius: widget.focusRadius,
          inside: widget.focusInside,
        ),
        child: child,
      );
    }

    if (widget.semanticLabel case final label?) {
      child = Semantics(
        button: widget.semanticButton,
        label: tr(label),
        child: child,
      );
    }

    final cursor = (enabled && clickable)
        ? (widget.cursor ?? SystemMouseCursors.click)
        : (widget.cursor ?? MouseCursor.defer);

    return FocusableActionDetector(
      autofocus: widget.autofocus,
      focusNode: widget.focusNode,
      enabled: focusEnabled,
      mouseCursor: cursor,
      shortcuts: widget.shortcuts,
      onShowHoverHighlight: (value) {
        if (_hovered != value) setState(() => _hovered = value);
      },
      onShowFocusHighlight: (value) {
        if (_focused != value) setState(() => _focused = value);
      },
      actions: focusEnabled
          ? <Type, Action<Intent>>{
              ActivateIntent: CallbackAction<ActivateIntent>(
                onInvoke: (_) {
                  if (enabled) widget.onTap?.call();
                  return null;
                },
              ),
              ButtonActivateIntent: CallbackAction<ButtonActivateIntent>(
                onInvoke: (_) {
                  if (enabled) widget.onTap?.call();
                  return null;
                },
              ),
              ...?widget.extraActions,
            }
          : const <Type, Action<Intent>>{},
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: enabled && clickable
            ? (_) => setState(() => _pressed = true)
            : null,
        onTapUp: enabled && clickable
            ? (_) => setState(() => _pressed = false)
            : null,
        onTapCancel: enabled && clickable
            ? () => setState(() => _pressed = false)
            : null,
        onTap: enabled ? widget.onTap : null,
        child: child,
      ),
    );
  }
}

class FocusRingPainter extends CustomPainter {
  const FocusRingPainter({
    required this.width,
    required this.offset,
    required this.radius,
    required this.inside,
  });

  final double width;
  final double offset;
  final double radius;
  final bool inside;

  @override
  void paint(Canvas canvas, Size size) {
    final delta = inside ? offset + width / 2 : -(offset + width / 2);
    final rect = Rect.fromLTWH(
      delta,
      delta,
      size.width - delta * 2,
      size.height - delta * 2,
    );
    if (rect.width <= 0 || rect.height <= 0) return;
    double r;
    if (radius >= S.full) {
      r = rect.shortestSide / 2;
    } else {
      r = radius + (inside ? -offset : offset);
    }
    r = r.clamp(0.0, rect.shortestSide / 2);
    canvas.drawRRect(
      RRect.fromRectAndRadius(rect, Radius.circular(r)),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = width
        ..color = C.primary,
    );
  }

  @override
  bool shouldRepaint(covariant FocusRingPainter oldDelegate) =>
      oldDelegate.width != width ||
      oldDelegate.offset != offset ||
      oldDelegate.radius != radius ||
      oldDelegate.inside != inside;
}

class TweenColor extends StatelessWidget {
  const TweenColor({
    super.key,
    required this.color,
    required this.child,
    this.duration = const Duration(milliseconds: 160),
  });

  final Color color;
  final Widget child;
  final Duration duration;

  @override
  Widget build(BuildContext context) {
    return TweenAnimationBuilder<Color?>(
      tween: ColorTween(end: color),
      duration: duration,
      curve: M.emphasized,
      builder: (context, value, _) {
        final c = value ?? color;
        return IconTheme.merge(
          data: IconThemeData(color: c),
          child: DefaultTextStyle.merge(
            style: TextStyle(color: c),
            child: child,
          ),
        );
      },
    );
  }
}

