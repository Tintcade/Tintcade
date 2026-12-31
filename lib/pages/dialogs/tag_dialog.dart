import 'package:material_ui/material_ui.dart';

import '../../storefront.dart';
import '../../css.dart';
import '../../tokens.dart';
import '../../widgets.dart';
import 'sheet_dialog.dart';

/// What most people look for: Action, Adventure, RPG, Strategy, Simulation,
/// Shooter, Horror, Survival, Open World, Racing, Sports, Puzzle, Co-op,
/// Multiplayer, Indie and Casual.
const _main = [
  19, 21, 122, 9, 599, 1774, 1667, 1662, //
  1695, 699, 701, 1664, 1685, 3859, 492, 597,
];

/// Picks one of Steam's categories. Its players call them tags.
class TagDialog extends StatefulWidget {
  const TagDialog({
    super.key,
    required this.names,
    this.title = 'Categories',
    this.hint = 'Search categories',
    this.mainFirst = true,
  });

  final String title;
  final String hint;

  /// Whether what most people look for comes first.
  final bool mainFirst;

  final Map<int, String> names;

  @override
  State<TagDialog> createState() => _TagDialogState();
}

class _TagDialogState extends State<TagDialog> {
  final _search = TextEditingController();
  late final _tags = [
    for (final MapEntry(key: id, value: name) in widget.names.entries)
      if (name.isNotEmpty) (id: id, name: name),
  ]..sort((a, b) {
      final order = widget.mainFirst ? _rank(a.id) - _rank(b.id) : 0;
      return order != 0
          ? order
          : a.name.toLowerCase().compareTo(b.name.toLowerCase());
    });

  static int _rank(int id) =>
      _main.contains(id) ? _main.indexOf(id) : _main.length;

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final query = _search.text.trim().toLowerCase();
    final shown = [
      for (final StoreTag tag in _tags)
        if (tag.name.toLowerCase().contains(query)) tag,
    ];
    return SheetDialog(
      title: widget.title,
      width: 440,
      children: [
        SearchField(
          controller: _search,
          hintText: tr(widget.hint),
          autofocus: true,
          onChanged: (_) => setState(() {}),
        ),
        const SizedBox(height: 12),
        Expanded(
          child: ListView.builder(
            itemCount: shown.length,
            itemExtent: 44,
            itemBuilder: (context, index) => CssButton(
              label: shown[index].name,
              kind: CssButtonKind.text,
              borderRadius: S.m,
              onTap: () => Navigator.pop(context, shown[index]),
            ),
          ),
        ),
      ],
    );
  }
}
