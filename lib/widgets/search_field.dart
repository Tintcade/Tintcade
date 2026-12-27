import 'package:material_ui/material_ui.dart';

import '../tokens.dart';
import 'icons.dart';
import 'pressable.dart';

class SearchField extends StatefulWidget {
  const SearchField({
    super.key,
    required this.controller,
    required this.hintText,
    required this.onChanged,
    this.height = 40,
  });

  final TextEditingController controller;
  final String hintText;
  final ValueChanged<String> onChanged;
  final double height;

  @override
  State<SearchField> createState() => _SearchFieldState();
}

class _SearchFieldState extends State<SearchField> {
  final FocusNode _focus = FocusNode();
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
    _focus.dispose();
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
    return AnimatedContainer(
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
          const SymbolIcon('search', size: 20, color: C.onSurfaceVariant),
          const SizedBox(width: 10),
          Expanded(
            child: Transform.translate(
              offset: const Offset(0, -2),
              child: TextField(
                controller: widget.controller,
                focusNode: _focus,
                onChanged: widget.onChanged,
                style: gs(15, color: C.onSurface),
                cursorColor: C.primary,
                textAlignVertical: TextAlignVertical.center,
                decoration: InputDecoration.collapsed(
                  hintText: widget.hintText,
                  hintStyle: gs(15, color: C.onSurfaceVariant),
                ),
              ),
            ),
          ),
          if (hasText)
            Pressable(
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
        ],
      ),
    );
  }
}
