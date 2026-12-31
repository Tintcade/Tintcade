import 'package:material_ui/material_ui.dart';

import '../css.dart';
import '../tokens.dart';
import 'icons.dart';
import 'pressable.dart';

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
                        child: CssBox(
                          'switch',
                          checked: selected,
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
                        child: CssBox(
                          'switch-handle',
                          checked: selected,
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
        foregroundPainter: FocusRingPainter(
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
      label: switch (widget.semanticLabel) {
        final label? => tr(label),
        null => null,
      },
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

