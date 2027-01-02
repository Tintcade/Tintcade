import 'package:material_ui/material_ui.dart';

class FieldArea extends StatelessWidget {
  const FieldArea({super.key, required this.focusNode, required this.child});

  final FocusNode focusNode;
  final Widget child;

  @override
  Widget build(BuildContext context) => MouseRegion(
        cursor: SystemMouseCursors.text,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          excludeFromSemantics: true,
          onTap: focusNode.requestFocus,
          child: child,
        ),
      );
}
