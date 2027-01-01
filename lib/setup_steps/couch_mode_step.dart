import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../couch_mode/pad.dart';
import '../css.dart';
import '../tokens.dart';
import '../widgets.dart';
import 'toggle.dart';

class CouchModeStep extends StatefulWidget {
  const CouchModeStep({
    super.key,
    required this.active,
    required this.volume,
    required this.startInCouchMode,
    required this.onVolumeChange,
    required this.onStartInCouchModeChange,
  });

  final bool active;
  final int volume;
  final bool startInCouchMode;
  final ValueChanged<int> onVolumeChange;
  final ValueChanged<bool> onStartInCouchModeChange;

  @override
  State<CouchModeStep> createState() => _CouchModeStepState();
}

class _CouchModeStepState extends State<CouchModeStep> {
  bool _testing = false;
  String _status = '';

  @override
  void didUpdateWidget(covariant CouchModeStep oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.active && _testing) {
      pads.ignore(_onPad);
      _testing = false;
    }
  }

  @override
  void dispose() {
    pads.ignore(_onPad);
    super.dispose();
  }

  void _startTest() {
    setState(() {
      _testing = true;
      _status = 'Connect a controller and press a button. Back ends the test.';
    });
    pads.listen(_onPad);
  }

  void _onPad(PadKey key) {
    if (key == PadKey.back) return _stopTest();
    const names = {
      PadKey.west: 'Left button',
      PadKey.north: 'Top button',
      PadKey.l1: 'Left shoulder',
      PadKey.r1: 'Right shoulder',
      PadKey.l2: 'Left trigger',
      PadKey.r2: 'Right trigger',
    };
    final pressed = names[key] ??
        '${key.name[0].toUpperCase()}${key.name.substring(1)}';
    setState(() => _status = '${pads.name} works. Pressed: $pressed');
  }

  void _stopTest() {
    pads.ignore(_onPad);
    setState(() => _testing = false);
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
          CssText(_status, style: gs(13.33, color: C.onSurfaceVariant)),
        ],
        const SizedBox(height: 8),
        _VolumeControl(
          volume: volume,
          onChanged: widget.onVolumeChange,
        ),
        const SizedBox(height: 8),
        Toggle(
          label: 'Start in couch mode',
          checked: widget.startInCouchMode,
          onChange: widget.onStartInCouchModeChange,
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
    final row = SettingRow(
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 6),
      minHeight: 0,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(child: CssText('Sound volume', style: gs(16))),
              CssText(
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
    return CustomPaint(
      foregroundPainter: _focused ? const _RowFocusPainter() : null,
      child: row,
    );
  }
}

class _RowFocusPainter extends CustomPainter {
  const _RowFocusPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Rect.fromLTWH(-3.5, -3.5, size.width + 7, size.height + 7);
    canvas.drawRRect(
      RRect.fromRectAndRadius(rect, Radius.circular(S.l + 2)),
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
      label: tr(widget.semanticLabel),
      value: '${widget.volume}%',
      child: FocusableActionDetector(
        focusNode: _focusNode,
        mouseCursor: SystemMouseCursors.click,
        onShowFocusHighlight: widget.onFocusChange,
        shortcuts: const <ShortcutActivator, Intent>{
          SingleActivator(LogicalKeyboardKey.arrowLeft): _VolumeDownIntent(),
          SingleActivator(LogicalKeyboardKey.arrowRight): _VolumeUpIntent(),
          SingleActivator(LogicalKeyboardKey.pageDown): _VolumePageDownIntent(),
          SingleActivator(LogicalKeyboardKey.pageUp): _VolumePageUpIntent(),
          SingleActivator(LogicalKeyboardKey.home): _VolumeStartIntent(),
          SingleActivator(LogicalKeyboardKey.end): _VolumeEndIntent(),
        },
        actions: <Type, Action<Intent>>{
          DirectionalFocusIntent: CallbackAction<DirectionalFocusIntent>(
            onInvoke: (intent) {
              switch (intent.direction) {
                case TraversalDirection.left:
                  widget.onChanged((widget.volume - 5).clamp(0, 100));
                case TraversalDirection.right:
                  widget.onChanged((widget.volume + 5).clamp(0, 100));
                default:
                  _focusNode.focusInDirection(intent.direction);
              }
              return null;
            },
          ),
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
                        child: CssBox('volume-track',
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
                        child: CssBox('volume-fill',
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
                      child: CssBox('volume-handle',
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
