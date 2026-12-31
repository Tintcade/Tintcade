import 'package:material_ui/material_ui.dart';

import '../css.dart';
import '../pages/dialogs/sheet_dialog.dart';
import '../steam.dart';
import '../tokens.dart';
import '../widgets.dart';

/// What every button does in a layout. The ones that can be changed go to
/// [onEdit].
class LayoutView extends StatelessWidget {
  const LayoutView({
    super.key,
    required this.layout,
    required this.about,
    required this.onEdit,
  });

  final ControllerLayout layout;
  final String about;
  final ValueChanged<LayoutButton> onEdit;

  Widget _button(LayoutButton button) => Pressable(
        onTap: button.editable ? () => onEdit(button) : null,
        focusRadius: S.s,
        semanticLabel: 'Change ${button.name}',
        builder: (context, state) => CssBox(
          'layout-button',
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          decoration: BoxDecoration(
            color: button.editable && state.hovered
                ? mix(C.onSurface, 0.08, C.surfaceContainer)
                : Colors.transparent,
            borderRadius: BorderRadius.circular(S.s),
          ),
          child: Row(
            children: [
              Expanded(
                flex: 2,
                child: CssText(
                  button.name,
                  style: gs(14, color: C.onSurfaceVariant),
                ),
              ),
              Expanded(
                flex: 3,
                child: CssText(
                  button.action,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: gs(14, weight: 600, color: C.onSurface),
                ),
              ),
              SizedBox(
                width: 20,
                child: button.editable
                    ? SymbolIcon('edit', size: 16, color: C.onSurfaceVariant)
                    : null,
              ),
            ],
          ),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final sets = layout.sets;
    final rows = <Widget Function()>[
      if (about.isNotEmpty)
        () => Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: CssText(
                about,
                style: gs(14, lineHeight: 20 / 14, color: C.onSurfaceVariant),
              ),
            ),
      for (final set in sets) ...[
        if (sets.length > 1)
          () => Padding(
                padding: const EdgeInsets.fromLTRB(12, 12, 12, 6),
                child: CssText.raw(
                  set.name,
                  style: gs(16, weight: 600, color: C.primary),
                ),
              ),
        for (final button in set.buttons) () => _button(button),
      ],
    ];
    return ListView.builder(
      itemCount: rows.length,
      itemBuilder: (context, index) => rows[index](),
    );
  }
}

/// Asks what a button should do. Pops with a binding.
class BindingDialog extends StatefulWidget {
  const BindingDialog({super.key, required this.button});

  final String button;

  @override
  State<BindingDialog> createState() => _BindingDialogState();
}

class _BindingDialogState extends State<BindingDialog> {
  final _search = TextEditingController();

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final wanted = _search.text.trim().toLowerCase();
    return SheetDialog(
      title: widget.button,
      children: [
        SearchField(
          controller: _search,
          hintText: tr('Search keys and buttons'),
          onChanged: (_) => setState(() {}),
        ),
        Expanded(
          child: ListView(
            children: [
              for (final MapEntry(key: group, value: bindings)
                  in layoutBindings.entries)
                if (bindings
                        .where((item) =>
                            item.label.toLowerCase().contains(wanted))
                        .toList()
                    case final found when found.isNotEmpty) ...[
                  Padding(
                    padding: const EdgeInsets.only(top: 14, bottom: 8),
                    child: CssText(
                      group,
                      style: gs(16, weight: 500, color: C.onSurfaceVariant),
                    ),
                  ),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final item in found)
                        ChipButton(
                          label: item.label,
                          selected: false,
                          onTap: () => Navigator.of(context).pop(item.binding),
                        ),
                    ],
                  ),
                ],
            ],
          ),
        ),
      ],
    );
  }
}
