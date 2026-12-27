import 'package:material_ui/material_ui.dart';

import '../widgets.dart';

class Toggle extends StatelessWidget {
  const Toggle({
    super.key,
    required this.label,
    required this.checked,
    required this.onChange,
  });

  final String label;
  final bool checked;
  final ValueChanged<bool> onChange;

  @override
  Widget build(BuildContext context) {
    return ToggleRow(label: label, checked: checked, onChanged: onChange);
  }
}
