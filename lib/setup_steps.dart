import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;
import 'dart:ui' show PlatformDispatcher;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'config.dart';
import 'game_library.dart' show pickImagePath;
import 'tokens.dart';
import 'widgets.dart';

export 'widgets.dart' show ToggleRow, Choice;

class Toggle extends StatelessWidget {
  const Toggle({
    super.key,
    required this.label,
    required this.checked,
    required this.onChange,
  });

  final String label;
  final bool checked;
  final ValueChanged<bool> onChange;

  @override
  Widget build(BuildContext context) {
    return ToggleRow(label: label, checked: checked, onChanged: onChange);
  }
}

class _SampleGame {
  const _SampleGame(this.title, this.store, this.installed, this.tool);
  final String title;
  final String store;
  final bool installed;
  final bool tool;
}

const sampleGames = [
  _SampleGame('Geometry Dash', 'Steam', true, false),
  _SampleGame('Fortnite', 'Epic', true, false),
  _SampleGame('SteamVR', 'Steam', true, true),
  _SampleGame('Rocket League', 'Epic', false, false),
  _SampleGame('MIDLINE', 'Steam', true, false),
  _SampleGame('MIDLINE / Epic', 'Epic', false, false),
];

class LibraryStep extends StatefulWidget {
  const LibraryStep({
    super.key,
    required this.stores,
    required this.active,
    required this.hideUninstalled,
    required this.hideTools,
    required this.onHideUninstalledChange,
    required this.onHideToolsChange,
  });

  final List<String> stores;
  final bool active;
  final bool hideUninstalled;
  final bool hideTools;
  final ValueChanged<bool> onHideUninstalledChange;
  final ValueChanged<bool> onHideToolsChange;

  @override
  State<LibraryStep> createState() => _LibraryStepState();
}

class _LibraryStepState extends State<LibraryStep> {
  int _count = 0;
  Timer? _timer;

  List<_SampleGame> get _library =>
      sampleGames.where((game) => widget.stores.contains(game.store)).toList();

  @override
  void initState() {
    super.initState();
    _schedule();
  }

  @override
  void didUpdateWidget(covariant LibraryStep oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.active != widget.active ||
        oldWidget.stores.length != widget.stores.length) {
      _timer?.cancel();
      _schedule();
    }
  }

  void _schedule() {
    if (!widget.active || _count >= _library.length) return;
    _timer?.cancel();
    _timer = Timer(const Duration(milliseconds: 420), () {
      if (!mounted) return;
      setState(() => _count += 1);
      _schedule();
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final library = _library;
    final synced = library.take(_count.clamp(0, library.length)).toList();
    final visible = synced
        .where((game) =>
            (!widget.hideUninstalled || game.installed) &&
            (!widget.hideTools || !game.tool))
        .toList();
    final complete = _count == library.length;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Wrap(
                spacing: 12,
                runSpacing: 4,
                children: [
                  for (final store in widget.stores)
                    Text(
                      '$store · ${synced.where((g) => g.store == store).length}',
                      style: gs(16, color: C.primary),
                    ),
                ],
              ),
            ),
            Text(
              complete ? 'Sync complete' : 'Syncing…',
              style: gs(13.33, color: C.onSurfaceVariant),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Container(
          height: 96,
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          decoration: BoxDecoration(
            color: C.surfaceContainerLow,
            borderRadius: BorderRadius.circular(S.m),
          ),
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (visible.isNotEmpty)
                  for (final game in visible)
                    Padding(
                      padding: const EdgeInsets.all(4),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text(game.title, style: gs(16)),
                          Text(
                            game.store,
                            style: gs(13.33, color: C.onSurfaceVariant),
                          ),
                        ],
                      ),
                    )
                else
                  Padding(
                    padding: const EdgeInsets.all(4),
                    child: Row(
                      children: [
                        Text(
                          _count > 0
                              ? 'No games match these filters'
                              : 'Waiting for games…',
                          style: gs(16),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 8),
        Toggle(
          label: 'Hide uninstalled games',
          checked: widget.hideUninstalled,
          onChange: widget.onHideUninstalledChange,
        ),
        const SizedBox(height: 8),
        Toggle(
          label: 'Hide tools',
          checked: widget.hideTools,
          onChange: widget.onHideToolsChange,
        ),
      ],
    );
  }
}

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

class BigPictureStep extends StatefulWidget {
  const BigPictureStep({
    super.key,
    required this.active,
    required this.volume,
    required this.startInBigPicture,
    required this.onVolumeChange,
    required this.onStartInBigPictureChange,
  });

  final bool active;
  final int volume;
  final bool startInBigPicture;
  final ValueChanged<int> onVolumeChange;
  final ValueChanged<bool> onStartInBigPictureChange;

  @override
  State<BigPictureStep> createState() => _BigPictureStepState();
}

class _BigPictureStepState extends State<BigPictureStep> {
  bool _testing = false;
  String _status = '';
  Timer? _timer;

  @override
  void didUpdateWidget(covariant BigPictureStep oldWidget) {
    super.didUpdateWidget(oldWidget);
    if ((!widget.active || !_testing) && _timer != null) {
      _stopTest();
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  void _startTest() {
    setState(() {
      _testing = true;
      _status = 'Connect a controller and press a button.';
    });
    _timer?.cancel();
    _timer = Timer.periodic(const Duration(milliseconds: 100), (_) {
      if (mounted && _status != 'Connect a controller and press a button.') {
        setState(() => _status = 'Connect a controller and press a button.');
      }
    });
  }

  void _stopTest() {
    _timer?.cancel();
    _timer = null;
    if (mounted) {
      setState(() => _testing = false);
    } else {
      _testing = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final volume = widget.volume;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (_testing)
          MDButton(
            label: 'Stop controller test',
            kind: MDButtonKind.tonal,
            height: 48,
            textSize: 14,
            onTap: _stopTest,
          )
        else
          MDButton(
            label: 'Test controller',
            kind: MDButtonKind.outlined,
            height: 48,
            textSize: 14,
            onTap: _startTest,
          ),
        if (_testing) ...[
          const SizedBox(height: 8),
          Text(_status, style: gs(13.33, color: C.onSurfaceVariant)),
        ],
        const SizedBox(height: 8),
        _VolumeControl(
          volume: volume,
          onChanged: widget.onVolumeChange,
        ),
        const SizedBox(height: 8),
        Toggle(
          label: 'Start in Big Picture',
          checked: widget.startInBigPicture,
          onChange: widget.onStartInBigPictureChange,
        ),
      ],
    );
  }
}

class _VolumeControl extends StatefulWidget {
  const _VolumeControl({required this.volume, required this.onChanged});

  final int volume;
  final ValueChanged<int> onChanged;

  @override
  State<_VolumeControl> createState() => _VolumeControlState();
}

class _VolumeDownIntent extends Intent {
  const _VolumeDownIntent();
}

class _VolumeUpIntent extends Intent {
  const _VolumeUpIntent();
}

class _VolumePageDownIntent extends Intent {
  const _VolumePageDownIntent();
}

class _VolumePageUpIntent extends Intent {
  const _VolumePageUpIntent();
}

class _VolumeStartIntent extends Intent {
  const _VolumeStartIntent();
}

class _VolumeEndIntent extends Intent {
  const _VolumeEndIntent();
}

class _VolumeControlState extends State<_VolumeControl> {
  bool _focused = false;

  void _set(int value) {
    final next = value.clamp(0, 100);
    if (next != widget.volume) widget.onChanged(next);
  }

  @override
  Widget build(BuildContext context) {
    Widget row = SettingRow(
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 6),
      minHeight: 0,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(child: Text('Sound volume', style: gs(16))),
              Text(
                '${widget.volume}%',
                style: gs(16, weight: 500, color: C.primary).copyWith(
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ),
          _VolumeSlider(
            volume: widget.volume,
            onChanged: _set,
            onFocusChange: (value) => setState(() => _focused = value),
            semanticLabel: 'Sound volume',
          ),
        ],
      ),
    );
    if (_focused) {
      row = CustomPaint(
        foregroundPainter: const _RowFocusPainter(),
        child: row,
      );
    }
    return row;
  }
}

class _RowFocusPainter extends CustomPainter {
  const _RowFocusPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Rect.fromLTWH(-3.5, -3.5, size.width + 7, size.height + 7);
    canvas.drawRRect(
      RRect.fromRectAndRadius(rect, const Radius.circular(S.l + 2)),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..color = C.primary,
    );
  }

  @override
  bool shouldRepaint(covariant _RowFocusPainter oldDelegate) => false;
}

class _VolumeSlider extends StatefulWidget {
  const _VolumeSlider({
    required this.volume,
    required this.onChanged,
    required this.onFocusChange,
    required this.semanticLabel,
  });

  final int volume;
  final ValueChanged<int> onChanged;
  final ValueChanged<bool> onFocusChange;
  final String semanticLabel;

  @override
  State<_VolumeSlider> createState() => _VolumeSliderState();
}

class _VolumeSliderState extends State<_VolumeSlider> {
  final FocusNode _focusNode = FocusNode();

  @override
  void dispose() {
    _focusNode.dispose();
    super.dispose();
  }

  void _setFromX(double x, double width) {
    final trackWidth = width - 4;
    if (trackWidth <= 0) return;
    final fraction = ((x - 2) / trackWidth).clamp(0.0, 1.0);
    widget.onChanged((fraction * 100).round());
  }

  @override
  Widget build(BuildContext context) {
    return Semantics(
      slider: true,
      label: widget.semanticLabel,
      value: '${widget.volume}%',
      child: FocusableActionDetector(
        focusNode: _focusNode,
        mouseCursor: SystemMouseCursors.click,
        onShowFocusHighlight: widget.onFocusChange,
        shortcuts: const <ShortcutActivator, Intent>{
          SingleActivator(LogicalKeyboardKey.arrowLeft): _VolumeDownIntent(),
          SingleActivator(LogicalKeyboardKey.arrowDown): _VolumeDownIntent(),
          SingleActivator(LogicalKeyboardKey.arrowRight): _VolumeUpIntent(),
          SingleActivator(LogicalKeyboardKey.arrowUp): _VolumeUpIntent(),
          SingleActivator(LogicalKeyboardKey.pageDown): _VolumePageDownIntent(),
          SingleActivator(LogicalKeyboardKey.pageUp): _VolumePageUpIntent(),
          SingleActivator(LogicalKeyboardKey.home): _VolumeStartIntent(),
          SingleActivator(LogicalKeyboardKey.end): _VolumeEndIntent(),
        },
        actions: <Type, Action<Intent>>{
          _VolumeDownIntent: CallbackAction<_VolumeDownIntent>(
            onInvoke: (_) {
              widget.onChanged((widget.volume - 1).clamp(0, 100));
              return null;
            },
          ),
          _VolumeUpIntent: CallbackAction<_VolumeUpIntent>(
            onInvoke: (_) {
              widget.onChanged((widget.volume + 1).clamp(0, 100));
              return null;
            },
          ),
          _VolumePageDownIntent: CallbackAction<_VolumePageDownIntent>(
            onInvoke: (_) {
              widget.onChanged((widget.volume - 10).clamp(0, 100));
              return null;
            },
          ),
          _VolumePageUpIntent: CallbackAction<_VolumePageUpIntent>(
            onInvoke: (_) {
              widget.onChanged((widget.volume + 10).clamp(0, 100));
              return null;
            },
          ),
          _VolumeStartIntent: CallbackAction<_VolumeStartIntent>(
            onInvoke: (_) {
              widget.onChanged(0);
              return null;
            },
          ),
          _VolumeEndIntent: CallbackAction<_VolumeEndIntent>(
            onInvoke: (_) {
              widget.onChanged(100);
              return null;
            },
          ),
        },
        child: LayoutBuilder(
          builder: (context, constraints) {
            final width = constraints.maxWidth;
            final trackWidth = width - 4;
            final f = widget.volume / 100;
            final filled = (trackWidth * f - 6).clamp(0.0, trackWidth);
            final unfilled = (trackWidth - trackWidth * f - 6)
                .clamp(0.0, trackWidth);
            final indicatorCenter = 2 + trackWidth * f;
            return GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTapDown: (d) => _setFromX(d.localPosition.dx, width),
              onPanStart: (d) => _setFromX(d.localPosition.dx, width),
              onPanUpdate: (d) => _setFromX(d.localPosition.dx, width),
              child: SizedBox(
                height: 48,
                width: width,
                child: Stack(
                  clipBehavior: Clip.none,
                  children: [
                    if (filled > 0)
                      Positioned(
                        left: 2,
                        top: 20,
                        width: filled,
                        height: 8,
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            color: C.primary,
                            borderRadius: const BorderRadius.only(
                              topLeft: Radius.circular(8),
                              bottomLeft: Radius.circular(8),
                              topRight: Radius.circular(3),
                              bottomRight: Radius.circular(3),
                            ),
                          ),
                        ),
                      ),
                    if (unfilled > 0)
                      Positioned(
                        right: 2,
                        top: 20,
                        width: unfilled,
                        height: 8,
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            color: C.outlineVariant,
                            borderRadius: const BorderRadius.only(
                              topLeft: Radius.circular(3),
                              bottomLeft: Radius.circular(3),
                              topRight: Radius.circular(8),
                              bottomRight: Radius.circular(8),
                            ),
                          ),
                        ),
                      ),
                    Positioned(
                      left: indicatorCenter - 2,
                      top: 8,
                      width: 4,
                      height: 32,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: C.primary,
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}
