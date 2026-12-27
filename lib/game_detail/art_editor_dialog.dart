import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../art_cache.dart';
import '../game_library.dart';
import '../tokens.dart';
import '../widgets.dart';
import 'achievement_sets.dart';

class ArtEditorDialog extends StatefulWidget {
  const ArtEditorDialog({super.key, required this.game, required this.save});

  final Game game;
  final SaveGame save;

  @override
  State<ArtEditorDialog> createState() => ArtEditorDialogState();
}

class ArtEditorDialogState extends State<ArtEditorDialog> {
  late final TextEditingController _name =
      TextEditingController(text: widget.game.name);
  late final GameArt _art = widget.game.art.copy();
  int _reading = 0;
  bool _saving = false;
  String _error = '';

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _pickImage(String slot) async {
    int request = 0;
    setState(() {
      _reading += 1;
      _error = '';
      request = _reading;
    });
    try {
      final path = await pickImagePath();
      if (path == null) return;
      final bytes = await File(path).readAsBytes();
      final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
      final descriptor = await ui.ImageDescriptor.encoded(buffer);
      descriptor.dispose();
      buffer.dispose();
      final lower = path.toLowerCase();
      final mime = lower.endsWith('.png')
          ? 'image/png'
          : (lower.endsWith('.jpg') || lower.endsWith('.jpeg'))
              ? 'image/jpeg'
              : lower.endsWith('.webp')
                  ? 'image/webp'
                  : lower.endsWith('.gif')
                      ? 'image/gif'
                      : lower.endsWith('.bmp')
                          ? 'image/bmp'
                          : 'application/octet-stream';
      final dataUrl = 'data:$mime;base64,${base64Encode(bytes)}';
      if (!mounted) return;
      setState(() {
        _art.set(slot, dataUrl);
      });
    } catch (_) {
      if (mounted) {
        setState(() {
          _error = 'This image could not be opened. Choose another file.';
        });
      }
    } finally {
      if (mounted) {
        setState(() {
          _reading -= 1;
        });
      }
    }
    if (request < 0) return;
  }

  Future<void> _submit() async {
    if (_saving || _reading > 0 || _name.text.trim().isEmpty) return;
    setState(() {
      _saving = true;
      _error = '';
    });
    try {
      await widget.save(widget.game.copyWith(
        name: _name.text.trim(),
        art: _art,
      ));
      if (mounted) Navigator.of(context).pop();
    } catch (_) {
      if (mounted) {
        setState(() {
          _error =
              'Could not save artwork. Check the available storage and try again.';
          _saving = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final nameValid = _name.text.trim().isNotEmpty;
    final canSave = nameValid && !_saving && _reading == 0;
    final busyPicking = _saving || _reading > 0;

    return Dialog(
      backgroundColor: C.surfaceContainer,
      elevation: 0,
      shadowColor: Colors.transparent,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(S.xl),
      ),
      insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 660, maxHeight: 640),
        child: Shortcuts(
          shortcuts: const <ShortcutActivator, Intent>{
            SingleActivator(LogicalKeyboardKey.escape): DismissIntent(),
          },
          child: Actions(
            actions: <Type, Action<Intent>>{
              DismissIntent: CallbackAction<DismissIntent>(
                onInvoke: (_) {
                  if (!_saving) Navigator.of(context).pop();
                  return null;
                },
              ),
            },
            child: Focus(
              autofocus: true,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 24, vertical: 18),
                    child: Text(
                      'Manage Art',
                      style: gs(24, weight: 700, color: C.onSurface),
                    ),
                  ),
                  Flexible(
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.symmetric(horizontal: 24),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text('Game name',
                                  style: gs(16, color: C.onSurface)),
                              const SizedBox(height: 6),
                              TextField(
                                controller: _name,
                                enabled: !_saving,
                                maxLength: 100,
                                style: gs(16, color: C.onSurface),
                                decoration: InputDecoration(
                                  counterText: '',
                                  filled: true,
                                  fillColor: C.surfaceContainerLow,
                                  isDense: true,
                                  contentPadding: const EdgeInsets.symmetric(
                                      horizontal: 12, vertical: 10),
                                  enabledBorder: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(S.s),
                                    borderSide: const BorderSide(
                                        color: C.outline, width: 1),
                                  ),
                                  focusedBorder: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(S.s),
                                    borderSide: const BorderSide(
                                        color: C.primary, width: 2),
                                  ),
                                  disabledBorder: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(S.s),
                                    borderSide: const BorderSide(
                                        color: C.outlineVariant, width: 1),
                                  ),
                                ),
                                onChanged: (_) => setState(() {}),
                              ),
                            ],
                          ),
                          const SizedBox(height: 12),
                          for (final slot in artSlots)
                            Padding(
                              padding: const EdgeInsets.only(top: 6),
                              child: _artRow(
                                key: slot.$1,
                                label: slot.$2,
                                size: slot.$3,
                                busyPicking: busyPicking,
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                  if (_error.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(24, 8, 24, 0),
                      child: Text(
                        _error,
                        style: gs(16, color: C.error),
                      ),
                    ),
                  Padding(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 24, vertical: 18),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        Opacity(
                          opacity: _saving ? 0.45 : 1,
                          child: CssButton(
                            label: 'Cancel',
                            kind: CssButtonKind.text,
                            onTap: _saving
                                ? null
                                : () => Navigator.of(context).pop(),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Opacity(
                          opacity: canSave ? 1 : 0.45,
                          child: CssButton(
                            label: _saving ? 'Saving…' : 'Save',
                            kind: CssButtonKind.filled,
                            onTap: canSave ? _submit : null,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  (double, double) _thumbSize(String key) {
    switch (key) {
      case 'cover':
        return (40, 60);
      case 'background':
        return (86, 28);
      case 'icon':
        return (40, 40);
      default:
        return (86, 40);
    }
  }

  Widget _artRow({
    required String key,
    required String label,
    required String size,
    required bool busyPicking,
  }) {
    final (thumbW, thumbH) = _thumbSize(key);
    final value = _art[key];
    final hasArt = value != null && value.isNotEmpty;
    final resetEnabled = hasArt && !busyPicking;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: C.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(S.m),
      ),
      child: Row(
        children: [
          SizedBox(
            width: 90,
            child: Center(
              child: Container(
                width: thumbW,
                height: thumbH,
                decoration: BoxDecoration(
                  color: C.surfaceContainerLow,
                  borderRadius: BorderRadius.circular(S.s),
                ),
                clipBehavior: Clip.antiAlias,
                child: hasArt
                    ? ArtImage(url: value, fit: BoxFit.contain)
                    : const Center(
                        child: SymbolIcon('image',
                            size: 22, color: C.onSurface),
                      ),
              ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(label,
                    style: gs(16, weight: 700, color: C.onSurface)),
                Text(size,
                    style: gs(13.33, color: C.onSurfaceVariant)),
              ],
            ),
          ),
          const SizedBox(width: 12),
          CssButton(
            label: 'Change',
            kind: CssButtonKind.tonal,
            onTap: busyPicking ? null : () => _pickImage(key),
            focusable: true,
          ),
          const SizedBox(width: 12),
          Opacity(
            opacity: resetEnabled ? 1 : 0.45,
            child: CssButton(
              label: 'Reset',
              kind: CssButtonKind.text,
              onTap: resetEnabled
                  ? () {
                      setState(() {
                        _art.set(key, null);
                      });
                    }
                  : null,
            ),
          ),
        ],
      ),
    );
  }
}
