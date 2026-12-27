import 'package:material_ui/material_ui.dart';

import '../../epic.dart';
import '../../platform.dart' show errorText;
import '../../tokens.dart';
import '../../widgets.dart';

class EpicCodeDialog extends StatefulWidget {
  const EpicCodeDialog({super.key});

  @override
  State<EpicCodeDialog> createState() => EpicCodeDialogState();
}

class EpicCodeDialogState extends State<EpicCodeDialog> {
  final TextEditingController _code = TextEditingController();
  bool _busy = false;
  String _error = '';

  @override
  void dispose() {
    _code.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_busy) return;
    if (_code.text.trim().isEmpty) {
      setState(() => _error = 'Paste the authorizationCode value first.');
      return;
    }
    setState(() {
      _busy = true;
      _error = '';
    });
    try {
      final account = await epicLoginWithCode(_code.text);
      if (!mounted) return;
      Navigator.of(context).pop(account);
    } catch (error) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = errorText(error);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: !_busy,
      child: Dialog(
        backgroundColor: C.surfaceContainer,
        elevation: 0,
        shadowColor: Colors.transparent,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(S.xl),
        ),
        insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 540),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(24, 20, 24, 18),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'Alternative Epic login',
                  style: gs(24, weight: 700, color: C.onSurface),
                ),
                const SizedBox(height: 8),
                Text(
                  'Log in to Epic in your browser. Copy the authorizationCode value from the page, then paste it here.',
                  style: gs(14,
                      lineHeight: 20 / 14, color: C.onSurfaceVariant),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: SelectableText(
                        epicLoginPageUrl,
                        style: gs(13, color: C.primary),
                      ),
                    ),
                    CssButton(
                      label: 'Open browser',
                      kind: CssButtonKind.text,
                      height: 36,
                      enabled: !_busy,
                      onTap: () => openEpicLoginPage(),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _code,
                  enabled: !_busy,
                  autofocus: true,
                  maxLines: 1,
                  textAlignVertical: TextAlignVertical.center,
                  style: gs(14, color: C.onSurface),
                  cursorColor: C.primary,
                  onSubmitted: (_) => _submit(),
                  decoration: InputDecoration(
                    filled: true,
                    fillColor: C.surfaceContainerHigh,
                    hintText: 'authorizationCode',
                    hintStyle: gs(14, color: C.onSurfaceVariant),
                    contentPadding: const EdgeInsets.symmetric(
                        horizontal: 14, vertical: 14),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(S.m),
                      borderSide: BorderSide.none,
                    ),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(S.m),
                      borderSide: BorderSide.none,
                    ),
                    focusedBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(S.m),
                      borderSide: const BorderSide(color: C.primary, width: 2),
                    ),
                  ),
                ),
                if (_error.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 10),
                    child: Text(
                      _error,
                      style: gs(13, color: C.error),
                    ),
                  ),
                const SizedBox(height: 16),
                Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    CssButton(
                      label: 'Cancel',
                      kind: CssButtonKind.text,
                      enabled: !_busy,
                      onTap: () => Navigator.of(context).pop(),
                    ),
                    const SizedBox(width: 8),
                    CssButton(
                      label: _busy ? 'Signing in…' : 'Log in',
                      enabled: !_busy,
                      onTap: _submit,
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

