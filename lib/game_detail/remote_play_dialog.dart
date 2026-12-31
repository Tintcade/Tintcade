import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../css.dart';
import '../pages/dialogs/picker_dialog.dart';
import '../pages/paired_devices.dart' show openPairedDevices;
import '../platform.dart' show errorText;
import '../steam.dart';
import '../tokens.dart';
import '../widgets.dart';

/// Plays a game from another of the user's computers. With [start] it begins
/// with that one right away.
class RemotePlayDialog extends StatefulWidget {
  const RemotePlayDialog({
    super.key,
    required this.appid,
    required this.title,
    this.start,
  });

  final int appid;
  final String title;
  final RemoteComputer? start;

  @override
  State<RemotePlayDialog> createState() => _RemotePlayDialogState();
}

class _RemotePlayDialogState extends State<RemotePlayDialog> {
  RemotePlay? _remote;
  bool _loading = true;
  String? _starting;
  String _error = '';
  late final Timer _again;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
    // Computers come and go while it is open.
    _again = Timer.periodic(
      const Duration(seconds: 5),
      (_) => unawaited(_load()),
    );
    if (widget.start case final computer?) unawaited(_stream(computer));
  }

  @override
  void dispose() {
    _again.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    final remote = await steamRemote.look(widget.appid);
    if (!mounted) return;
    setState(() {
      _remote = remote;
      _loading = false;
    });
  }

  Future<void> _try(Future<void> Function() change) async {
    setState(() => _error = '');
    try {
      await change();
    } catch (error) {
      if (mounted) setState(() => _error = errorText(error));
    }
  }

  Future<void> _stream(RemoteComputer computer) async {
    if (_starting != null) return;
    _starting = computer.id;
    await _try(() async {
      await steamRemote.stream(computer, widget.appid);
      if (mounted) Navigator.of(context).pop();
    });
    if (mounted) setState(() => _starting = null);
  }

  Widget _row(RemoteComputer computer) => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: SettingRow(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          child: Row(
            children: [
              SymbolIcon('computer', size: 22, color: C.onSurfaceVariant),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    CssText.raw(
                      computer.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: gs(16, weight: 600, lineHeight: 22 / 16),
                    ),
                    CssText(
                      _starting == computer.id ? 'Starting…' : computer.note,
                      style: gs(13, color: C.onSurfaceVariant),
                    ),
                  ],
                ),
              ),
              if (computer.streaming)
                CssButton(
                  label: 'Stop',
                  kind: CssButtonKind.text,
                  onTap: () => unawaited(
                    _try(() => steamRemote.stop(computer).then((_) => _load())),
                  ),
                )
              else if (computer.ready)
                CssButton(
                  label: 'Stream',
                  kind: CssButtonKind.tonal,
                  enabled: _starting == null,
                  onTap: () => unawaited(_stream(computer)),
                ),
            ],
          ),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final remote = _remote;
    return PickerDialog(
      title: 'Play ${widget.title} from another computer',
      description: _loading
          ? 'Asking Steam…'
          : remote == null
              ? 'Open Steam to see your other computers.'
              : remote.blocked
                  ? 'Whoever manages this computer turned Remote Play off.'
                  : 'The game runs there, and you play it here.',
      close: 'Close',
      children: [
        if (remote != null && !remote.blocked) ...[
          for (final computer in remote.computers) _row(computer),
          if (remote.enabled && remote.computers.isEmpty)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: CssText(
                'No other computer is online. Open Steam there with the same '
                'account, and turn Remote Play on in its settings.',
                style: gs(14, lineHeight: 20 / 14, color: C.onSurfaceVariant),
              ),
            ),
          ToggleRow(
            settingsStyle: true,
            label: 'Remote Play',
            title: 'Remote Play',
            detail: 'Lets Steam stream games between your computers.',
            checked: remote.enabled,
            onChanged: (on) => unawaited(
              _try(() => steamRemote.setEnabled(on).then((_) => _load())),
            ),
          ),
          const SizedBox(height: 8),
          Align(
            alignment: Alignment.centerLeft,
            child: CssButton(
              label: 'Paired devices',
              icon: 'devices',
              kind: CssButtonKind.text,
              onTap: () => unawaited(openPairedDevices(context)),
            ),
          ),
        ],
        if (_error.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 10),
            child: CssText(_error, style: gs(14, color: C.error)),
          ),
      ],
    );
  }
}
