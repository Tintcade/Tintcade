import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../css.dart';
import '../steam.dart';
import '../tokens.dart';
import '../widgets.dart';
import 'dialogs/sheet_dialog.dart';
import 'dialogs/steam_loader.dart';
import 'reader.dart';

/// Shows [PairedDevices] as a page.
Future<void> openPairedDevices(BuildContext context) =>
    openSheet(context, 'Phones and TVs', (_) => const PairedDevices());

/// The phones, tablets and televisions that may play from this computer. The
/// running Steam lets them in and out.
class PairedDevices extends StatefulWidget {
  const PairedDevices({super.key});

  @override
  State<PairedDevices> createState() => _PairedDevicesState();
}

class _PairedDevicesState extends State<PairedDevices> {
  final _code = TextEditingController();
  final _pin = TextEditingController();
  List<PairedDevice>? _devices;
  bool _loaded = false;
  bool _pairing = false;
  String _error = '';

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void dispose() {
    _code.dispose();
    _pin.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final now = await steamSettings.read();
    if (!mounted) return;
    setState(() {
      _loaded = true;
      _devices = now?.devices;
    });
  }

  Future<void> _pair() async {
    if (_pairing || _code.text.length != 4) return;
    setState(() {
      _pairing = true;
      _error = '';
    });
    try {
      await steamSettings.pair(_code.text);
      _code.clear();
    } catch (error) {
      _error = '$error';
    }
    if (!mounted) return;
    setState(() => _pairing = false);
    await _load();
  }

  Future<void> _change(Future<void> Function() change) async {
    await steamChange('Remote Play', change);
    await _load();
  }

  Widget _digits(
    TextEditingController controller,
    String hint,
    int most,
    VoidCallback onDone,
  ) =>
      SizedBox(
        width: 180,
        child: TextField(
          controller: controller,
          keyboardType: TextInputType.number,
          inputFormatters: [
            FilteringTextInputFormatter.digitsOnly,
            LengthLimitingTextInputFormatter(most),
          ],
          style: gs(16, color: C.onSurface),
          cursorColor: C.primary,
          decoration: InputDecoration(
            hintText: tr(hint),
            hintStyle: gs(15, color: C.onSurfaceVariant),
            filled: true,
            fillColor: C.surfaceContainerLow,
            isDense: true,
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(S.s),
              borderSide: BorderSide(color: C.outline),
            ),
          ),
          onChanged: (_) => setState(() {}),
          onSubmitted: (_) => onDone(),
        ),
      );

  Widget _section(String title, String detail, Widget child) => SettingRow(
        padding: const EdgeInsets.fromLTRB(20, 14, 16, 14),
        child: Row(
          spacing: 16,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 2,
                children: [
                  CssText(title,
                      style: gs(16, weight: 500, lineHeight: 22 / 16)),
                  CssText(
                    detail,
                    style:
                        gs(14, lineHeight: 20 / 14, color: C.onSurfaceVariant),
                  ),
                ],
              ),
            ),
            child,
          ],
        ),
      );

  List<Widget> _content(List<PairedDevice> devices) => [
        _section(
          'Add a device',
          'Open Steam Link on the phone or TV and choose this computer. Enter '
              'the four digits it shows.',
          Row(
            mainAxisSize: MainAxisSize.min,
            spacing: 8,
            children: [
              _digits(_code, 'Four digits', 4, _pair),
              CssButton(
                label: _pairing ? 'Pairing…' : 'Pair',
                enabled: !_pairing && _code.text.length == 4,
                onTap: _pair,
              ),
            ],
          ),
        ),
        if (_error.isNotEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: CssText(_error, style: gs(14, color: C.error)),
          ),
        _section(
          'Security code',
          'Up to ten digits that a device has to enter every time it plays from '
              'here. Steam does not tell whether there is one.',
          Row(
            mainAxisSize: MainAxisSize.min,
            spacing: 8,
            children: [
              _digits(_pin, 'New code', 10, () {}),
              CssButton(
                label: _pin.text.isEmpty ? 'Remove' : 'Set',
                kind: CssButtonKind.tonal,
                onTap: () {
                  final pin = _pin.text;
                  _pin.clear();
                  unawaited(_change(() => steamSettings.setPin(pin)));
                },
              ),
            ],
          ),
        ),
        const SizedBox(height: 4),
        if (devices.isEmpty)
          const NothingPaired()
        else ...[
          for (final device in devices)
            CssBox(
              'paired-device',
              padding: const EdgeInsets.fromLTRB(20, 10, 12, 10),
              decoration: BoxDecoration(
                color: C.surfaceContainerHigh,
                borderRadius: BorderRadius.circular(S.l),
              ),
              child: Row(
                spacing: 14,
                children: [
                  SymbolIcon('devices', size: 24, color: C.onSurfaceVariant),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        device.name.isEmpty
                            ? CssText('Unnamed device', style: gs(15))
                            : CssText.raw(device.name, style: gs(15)),
                        if (device.streaming)
                          CssText('Playing now',
                              style: gs(13, color: C.online)),
                      ],
                    ),
                  ),
                  CssButton(
                    label: 'Remove',
                    kind: CssButtonKind.text,
                    onTap: () => unawaited(
                      _change(() => steamSettings.unpair(device)),
                    ),
                  ),
                ],
              ),
            ),
          if (devices.length > 1)
            Align(
              alignment: Alignment.centerRight,
              child: CssButton(
                label: 'Remove all',
                kind: CssButtonKind.text,
                onTap: () => unawaited(_change(steamSettings.unpairAll)),
              ),
            ),
        ],
      ];

  @override
  Widget build(BuildContext context) {
    final devices = _devices;
    final Widget content = devices != null
        ? Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 8,
            children: _content(devices),
          )
        : Padding(
            padding: const EdgeInsets.all(24),
            child: SteamHint(_loaded
                ? 'Open Steam to pair a phone or TV.'
                : 'Asking Steam…'),
          );
    return SheetDialog(
      title: 'Phones and TVs',
      width: 720,
      children: [
        InsideScope.has(context)
            ? content
            : Expanded(child: SingleChildScrollView(child: content)),
      ],
    );
  }
}

class NothingPaired extends StatelessWidget {
  const NothingPaired({super.key});

  @override
  Widget build(BuildContext context) => const Padding(
        padding: EdgeInsets.all(24),
        child: SteamHint('No phone or TV is paired with this computer.'),
      );
}
