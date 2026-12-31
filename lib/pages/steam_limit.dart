import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../config.dart';
import '../css.dart';
import '../notifications.dart';
import '../platform.dart' show errorText;
import '../steam.dart';
import '../tokens.dart';
import '../widgets.dart';

String hourLabel(int hour) => '${'$hour'.padLeft(2, '0')}:00';

/// Steam only updates games by itself in these hours. When it is closed only
/// Tintcade keeps to them, until the setting is changed again.
Future<void> tellSteamHours(DownloadHours hours) async {
  try {
    await steamApps.setHours(on: hours.on, from: hours.from, to: hours.to);
  } catch (error) {
    notifications.notify(
      title: 'Steam does not know the hours',
      body: errorText(error),
      icon: 'error',
    );
  }
}

const _none = 'Unlimited';

/// Stores count in kilobits.
const _kilobits = 8000;

String _label(int kilobits) {
  if (kilobits <= 0) return _none;
  final speed = kilobits / _kilobits;
  return '${speed == speed.roundToDouble() ? speed.round() : speed.toStringAsFixed(1)} MB/s';
}

/// A choice of download speeds, with [limit] when it is another one.
class SpeedChoice extends StatelessWidget {
  const SpeedChoice({
    super.key,
    required this.label,
    required this.limit,
    required this.onChange,
  });

  static const _steps = [1, 2, 5, 10, 25, 50, 100];

  final String label;
  final int limit;
  final ValueChanged<int> onChange;

  @override
  Widget build(BuildContext context) {
    final speeds = {0, for (final step in _steps) step * _kilobits, limit};
    return Choice(
      label: label,
      options: [for (final speed in speeds.toList()..sort()) _label(speed)],
      value: _label(limit),
      onChange: (label) =>
          onChange(speeds.firstWhere((speed) => _label(speed) == label)),
    );
  }
}

/// How fast Steam may download, which Steam itself keeps.
class SteamLimitRow extends StatefulWidget {
  const SteamLimitRow({super.key});

  @override
  State<SteamLimitRow> createState() => _SteamLimitRowState();
}

class _SteamLimitRowState extends State<SteamLimitRow> {
  bool _loaded = false;
  int? _limit;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    final limit = (await steamApps.downloads())?.limit;
    if (!mounted) return;
    setState(() {
      _loaded = true;
      _limit = limit;
    });
  }

  Future<void> _set(int kilobits) async {
    try {
      await steamApps.setLimit(kilobits);
    } catch (error) {
      notifications.notify(
        title: 'Could not change the limit',
        body: errorText(error),
        icon: 'error',
      );
    }
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    final limit = _limit;
    if (limit == null) {
      return SettingRow(
        child: Align(
          alignment: Alignment.centerLeft,
          child: CssText(
            _loaded
                ? 'Open Steam to limit how fast it downloads.'
                : 'Asking Steam…',
            style: gs(14, lineHeight: 20 / 14, color: C.onSurfaceVariant),
          ),
        ),
      );
    }
    return SpeedChoice(
      label: 'Steam speed limit',
      limit: limit,
      onChange: (limit) => unawaited(_set(limit)),
    );
  }
}
