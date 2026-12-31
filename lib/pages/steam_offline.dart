import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../steam.dart';
import '../widgets.dart';
import 'dialogs/steam_loader.dart';

/// Has Steam work without the internet.
class SteamOfflineRow extends StatefulWidget {
  const SteamOfflineRow({
    super.key,
    this.load = steamOffline,
    this.set = setSteamOffline,
  });

  final Future<bool> Function() load;
  final Future<void> Function(bool offline) set;

  @override
  State<SteamOfflineRow> createState() => _SteamOfflineRowState();
}

class _SteamOfflineRowState extends State<SteamOfflineRow> {
  bool _offline = false;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    try {
      final offline = await widget.load();
      if (mounted) setState(() => _offline = offline);
    } catch (_) {
      // Then it is online.
    }
  }

  Future<void> _set(bool offline) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _offline = offline;
    });
    final done =
        await steamChange('Steam offline', () => widget.set(offline));
    if (!mounted) return;
    setState(() {
      _busy = false;
      if (!done) _offline = !offline;
    });
    await _load();
  }

  @override
  Widget build(BuildContext context) => ToggleRow(
        settingsStyle: true,
        label: 'Go offline',
        title: 'Go offline',
        detail: _busy
            ? 'Steam restarts…'
            : 'Play without the internet. Friends, the store, and downloads '
                'rest meanwhile. Steam restarts when you change this.',
        checked: _offline,
        onChanged: (value) => unawaited(_set(value)),
      );
}
