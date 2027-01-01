import 'package:material_ui/material_ui.dart';

import '../couch_mode/scale.dart';
import '../pages/dialogs/picker_dialog.dart';
import '../tokens.dart';
import 'icons.dart';
import '../css.dart';

/// Where [point] of [box] is among what lies over the pages, such as menus. The
/// window has other numbers when everything is drawn larger.
Offset placeInLayer(BuildContext context, RenderBox box, [Offset? point]) =>
    box.localToGlobal(
      point ?? Offset.zero,
      ancestor: Overlay.of(context).context.findRenderObject(),
    );

/// A menu at [at], with the icon, name and action of each entry.
Future<void> showPopMenu(
  BuildContext context,
  Offset at,
  List<(String, String, VoidCallback)> entries, {
  String title = '',
}) async {
  if (couchMode.value) {
    final picked = await showDialog<VoidCallback>(
      context: context,
      barrierColor: fade(C.scrim, .7),
      builder: (context) => PickerDialog(
        title: title.isEmpty ? 'Options' : title,
        description: '',
        close: 'Close',
        children: [
          for (final (at, (icon, label, action)) in entries.indexed)
            PickerOption(
              label: label,
              leading: SymbolIcon(icon, size: 24, color: C.onSurfaceVariant),
              autofocus: at == 0,
              onTap: () => Navigator.pop(context, action),
            ),
        ],
      ),
    );
    picked?.call();
    return;
  }
  final overlay = Overlay.of(context).context.findRenderObject()! as RenderBox;
  final point = overlay.globalToLocal(at);
  final picked = await showMenu<VoidCallback>(
    context: context,
    position:
        RelativeRect.fromRect(point & Size.zero, Offset.zero & overlay.size),
    color: C.surfaceContainerHighest,
    surfaceTintColor: Colors.transparent,
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(S.l)),
    items: [
      for (final (icon, label, action) in entries)
        PopupMenuItem(
          value: action,
          height: 40,
          child: Row(
            children: [
              SymbolIcon(icon, size: 20, color: C.onSurfaceVariant),
              const SizedBox(width: 12),
              Flexible(
                child: CssText(label, style: gs(14, color: C.onSurface)),
              ),
            ],
          ),
        ),
    ],
  );
  picked?.call();
}
