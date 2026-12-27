import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;
import 'dart:ui' show PlatformDispatcher;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../config.dart';
import '../game_library.dart' show pickImagePath;
import '../tokens.dart';
import '../widgets.dart';

Future<Color> sampleImageColor(Uint8List bytes) async {
  final codec = await ui.instantiateImageCodec(
    bytes,
    targetWidth: 1,
    targetHeight: 1,
  );
  final frame = await codec.getNextFrame();
  final data = await frame.image.toByteData(format: ui.ImageByteFormat.rawRgba);
  frame.image.dispose();
  codec.dispose();
  if (data == null) throw StateError('No image data');
  final pixels = data.buffer.asUint8List();
  return Color.fromARGB(255, pixels[0], pixels[1], pixels[2]);
}

class AppearanceStep extends StatefulWidget {
  const AppearanceStep({
    super.key,
    required this.value,
    required this.onChange,
  });

  final AppearanceConfig value;
  final ValueChanged<AppearanceConfig> onChange;

  @override
  State<AppearanceStep> createState() => _AppearanceStepState();
}

class _AppearanceStepState extends State<AppearanceStep> {
  String _error = '';
  int _latestFile = 0;

  void _update(AppearanceConfig next) => widget.onChange(next);

  Future<void> _chooseWallpaper() async {
    final request = ++_latestFile;
    setState(() => _error = '');
    String? path;
    try {
      path = await pickImagePath();
    } catch (e) {
      if (request == _latestFile && mounted) {
        setState(() => _error = 'Choose a readable wallpaper image.');
      }
      return;
    }
    if (path == null) return;
    try {
      final bytes = await File(path).readAsBytes();
      final color = await sampleImageColor(bytes);
      if (!mounted || request != _latestFile) return;
      final name = path.split(Platform.pathSeparator).last;
      _update(widget.value.copyWith(
        wallpaper: WallpaperConfig(
          name: name,
          color: 'rgb(${color.r}, ${color.g}, ${color.b})',
        ),
      ));
    } catch (_) {
      if (mounted && request == _latestFile) {
        setState(
            () => _error = 'Choose a readable wallpaper image.');
      }
    }
  }

  Future<void> _pickColor() async {
    final picked = await showDialog<String>(
      context: context,
      barrierColor: fade(C.scrim, 0.65),
      builder: (context) => _ColorDialog(initial: widget.value.customColor),
    );
    if (picked != null) {
      _update(widget.value.copyWith(customColor: picked));
    }
  }

  @override
  Widget build(BuildContext context) {
    final value = widget.value;
    final darkPreview = !(value.theme == 'Light' ||
        (value.theme == 'System' &&
            PlatformDispatcher.instance.platformBrightness == Brightness.light));
    final previewContainer = darkPreview ? C.surfaceContainer : const Color(0xFFF3EDF7);
    final previewOnSurface = darkPreview ? C.onSurface : const Color(0xFF1D1B20);
    final previewVariant = darkPreview ? C.onSurfaceVariant : const Color(0xFF49454F);
    final previewOutline = darkPreview ? C.outlineVariant : const Color(0xFFCAC4D0);
    final accentRaw = value.accentSource == 'Wallpaper'
        ? value.wallpaper.color
        : value.customColor;
    final accent = parseCssColor(accentRaw) ?? C.primary;
    final accentLabel = value.accentSource == 'Wallpaper'
        ? value.wallpaper.name
        : 'Custom accent';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Choice(
          label: 'Theme',
          options: themeOptions,
          value: value.theme,
          onChange: (theme) => _update(value.copyWith(theme: theme)),
        ),
        const SizedBox(height: 8),
        Choice(
          label: 'Accent source',
          options: accentSources,
          value: value.accentSource,
          onChange: (accentSource) =>
              _update(value.copyWith(accentSource: accentSource)),
        ),
        const SizedBox(height: 8),
        if (value.accentSource == 'Wallpaper') ...[
          SettingRow(
            padding: const EdgeInsets.fromLTRB(20, 8, 8, 8),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text('Wallpaper image', style: gs(16)),
                      const SizedBox(height: 2),
                      Text(
                        value.wallpaper.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: gs(13.33, color: C.onSurfaceVariant),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 16),
                MDButton(
                  label: 'Choose image',
                  kind: MDButtonKind.tonal,
                  icon: 'upload',
                  height: 40,
                  textSize: 14,
                  iconSize: 18,
                  leadingSpace: 16,
                  trailingSpace: 18,
                  withLeadingIconLeadingSpace: 14,
                  withTrailingIconTrailingSpace: 18,
                  onTap: _chooseWallpaper,
                ),
              ],
            ),
          ),
          if (_error.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(_error, style: gs(13.33, color: C.error)),
          ],
        ],
        if (value.accentSource == 'Custom color') ...[
          SettingRow(
            padding: const EdgeInsets.fromLTRB(20, 8, 12, 8),
            cursor: SystemMouseCursors.click,
            onTap: _pickColor,
            child: Row(
              children: [
                Expanded(child: Text('Accent color', style: gs(16))),
                const SizedBox(width: 16),
                Container(
                  width: 40,
                  height: 40,
                  padding: const EdgeInsets.all(4),
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    border: Border.all(color: C.outlineVariant, width: 2),
                  ),
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: parseCssColor(value.customColor) ?? C.primary,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
        const SizedBox(height: 8),
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: previewContainer,
            borderRadius: BorderRadius.circular(S.m),
            border: Border.all(color: previewOutline, width: 1),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Library preview',
                style: gs(16, weight: 600, color: previewOnSurface),
              ),
              Text(
                ' $accentLabel',
                style: gs(13, color: previewVariant),
              ),
              const SizedBox(height: 12),
              LayoutBuilder(
                builder: (context, constraints) {
                  final tileWidth = constraints.maxWidth * 0.28;
                  Widget tile(double opacity) => Container(
                        width: tileWidth,
                        height: 24,
                        decoration: BoxDecoration(
                          color: accent.withValues(alpha: opacity),
                          borderRadius: BorderRadius.circular(6),
                        ),
                      );
                  return Row(
                    children: [
                      tile(1),
                      const SizedBox(width: 6),
                      tile(0.7),
                      const SizedBox(width: 6),
                      tile(0.45),
                    ],
                  );
                },
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _ColorDialog extends StatefulWidget {
  const _ColorDialog({required this.initial});
  final String initial;

  @override
  State<_ColorDialog> createState() => _ColorDialogState();
}

class _ColorDialogState extends State<_ColorDialog> {
  static const swatches = [
    '#d3bcfd',
    '#a4dfcd',
    '#f0b8c8',
    '#f2c48d',
    '#9ecbff',
    '#c9b8ff',
    '#b6e3a8',
    '#f4a9a9',
  ];

  late final TextEditingController _controller =
      TextEditingController(text: widget.initial);
  String _color = '';

  @override
  void initState() {
    super.initState();
    _color = widget.initial;
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  bool get _valid =>
      RegExp(r'^#[0-9a-fA-F]{6}$').hasMatch(_controller.text.trim());

  void _set(String value) {
    setState(() {
      _color = value;
      _controller.text = value;
    });
  }

  @override
  Widget build(BuildContext context) {
    final preview = parseCssColor(_controller.text.trim()) ??
        parseCssColor(_color) ??
        C.primary;
    return Dialog(
      backgroundColor: C.surfaceContainer,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(S.xl),
      ),
      child: Container(
        width: 380,
        padding: const EdgeInsets.fromLTRB(24, 24, 24, 18),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Accent color',
                style: gs(20, weight: 500, color: C.onSurface)),
            const SizedBox(height: 16),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final swatch in swatches)
                  Pressable(
                    onTap: () => _set(swatch),
                    semanticLabel: swatch,
                    builder: (context, state) {
                      final selected = swatch == _color.toLowerCase();
                      return Container(
                        width: 40,
                        height: 40,
                        decoration: BoxDecoration(
                          color: parseCssColor(swatch),
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: selected ? C.onSurface : C.outlineVariant,
                            width: selected ? 3 : 1,
                          ),
                        ),
                      );
                    },
                  ),
              ],
            ),
            const SizedBox(height: 16),
            Row(
              children: [
                Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    color: preview,
                    shape: BoxShape.circle,
                    border: Border.all(color: C.outlineVariant, width: 2),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: TextField(
                    controller: _controller,
                    maxLength: 7,
                    style: gs(15, color: C.onSurface),
                    decoration: InputDecoration(
                      counterText: '',
                      hintText: '#rrggbb',
                      hintStyle: gs(15, color: C.onSurfaceVariant),
                      filled: true,
                      fillColor: C.surfaceContainerLow,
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
                    ),
                    onChanged: (value) => setState(() {}),
                    onSubmitted: (_) {
                      if (_valid) {
                        Navigator.of(context)
                            .pop(_controller.text.trim().toLowerCase());
                      }
                    },
                  ),
                ),
              ],
            ),
            const SizedBox(height: 20),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                MDButton(
                  label: 'Cancel',
                  kind: MDButtonKind.text,
                  height: 40,
                  leadingSpace: 16,
                  trailingSpace: 16,
                  onTap: () => Navigator.of(context).pop(),
                ),
                const SizedBox(width: 8),
                MDButton(
                  label: 'Save',
                  kind: MDButtonKind.filled,
                  height: 40,
                  enabled: _valid,
                  onTap: () => Navigator.of(context)
                      .pop(_controller.text.trim().toLowerCase()),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

