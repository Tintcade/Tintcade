import 'package:material_ui/material_ui.dart';

import '../../tokens.dart';
import '../../widgets.dart';

class PickerDialog extends StatelessWidget {
  const PickerDialog({
    super.key,
    required this.title,
    required this.description,
    required this.children,
  });

  final String title;
  final String description;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return PopDialog(
      backgroundColor: C.surfaceContainer,
      elevation: 0,
      shadowColor: Colors.transparent,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(S.xl)),
      insetPadding: const EdgeInsets.all(24),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 440),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(24, 20, 24, 18),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: gs(24, weight: 700, color: C.onSurface),
              ),
              const SizedBox(height: 8),
              Text(
                description,
                style: gs(14, lineHeight: 20 / 14, color: C.onSurfaceVariant),
              ),
              const SizedBox(height: 16),
              ...children,
              const SizedBox(height: 8),
              Align(
                alignment: Alignment.centerRight,
                child: CssButton(
                  label: 'Cancel',
                  kind: CssButtonKind.text,
                  onTap: () => Navigator.of(context).pop(),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class PickerOption extends StatelessWidget {
  const PickerOption({
    super.key,
    required this.label,
    required this.leading,
    required this.onTap,
    this.selected = false,
    this.trailing,
  });

  final String label;
  final Widget leading;
  final VoidCallback onTap;
  final bool selected;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Pressable(
        onTap: onTap,
        focusRadius: S.l,
        semanticLabel: label,
        builder: (context, state) {
          final bg = selected
              ? C.secondaryContainer
              : state.pressed
              ? mix(C.onSurface, 0.12, C.surfaceContainerHigh)
              : state.hovered
              ? mix(C.onSurface, 0.08, C.surfaceContainerHigh)
              : C.surfaceContainerHigh;
          final fg = selected ? C.onSecondaryContainer : C.onSurface;
          return Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            decoration: BoxDecoration(
              color: bg,
              borderRadius: BorderRadius.circular(S.l),
            ),
            child: Row(
              children: [
                Container(
                  width: 40,
                  height: 40,
                  clipBehavior: Clip.antiAlias,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: C.surfaceContainerHighest,
                    borderRadius: BorderRadius.circular(S.m),
                  ),
                  child: leading,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    label,
                    overflow: TextOverflow.ellipsis,
                    style: gs(16, weight: 600, lineHeight: 22 / 16, color: fg),
                  ),
                ),
                if (trailing != null) ...[const SizedBox(width: 8), trailing!],
              ],
            ),
          );
        },
      ),
    );
  }
}
