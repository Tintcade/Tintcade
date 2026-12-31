import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../../css.dart';
import '../../css/example.dart';
import '../../css/gruvbox.dart';
import '../../notifications.dart';
import '../../platform.dart' show errorText;
import '../../tokens.dart';
import '../../widgets.dart';

/// Edits the user's style sheet and shows at once what it does. The rules do
/// not change the editor itself, so they can always be taken back.
class StyleEditor extends StatefulWidget {
  const StyleEditor({super.key});

  @override
  State<StyleEditor> createState() => _StyleEditorState();
}

class _StyleEditorState extends State<StyleEditor> {
  final String _before = css.text;
  late final _text = TextEditingController(text: css.text);
  final _focus = FocusNode();
  Timer? _typing;
  bool _saved = false;

  @override
  void dispose() {
    _typing?.cancel();
    if (!_saved && css.text != _before) {
      // Not while the widgets are being taken down.
      final before = _before;
      scheduleMicrotask(() => css.apply(before));
    }
    _text.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _changed() {
    _typing?.cancel();
    _typing = Timer(const Duration(milliseconds: 400), _apply);
  }

  void _apply() {
    _typing?.cancel();
    css.apply(_text.text);
    if (mounted) setState(() {});
  }

  Future<void> _save() async {
    _typing?.cancel();
    try {
      await css.save(_text.text);
      _saved = true;
      if (mounted) Navigator.of(context).pop();
    } on FileSystemException catch (error) {
      notifications.notify(
        title: 'Could not save the styles',
        body: errorText(error),
        icon: 'error',
      );
    }
  }

  void _goTo(int line) {
    var at = 0;
    for (var i = 1; i < line; i++) {
      final next = _text.text.indexOf('\n', at);
      if (next < 0) break;
      at = next + 1;
    }
    final end = _text.text.indexOf('\n', at);
    _focus.requestFocus();
    _text.selection = TextSelection(
      baseOffset: at,
      extentOffset: end < 0 ? _text.text.length : end,
    );
  }

  @override
  Widget build(BuildContext context) {
    final problems = css.sheet.problems;
    return CssScope.plain(
      child: PopDialog(
        backgroundColor: C.surfaceContainer,
        elevation: 0,
        shadowColor: Colors.transparent,
        surfaceTintColor: Colors.transparent,
        // To the side, so that the app stays in view.
        insetPadding: const EdgeInsets.all(24),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(S.xl),
        ),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 620, maxHeight: 640),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(24, 20, 24, 18),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                CssText(
                  'Custom CSS',
                  style: gs(24, weight: 700, color: C.onSurface),
                ),
                const SizedBox(height: 6),
                CssText(
                  'Saved in ${CssStyles.file().path}. If Tintcade can no longer '
                  'be used, start it with --no-css.',
                  style:
                      gs(14, lineHeight: 20 / 14, color: C.onSurfaceVariant),
                ),
                const SizedBox(height: 12),
                Expanded(
                  child: TextField(
                    controller: _text,
                    focusNode: _focus,
                    autofocus: true,
                    expands: true,
                    maxLines: null,
                    textAlignVertical: TextAlignVertical.top,
                    style: gs(13, lineHeight: 1.5, color: C.onSurface).copyWith(
                      fontFamily: 'monospace',
                      fontVariations: const [],
                    ),
                    cursorColor: C.primary,
                    onChanged: (_) => _changed(),
                    decoration: InputDecoration(
                      filled: true,
                      fillColor: C.surfaceContainerLowest,
                      hintText: 'button { border-radius: 8px }',
                      hintStyle: gs(13, color: C.onSurfaceVariant),
                      contentPadding: const EdgeInsets.all(14),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(S.m),
                        borderSide: BorderSide.none,
                      ),
                    ),
                  ),
                ),
                for (final problem in problems.take(3))
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Pressable(
                      onTap: () => _goTo(problem.line),
                      builder: (_, _) => CssText(
                        'Line ${problem.line}: ${problem.text}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: gs(13, color: C.error),
                      ),
                    ),
                  ),
                if (problems.length > 3)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: CssText(
                      'and ${problems.length - 3} more',
                      style: gs(13, color: C.onSurfaceVariant),
                    ),
                  ),
                const SizedBox(height: 16),
                Row(children: [
                  for (final (label, text) in _text.text.trim().isEmpty
                      ? [('All names', cssExample()), ('Gruvbox', cssGruvbox)]
                      : const [('Clear', '')])
                    CssButton(
                      label: label,
                      kind: CssButtonKind.text,
                      onTap: () {
                        _text.text = text;
                        _apply();
                      },
                    ),
                  const Spacer(),
                  CssButton(
                    label: 'Cancel',
                    kind: CssButtonKind.text,
                    onTap: () => Navigator.of(context).pop(),
                  ),
                  const SizedBox(width: 8),
                  CssButton(label: 'Save', onTap: _save),
                ]),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
