import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../css.dart';
import '../notifications.dart';
import '../steam.dart';
import '../tokens.dart';
import '../widgets.dart';
import 'dialogs/picker_dialog.dart';
import 'dialogs/steam_loader.dart';

/// What Steam downloads on the user's other computers.
class OtherComputers extends StatefulWidget {
  const OtherComputers({
    super.key,
    this.load = otherSteamComputers,
    this.games = remoteSteamGames,
    this.switchDownloads = setComputerDownloads,
  });

  final Future<List<OtherComputer>> Function() load;
  final Future<RemoteGames> Function(String computer) games;
  final Future<void> Function(String computer, bool on) switchDownloads;

  @override
  State<OtherComputers> createState() => _OtherComputersState();
}

class _OtherComputersState extends State<OtherComputers> {
  List<OtherComputer> _computers = const [];
  final _games = <String, RemoteGames>{};
  Timer? _again;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void dispose() {
    _again?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final computers = await widget.load();
      if (!mounted) return;
      setState(() => _computers = computers);
      for (final computer in computers) {
        final games = await widget.games(computer.id);
        if (!mounted) return;
        setState(() => _games[computer.id] = games);
      }
    } catch (_) {
      // Steam is closed, or the other one went away.
    }
    if (!mounted || _computers.isEmpty) return;
    final busy = _games.values.any((games) => games.downloads.isNotEmpty);
    _again = Timer(Duration(seconds: busy ? 10 : 60), _load);
  }

  Future<void> _switch(OtherComputer computer, bool on) async {
    final done = await steamChange(
        computer.name, () => widget.switchDownloads(computer.id, on));
    if (!done || !mounted) return;
    _again?.cancel();
    await _load();
  }

  Widget _computer(OtherComputer computer) {
    final downloads = _games[computer.id]?.downloads ?? const [];
    final paused =
        downloads.isNotEmpty && downloads.every((item) => item.paused);
    return CssBox(
      'other-computer',
      margin: const EdgeInsets.only(top: 8),
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
      decoration: BoxDecoration(
        color: C.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(S.l),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 10,
        children: [
          Row(
            children: [
              SymbolIcon('computer', size: 24, color: C.onSurfaceVariant),
              const SizedBox(width: 14),
              Expanded(
                child: CssText(
                  '${computer.name} · ${computer.system}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: gs(16, weight: 600, color: C.onSurface),
                ),
              ),
              if (downloads.isNotEmpty)
                CssButton(
                  label: paused ? 'Resume' : 'Pause',
                  icon: paused ? 'play_arrow' : 'pause',
                  iconSize: 18,
                  kind: CssButtonKind.tonal,
                  onTap: () => unawaited(_switch(computer, paused)),
                )
              else
                CssText('No downloads',
                    style: gs(14, color: C.onSurfaceVariant)),
            ],
          ),
          for (final item in downloads)
            Row(
              spacing: 14,
              children: [
                Expanded(
                  child: CssText.raw(
                    item.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: gs(14, color: C.onSurface),
                  ),
                ),
                SizedBox(
                  width: 180,
                  child: LinearProgressIndicator(
                    value: item.progress,
                    minHeight: 6,
                    borderRadius: BorderRadius.circular(S.full),
                    color: C.primary,
                    backgroundColor: C.surfaceContainerHighest,
                  ),
                ),
                SizedBox(
                  width: 44,
                  child: CssText(
                    '${(item.progress * 100).round()}%',
                    textAlign: TextAlign.end,
                    style: gs(13, color: C.onSurfaceVariant),
                  ),
                ),
              ],
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) => _computers.isEmpty
      ? const SizedBox.shrink()
      : Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.only(top: 18),
              child: CssText(
                'Your other computers',
                style: gs(18, weight: 500, lineHeight: 24 / 18),
              ),
            ),
            for (final computer in _computers) _computer(computer),
          ],
        );
}

/// Installs a game on another computer of the user.
class InstallElsewhereDialog extends StatelessWidget {
  const InstallElsewhereDialog({
    super.key,
    required this.appid,
    required this.title,
    this.load = otherSteamComputers,
    this.install = installOnComputer,
  });

  final int appid;
  final String title;
  final Future<List<OtherComputer>> Function() load;
  final Future<void> Function(String computer, int appid) install;

  @override
  Widget build(BuildContext context) => PickerDialog(
        title: 'Install on another computer',
        description: title,
        children: [
          SteamLoader(
            load: load,
            builder: (context, computers, _) => computers.isEmpty
                ? const SteamHint('Steam runs on none of your other computers '
                    'at the moment.')
                : Column(
                    children: [
                      for (final computer in computers)
                        PickerOption(
                          label: computer.name,
                          leading: SymbolIcon('computer',
                              size: 22, color: C.onSurfaceVariant),
                          onTap: () async {
                            Navigator.pop(context);
                            if (await steamChange(computer.name,
                                () => install(computer.id, appid))) {
                              notifications.notify(
                                title: title,
                                body: 'Installs on ${computer.name}.',
                                icon: 'download',
                              );
                            }
                          },
                        ),
                    ],
                  ),
          ),
        ],
      );
}
