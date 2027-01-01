import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../background.dart';
import '../couch_mode/pad.dart';
import '../couch_mode/pad_keys.dart';
import '../css.dart';
import '../tokens.dart';
import '../trailer.dart';
import '../widgets.dart';

/// Shows [player] as large as the window until it is closed.
Future<void> showTrailer(BuildContext context, TrailerPlayer player) =>
    showDialog<void>(
      context: context,
      barrierColor: Colors.black,
      builder: (context) => TrailerView(player: player, large: true),
    );

/// A trailer with its controls. They leave while it plays and the pointer
/// rests.
class TrailerView extends StatefulWidget {
  const TrailerView({
    super.key,
    required this.player,
    this.large = false,
    this.onLarge,
  });

  final TrailerPlayer player;

  /// It fills the window, so that it is closed instead of enlarged.
  final bool large;
  final VoidCallback? onLarge;

  @override
  State<TrailerView> createState() => _TrailerViewState();
}

class _TrailerViewState extends State<TrailerView> {
  /// Larger ones cost more than can be seen of them.
  static const _most = Size(1280, 720);
  static const _leaveAfter = Duration(milliseconds: 2500);

  bool _shown = true;
  bool _pointed = true;
  bool _chosen = false;
  Timer? _leave;

  /// Where the time bar is being dragged to.
  double? _drag;

  TrailerPlayer get _player => widget.player;

  @override
  void initState() {
    super.initState();
    _point();
    windowClosed.addListener(_look);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _shown = TickerMode.valuesOf(context).enabled;
    // Others may not be told while everything is being built.
    WidgetsBinding.instance.addPostFrameCallback((_) => _look());
  }

  void _look() {
    if (mounted) _player.hold(!_shown || windowClosed.value);
  }

  @override
  void dispose() {
    _leave?.cancel();
    windowClosed.removeListener(_look);
    super.dispose();
  }

  void _point() {
    _leave?.cancel();
    _leave = Timer(_leaveAfter, () => setState(() => _pointed = false));
    if (!_pointed) setState(() => _pointed = true);
  }

  void _fit(Size place) {
    final pixels = place * MediaQuery.devicePixelRatioOf(context);
    final scale = math.min(
      1.0,
      math.min(_most.width / pixels.width, _most.height / pixels.height),
    );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _player.fit(pixels * scale);
    });
  }

  void _skip(int seconds) {
    _point();
    _player.seek(_player.position + seconds * 1000);
  }

  void _louder(int by) {
    _point();
    trailerVolume.set((trailerVolume.percent + by).clamp(0, 100));
  }

  bool _pad(PadKey key) {
    switch (key) {
      case PadKey.accept || PadKey.west:
        _point();
        _player.toggle();
      case PadKey.left || PadKey.right:
        _skip(key == PadKey.left ? -5 : 5);
      case PadKey.l2 || PadKey.r2:
        _skip(key == PadKey.l2 ? -30 : 30);
      case PadKey.up || PadKey.down:
        _louder(key == PadKey.up ? 5 : -5);
      default:
        return false;
    }
    return true;
  }

  static String _time(int ms) {
    final seconds = ms ~/ 1000;
    return '${seconds ~/ 60}:${'${seconds % 60}'.padLeft(2, '0')}';
  }

  Widget _button(String icon, String label, VoidCallback onTap) => CssTip(
        message: label,
        child: Pressable(
          onTap: onTap,
          semanticLabel: label,
          builder: (context, state) => Container(
            width: 36,
            height: 36,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: state.hovered ? fade(Colors.white, .18) : null,
              shape: BoxShape.circle,
            ),
            child: SymbolIcon(icon, size: 24, color: Colors.white),
          ),
        ),
      );

  Widget _controls() {
    final length = _player.length;
    final at = _drag == null
        ? math.min(_player.position, length)
        : (_drag! * length).round();
    final volume = trailerVolume.percent;
    return CssBox(
      'trailer-controls',
      padding: const EdgeInsets.fromLTRB(12, 28, 12, 8),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.bottomCenter,
          end: Alignment.topCenter,
          colors: [fade(Colors.black, .8), fade(Colors.black, 0)],
        ),
      ),
      child: Row(
        spacing: 8,
        children: [
          if (_player.ended)
            _button('replay', 'Play again', _player.toggle)
          else if (_player.playing)
            _button('pause', 'Pause', _player.toggle)
          else
            _button('play_arrow', 'Play', _player.toggle),
          Expanded(
            child: _Track(
              label: 'Time',
              value: length == 0 ? 0 : at / length,
              text: _time,
              whole: length,
              step: 5000,
              onStep: (step) => _skip(step * 5),
              onChanged: (value) => setState(() => _drag = value),
              onDone: () {
                final to = _drag;
                setState(() => _drag = null);
                if (to != null) _player.seek((to * length).round());
              },
            ),
          ),
          Text(
            '${_time(at)} / ${_time(length)}',
            style: gs(13, weight: 500, color: Colors.white),
          ),
          if (_player.silent)
            const CssTip(
              message: 'The sound cannot be played on this computer',
              child: SymbolIcon('volume_off', size: 24, color: Colors.white54),
            )
          else ...[
            _button(
              volume == 0 ? 'volume_off' : 'volume_up',
              volume == 0 ? 'Turn the sound on' : 'Mute',
              trailerVolume.toggle,
            ),
            SizedBox(
              width: 84,
              child: _Track(
                label: 'Volume',
                value: volume / 100,
                text: (percent) => '$percent%',
                whole: 100,
                step: 5,
                onStep: (step) => _louder(step * 5),
                onChanged: (value) => trailerVolume.set((value * 100).round()),
              ),
            ),
          ],
          if (widget.large)
            _button('fullscreen_exit', 'Close',
                () => Navigator.of(context).pop())
          else
            _button('fullscreen', 'Show it large', widget.onLarge ?? () {}),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final view = MouseRegion(
      onHover: (_) => _point(),
      child: Stack(
        fit: StackFit.expand,
        children: [
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () {
              _point();
              _player.toggle();
            },
            child: LayoutBuilder(
              builder: (context, constraints) {
                _fit(constraints.biggest);
                return RepaintBoundary(
                  child: ValueListenableBuilder<ui.Image?>(
                    valueListenable: _player.picture,
                    builder: (context, picture, _) => ColoredBox(
                      // The still behind it stays until there is one.
                      color: picture == null
                          ? Colors.transparent
                          : Colors.black,
                      child: RawImage(
                        image: picture,
                        fit: BoxFit.contain,
                        filterQuality: FilterQuality.low,
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
          ListenableBuilder(
            listenable: _player,
            builder: (context, _) {
              final shown = _pointed ||
                  _chosen ||
                  _drag != null ||
                  !_player.playing ||
                  _player.ended;
              return Stack(
                fit: StackFit.expand,
                children: [
                  if (_player.waiting && _player.playing)
                    const IgnorePointer(
                      child: Center(
                        child: SizedBox.square(
                          dimension: 40,
                          child: CircularProgressIndicator(color: Colors.white),
                        ),
                      ),
                    ),
                  Align(
                    alignment: Alignment.bottomCenter,
                    child: IgnorePointer(
                      ignoring: !shown,
                      child: AnimatedOpacity(
                        opacity: shown ? 1 : 0,
                        duration: MediaQuery.disableAnimationsOf(context)
                            ? Duration.zero
                            : const Duration(milliseconds: 200),
                        child: RepaintBoundary(child: _controls()),
                      ),
                    ),
                  ),
                ],
              );
            },
          ),
        ],
      ),
    );
    if (!widget.large) {
      return Focus(
        canRequestFocus: false,
        skipTraversal: true,
        includeSemantics: false,
        onFocusChange: (chosen) => setState(() => _chosen = chosen),
        child: view,
      );
    }
    return PadKeys(
      onKey: _pad,
      child: CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.space): _player.toggle,
          const SingleActivator(LogicalKeyboardKey.arrowLeft): () => _skip(-5),
          const SingleActivator(LogicalKeyboardKey.arrowRight): () => _skip(5),
          const SingleActivator(LogicalKeyboardKey.arrowUp): () => _louder(5),
          const SingleActivator(LogicalKeyboardKey.arrowDown): () => _louder(-5),
          const SingleActivator(LogicalKeyboardKey.keyM): trailerVolume.toggle,
          const SingleActivator(LogicalKeyboardKey.escape): () =>
              Navigator.of(context).pop(),
        },
        child: Focus(
          autofocus: true,
          child: Material(type: MaterialType.transparency, child: view),
        ),
      ),
    );
  }
}

/// A line that is filled up to [value], from 0 to 1.
class _Track extends StatelessWidget {
  const _Track({
    required this.label,
    required this.value,
    required this.text,
    required this.whole,
    required this.step,
    required this.onStep,
    required this.onChanged,
    this.onDone,
  });

  final String label;
  final double value;
  final String Function(int value) text;

  /// What a full line stands for, and one step on it.
  final int whole;
  final int step;
  final ValueChanged<int> onStep;
  final ValueChanged<double> onChanged;
  final VoidCallback? onDone;

  @override
  Widget build(BuildContext context) => Semantics(
        slider: true,
        label: tr(label),
        value: text((value * whole).round()),
        increasedValue: text(
          ((value * whole).round() + step).clamp(0, whole),
        ),
        decreasedValue: text(
          ((value * whole).round() - step).clamp(0, whole),
        ),
        onIncrease: () => onStep(1),
        onDecrease: () => onStep(-1),
        child: MouseRegion(
          cursor: SystemMouseCursors.click,
          child: LayoutBuilder(
            builder: (context, constraints) {
              void move(Offset at) => onChanged(
                  (at.dx / constraints.maxWidth).clamp(0.0, 1.0));
              return GestureDetector(
                behavior: HitTestBehavior.opaque,
                excludeFromSemantics: true,
                onTapDown: (details) => move(details.localPosition),
                onTapUp: (_) => onDone?.call(),
                onHorizontalDragUpdate: (details) =>
                    move(details.localPosition),
                onHorizontalDragEnd: (_) => onDone?.call(),
                onHorizontalDragCancel: onDone,
                child: SizedBox(
                  height: 36,
                  child: Center(
                    child: CssBox(
                      'trailer-track',
                      height: 5,
                      clipBehavior: Clip.antiAlias,
                      decoration: BoxDecoration(
                        color: fade(Colors.white, .3),
                        borderRadius: BorderRadius.circular(3),
                      ),
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: FractionallySizedBox(
                          widthFactor: value.clamp(0.0, 1.0),
                          heightFactor: 1,
                          child: CssBox(
                            'trailer-fill',
                            decoration: BoxDecoration(
                              color: C.primary,
                              borderRadius: BorderRadius.circular(3),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      );
}
