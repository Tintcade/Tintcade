import 'package:material_ui/material_ui.dart';

import '../css.dart';
import '../steam_deck.dart';
import '../tokens.dart';

class DeviceSigns extends StatelessWidget {
  const DeviceSigns({super.key});

  static IconData _battery(int level, bool charging) => charging
      ? Icons.battery_charging_full_rounded
      : level > 90
          ? Icons.battery_full_rounded
          : level > 70
              ? Icons.battery_5_bar_rounded
              : level > 45
                  ? Icons.battery_4_bar_rounded
                  : level > 20
                      ? Icons.battery_2_bar_rounded
                      : Icons.battery_alert_rounded;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
        valueListenable: device,
        builder: (context, now, _) => Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (now.wifi case final on?)
              Padding(
                padding: const EdgeInsets.only(right: 16),
                child: Semantics(
                  label: on ? 'Wi-Fi' : 'No Wi-Fi',
                  child: Icon(
                    on ? Icons.wifi_rounded : Icons.wifi_off_rounded,
                    size: 22,
                    color: C.onSurfaceVariant,
                  ),
                ),
              ),
            if (now.battery case final level?) ...[
              Icon(
                _battery(level, now.charging),
                size: 22,
                color: level <= 20 && !now.charging
                    ? C.error
                    : C.onSurfaceVariant,
              ),
              const SizedBox(width: 4),
              CssText(
                '$level%',
                style: gs(17, weight: 600, color: C.onSurfaceVariant),
              ),
              const SizedBox(width: 18),
            ],
          ],
        ),
      );
}
