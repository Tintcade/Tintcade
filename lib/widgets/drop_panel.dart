import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../couch_mode/scale.dart';
import '../css.dart';
import '../easings.dart';
import '../tokens.dart';
import 'pop_menu.dart';

/// What opens below a button while it is pointed at, or after a click.
class DropPanel extends StatefulWidget {
  const DropPanel({
    super.key,
    required this.builder,
    required this.panel,
    required this.width,
    this.onHover = true,
    this.open,
  });

  final Widget Function(BuildContext context, VoidCallback show, bool open)
      builder;
  final Widget Function(BuildContext context, VoidCallback close) panel;
  final double width;

  /// Whether pointing at it is enough.
  final bool onHover;

  /// Decides instead of the pointer when it is set.
  final bool? open;

  @override
  State<DropPanel> createState() => DropPanelState();
}

class DropPanelState extends State<DropPanel> {
  final _portal = OverlayPortalController();
  final _link = LayerLink();
  final _group = Object();
  Timer? _wait;
  double _shift = 0;
  final _inside = FocusScopeNode(debugLabel: 'Drop panel');
  FocusNode? _button;

  bool get hasFocus => _inside.hasFocus;

  @override
  void didUpdateWidget(covariant DropPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    final open = widget.open;
    if (open == null || open == oldWidget.open) return;
    // A portal cannot change while the page is being built.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) open ? _show() : _close();
    });
  }

  @override
  void dispose() {
    _wait?.cancel();
    _inside.dispose();
    super.dispose();
  }

  void _show() {
    _wait?.cancel();
    if (_portal.isShowing) return;
    final box = context.findRenderObject()! as RenderBox;
    final left = placeInLayer(context, box).dx;
    final room = MediaQuery.sizeOf(context).width - 12 - widget.width - left;
    setState(() {
      _shift = math.max(math.min(0, room), 12 - left);
      _portal.show();
    });
    if (!couchMode.value || widget.open != null) return;
    _button = FocusManager.instance.primaryFocus;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_portal.isShowing) return;
      _inside.requestFocus();
      _inside.nextFocus();
    });
  }

  void _close() {
    _wait?.cancel();
    if (!_portal.isShowing) return;
    if (_inside.hasFocus) _button?.requestFocus();
    _button = null;
    setState(_portal.hide);
  }

  void dismiss() => _close();

  void _enter(PointerEvent _) {
    if (!widget.onHover || widget.open != null) return;
    _wait?.cancel();
    if (!_portal.isShowing) {
      _wait = Timer(const Duration(milliseconds: 110), _show);
    }
  }

  /// There is a gap between the button and what it opens.
  void _leave(PointerEvent _) {
    if (!widget.onHover || widget.open != null) return;
    _wait?.cancel();
    if (_portal.isShowing) {
      _wait = Timer(const Duration(milliseconds: 260), _close);
    }
  }

  Widget _panel(BuildContext context) {
    final still = MediaQuery.disableAnimationsOf(context);
    return Positioned(
      width: widget.width,
      child: CompositedTransformFollower(
        link: _link,
        showWhenUnlinked: false,
        targetAnchor: Alignment.bottomLeft,
        offset: Offset(_shift, 8),
        child: TapRegion(
          groupId: _group,
          child: MouseRegion(
            onEnter: _enter,
            onExit: _leave,
            child: TweenAnimationBuilder<double>(
              tween: Tween(begin: still ? 1 : 0, end: 1),
              duration: const Duration(milliseconds: 200),
              curve: easeOutCubic,
              builder: (context, shown, child) => Opacity(
                opacity: shown,
                child: Transform.translate(
                  offset: Offset(0, (shown - 1) * 10),
                  child: child,
                ),
              ),
              child: Material(
                type: MaterialType.transparency,
                child: CssBox(
                  'drop-panel',
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: C.surfaceContainerHighest,
                    borderRadius: BorderRadius.circular(S.l),
                    boxShadow: [
                      BoxShadow(
                        color: fade(C.scrim, .4),
                        blurRadius: 28,
                        offset: const Offset(0, 10),
                      ),
                    ],
                  ),
                  child: widget.open == null
                      ? FocusScope(
                          node: _inside,
                          child: widget.panel(context, _close),
                        )
                      : widget.panel(context, _close),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => CallbackShortcuts(
        bindings: {
          if (_portal.isShowing && widget.open == null)
            const SingleActivator(LogicalKeyboardKey.escape): _close,
        },
        child: TapRegion(
          groupId: _group,
          onTapOutside: (_) {
            if (widget.open == null) _close();
          },
          child: MouseRegion(
            onEnter: _enter,
            onExit: _leave,
            child: CompositedTransformTarget(
              link: _link,
              child: OverlayPortal(
                controller: _portal,
                overlayChildBuilder: _panel,
                child: widget.builder(context, _show, _portal.isShowing),
              ),
            ),
          ),
        ),
      );
}
