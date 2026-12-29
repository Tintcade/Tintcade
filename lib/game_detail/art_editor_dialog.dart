import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../game_library.dart';
import '../notifications.dart';
import '../platform.dart' show errorText;
import '../steamgriddb.dart';
import '../tokens.dart';
import '../widgets.dart';
import 'achievement_sets.dart';
import 'art_source_tabs.dart';

const _artTabs = [
  ('steam', 'Steam'),
  ('epic', 'Epic Games'),
  ('sgdb', 'SteamGridDB'),
  ('custom', 'Custom'),
];

class ArtEditorDialog extends StatefulWidget {
  const ArtEditorDialog({
    super.key,
    required this.game,
    required this.save,
    this.steamGridDbKey = '',
  });

  final Game game;
  final SaveGame save;
  final String steamGridDbKey;

  @override
  State<ArtEditorDialog> createState() => ArtEditorDialogState();
}

class ArtEditorDialogState extends State<ArtEditorDialog> {
  late final TextEditingController _name =
      TextEditingController(text: widget.game.name);
  late final GameArt _art = widget.game.art.copy();
  int _reading = 0;
  bool _saving = false;
  String _tab = 'custom';
  bool _sgdbLoading = false;
  bool _sgdbLoaded = false;
  bool _sgdbFailed = false;
  bool _sgdbKeyWarned = false;
  Map<String, List<SgdbImage>> _sgdbImages = const {};
  final Set<String> _sgdbCollapsed = {};

  @override
  void initState() {
    super.initState();
    final game = widget.game;
    if (game.store == 'Steam') {
      _tab = 'steam';
    } else if (game.store == 'Epic' || game.epic != null) {
      _tab = 'epic';
    }
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _pickImage(String slot) async {
    int request = 0;
    setState(() {
      _reading += 1;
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
      notifications.notify(
        title: 'Artwork',
        body: 'This image could not be opened. Choose another file.',
        icon: 'error',
      );
    } finally {
      if (mounted) {
        setState(() {
          _reading -= 1;
        });
      }
    }
    if (request < 0) return;
  }

  void _useArt(String slot, String? url) {
    if (_saving) return;
    setState(() {
      _art.set(slot, url);
    });
  }

  void _selectTab(String tab) {
    if (tab == _tab || _saving) return;
    setState(() => _tab = tab);
    if (tab != 'sgdb') return;
    if (widget.steamGridDbKey.trim().isEmpty) {
      if (!_sgdbKeyWarned) {
        _sgdbKeyWarned = true;
        notifications.notify(
          title: 'SteamGridDB',
          body: 'Add your SteamGridDB API key in Settings > Library.',
          icon: 'error',
        );
      }
      return;
    }
    _loadSgdb();
  }

  Future<void> _loadSgdb() async {
    if (_sgdbLoading || _sgdbLoaded || _sgdbFailed) return;
    final apiKey = widget.steamGridDbKey.trim();
    if (apiKey.isEmpty) return;
    setState(() => _sgdbLoading = true);
    try {
      final slots = [for (final slot in artSlots) slot.$1];
      final results = await Future.wait([
        for (final slot in slots)
          sgdbArt(
            apiKey: apiKey,
            slot: slot,
            name: widget.game.name,
            steamAppId: widget.game.steamId,
          ),
      ]);
      if (!mounted) return;
      setState(() {
        _sgdbImages = {
          for (var i = 0; i < slots.length; i++) slots[i]: results[i],
        };
        _sgdbLoading = false;
        _sgdbLoaded = true;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _sgdbLoading = false;
        _sgdbFailed = true;
      });
      notifications.notify(
        title: 'SteamGridDB',
        body: errorText(error),
        icon: 'error',
      );
    }
  }

  void _retrySgdb() {
    if (_sgdbLoading) return;
    setState(() {
      _sgdbFailed = false;
      _sgdbLoaded = false;
    });
    _loadSgdb();
  }

  void _toggleSgdbSection(String slot) {
    setState(() {
      if (!_sgdbCollapsed.remove(slot)) _sgdbCollapsed.add(slot);
    });
  }

  Future<void> _submit() async {
    if (_saving || _reading > 0 || _name.text.trim().isEmpty) return;
    setState(() => _saving = true);
    try {
      await widget.save(widget.game.copyWith(
        name: _name.text.trim(),
        art: _art,
      ));
      if (mounted) Navigator.of(context).pop();
    } catch (_) {
      notifications.notify(
        title: 'Artwork',
        body:
            'Could not save artwork. Check the available storage and try again.',
        icon: 'error',
      );
      if (mounted) setState(() => _saving = false);
    }
  }

  Widget _empty(String message) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 40),
      child: Center(
        child: Text(
          message,
          textAlign: TextAlign.center,
          style: gs(16, color: C.onSurfaceVariant),
        ),
      ),
    );
  }

  Widget _sgdbContent() {
    final apiKey = widget.steamGridDbKey.trim();
    if (apiKey.isEmpty) {
      return _empty(
        'Add your SteamGridDB API key in Settings > Library to load covers and backgrounds.',
      );
    }
    if (_sgdbFailed) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 40),
        child: Center(
          child: CssButton(
            label: 'Try again',
            kind: CssButtonKind.tonal,
            onTap: _retrySgdb,
          ),
        ),
      );
    }
    if (!_sgdbLoaded) {
      if (!_sgdbLoading) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && _tab == 'sgdb') _loadSgdb();
        });
      }
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 48),
        child: Center(
          child: SizedBox(
            width: 28,
            height: 28,
            child: CircularProgressIndicator(color: C.primary, strokeWidth: 3),
          ),
        ),
      );
    }
    if (_sgdbImages.values.every((list) => list.isEmpty)) {
      return _empty('No artwork found on SteamGridDB.');
    }
    return SgdbArtList(
      images: _sgdbImages,
      collapsed: _sgdbCollapsed,
      onToggle: _toggleSgdbSection,
      art: _art,
      onUse: _useArt,
    );
  }

  Widget _content() {
    final busy = _saving || _reading > 0;
    switch (_tab) {
      case 'steam':
        final source = steamArtSource(widget.game);
        if (source.isEmpty) {
          return _empty('This game is not linked to Steam.');
        }
        return ArtSourceList(source: source, art: _art, onUse: _useArt);
      case 'epic':
        final source = epicArtSource(widget.game);
        if (source.isEmpty) {
          return _empty('This game is not linked to Epic Games.');
        }
        return ArtSourceList(source: source, art: _art, onUse: _useArt);
      case 'sgdb':
        return _sgdbContent();
      default:
        return CustomArtList(
          art: _art,
          busy: busy,
          onChange: _pickImage,
          onReset: (slot) => _useArt(slot, null),
        );
    }
  }

  @override
  Widget build(BuildContext context) {
    final nameValid = _name.text.trim().isNotEmpty;
    final canSave = nameValid && !_saving && _reading == 0;

    return PopDialog(
      backgroundColor: C.surfaceContainer,
      elevation: 0,
      shadowColor: Colors.transparent,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(S.xl),
      ),
      insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
      child: ConstrainedBox(
        constraints: const BoxConstraints(
          maxWidth: 660,
          minHeight: 640,
          maxHeight: 640,
        ),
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
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(24, 18, 24, 12),
                    child: Text(
                      'Manage Art',
                      style: gs(24, weight: 700, color: C.onSurface),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 24),
                    child: Column(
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
                  ),
                  const SizedBox(height: 14),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 24),
                    child: Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        for (final tab in _artTabs)
                          ChipButton(
                            label: tab.$2,
                            selected: _tab == tab.$1,
                            enabled: !_saving,
                            onTap: () => _selectTab(tab.$1),
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),
                  Expanded(child: _content()),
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
}
