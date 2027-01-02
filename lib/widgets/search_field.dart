import 'package:material_ui/material_ui.dart';

import '../css.dart';
import '../tokens.dart';
import 'field_area.dart';
import 'icons.dart';
import 'pressable.dart';

class SearchField extends StatefulWidget {
  const SearchField({
    super.key,
    required this.controller,
    required this.hintText,
    required this.onChanged,
    this.height = 40,
    this.autofocus = false,
    this.focusNode,
    this.onSubmitted,
  });

  final TextEditingController controller;
  final String hintText;
  final ValueChanged<String> onChanged;
  final double height;
  final bool autofocus;
  final FocusNode? focusNode;

  /// Enter was pressed.
  final VoidCallback? onSubmitted;

  @override
  State<SearchField> createState() => _SearchFieldState();
}

class _SearchFieldState extends State<SearchField> {
  late final FocusNode _focus = widget.focusNode ?? FocusNode();
  bool _focused = false;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_onText);
    _focus.addListener(_onFocus);
  }

  @override
  void didUpdateWidget(covariant SearchField oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_onText);
      widget.controller.addListener(_onText);
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onText);
    _focus.removeListener(_onFocus);
    if (widget.focusNode == null) _focus.dispose();
    super.dispose();
  }

  void _onText() {
    if (mounted) setState(() {});
  }

  void _onFocus() {
    if (_focused != _focus.hasFocus) {
      setState(() => _focused = _focus.hasFocus);
    }
  }

  void _clear() {
    widget.controller.clear();
    widget.onChanged('');
    _focus.requestFocus();
  }

  @override
  Widget build(BuildContext context) {
    final hasText = widget.controller.text.isNotEmpty;
    return FieldArea(
      focusNode: _focus,
      child: CssBox(
        'search-field',
        duration: const Duration(milliseconds: 160),
        curve: M.emphasized,
        height: widget.height,
        padding: const EdgeInsets.symmetric(horizontal: 14),
        decoration: BoxDecoration(
          color: C.surfaceContainerHigh,
          borderRadius: BorderRadius.circular(S.full),
          border: Border.all(
            color: _focused ? C.primary : C.outlineVariant,
            width: _focused ? 2 : 1,
          ),
        ),
        child: Row(
          children: [
            SymbolIcon('search', size: 20, color: C.onSurfaceVariant),
            const SizedBox(width: 10),
            Expanded(
              child: Transform.translate(
                offset: const Offset(0, -2),
                child: TextField(
                  controller: widget.controller,
                  focusNode: _focus,
                  autofocus: widget.autofocus,
                  onChanged: widget.onChanged,
                  // The words stay chosen, so that typing goes on.
                  onEditingComplete: widget.onSubmitted,
                  style: gs(15, color: C.onSurface),
                  cursorColor: C.primary,
                  textAlignVertical: TextAlignVertical.center,
                  decoration: InputDecoration.collapsed(
                    hintText: tr(widget.hintText),
                    hintStyle: gs(15, color: C.onSurfaceVariant),
                  ),
                ),
              ),
            ),
            if (hasText)
              CssTip(
                message: 'Clear search',
                child: Pressable(
                  onTap: _clear,
                  focusRadius: S.full,
                  semanticLabel: 'Clear search',
                  builder: (context, state) {
                    return Padding(
                      padding: const EdgeInsets.all(4),
                      child: SymbolIcon(
                        'close',
                        size: 18,
                        color: state.hovered ? C.onSurface : C.onSurfaceVariant,
                      ),
                    );
                  },
                ),
              ),
          ],
        ),
      ),
    );
  }
}
