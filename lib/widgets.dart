import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'art_cache.dart';
import 'game_library.dart';
import 'tokens.dart';

const _symbolIcons = <String, IconData>{
  'add': Icons.add_rounded,
  'arrow_back': Icons.arrow_back_rounded,
  'arrow_forward': Icons.arrow_forward_rounded,
  'check': Icons.check_rounded,
  'close': Icons.close_rounded,
  'download': Icons.download_rounded,
  'emoji_events': Icons.emoji_events_rounded,
  'error': Icons.error_rounded,
  'favorite': Icons.favorite_rounded,
  'folder_open': Icons.folder_open_rounded,
  'home': Icons.home_rounded,
  'image': Icons.image_rounded,
  'keyboard_arrow_down': Icons.keyboard_arrow_down_rounded,
  'widgets': Icons.widgets_rounded,
  'lock': Icons.lock_rounded,
  'more_horiz': Icons.more_horiz_rounded,
  'notifications': Icons.notifications_rounded,
  'person': Icons.person_rounded,
  'play_arrow': Icons.play_arrow_rounded,
  'search': Icons.search_rounded,
  'settings': Icons.settings_rounded,
  'storefront': Icons.storefront_rounded,
  'upload': Icons.upload_rounded,
  'volume_off': Icons.volume_off_rounded,
  'volume_up': Icons.volume_up_rounded,
};

class StoreIcon extends StatelessWidget {
  const StoreIcon(this.store, {super.key, required this.size});

  final String store;
  final double size;

  @override
  Widget build(BuildContext context) => Image.asset(
        'assets/stores/${store.toLowerCase()}.webp',
        width: size, height: size,
        semanticLabel: store == 'Epic' ? 'Epic Games' : store,
      );
}

class SymbolIcon extends StatelessWidget {
  const SymbolIcon(this.name, {super.key, this.size = 22, this.color});

  final String name;
  final double size;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final tint = color ?? IconTheme.of(context).color ?? C.onSurface;
    return Icon(
      _symbolIcons[name] ?? Icons.help_outline_rounded,
      size: size,
      color: tint,
    );
  }
}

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
    this.focusRadius = S.full,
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
  final double focusRadius;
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

    if (_focused && focusEnabled) {
      child = CustomPaint(
        foregroundPainter: _FocusRingPainter(
          width: widget.focusOutlineWidth,
          offset: widget.focusOutlineOffset,
          radius: widget.focusRadius,
          inside: widget.focusInside,
        ),
        child: child,
      );
    }

    if (widget.semanticLabel != null) {
      child = Semantics(
        button: widget.semanticButton,
        label: widget.semanticLabel,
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

class _FocusRingPainter extends CustomPainter {
  const _FocusRingPainter({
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
  bool shouldRepaint(covariant _FocusRingPainter oldDelegate) =>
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

enum MDButtonKind { filled, tonal, outlined, text }

class MDButton extends StatelessWidget {
  const MDButton({
    super.key,
    required this.label,
    this.kind = MDButtonKind.filled,
    this.onTap,
    this.enabled = true,
    this.icon,
    this.trailing = false,
    this.height = 40,
    this.textSize = 14,
    this.textWeight = 600,
    this.iconSize = 22,
    this.leadingSpace = 24,
    this.trailingSpace = 24,
    this.withLeadingIconLeadingSpace = 20,
    this.withTrailingIconTrailingSpace = 18,
    this.borderRadius = S.full,
  });

  final String label;
  final MDButtonKind kind;
  final VoidCallback? onTap;
  final bool enabled;
  final String? icon;
  final bool trailing;
  final double height;
  final double textSize;
  final double textWeight;
  final double iconSize;
  final double leadingSpace;
  final double trailingSpace;
  final double withLeadingIconLeadingSpace;
  final double withTrailingIconTrailingSpace;
  final double borderRadius;

  @override
  Widget build(BuildContext context) {
    final hasIcon = icon != null;
    final isLeading = hasIcon && !trailing;
    final isTrailing = hasIcon && trailing;

    late Color bg;
    late Color fg;
    Color? borderColor;
    var opacity = 1.0;

    switch (kind) {
      case MDButtonKind.filled:
        if (enabled) {
          bg = C.primary;
          fg = C.onPrimary;
        } else {
          bg = C.surfaceContainerHighest;
          fg = C.onSurfaceVariant;
          opacity = 0.6;
        }
      case MDButtonKind.tonal:
        if (enabled) {
          bg = C.secondaryContainer;
          fg = C.onSecondaryContainer;
        } else {
          bg = fade(C.onSurface, 0.12);
          fg = fade(C.onSurface, 0.38);
        }
      case MDButtonKind.outlined:
        bg = Colors.transparent;
        if (enabled) {
          fg = C.primary;
          borderColor = C.outline;
        } else {
          fg = fade(C.onSurface, 0.38);
          borderColor = fade(C.onSurface, 0.12);
        }
      case MDButtonKind.text:
        bg = Colors.transparent;
        fg = enabled ? C.primary : fade(C.onSurface, 0.38);
    }

    final labelText = Text(
      label,
      style: gs(textSize, weight: textWeight, lineHeight: 20 / textSize),
    );

    final content = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (isLeading)
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: SymbolIcon(icon!, size: iconSize),
          ),
        labelText,
        if (isTrailing)
          Padding(
            padding: const EdgeInsets.only(left: 8),
            child: SymbolIcon(icon!, size: iconSize),
          ),
      ],
    );

    return Pressable(
      onTap: enabled ? onTap : null,
      enabled: enabled,
      cursor: enabled && onTap != null
          ? SystemMouseCursors.click
          : MouseCursor.defer,
      focusRadius: borderRadius,
      builder: (context, state) {
        return Opacity(
          opacity: opacity,
          child: Container(
            height: height,
            padding: EdgeInsets.only(
              left: isLeading ? withLeadingIconLeadingSpace : leadingSpace,
              right: isTrailing ? withTrailingIconTrailingSpace : trailingSpace,
            ),
            decoration: BoxDecoration(
              color: bg,
              borderRadius: BorderRadius.circular(borderRadius),
              border: borderColor == null
                  ? null
                  : Border.all(color: borderColor, width: 1),
            ),
            child: Align(
              widthFactor: 1,
              child: TweenColor(
                color: fg,
                duration: Duration.zero,
                child: content,
              ),
            ),
          ),
        );
      },
    );
  }
}

enum CssButtonKind { filled, tonal, outlineLight, text }

class CssButton extends StatelessWidget {
  const CssButton({
    super.key,
    required this.label,
    this.kind = CssButtonKind.filled,
    this.onTap,
    this.enabled = true,
    this.icon,
    this.iconSize = 22,
    this.textSize = 14,
    this.height = 40,
    this.horizontalPadding,
    this.borderRadius = S.full,
    this.focusable,
  });

  final String label;
  final CssButtonKind kind;
  final VoidCallback? onTap;
  final bool enabled;
  final String? icon;
  final double iconSize;
  final double textSize;
  final double height;
  final double? horizontalPadding;
  final double borderRadius;
  final bool? focusable;

  @override
  Widget build(BuildContext context) {
    final pad = horizontalPadding ?? (kind == CssButtonKind.text ? 16.0 : 24.0);
    return Pressable(
      onTap: enabled ? onTap : null,
      enabled: enabled,
      focusable: focusable,
      cursor: enabled && onTap != null
          ? SystemMouseCursors.click
          : MouseCursor.defer,
      focusRadius: borderRadius,
      builder: (context, state) {
        Color bg;
        Color fg;
        Color? border;
        switch (kind) {
          case CssButtonKind.filled:
            fg = C.onPrimary;
            bg = state.pressed
                ? mix(C.onPrimary, 0.12, C.primary)
                : state.hovered
                    ? mix(C.onPrimary, 0.08, C.primary)
                    : C.primary;
          case CssButtonKind.tonal:
            if (!enabled) {
              bg = C.surfaceContainerHighest;
              fg = C.onSurfaceVariant;
            } else {
              fg = C.onSecondaryContainer;
              bg = state.pressed
                  ? mix(C.onSecondaryContainer, 0.12, C.secondaryContainer)
                  : state.hovered
                      ? mix(C.onSecondaryContainer, 0.08, C.secondaryContainer)
                      : C.secondaryContainer;
            }
          case CssButtonKind.outlineLight:
            fg = C.onPrimaryContainer;
            border = fade(C.onPrimaryContainer, 0.45);
            bg = state.pressed
                ? fade(C.onPrimaryContainer, 0.12)
                : state.hovered
                    ? fade(C.onPrimaryContainer, 0.08)
                    : Colors.transparent;
          case CssButtonKind.text:
            fg = C.primary;
            bg = state.pressed
                ? fade(C.primary, 0.12)
                : state.hovered
                    ? fade(C.primary, 0.08)
                    : Colors.transparent;
        }
        final cursor = enabled ? SystemMouseCursors.click : MouseCursor.defer;
        return MouseRegion(
          cursor: cursor,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 160),
            curve: M.emphasized,
            constraints: BoxConstraints(minHeight: height),
            padding: EdgeInsets.symmetric(horizontal: pad),
            decoration: BoxDecoration(
              color: bg,
              borderRadius: BorderRadius.circular(borderRadius),
              border: border == null ? null : Border.all(color: border, width: 1),
            ),
            child: TweenColor(
              color: fg,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  if (icon != null)
                    Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: SymbolIcon(icon!, size: iconSize),
                    ),
                  Text(
                    label,
                    style: gs(textSize,
                        weight: 600, lineHeight: 20 / textSize),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

class ChipButton extends StatelessWidget {
  const ChipButton({
    super.key,
    required this.label,
    required this.selected,
    this.onTap,
    this.enabled = true,
  });

  final String label;
  final bool selected;
  final VoidCallback? onTap;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    return Pressable(
      onTap: enabled ? onTap : null,
      enabled: enabled,
      builder: (context, state) {
        Color bg;
        Color fg;
        Color? border;
        if (selected) {
          fg = C.onSecondaryContainer;
          bg = state.pressed
              ? mix(C.onSecondaryContainer, 0.12, C.secondaryContainer)
              : state.hovered
                  ? mix(C.onSecondaryContainer, 0.08, C.secondaryContainer)
                  : C.secondaryContainer;
        } else {
          fg = state.hovered ? C.onSurface : C.onSurfaceVariant;
          bg = state.pressed
              ? fade(C.onSurface, 0.12)
              : state.hovered
                  ? fade(C.onSurface, 0.08)
                  : Colors.transparent;
          border = C.outlineVariant;
        }
        return AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          curve: M.emphasized,
          constraints: const BoxConstraints(minHeight: 36),
          padding: const EdgeInsets.symmetric(horizontal: 16),
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(S.full),
            border: border == null ? null : Border.all(color: border, width: 1),
          ),
          child: Align(
            widthFactor: 1,
            child: TweenColor(
              color: fg,
              child: Text(label, style: gs(14, weight: 500)),
            ),
          ),
        );
      },
    );
  }
}

class MdSwitch extends StatefulWidget {
  const MdSwitch({
    super.key,
    required this.selected,
    required this.onChanged,
    this.semanticLabel,
  });

  final bool selected;
  final ValueChanged<bool> onChanged;
  final String? semanticLabel;

  @override
  State<MdSwitch> createState() => _MdSwitchState();
}

class _MdSwitchState extends State<MdSwitch> {
  bool _hovered = false;
  bool _pressed = false;
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final selected = widget.selected;
    final handleColor = selected
        ? (_hovered || _focused || _pressed ? C.primaryContainer : C.onPrimary)
        : C.outline;
    final outlineColor =
        _hovered || _focused || _pressed ? C.onSurfaceVariant : C.outline;

    Widget track = TweenAnimationBuilder<double>(
      tween: Tween<double>(end: selected ? 1 : 0),
      duration: const Duration(milliseconds: 300),
      curve: M.switchHandle,
      builder: (context, t, _) {
        return TweenAnimationBuilder<double>(
          tween: Tween<double>(end: selected ? 24 : 16),
          duration: const Duration(milliseconds: 250),
          curve: M.emphasized,
          builder: (context, sizeTarget, _) {
            return TweenAnimationBuilder<double>(
              tween: Tween<double>(end: _pressed ? 28 : sizeTarget),
              duration: Duration(milliseconds: _pressed ? 100 : 0),
              curve: _pressed ? Curves.linear : M.emphasized,
              builder: (context, handleSize, _) {
                final centerX = 16 + 20 * t;
                final bg = selected
                    ? C.primary
                    : C.surfaceContainerHighest;
                return SizedBox(
                  width: 52,
                  height: 32,
                  child: Stack(
                    clipBehavior: Clip.none,
                    children: [
                      Positioned.fill(
                        child: AnimatedContainer(
                          duration: const Duration(milliseconds: 67),
                          decoration: BoxDecoration(
                            color: bg,
                            borderRadius: BorderRadius.circular(S.full),
                            border: selected
                                ? null
                                : Border.all(color: outlineColor, width: 2),
                          ),
                        ),
                      ),
                      Positioned(
                        left: centerX - handleSize / 2,
                        top: 16 - handleSize / 2,
                        width: handleSize,
                        height: handleSize,
                        child: AnimatedContainer(
                          duration: const Duration(milliseconds: 67),
                          decoration: BoxDecoration(
                            color: handleColor,
                            borderRadius: BorderRadius.circular(S.full),
                          ),
                          child: selected
                              ? Center(
                                  child: SymbolIcon(
                                    'check',
                                    size: 16,
                                    color: C.onPrimaryContainer,
                                  ),
                                )
                              : null,
                        ),
                      ),
                    ],
                  ),
                );
              },
            );
          },
        );
      },
    );

    if (_focused) {
      track = CustomPaint(
        foregroundPainter: const _FocusRingPainter(
          width: 3,
          offset: 2,
          radius: S.full,
          inside: false,
        ),
        child: track,
      );
    }

    return Semantics(
      toggled: selected,
      label: widget.semanticLabel,
      child: FocusableActionDetector(
        mouseCursor: SystemMouseCursors.click,
        onShowHoverHighlight: (v) => setState(() => _hovered = v),
        onShowFocusHighlight: (v) => setState(() => _focused = v),
        actions: <Type, Action<Intent>>{
          ActivateIntent: CallbackAction<ActivateIntent>(
            onInvoke: (_) {
              widget.onChanged(!selected);
              return null;
            },
          ),
          ButtonActivateIntent: CallbackAction<ButtonActivateIntent>(
            onInvoke: (_) {
              widget.onChanged(!selected);
              return null;
            },
          ),
        },
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapDown: (_) => setState(() => _pressed = true),
          onTapUp: (_) => setState(() => _pressed = false),
          onTapCancel: () => setState(() => _pressed = false),
          onTap: () => widget.onChanged(!selected),
          child: SizedBox(
            width: 52,
            height: 32,
            child: track,
          ),
        ),
      ),
    );
  }
}

class SettingRow extends StatefulWidget {
  const SettingRow({
    super.key,
    required this.child,
    this.onTap,
    this.padding = const EdgeInsets.fromLTRB(20, 8, 12, 8),
    this.minHeight = 56,
    this.gap = 16,
    this.cursor = MouseCursor.defer,
  });

  final Widget child;
  final VoidCallback? onTap;
  final EdgeInsets padding;
  final double minHeight;
  final double gap;
  final MouseCursor cursor;

  @override
  State<SettingRow> createState() => _SettingRowState();
}

class _SettingRowState extends State<SettingRow> {
  bool _hovered = false;
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final clickable = widget.onTap != null;
    final bg = clickable
        ? (_pressed
            ? mix(C.onSurface, 0.12, C.surfaceContainerHigh)
            : _hovered
                ? mix(C.onSurface, 0.08, C.surfaceContainerHigh)
                : C.surfaceContainerHigh)
        : C.surfaceContainerHigh;
    return MouseRegion(
      cursor: widget.cursor,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() {
        _hovered = false;
        _pressed = false;
      }),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: clickable ? (_) => setState(() => _pressed = true) : null,
        onTapUp: clickable ? (_) => setState(() => _pressed = false) : null,
        onTapCancel: clickable ? () => setState(() => _pressed = false) : null,
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 200),
          curve: M.emphasized,
          constraints: BoxConstraints(minHeight: widget.minHeight),
          padding: widget.padding,
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(S.l),
          ),
          child: widget.child,
        ),
      ),
    );
  }
}

class ToggleRow extends StatelessWidget {
  const ToggleRow({
    super.key,
    required this.label,
    required this.checked,
    required this.onChanged,
    this.title,
    this.detail,
    this.settingsStyle = false,
  });

  final String label;
  final bool checked;
  final ValueChanged<bool> onChanged;
  final String? title;
  final String? detail;
  final bool settingsStyle;

  @override
  Widget build(BuildContext context) {
    final text = settingsStyle
        ? Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                title ?? label,
                style: gs(16, weight: 500, lineHeight: 22 / 16),
              ),
              const SizedBox(height: 2),
              Text(
                detail ?? '',
                style: gs(14,
                    lineHeight: 20 / 14, color: C.onSurfaceVariant),
              ),
            ],
          )
        : Text(label, style: gs(16, lineHeight: 1.2));

    return SettingRow(
      onTap: () => onChanged(!checked),
      cursor: SystemMouseCursors.click,
      padding: settingsStyle
          ? const EdgeInsets.fromLTRB(20, 12, 12, 12)
          : const EdgeInsets.fromLTRB(20, 8, 12, 8),
      child: Row(
        children: [
          Expanded(child: text),
          const SizedBox(width: 16),
          MdSwitch(
            selected: checked,
            onChanged: onChanged,
            semanticLabel: title ?? label,
          ),
        ],
      ),
    );
  }
}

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
                  ArtImage(
                    url: src,
                    fit: BoxFit.cover,
                    onFailed: () {
                      if (mounted) setState(() => _failed = true);
                    },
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
