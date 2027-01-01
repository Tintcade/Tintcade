import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../big_picture/scale.dart';
import '../css.dart';
import '../tokens.dart';
import 'icons.dart';
import 'pop_menu.dart';
import 'pressable.dart';
import 'rows.dart';

class Choice extends StatefulWidget {
  const Choice({
    super.key,
    required this.label,
    required this.options,
    required this.value,
    required this.onChange,
  });

  final String label;
  final List<String> options;
  final String value;
  final ValueChanged<String> onChange;

  @override
  State<Choice> createState() => _ChoiceState();
}

class _ChoiceState extends State<Choice> {
  final GlobalKey _buttonKey = GlobalKey();
  final FocusNode _buttonFocus = FocusNode();
  final Object _tapGroup = Object();
  OverlayEntry? _entry;
  bool _open = false;
  bool _hovered = false;

  @override
  void dispose() {
    _removeEntry();
    _buttonFocus.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant Choice oldWidget) {
    super.didUpdateWidget(oldWidget);
  }

  void _removeEntry() {
    _entry?.remove();
    _entry = null;
  }

  void _close({bool refocus = false}) {
    if (!_open) return;
    setState(() => _open = false);
    _removeEntry();
    if (refocus) _buttonFocus.requestFocus();
  }

  void _toggle() {
    if (_open) {
      _close();
    } else {
      _openMenu();
    }
  }

  void _openMenu() {
    if (_open) return;
    final box = _buttonKey.currentContext?.findRenderObject() as RenderBox?;
    final overlay = Overlay.of(context);
    if (box == null) return;
    final button = placeInLayer(context, box) & box.size;
    final buttonWidth = box.size.width;

    double maxOption = 0;
    for (final option in widget.options) {
      final painter = TextPainter(
        text: TextSpan(text: tr(option), style: gs(14, weight: 450)),
        textDirection: TextDirection.ltr,
        maxLines: 1,
      )..layout();
      var width = painter.width + 24;
      if (option == widget.value) width += 12 + 18;
      if (width > maxOption) maxOption = width;
    }
    final menuWidth =
        (buttonWidth > maxOption + 12 ? buttonWidth : maxOption + 12)
            .clamp(0.0, 280.0);

    final focused = _buttonFocus.hasFocus;
    setState(() => _open = true);
    _entry = OverlayEntry(
      builder: (context) {
        return Stack(
          children: [
            CustomSingleChildLayout(
              delegate: _MenuPlace(button, menuWidth),
              child: TapRegion(
                groupId: _tapGroup,
                onTapOutside: (_) => _close(),
                child: SelectMenu(
                  options: widget.options,
                  value: widget.value,
                  focused: focused,
                  onChoose: (option) {
                    widget.onChange(option);
                    _close(refocus: true);
                  },
                  onDismiss: () => _close(refocus: true),
                ),
              ),
            ),
          ],
        );
      },
    );
    overlay.insert(_entry!);
  }

  @override
  Widget build(BuildContext context) {
    final bg = _hovered
        ? mix(C.onSecondaryContainer, 0.08, C.secondaryContainer)
        : C.secondaryContainer;
    return SettingRow(
      padding: const EdgeInsets.fromLTRB(20, 8, 8, 8),
      minHeight: 0,
      child: Row(
        children: [
          Expanded(
            child: CssText(widget.label, style: gs(16, lineHeight: 1.2)),
          ),
          const SizedBox(width: 16),
          SizedBox(
            key: _buttonKey,
            width: 196,
            child: TapRegion(
              groupId: _tapGroup,
              onTapOutside: (_) {
                if (_open) _close();
              },
              child: Pressable(
                onTap: _toggle,
                focusNode: _buttonFocus,
                focusRadius: S.m,
                focusOutlineWidth: 2,
                focusOutlineOffset: 2,
                shortcuts: <ShortcutActivator, Intent>{
                  const SingleActivator(LogicalKeyboardKey.escape):
                      _DismissChoiceIntent(),
                  if (!bigPicture.value) ...{
                    const SingleActivator(LogicalKeyboardKey.arrowDown):
                        _OpenChoiceIntent(),
                    const SingleActivator(LogicalKeyboardKey.arrowUp):
                        _OpenChoiceIntent(),
                  },
                },
                extraActions: <Type, Action<Intent>>{
                  _DismissChoiceIntent: CallbackAction<_DismissChoiceIntent>(
                    onInvoke: (_) {
                      if (_open) _close(refocus: true);
                      return null;
                    },
                  ),
                  _OpenChoiceIntent: CallbackAction<_OpenChoiceIntent>(
                    onInvoke: (_) {
                      _openMenu();
                      return null;
                    },
                  ),
                },
                builder: (context, state) {
                    return MouseRegion(
                      cursor: SystemMouseCursors.click,
                      onEnter: (_) => setState(() => _hovered = true),
                      onExit: (_) => setState(() => _hovered = false),
                      child: CssBox('choice',
                        duration: const Duration(milliseconds: 180),
                        curve: M.emphasized,
                        constraints: const BoxConstraints(minHeight: 40),
                        padding: const EdgeInsets.only(left: 16, right: 10),
                        decoration: BoxDecoration(
                          color: bg,
                          borderRadius: BorderRadius.circular(S.m),
                        ),
                        child: Row(
                          children: [
                            Expanded(
                              child: CssText(
                                widget.value,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: gs(14,
                                    weight: 500,
                                    color: C.onSecondaryContainer),
                              ),
                            ),
                            const SizedBox(width: 8),
                            TweenAnimationBuilder<double>(
                              tween: Tween(end: _open ? 1 : 0),
                              duration: const Duration(milliseconds: 220),
                              curve: M.emphasized,
                              builder: (context, t, child) => Transform.rotate(
                                angle: t * 3.141592653589793,
                                child: child,
                              ),
                              child: SymbolIcon('keyboard_arrow_down',
                                  size: 20, color: C.primary),
                            ),
                          ],
                        ),
                      ),
                    );
                  },
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class ChoiceButton extends StatefulWidget {
  const ChoiceButton({
    super.key,
    required this.options,
    required this.value,
    required this.onChange,
    this.width = 200,
  });

  final List<String> options;
  final String value;
  final ValueChanged<String> onChange;
  final double width;

  @override
  State<ChoiceButton> createState() => _ChoiceButtonState();
}

class _ChoiceButtonState extends State<ChoiceButton> {
  final GlobalKey _buttonKey = GlobalKey();
  final FocusNode _buttonFocus = FocusNode();
  final Object _tapGroup = Object();
  OverlayEntry? _entry;
  bool _open = false;
  bool _hovered = false;

  @override
  void dispose() {
    _removeEntry();
    _buttonFocus.dispose();
    super.dispose();
  }

  void _removeEntry() {
    _entry?.remove();
    _entry = null;
  }

  void _close({bool refocus = false}) {
    if (!_open) return;
    setState(() => _open = false);
    _removeEntry();
    if (refocus) _buttonFocus.requestFocus();
  }

  void _toggle() {
    if (_open) {
      _close();
    } else {
      _openMenu();
    }
  }

  void _openMenu() {
    if (_open) return;
    final box = _buttonKey.currentContext?.findRenderObject() as RenderBox?;
    final overlay = Overlay.of(context);
    if (box == null) return;
    final button = placeInLayer(context, box) & box.size;
    final buttonWidth = box.size.width;

    double maxOption = 0;
    for (final option in widget.options) {
      final painter = TextPainter(
        text: TextSpan(text: tr(option), style: gs(14, weight: 450)),
        textDirection: TextDirection.ltr,
        maxLines: 1,
      )..layout();
      var width = painter.width + 24;
      if (option == widget.value) width += 12 + 18;
      if (width > maxOption) maxOption = width;
    }
    final menuWidth =
        (buttonWidth > maxOption + 12 ? buttonWidth : maxOption + 12)
            .clamp(0.0, 280.0);

    final focused = _buttonFocus.hasFocus;
    setState(() => _open = true);
    _entry = OverlayEntry(
      builder: (context) {
        return Stack(
          children: [
            CustomSingleChildLayout(
              delegate: _MenuPlace(button, menuWidth),
              child: TapRegion(
                groupId: _tapGroup,
                onTapOutside: (_) => _close(),
                child: SelectMenu(
                  options: widget.options,
                  value: widget.value,
                  focused: focused,
                  onChoose: (option) {
                    widget.onChange(option);
                    _close(refocus: focused);
                  },
                  onDismiss: () => _close(refocus: focused),
                ),
              ),
            ),
          ],
        );
      },
    );
    overlay.insert(_entry!);
  }

  @override
  Widget build(BuildContext context) {
    final bg = _hovered
        ? mix(C.onSecondaryContainer, 0.08, C.secondaryContainer)
        : C.secondaryContainer;
    return SizedBox(
      key: _buttonKey,
      width: widget.width,
      child: TapRegion(
        groupId: _tapGroup,
        onTapOutside: (_) {
          if (_open) _close();
        },
        child: Pressable(
          onTap: _toggle,
          focusNode: _buttonFocus,
          focusRadius: S.full,
          focusOutlineWidth: 2,
          focusOutlineOffset: 2,
          semanticLabel: widget.value,
          builder: (context, state) {
            return MouseRegion(
              cursor: SystemMouseCursors.click,
              onEnter: (_) => setState(() => _hovered = true),
              onExit: (_) => setState(() => _hovered = false),
              child: CssBox(
                'select',
                duration: const Duration(milliseconds: 180),
                curve: M.emphasized,
                constraints: const BoxConstraints(minHeight: 40),
                padding: const EdgeInsets.only(left: 16, right: 10),
                decoration: BoxDecoration(
                  color: bg,
                  borderRadius: BorderRadius.circular(S.full),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: CssText(
                        widget.value,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: gs(14,
                            weight: 500, color: C.onSecondaryContainer),
                      ),
                    ),
                    const SizedBox(width: 8),
                    TweenAnimationBuilder<double>(
                      tween: Tween(end: _open ? 1 : 0),
                      duration: const Duration(milliseconds: 220),
                      curve: M.emphasized,
                      builder: (context, t, child) => Transform.rotate(
                        angle: t * 3.141592653589793,
                        child: child,
                      ),
                      child: SymbolIcon('keyboard_arrow_down',
                          size: 20, color: C.primary),
                    ),
                  ],
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

class _OpenChoiceIntent extends Intent {
  const _OpenChoiceIntent();
}

class _DismissChoiceIntent extends Intent {
  const _DismissChoiceIntent();
}

/// Below the button, or above it where there is more room.
class _MenuPlace extends SingleChildLayoutDelegate {
  const _MenuPlace(this.button, this.width);

  final Rect button;
  final double width;

  static const _gap = 6.0;
  static const _edge = 8.0;
  static const _most = 420.0;

  double _below(Size size) => size.height - _edge - button.bottom - _gap;
  double _above() => button.top - _gap - _edge;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) =>
      BoxConstraints(
        minWidth: width,
        maxWidth: width,
        maxHeight: math.max(_below(constraints.biggest), _above()).clamp(
              0,
              _most,
            ),
      );

  @override
  Offset getPositionForChild(Size size, Size childSize) => Offset(
        (button.right - width)
            .clamp(_edge, math.max(_edge, size.width - width - _edge)),
        childSize.height <= _below(size)
            ? button.bottom + _gap
            : button.top - _gap - childSize.height,
      );

  @override
  bool shouldRelayout(_MenuPlace old) =>
      old.button != button || old.width != width;
}

class SelectMenu extends StatefulWidget {
  const SelectMenu({
    super.key,
    required this.options,
    required this.value,
    required this.focused,
    required this.onChoose,
    required this.onDismiss,
  });

  final List<String> options;
  final String value;
  final bool focused;
  final ValueChanged<String> onChoose;
  final VoidCallback onDismiss;

  @override
  State<SelectMenu> createState() => SelectMenuState();
}

class SelectMenuState extends State<SelectMenu>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 160),
  );
  String? _hovered;
  final _chosen = GlobalKey();

  @override
  void initState() {
    super.initState();
    _controller.forward();
    // A long list starts where the choice is.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final chosen = _chosen.currentContext;
      if (chosen != null) {
        unawaited(Scrollable.ensureVisible(chosen, alignment: .5));
      }
    });
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void dismiss() => widget.onDismiss();

  @override
  Widget build(BuildContext context) {
    return FocusScope(
      onKeyEvent: (node, event) {
        if (event is KeyDownEvent &&
            event.logicalKey == LogicalKeyboardKey.escape) {
          widget.onDismiss();
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: AnimatedBuilder(
        animation: _controller,
        builder: (context, child) {
          final t = M.emphasized.transform(_controller.value);
          return Opacity(
            opacity: t,
            child: Transform.translate(
              offset: Offset(0, -6 * (1 - t)),
              child: Transform.scale(
                scale: 0.96 + 0.04 * t,
                alignment: Alignment.topRight,
                child: child,
              ),
            ),
          );
        },
        child: CssBox(
          'menu',
          padding: const EdgeInsets.all(6),
          decoration: BoxDecoration(
            color: C.surfaceContainerHighest,
            borderRadius: BorderRadius.circular(S.l),
          ),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final option in widget.options)
                  if (option == widget.value)
                    KeyedSubtree(key: _chosen, child: _menuOption(option))
                  else
                    _menuOption(option),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _menuOption(String option) {
    final selected = option == widget.value;
    final hovered = _hovered == option;
    final bg = selected
        ? (hovered
            ? mix(C.onSecondaryContainer, 0.08, C.secondaryContainer)
            : C.secondaryContainer)
        : (hovered ? fade(C.onSurface, 0.08) : Colors.transparent);
    final fg = selected ? C.onSecondaryContainer : C.onSurface;
    return Pressable(
      focusable: widget.focused,
      autofocus: widget.focused && selected,
      focusRadius: S.s,
      focusInside: true,
      onTap: () => widget.onChoose(option),
      cursor: SystemMouseCursors.click,
      builder: (context, state) {
        return MouseRegion(
          onEnter: (_) => setState(() => _hovered = option),
          onExit: (_) => setState(() {
            if (_hovered == option) _hovered = null;
          }),
          child: CssBox(
            'menu-item',
            duration: const Duration(milliseconds: 120),
            curve: Curves.linear,
            constraints: const BoxConstraints(minHeight: 44),
            padding: const EdgeInsets.symmetric(horizontal: 12),
            decoration: BoxDecoration(
              color: bg,
              borderRadius: BorderRadius.circular(S.s),
            ),
            child: Row(
              children: [
                Expanded(
                  child: CssText(
                    option,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: gs(14, weight: 450, color: fg),
                  ),
                ),
                if (selected) ...[
                  const SizedBox(width: 12),
                  SymbolIcon('check', size: 18, color: C.primary),
                ],
              ],
            ),
          ),
        );
      },
    );
  }
}

