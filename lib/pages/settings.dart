import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../config.dart';
import '../game_library.dart';
import '../notifications.dart';
import '../paths.dart';
import '../platform.dart' show errorText;
import '../steam.dart';
import '../tokens.dart';
import '../widgets.dart';

const _settingsTabs = [
  ('appearance', 'Appearance'),
  ('library', 'Library'),
  ('sound', 'Sound'),
  ('startup', 'Startup'),
];

class SettingsView extends StatefulWidget {
  const SettingsView({
    super.key,
    required this.config,
    required this.onChange,
    required this.onReloadLibrary,
  });

  final Config config;
  final ValueChanged<Config> onChange;
  final VoidCallback onReloadLibrary;

  @override
  State<SettingsView> createState() => _SettingsViewState();
}

class _SettingsViewState extends State<SettingsView>
    with TickerProviderStateMixin {
  String _tab = 'appearance';
  bool _leaving = false;
  bool _importing = false;
  Timer? _leaveTimer;
  late final AnimationController _tabIn = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 220),
  )..forward();
  late final AnimationController _leave = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 140),
  );

  @override
  void dispose() {
    _leaveTimer?.cancel();
    _tabIn.dispose();
    _leave.dispose();
    super.dispose();
  }

  void _go(String next) {
    if (next == _tab || _leaving) return;
    setState(() => _leaving = true);
    _leave.forward(from: 0);
    _leaveTimer?.cancel();
    _leaveTimer = Timer(const Duration(milliseconds: 140), () {
      if (!mounted) return;
      setState(() {
        _tab = next;
        _leaving = false;
      });
      _leave.value = 0;
      _tabIn.forward(from: 0);
    });
  }

  Future<void> _importSteamGames() async {
    if (_importing) return;
    setState(() {
      _importing = true;
    });
    try {
      final games = await importInstalledSteamGames();
      if (!mounted) return;
      final message = games.isEmpty
          ? 'No installed Steam games found.'
          : 'Imported ${games.length} installed Steam game${games.length == 1 ? '' : 's'}.';
      notifications.notify(
        title: games.isEmpty ? 'Steam import' : 'Steam games imported',
        body: message,
        icon: 'download',
      );
      widget.onReloadLibrary();
    } catch (error) {
      final message = errorText(error);
      notifications.notify(
        title: 'Steam import failed',
        body: message,
        icon: 'error',
      );
    } finally {
      if (mounted) setState(() => _importing = false);
    }
  }

  Future<void> _openAppsFolder() async {
    try {
      await openTintcadeAppsFolder();
    } catch (error) {
      notifications.notify(
        title: 'Tintcade games folder',
        body: errorText(error),
        icon: 'error',
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final config = widget.config;
    final void Function(Config) change = widget.onChange;

    final rows = <Widget>[];
    Widget gap() => const SizedBox(height: 8);

    if (_tab == 'appearance') {
      rows.add(ToggleRow(
        settingsStyle: true,
        label: 'Dynamic color',
        title: 'Dynamic color',
        detail: 'Use colors from your wallpaper.',
        checked: config.appearance.accentSource == 'Wallpaper',
        onChanged: (_) {
          change(config.copyWith(
            appearance: config.appearance.copyWith(
              accentSource: config.appearance.accentSource == 'Wallpaper'
                  ? 'Custom color'
                  : 'Wallpaper',
            ),
          ));
        },
      ));
      rows.add(gap());
      rows.add(Choice(
        label: 'Game background',
        options: gameBackgroundModes,
        value: config.appearance.gameBackgroundMode,
        onChange: (mode) {
          change(config.copyWith(
            appearance:
                config.appearance.copyWith(gameBackgroundMode: mode),
          ));
        },
      ));
      rows.add(gap());
      rows.add(ToggleRow(
        settingsStyle: true,
        label: 'Logo on the right',
        title: 'Logo on the right',
        detail:
            'Move the game logo to the right side of the details header and fill its height.',
        checked: config.appearance.logoOnRight,
        onChanged: (value) {
          change(config.copyWith(
            appearance: config.appearance.copyWith(logoOnRight: value),
          ));
        },
      ));
      rows.add(gap());
      rows.add(ToggleRow(
        settingsStyle: true,
        label: 'Use Steam art for Epic games',
        title: 'Use Steam art for Epic games',
        detail: 'Use Steam covers, backgrounds, and game details when the game is on Steam.',
        checked: config.library.steamArtForEpic,
        onChanged: (value) {
          change(config.copyWith(
            library: config.library.copyWith(steamArtForEpic: value),
          ));
        },
      ));
    } else if (_tab == 'library') {
      rows.add(ToggleRow(
        settingsStyle: true,
        label: 'Ignore Tintcade system',
        title: 'Ignore Tintcade system',
        detail:
            'Hide the Tintcade library and use games installed by Steam and Epic with their launchers.',
        checked: config.library.ignoreTintcadeSystem,
        onChanged: (value) {
          change(config.copyWith(
            library: config.library.copyWith(ignoreTintcadeSystem: value),
          ));
        },
      ));
      rows.add(gap());
      rows.add(SettingRow(
        padding: const EdgeInsets.fromLTRB(20, 12, 12, 12),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text('Installed Steam games',
                      style: gs(16, weight: 500, lineHeight: 22 / 16)),
                  const SizedBox(height: 2),
                  Text(
                    'Import games installed in Steam. Tintcade uses their Steam folder and launches them with Steam.',
                    style: gs(14,
                        lineHeight: 20 / 14, color: C.onSurfaceVariant),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 16),
            CssButton(
              label: _importing ? 'Importing…' : 'Import installed Steam games',
              kind: CssButtonKind.tonal,
              enabled: !_importing,
              onTap: _importSteamGames,
            ),
          ],
        ),
      ));
      rows.add(gap());
      rows.add(SettingRow(
        padding: const EdgeInsets.fromLTRB(20, 12, 12, 12),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text('Tintcade games folder',
                      style: gs(16, weight: 500, lineHeight: 22 / 16)),
                  const SizedBox(height: 2),
                  Text(
                    'Downloads will use this folder. Installed Steam games keep using their Steam folder.',
                    style: gs(14,
                        lineHeight: 20 / 14, color: C.onSurfaceVariant),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    tintcadeAppsDir().path,
                    style: gs(13, color: C.onSurfaceVariant),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 16),
            CssButton(
              label: 'Open folder',
              kind: CssButtonKind.tonal,
              onTap: _openAppsFolder,
            ),
          ],
        ),
      ));
      rows.add(gap());
      rows.add(_SteamGridDbRow(
        apiKey: config.library.steamGridDbKey,
        onSave: (key) {
          change(config.copyWith(
            library: config.library.copyWith(steamGridDbKey: key),
          ));
        },
      ));
    } else if (_tab == 'sound') {
      rows.add(ToggleRow(
        settingsStyle: true,
        label: 'Background music',
        title: 'Background music',
        detail: 'Play music while you browse.',
        checked: config.home.backgroundMusic,
        onChanged: (value) {
          change(config.copyWith(
            home: config.home.copyWith(backgroundMusic: value),
          ));
        },
      ));
      rows.add(gap());
      rows.add(ToggleRow(
        settingsStyle: true,
        label: 'UI sounds',
        title: 'UI sounds',
        detail: 'Play quiet sounds for clicks and toggles.',
        checked: config.soundUiSounds,
        onChanged: (value) {
          change(config.copyWith(soundUiSounds: value));
        },
      ));
      rows.add(gap());
      rows.add(ToggleRow(
        settingsStyle: true,
        label: 'Notifications',
        title: 'Notifications',
        detail: 'Show alerts for game launches, imports, and account changes.',
        checked: config.soundNotifications,
        onChanged: (value) {
          change(config.copyWith(soundNotifications: value));
        },
      ));
    } else {
      rows.add(ToggleRow(
        settingsStyle: true,
        label: 'Start with computer',
        title: 'Start with computer',
        detail: 'Open Tintcade when you sign in.',
        checked: config.startup.openAtLogin,
        onChanged: (value) {
          change(config.copyWith(
            startup: config.startup.copyWith(openAtLogin: value),
          ));
        },
      ));
      rows.add(gap());
      rows.add(ToggleRow(
        settingsStyle: true,
        label: 'Start in Big Picture',
        title: 'Start in Big Picture',
        detail: 'Open straight into couch mode.',
        checked: config.startInBigPicture,
        onChanged: (value) {
          change(config.copyWith(startInBigPicture: value));
        },
      ));
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'Settings',
          style: gs(32,
              weight: 500,
              lineHeight: 1.2,
              letterSpacingEm: -0.035,
              color: C.onSurface),
        ),
        const SizedBox(height: 20),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final tab in _settingsTabs)
              ChipButton(
                label: tab.$2,
                selected: _tab == tab.$1,
                onTap: () => _go(tab.$1),
              ),
          ],
        ),
        const SizedBox(height: 20),
        AnimatedBuilder(
          animation: Listenable.merge([_tabIn, _leave]),
          builder: (context, child) {
            final opacity = _leaving
                ? 1 - M.easeIn.transform(_leave.value)
                : M.easeOut.transform(_tabIn.value);
            return Opacity(
              opacity: opacity.clamp(0.0, 1.0),
              child: IgnorePointer(ignoring: _leaving, child: child),
            );
          },
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: rows,
          ),
        ),
      ],
    );
  }
}

class _SteamGridDbRow extends StatefulWidget {
  const _SteamGridDbRow({required this.apiKey, required this.onSave});

  final String apiKey;
  final ValueChanged<String> onSave;

  @override
  State<_SteamGridDbRow> createState() => _SteamGridDbRowState();
}

class _SteamGridDbRowState extends State<_SteamGridDbRow> {
  late final TextEditingController _controller =
      TextEditingController(text: widget.apiKey);

  @override
  void didUpdateWidget(covariant _SteamGridDbRow oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.apiKey != widget.apiKey &&
        _controller.text.trim() != widget.apiKey) {
      _controller.text = widget.apiKey;
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _save() {
    final key = _controller.text.trim();
    if (key == widget.apiKey) return;
    widget.onSave(key);
  }

  @override
  Widget build(BuildContext context) {
    final dirty = _controller.text.trim() != widget.apiKey;
    return SettingRow(
      padding: const EdgeInsets.fromLTRB(20, 12, 12, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text('SteamGridDB artwork',
              style: gs(16, weight: 500, lineHeight: 22 / 16)),
          const SizedBox(height: 2),
          LinkText(
            'Paste your SteamGridDB API key to pick covers and backgrounds from SteamGridDB. Get a key at steamgriddb.com/profile/preferences.',
            style: gs(14, lineHeight: 20 / 14, color: C.onSurfaceVariant),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _controller,
                  style: gs(15, color: C.onSurface),
                  cursorColor: C.primary,
                  decoration: InputDecoration(
                    hintText: 'SteamGridDB API key',
                    hintStyle: gs(15, color: C.onSurfaceVariant),
                    filled: true,
                    fillColor: C.surfaceContainerLow,
                    isDense: true,
                    contentPadding: const EdgeInsets.symmetric(
                        horizontal: 12, vertical: 10),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(S.s),
                      borderSide: const BorderSide(color: C.outline, width: 1),
                    ),
                    focusedBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(S.s),
                      borderSide: const BorderSide(color: C.primary, width: 2),
                    ),
                  ),
                  onChanged: (_) => setState(() {}),
                  onSubmitted: (_) => _save(),
                ),
              ),
              const SizedBox(width: 12),
              CssButton(
                label: 'Save',
                kind: CssButtonKind.tonal,
                enabled: dirty,
                onTap: _save,
              ),
            ],
          ),
        ],
      ),
    );
  }
}
