import 'package:material_ui/material_ui.dart';

import '../../css.dart';
import '../../tokens.dart';
import '../../widgets.dart';
import '../reader.dart' show InsideScope;

/// A dialog of a fixed size with a title, for lists that scroll in it.
class SheetDialog extends StatelessWidget {
  const SheetDialog({
    super.key,
    required this.title,
    required this.children,
    this.width = 640,
    this.actions = const [],
  });

  final String title;
  final double width;
  final List<Widget> children;

  /// Next to "Close".
  final List<Widget> actions;

  Widget _title() => CssText(
        title,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: gs(24, weight: 700, color: C.onSurface),
      );

  @override
  Widget build(BuildContext context) {
    if (!InsideScope.has(context)) return _dialog(context);
    return Padding(
      padding: EdgeInsets.only(
        top: 8,
        bottom: InsideScope.bottomOf(context),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            spacing: 8,
            children: [Expanded(child: _title()), ...actions],
          ),
          const SizedBox(height: 16),
          ...children,
        ],
      ),
    );
  }

  Widget _dialog(BuildContext context) => PopDialog(
        backgroundColor: C.surfaceContainer,
        elevation: 0,
        shadowColor: Colors.transparent,
        surfaceTintColor: Colors.transparent,
        shape:
            RoundedRectangleBorder(borderRadius: BorderRadius.circular(S.xl)),
        insetPadding: const EdgeInsets.all(24),
        child: SizedBox(
          width: width,
          height: 560,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(24, 20, 24, 18),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _title(),
                const SizedBox(height: 12),
                ...children,
                const SizedBox(height: 12),
                Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  spacing: 8,
                  children: [
                    CssButton(
                      label: 'Close',
                      kind: CssButtonKind.text,
                      onTap: () => Navigator.of(context).pop(),
                    ),
                    ...actions,
                  ],
                ),
              ],
            ),
          ),
        ),
      );
}
