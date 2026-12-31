import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../big_picture/pad.dart';
import '../controllers.dart';
import '../css.dart';
import '../platform.dart' show errorText;
import '../steam.dart';
import '../tokens.dart';
import '../widgets.dart';
import 'dialogs/steam_loader.dart';
import 'paired_devices.dart';
import 'steam_options.dart' show NoteRow;

/// How full the battery of a controller is.
class PadPower extends StatelessWidget {
  const PadPower(this.controller, {super.key, this.size = 14});

  final Controller controller;
  final double size;

  @override
  Widget build(BuildContext context) {
    final color = controller.low ? C.error : C.onSurfaceVariant;
    return CssBox(
      'pad-battery',
      child: Row(
        mainAxisSize: MainAxisSize.min,
        spacing: size * .4,
        children: [
          CustomPaint(
            size: Size(size * 1.7, size * .85),
            painter: _BatteryPainter(
              part: (controller.battery ??
                      const {
                        'Full': 100,
                        'High': 80,
                        'Normal': 55,
                        'Low': 15,
                        'Critical': 5,
                      }[controller.level] ??
                      0) /
                  100,
              color: color,
            ),
          ),
          if (controller.charging)
            SymbolIcon('bolt', size: size * 1.1, color: color),
          CssText(
            controller.power,
            style: gs(size, weight: 600, lineHeight: 1.2, color: color),
          ),
        ],
      ),
    );
  }
}

class _BatteryPainter extends CustomPainter {
  const _BatteryPainter({required this.part, required this.color});

  final double part;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final line = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = size.height * .12
      ..color = color;
    final fill = Paint()..color = color;
    final body = Rect.fromLTWH(0, 0, size.width * .9, size.height)
        .deflate(line.strokeWidth / 2);
    final corner = Radius.circular(size.height * .25);
    canvas
      ..drawRRect(RRect.fromRectAndRadius(body, corner), line)
      ..drawRect(
        Rect.fromLTWH(size.width * .92, size.height * .3, size.width * .08,
            size.height * .4),
        fill,
      );
    final inner = body.deflate(line.strokeWidth * 1.2);
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(inner.left, inner.top,
            inner.width * part.clamp(0.0, 1.0), inner.height),
        corner / 2,
      ),
      fill,
    );
  }

  @override
  bool shouldRepaint(_BatteryPainter old) =>
      old.part != part || old.color != color;
}

/// A small sign for the controller with the least left. Nothing without one
/// that tells.
class PadBatterySign extends StatelessWidget {
  const PadBatterySign({super.key});

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: controllers,
        builder: (context, _) => switch (controllers.lowest) {
          final lowest? => Padding(
              padding: const EdgeInsets.only(right: 20),
              child: PadPower(lowest, size: 16),
            ),
          null => const SizedBox.shrink(),
        },
      );
}

/// The settings about controllers, and about the devices that play from here.
class ControllerRows extends StatelessWidget {
  const ControllerRows({super.key, required this.steam});

  final bool steam;

  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 8,
        children: [
          ListenableBuilder(
            listenable: controllers,
            builder: (context, _) {
              if (controllers.all.isEmpty) {
                return NoteRow(controllers.loaded
                    ? 'No controller is connected.'
                    : 'Looking for controllers…');
              }
              return Column(
                spacing: 8,
                children: [
                  for (final one in controllers.all) _ControllerRow(one),
                ],
              );
            },
          ),
          if (steam)
            SettingRow(
              padding: const EdgeInsets.fromLTRB(20, 12, 12, 12),
              child: Row(
                spacing: 16,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      spacing: 2,
                      children: [
                        CssText('Phones and TVs',
                            style: gs(16, weight: 500, lineHeight: 22 / 16)),
                        CssText(
                          'Play from this computer with Steam Link, and choose '
                          'which devices may.',
                          style: gs(14,
                              lineHeight: 20 / 14, color: C.onSurfaceVariant),
                        ),
                      ],
                    ),
                  ),
                  CssButton(
                    label: 'Manage',
                    kind: CssButtonKind.tonal,
                    onTap: () => unawaited(openPairedDevices(context)),
                  ),
                ],
              ),
            ),
        ],
      );
}

class _ControllerRow extends StatelessWidget {
  const _ControllerRow(this.controller);

  final Controller controller;

  @override
  Widget build(BuildContext context) => SettingRow(
        padding: const EdgeInsets.fromLTRB(20, 12, 12, 12),
        child: Row(
          spacing: 16,
          children: [
            SymbolIcon('sports_esports', size: 26, color: C.onSurfaceVariant),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 2,
                children: [
                  CssText.raw(
                    controller.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: gs(16, weight: 500, lineHeight: 22 / 16),
                  ),
                  if (controller.power.isNotEmpty)
                    PadPower(controller)
                  else
                    CssText(
                      controller.wireless
                          ? 'It does not tell its battery'
                          : 'Connected with a cable or its own receiver',
                      style: gs(14, color: C.onSurfaceVariant),
                    ),
                ],
              ),
            ),
            CssButton(
              label: 'Test and calibrate',
              kind: CssButtonKind.tonal,
              onTap: () => showDialog<void>(
                context: context,
                barrierColor: fade(C.scrim, .65),
                builder: (_) => ControllerTest(controller),
              ),
            ),
          ],
        ),
      );
}

/// The numbers of Linux for what a controller has.
const _leftX = 0, _leftY = 1, _z = 2, _rightX = 3, _rightY = 4, _rz = 5;
const _gas = 9, _brake = 10, _hatX = 16, _hatY = 17;

/// Where the sticks and triggers of [reading] are. Not every driver puts the
/// right stick in the same place.
({Offset left, Offset right, double l2, double r2}) padSticks(
  PadReading reading,
) {
  final axes = reading.axes;
  double at(int axis) => axes[axis] ?? 0;
  double pulled(int axis, int button) => axes.containsKey(axis)
      ? (at(axis) + 1) / 2
      : reading.buttons.contains(button)
          ? 1
          : 0;
  final usual = axes.containsKey(_rightX);
  return (
    left: Offset(at(_leftX), at(_leftY)),
    right: usual
        ? Offset(at(_rightX), at(_rightY))
        : Offset(at(_z), at(_rz)),
    l2: pulled(usual ? _z : _brake, 0x138),
    r2: pulled(usual ? _rz : _gas, 0x139),
  );
}

/// The names of the buttons that are held, as they are printed on it.
List<String> padButtons(PadReading reading) {
  final kind = reading.kind;
  final letters = switch (kind) {
    PadKind.playstation => const ['Cross', 'Circle', 'Triangle', 'Square'],
    PadKind.nintendo => const ['B', 'A', 'X', 'Y'],
    // Its driver goes by the letter instead of the place.
    _ => const ['A', 'B', 'X', 'Y'],
  };
  final sony = kind == PadKind.playstation;
  final names = {
    0x130: letters[0],
    0x131: letters[1],
    0x133: letters[2],
    0x134: letters[3],
    0x136: sony ? 'L1' : 'LB',
    0x137: sony ? 'R1' : 'RB',
    0x138: sony ? 'L2' : 'LT',
    0x139: sony ? 'R2' : 'RT',
    0x13a: 'View',
    0x13b: 'Menu',
    0x13c: 'Home',
    0x13d: 'L3',
    0x13e: 'R3',
    0x220: 'Up',
    0x221: 'Down',
    0x222: 'Left',
    0x223: 'Right',
  };
  final x = reading.axes[_hatX] ?? 0, y = reading.axes[_hatY] ?? 0;
  return [
    for (final button in reading.buttons.toList()..sort())
      names[button] ?? 'Button ${button - 0x130 + 1}',
    if (y < 0) 'Up',
    if (y > 0) 'Down',
    if (x < 0) 'Left',
    if (x > 0) 'Right',
  ];
}

/// The dead zone that covers how far a stick at rest strayed, which is from 0
/// to 1, with some room.
int deadZoneFor(double strayed) => (strayed * stickRange * 1.4 + 800)
    .round()
    .clamp(leastDeadZone, mostDeadZone);

/// Shows what a controller says, and finds out how far its sticks stray.
class ControllerTest extends StatefulWidget {
  const ControllerTest(this.controller, {super.key, this.calibration});

  final Controller controller;

  /// Where Steam keeps the dead zones. Looked for when there is none.
  final StickCalibration? calibration;

  @override
  State<ControllerTest> createState() => _ControllerTestState();
}

class _ControllerTestState extends State<ControllerTest> {
  /// Only what is drawn listens, so that nothing else is built for it.
  final _reading = ValueNotifier<PadReading?>(null);
  StickCalibration? _calibration;

  /// Null when Steam has nothing about this controller.
  DeadZones? _saved;
  DeadZones _zones = (left: null, right: null);
  bool _loaded = false;
  bool _saving = false;
  String _error = '';

  Timer? _measuring;
  double _strayedLeft = 0;
  double _strayedRight = 0;
  static const _rest = Duration(seconds: 3);

  /// Held to leave, since every button is only shown here.
  Timer? _leaving;

  @override
  void initState() {
    super.initState();
    pads.watch(_onReading);
    unawaited(_load());
  }

  @override
  void dispose() {
    pads.watch(null);
    _measuring?.cancel();
    _leaving?.cancel();
    _reading.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    DeadZones? saved;
    try {
      _calibration = widget.calibration ?? await StickCalibration.open();
      saved = await _calibration
          ?.read(widget.controller.vendor, widget.controller.product);
    } catch (_) {
      // Then they cannot be changed.
    }
    if (!mounted) return;
    setState(() {
      _loaded = true;
      _saved = saved;
      _zones = saved ?? _zones;
    });
  }

  void _onReading(PadReading reading) {
    if (!reading.id.endsWith('/${widget.controller.id}')) return;
    _reading.value = reading;
    if (_measuring != null) {
      final sticks = padSticks(reading);
      _strayedLeft = math.max(_strayedLeft, sticks.left.distance);
      _strayedRight = math.max(_strayedRight, sticks.right.distance);
    }
    if (reading.buttons.contains(0x131)) {
      _leaving ??= Timer(const Duration(milliseconds: 1200), () {
        if (mounted) Navigator.of(context).pop();
      });
    } else {
      _leaving?.cancel();
      _leaving = null;
    }
  }

  void _measure() {
    final now = _reading.value;
    final sticks = now == null ? null : padSticks(now);
    setState(() {
      _error = '';
      _strayedLeft = sticks?.left.distance ?? 0;
      _strayedRight = sticks?.right.distance ?? 0;
      _measuring = Timer(_rest, () {
        if (!mounted) return;
        setState(() {
          _measuring = null;
          // Nobody lets go of a stick and finds it there.
          if (math.max(_strayedLeft, _strayedRight) > .5) {
            _error = 'A stick was moved. Let go of both and try again.';
            return;
          }
          _zones = (
            left: deadZoneFor(_strayedLeft),
            right: deadZoneFor(_strayedRight),
          );
        });
      });
    });
  }

  Future<void> _save() async {
    setState(() {
      _saving = true;
      _error = '';
    });
    try {
      await _calibration!
          .write(widget.controller.vendor, widget.controller.product, _zones);
      _saved = _zones;
    } catch (error) {
      _error = errorText(error);
    }
    if (mounted) setState(() => _saving = false);
  }

  Widget _stick(String name, Offset Function(PadReading) at, int? zone) =>
      Column(
        spacing: 8,
        children: [
          ValueListenableBuilder(
            valueListenable: _reading,
            builder: (context, reading, _) => CustomPaint(
              size: const Size.square(150),
              painter: _StickPainter(
                at: reading == null ? Offset.zero : at(reading),
                zone: (zone ?? 0) / stickRange,
                line: C.outlineVariant,
                area: fade(C.tertiary, .3),
                dot: C.primary,
              ),
            ),
          ),
          CssText(name, style: gs(13, color: C.onSurfaceVariant)),
        ],
      );

  Widget _trigger(String name, double Function(PadReading) at) => Column(
        spacing: 8,
        children: [
          SizedBox(
            width: 22,
            height: 150,
            child: ValueListenableBuilder(
              valueListenable: _reading,
              builder: (context, reading, _) => CustomPaint(
                painter: _TriggerPainter(
                  part: reading == null ? 0 : at(reading),
                  track: C.surfaceContainerHighest,
                  fill: C.primary,
                ),
              ),
            ),
          ),
          CssText(name, style: gs(13, color: C.onSurfaceVariant)),
        ],
      );

  Widget _zone(String name, int? value, ValueChanged<int?> onChange) => Row(
        spacing: 12,
        children: [
          SizedBox(width: 110, child: CssText(name, style: gs(14))),
          Expanded(
            child: Slider(
              value: (value ?? leastDeadZone).toDouble(),
              min: leastDeadZone.toDouble(),
              max: mostDeadZone.toDouble(),
              divisions: (mostDeadZone - leastDeadZone) ~/ 200,
              activeColor: C.primary,
              inactiveColor: C.surfaceContainerHighest,
              onChanged: _saving ? null : (next) => onChange(next.round()),
            ),
          ),
          SizedBox(
            width: 90,
            child: CssText(
              value == null
                  ? 'Automatic'
                  : '${(value * 100 / stickRange).round()}%',
              textAlign: TextAlign.right,
              style: gs(14, color: C.onSurfaceVariant),
            ),
          ),
        ],
      );

  List<Widget> _calibrate() {
    if (!_loaded) return const [];
    if (_saved == null) {
      return const [
        SteamHint(
          'Steam does not know this controller yet, so there are no dead zones '
          'to change. Connect it once while Steam runs.',
        ),
      ];
    }
    final measuring = _measuring != null;
    return [
      _zone('Left stick', _zones.left,
          (next) => setState(() => _zones = (left: next, right: _zones.right))),
      _zone('Right stick', _zones.right,
          (next) => setState(() => _zones = (left: _zones.left, right: next))),
      CssText(
        _saving
            ? 'Steam restarts…'
            : 'How far a stick moves before it counts, in games that get the '
                'controller through Steam. Steam restarts when you save.',
        style: gs(13, lineHeight: 1.4, color: C.onSurfaceVariant),
      ),
      Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          CssButton(
            label: measuring ? 'Leave the sticks alone…' : 'Measure',
            kind: CssButtonKind.tonal,
            enabled: !measuring && !_saving,
            onTap: _measure,
          ),
          CssButton(
            label: 'Automatic',
            kind: CssButtonKind.text,
            enabled: !_saving,
            onTap: () => setState(() => _zones = (left: null, right: null)),
          ),
          CssButton(
            label: 'Save',
            enabled: !_saving && !measuring && _zones != _saved,
            onTap: _save,
          ),
        ],
      ),
    ];
  }

  @override
  Widget build(BuildContext context) => PopDialog(
        backgroundColor: C.surfaceContainer,
        elevation: 0,
        shadowColor: Colors.transparent,
        surfaceTintColor: Colors.transparent,
        shape:
            RoundedRectangleBorder(borderRadius: BorderRadius.circular(S.xl)),
        insetPadding: const EdgeInsets.all(24),
        child: SizedBox(
          width: 620,
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(28, 22, 28, 20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              spacing: 14,
              children: [
                CssText.raw(
                  widget.controller.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: gs(22, weight: 700, color: C.onSurface),
                ),
                CssBox(
                  'pad-test',
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                    children: [
                      _trigger('L2', (reading) => padSticks(reading).l2),
                      _stick('Left stick', (reading) => padSticks(reading).left,
                          _zones.left),
                      _stick('Right stick',
                          (reading) => padSticks(reading).right, _zones.right),
                      _trigger('R2', (reading) => padSticks(reading).r2),
                    ],
                  ),
                ),
                SizedBox(
                  height: 24,
                  child: ValueListenableBuilder(
                    valueListenable: _reading,
                    builder: (context, reading, _) {
                      final held = reading == null
                          ? const <String>[]
                          : padButtons(reading);
                      return CssText(
                        held.isEmpty ? 'Press a button' : held.join('  '),
                        textAlign: TextAlign.center,
                        style: gs(15,
                            weight: 600,
                            color: held.isEmpty
                                ? C.onSurfaceVariant
                                : C.onSurface),
                      );
                    },
                  ),
                ),
                ..._calibrate(),
                if (_error.isNotEmpty)
                  CssText(_error, style: gs(14, color: C.error)),
                Row(
                  children: [
                    Expanded(
                      child: CssText(
                        'Hold B or Circle to close.',
                        style: gs(13, color: C.onSurfaceVariant),
                      ),
                    ),
                    CssButton(
                      label: 'Close',
                      kind: CssButtonKind.text,
                      onTap: () => Navigator.of(context).pop(),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      );
}

class _StickPainter extends CustomPainter {
  const _StickPainter({
    required this.at,
    required this.zone,
    required this.line,
    required this.area,
    required this.dot,
  });

  final Offset at;
  final double zone;
  final Color line;
  final Color area;
  final Color dot;

  @override
  void paint(Canvas canvas, Size size) {
    final middle = size.center(Offset.zero);
    final radius = size.width / 2 - 8;
    final stroke = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5
      ..color = line;
    canvas
      ..drawCircle(middle, radius, stroke)
      ..drawLine(middle.translate(-radius, 0), middle.translate(radius, 0),
          stroke)
      ..drawLine(middle.translate(0, -radius), middle.translate(0, radius),
          stroke)
      ..drawCircle(middle, radius * zone, Paint()..color = area)
      ..drawCircle(middle + at * radius, 7, Paint()..color = dot);
  }

  @override
  bool shouldRepaint(_StickPainter old) =>
      old.at != at || old.zone != zone || old.dot != dot || old.line != line;
}

class _TriggerPainter extends CustomPainter {
  const _TriggerPainter({
    required this.part,
    required this.track,
    required this.fill,
  });

  final double part;
  final Color track;
  final Color fill;

  @override
  void paint(Canvas canvas, Size size) {
    final corner = Radius.circular(size.width / 2);
    final whole = RRect.fromRectAndRadius(Offset.zero & size, corner);
    canvas
      ..drawRRect(whole, Paint()..color = track)
      ..clipRRect(whole)
      ..drawRect(
        Rect.fromLTRB(
            0, size.height * (1 - part.clamp(0.0, 1.0)), size.width, size.height),
        Paint()..color = fill,
      );
  }

  @override
  bool shouldRepaint(_TriggerPainter old) =>
      old.part != part || old.track != track || old.fill != fill;
}
