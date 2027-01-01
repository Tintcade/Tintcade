import 'package:material_ui/material_ui.dart';

import '../css.dart';
import '../tokens.dart';
import 'pressable.dart';
import 'switch.dart';

class SettingRow extends StatefulWidget {
  const SettingRow({
    super.key,
    required this.child,
    this.onTap,
    this.padding = const EdgeInsets.fromLTRB(20, 8, 12, 8),
    this.minHeight = 56,
    this.gap = 16,
    this.cursor = MouseCursor.defer,
    this.focusable = false,
  });

  final Widget child;
  final VoidCallback? onTap;
  final bool focusable;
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
  bool _focused = false;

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
    final row = MouseRegion(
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
        child: _press(
          CssBox(
            'row',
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
      ),
    );
    if (!widget.focusable || !clickable) return row;
    return FocusableActionDetector(
      onShowFocusHighlight: (value) => setState(() => _focused = value),
      actions: {
        ActivateIntent: CallbackAction<ActivateIntent>(
          onInvoke: (_) => widget.onTap?.call(),
        ),
        ButtonActivateIntent: CallbackAction<ButtonActivateIntent>(
          onInvoke: (_) => widget.onTap?.call(),
        ),
      },
      child: CustomPaint(
        foregroundPainter: _focused
            ? FocusRingPainter(width: 3, offset: 0, radius: S.l, inside: true)
            : null,
        child: row,
      ),
    );
  }

  Widget _press(Widget child) => css.active
      ? CssPress(
          states: {if (_hovered) 'hover', if (_pressed) 'active'},
          child: child,
        )
      : child;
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
              CssText(
                title ?? label,
                style: gs(16, weight: 500, lineHeight: 22 / 16),
              ),
              if (detail case final detail?) ...[
                const SizedBox(height: 2),
                CssText(
                  detail,
                  style: gs(14,
                      lineHeight: 20 / 14, color: C.onSurfaceVariant),
                ),
              ],
            ],
          )
        : CssText(label, style: gs(16, lineHeight: 1.2));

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

