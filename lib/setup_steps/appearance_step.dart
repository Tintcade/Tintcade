import 'dart:async';
import 'dart:io';
import 'dart:ui' show ImmutableBuffer;

import 'package:material_ui/material_ui.dart';

import '../css.dart';
import '../config.dart';
import '../game_library.dart' show pickImagePath;
import '../notifications.dart';
import '../theme/look.dart';
import '../tokens.dart';
import '../widgets.dart';

class AppearanceStep extends StatefulWidget {
  const AppearanceStep({
    super.key,
    required this.value,
    required this.onChange,
    this.preview = true,
  });

  final AppearanceConfig value;
  final ValueChanged<AppearanceConfig> onChange;

  /// Whether it shows what a library looks like in the colours.
  final bool preview;

  @override
  State<AppearanceStep> createState() => _AppearanceStepState();
}

class _AppearanceStepState extends State<AppearanceStep> {
  int _latestFile = 0;

  void _update(AppearanceConfig next) => widget.onChange(next);

  Future<void> _chooseWallpaper() async {
    final request = ++_latestFile;
    String? path;
    try {
      path = await pickImagePath();
    } catch (e) {
      if (request == _latestFile && mounted) {
        notifications.notify(
          title: 'Wallpaper',
          body: 'Choose a readable wallpaper image.',
          icon: 'error',
        );
      }
      return;
    }
    if (path == null) return;
    try {
      final color =
          await pictureSeed(await ImmutableBuffer.fromFilePath(path));
      if (color == null) throw const FormatException();
      if (!mounted || request != _latestFile) return;
      _update(widget.value.copyWith(
        wallpaper: WallpaperConfig(
          name: path.split(Platform.pathSeparator).last,
          color: colorHex(color),
        ),
      ));
    } catch (_) {
      if (mounted && request == _latestFile) {
        notifications.notify(
          title: 'Wallpaper',
          body: 'Choose a readable wallpaper image.',
          icon: 'error',
        );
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
    final own = value.wallpaper.own;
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
          label: 'Colors',
          options: accentSources,
          value: value.accentSource,
          onChange: (accentSource) =>
              _update(value.copyWith(accentSource: accentSource)),
        ),
        if (value.accentSource == accentFromWallpaper) ...[
          const SizedBox(height: 8),
          SettingRow(
            padding: const EdgeInsets.fromLTRB(20, 8, 8, 8),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      CssText('Wallpaper', style: gs(16)),
                      const SizedBox(height: 2),
                      CssText(
                        own
                            ? value.wallpaper.name
                            : 'The one on your desktop',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: gs(13.33, color: C.onSurfaceVariant),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 16),
                if (own) ...[
                  MDButton(
                    label: 'Use desktop',
                    kind: MDButtonKind.text,
                    height: 40,
                    leadingSpace: 16,
                    trailingSpace: 16,
                    onTap: () => _update(value.copyWith(
                      wallpaper: Config.defaultConfig.appearance.wallpaper,
                    )),
                  ),
                  const SizedBox(width: 8),
                ],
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
        ],
        if (value.accentSource == accentCustom) ...[
          const SizedBox(height: 8),
          SettingRow(
            padding: const EdgeInsets.fromLTRB(20, 8, 12, 8),
            cursor: SystemMouseCursors.click,
            focusable: true,
            onTap: _pickColor,
            child: Row(
              children: [
                Expanded(child: CssText('Accent color', style: gs(16))),
                const SizedBox(width: 16),
                CssBox('wallpaper',
                  width: 40,
                  height: 40,
                  padding: const EdgeInsets.all(4),
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    border: Border.all(color: C.outlineVariant, width: 2),
                  ),
                  child: CssBox('wallpaper-shade',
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
        if (widget.preview) ...[
          const SizedBox(height: 8),
          CssBox('wallpaper-card',
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: C.surfaceContainer,
            borderRadius: BorderRadius.circular(S.m),
            border: Border.all(color: C.outlineVariant, width: 1),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              CssText(
                'Library preview',
                style: gs(16, weight: 600, color: C.onSurface),
              ),
              CssText(
                value.accentSource,
                style: gs(13, color: C.onSurfaceVariant),
              ),
              const SizedBox(height: 12),
              LayoutBuilder(
                builder: (context, constraints) {
                  final tileWidth = constraints.maxWidth * 0.28;
                  Widget tile(double opacity) => CssBox('color-dot',
                        width: tileWidth,
                        height: 24,
                        decoration: BoxDecoration(
                          color: C.primary.withValues(alpha: opacity),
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
    return PopDialog(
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
            CssText('Accent color',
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
                      return CssBox('color-field',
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
                CssBox('color-preview',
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
                        borderSide: BorderSide(
                            color: C.outline, width: 1),
                      ),
                      focusedBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(S.s),
                        borderSide: BorderSide(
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

