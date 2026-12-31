import 'package:material_ui/material_ui.dart';

import '../css.dart';
import '../tokens.dart';
import '../widgets.dart';

class StepDot extends StatelessWidget {
  const StepDot({
    super.key,
    required this.current,
    required this.enabled,
    required this.label,
    required this.onTap,
  });

  final bool current;
  final bool enabled;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Pressable(
      onTap: enabled ? onTap : null,
      enabled: enabled,
      focusInside: true,
      focusOutlineOffset: -8,
      focusRadius: S.full,
      semanticLabel: label,
      builder: (context, state) {
        final bg = state.hovered && enabled
            ? fade(C.primary, 0.08)
            : Colors.transparent;
        return Opacity(
          opacity: enabled ? 1 : 0.4,
          child: TweenAnimationBuilder<double>(
            tween: Tween(end: current ? 58 : 40),
            duration: const Duration(milliseconds: 300),
            curve: M.emphasized,
            builder: (context, outerWidth, child) {
              return CssBox('step',
                width: outerWidth,
                height: 48,
                decoration: BoxDecoration(
                  color: bg,
                  borderRadius: BorderRadius.circular(S.full),
                ),
                alignment: Alignment.center,
                child: child,
              );
            },
            child: TweenAnimationBuilder<double>(
              tween: Tween(end: current ? 42 : 8),
              duration: const Duration(milliseconds: 300),
              curve: M.emphasized,
              builder: (context, innerWidth, _) {
                return CssBox('step-dot',
                  width: innerWidth,
                  height: 8,
                  decoration: BoxDecoration(
                    color: fade(C.primary, current ? 1 : 0.6),
                    borderRadius: BorderRadius.circular(8),
                  ),
                );
              },
            ),
          ),
        );
      },
    );
  }
}

