import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../tokens.dart';
import 'icons.dart';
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
    final offset = box.localToGlobal(Offset.zero);
    final buttonWidth = box.size.width;

    double maxOption = 0;
    for (final option in widget.options) {
      final painter = TextPainter(
        text: TextSpan(text: option, style: gs(14, weight: 450)),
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

    setState(() => _open = true);
    _entry = OverlayEntry(
      builder: (context) {
        return Stack(
          children: [
            Positioned(
              left: offset.dx + buttonWidth - menuWidth,
              top: offset.dy + box.size.height + 6,
              width: menuWidth,
              child: TapRegion(
                groupId: _tapGroup,
                onTapOutside: (_) => _close(),
                child: _SelectMenu(
                  options: widget.options,
                  value: widget.value,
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
          Expanded(child: Text(widget.label, style: gs(16, lineHeight: 1.2))),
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
                  const SingleActivator(LogicalKeyboardKey.arrowDown):
                      _OpenChoiceIntent(),
                  const SingleActivator(LogicalKeyboardKey.arrowUp):
                      _OpenChoiceIntent(),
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
                      child: AnimatedContainer(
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
                              child: Text(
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
                              child: const SymbolIcon('keyboard_arrow_down',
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
  final Object _tapGroup = Object();
  OverlayEntry? _entry;
  bool _open = false;
  bool _hovered = false;

  @override
  void dispose() {
    _removeEntry();
    super.dispose();
  }

  void _removeEntry() {
    _entry?.remove();
    _entry = null;
  }

  void _close() {
    if (!_open) return;
    setState(() => _open = false);
    _removeEntry();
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
    final offset = box.localToGlobal(Offset.zero);
    final buttonWidth = box.size.width;

    double maxOption = 0;
    for (final option in widget.options) {
      final painter = TextPainter(
        text: TextSpan(text: option, style: gs(14, weight: 450)),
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
    final screenWidth = MediaQuery.sizeOf(context).width;
    final maxLeft = screenWidth - menuWidth - 8;
    final left = (offset.dx + buttonWidth - menuWidth)
        .clamp(8.0, maxLeft < 8.0 ? 8.0 : maxLeft);

    setState(() => _open = true);
    _entry = OverlayEntry(
      builder: (context) {
        return Stack(
          children: [
            Positioned(
              left: left,
              top: offset.dy + box.size.height + 6,
              width: menuWidth,
              child: TapRegion(
                groupId: _tapGroup,
                onTapOutside: (_) => _close(),
                child: _SelectMenu(
                  options: widget.options,
                  value: widget.value,
                  onChoose: (option) {
                    widget.onChange(option);
                    _close();
                  },
                  onDismiss: _close,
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
          focusRadius: S.full,
          focusOutlineWidth: 2,
          focusOutlineOffset: 2,
          semanticLabel: widget.value,
          builder: (context, state) {
            return MouseRegion(
              cursor: SystemMouseCursors.click,
              onEnter: (_) => setState(() => _hovered = true),
              onExit: (_) => setState(() => _hovered = false),
              child: AnimatedContainer(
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
                      child: Text(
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
                      child: const SymbolIcon('keyboard_arrow_down',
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

class _SelectMenu extends StatefulWidget {
  const _SelectMenu({
    required this.options,
    required this.value,
    required this.onChoose,
    required this.onDismiss,
  });

  final List<String> options;
  final String value;
  final ValueChanged<String> onChoose;
  final VoidCallback onDismiss;

  @override
  State<_SelectMenu> createState() => _SelectMenuState();
}

class _SelectMenuState extends State<_SelectMenu>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 160),
  );
  String? _hovered;

  @override
  void initState() {
    super.initState();
    _controller.forward();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Focus(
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
        child: Container(
          padding: const EdgeInsets.all(6),
          decoration: BoxDecoration(
            color: C.surfaceContainerHighest,
            borderRadius: BorderRadius.circular(S.l),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final option in widget.options)
                _menuOption(option),
            ],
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
      focusable: false,
      onTap: () => widget.onChoose(option),
      cursor: SystemMouseCursors.click,
      builder: (context, state) {
        return MouseRegion(
          onEnter: (_) => setState(() => _hovered = option),
          onExit: (_) => setState(() {
            if (_hovered == option) _hovered = null;
          }),
          child: AnimatedContainer(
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
                  child: Text(
                    option,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: gs(14, weight: 450, color: fg),
                  ),
                ),
                if (selected) ...[
                  const SizedBox(width: 12),
                  const SymbolIcon('check', size: 18, color: C.primary),
                ],
              ],
            ),
          ),
        );
      },
    );
  }
}

