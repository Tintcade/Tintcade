import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../config.dart';
import '../game_detail.dart';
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
  bool _cleaning = false;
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

  Future<void> _cleanSteamFiles() async {
    if (_cleaning) return;
    setState(() => _cleaning = true);
    try {
      final existing = widget.config.startup.steamSource ==
              steamSourceExisting
          ? findExistingSteamRoot()
          : null;
      final root = Directory(existing ?? steamClient.home.path);
      final bytes = await steamCleanupBytes(root: root);
      if (!mounted) return;
      if (bytes <= 0) {
        notifications.notify(
          title: 'Steam cleanup',
          body: 'No Steam cache or update files to remove.',
          icon: 'storage',
        );
        return;
      }
      final size = formatSizeBytes(bytes);
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          elevation: 0,
          shadowColor: Colors.transparent,
          surfaceTintColor: Colors.transparent,
          backgroundColor: C.surfaceContainerHigh,
          title: const Text('Clean Steam files?'),
          content: Text(
            'Remove about $size of Steam caches, logs, shader cache, and unfinished download files? Close Steam first. Steam will rebuild what it needs.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Clean'),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;
      final report = await cleanSteamFiles(root: root);
      if (!mounted) return;
      notifications.notify(
        title: 'Steam files cleaned',
        body: 'Freed ${formatSizeBytes(report.freedBytes)}.',
        icon: 'storage',
      );
    } catch (error) {
      if (!mounted) return;
      notifications.notify(
        title: 'Steam cleanup failed',
        body: errorText(error),
        icon: 'error',
      );
    } finally {
      if (mounted) setState(() => _cleaning = false);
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
      if (Platform.isLinux) {
        rows.add(ToggleRow(
          settingsStyle: true,
          label: 'ProtonDB ratings',
          title: 'ProtonDB ratings',
          detail:
              'Show how well Steam games run on Linux. Looks up the games you see on protondb.com.',
          checked: config.library.protonDb,
          onChanged: (value) {
            change(config.copyWith(
              library: config.library.copyWith(protonDb: value),
            ));
          },
        ));
        rows.add(gap());
      }
      rows.add(ToggleRow(
        settingsStyle: true,
        label: 'Ignore Tintcade system',
        title: 'Ignore Tintcade system',
        detail:
            'Hide the Tintcade library and show games installed by Steam and Epic.',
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
                    'Import games installed in Steam. Tintcade uses their Steam folder and launches them with your selected Steam client.',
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
                    'Epic Games downloads use this folder. Steam games use your Steam library.',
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
      final existingSteam = findExistingSteamRoot();
      if (existingSteam != null) {
        final usingExisting =
            config.startup.steamSource == steamSourceExisting;
        rows.add(SettingRow(
          padding: const EdgeInsets.fromLTRB(20, 12, 12, 12),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text('Steam client',
                        style: gs(16, weight: 500, lineHeight: 22 / 16)),
                    const SizedBox(height: 2),
                    Text(
                      usingExisting
                          ? 'Using your installed Steam at $existingSteam.'
                          : 'Using Tintcade Steam in ${steamClient.home.path}.',
                      style: gs(14,
                          lineHeight: 20 / 14, color: C.onSurfaceVariant),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 16),
              CssButton(
                label: usingExisting
                    ? 'Use Tintcade Steam'
                    : 'Use installed Steam',
                kind: CssButtonKind.tonal,
                onTap: () {
                  change(config.copyWith(
                    startup: config.startup.copyWith(
                      steamSource: usingExisting
                          ? steamSourceIntegrated
                          : steamSourceExisting,
                      steamPromptDone: true,
                    ),
                  ));
                },
              ),
            ],
          ),
        ));
        rows.add(gap());
      }
      rows.add(ToggleRow(
        settingsStyle: true,
        label: 'Start Steam with Tintcade',
        title: 'Start Steam with Tintcade',
        detail:
            'Opens Steam in the background, without a window, so friends, chat, and your games are ready.',
        checked: config.startup.steamAutoStart,
        onChanged: (value) {
          change(config.copyWith(
            startup: config.startup.copyWith(steamAutoStart: value),
          ));
        },
      ));
      rows.add(gap());
      rows.add(ToggleRow(
        settingsStyle: true,
        label: 'Turn off Steam Web Helper',
        title: 'Turn off Steam Web Helper',
        detail:
            'Never let steamwebhelper run while Tintcade is open. Aurelia then starts, installs, and removes your Steam games. Only logging in, and starting games with VAC, still need it for a moment. Steam windows and purchase prompts will not open. Steam restarts when you change this.',
        checked: config.startup.steamWebHelperOff,
        onChanged: (value) {
          change(config.copyWith(
            startup: config.startup.copyWith(steamWebHelperOff: value),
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
                  Text('Steam cleanup',
                      style: gs(16, weight: 500, lineHeight: 22 / 16)),
                  const SizedBox(height: 2),
                  Text(
                    'Remove Steam caches, logs, shader cache, and unfinished download files that Steam can rebuild. Close Steam first.',
                    style: gs(14,
                        lineHeight: 20 / 14, color: C.onSurfaceVariant),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 16),
            CssButton(
              label: _cleaning ? 'Cleaning…' : 'Clean Steam files',
              kind: CssButtonKind.tonal,
              enabled: !_cleaning,
              onTap: _cleanSteamFiles,
            ),
          ],
        ),
      ));
      rows.add(gap());
      rows.add(const _SteamLaunchSettingsPanel());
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

class _SteamLaunchSettingsPanel extends StatefulWidget {
  const _SteamLaunchSettingsPanel();

  @override
  State<_SteamLaunchSettingsPanel> createState() =>
      _SteamLaunchSettingsPanelState();
}

class _SteamLaunchSettingsPanelState
    extends State<_SteamLaunchSettingsPanel> {
  bool _loading = true;
  List<InstalledSteamGame> _games = const [];
  int? _selected;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final games = await installedSteamGames(refresh: true);
      if (!mounted) return;
      setState(() {
        _games = games;
        _selected = games.isEmpty ? null : games.first.appid;
        _loading = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() => _loading = false);
      notifications.notify(
        title: 'Steam launch settings',
        body: errorText(error),
        icon: 'error',
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return SettingRow(
        padding: const EdgeInsets.fromLTRB(20, 12, 12, 12),
        child: Text(
          'Loading Steam games…',
          style: gs(15, color: C.onSurfaceVariant),
        ),
      );
    }
    if (_games.isEmpty) {
      return SettingRow(
        padding: const EdgeInsets.fromLTRB(20, 12, 12, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              'Steam launch settings',
              style: gs(16, weight: 500, lineHeight: 22 / 16),
            ),
            const SizedBox(height: 2),
            Text(
              'No installed Steam games found.',
              style: gs(14, lineHeight: 20 / 14, color: C.onSurfaceVariant),
            ),
          ],
        ),
      );
    }
    final selected = _games.firstWhere(
      (game) => game.appid == _selected,
      orElse: () => _games.first,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SettingRow(
          padding: const EdgeInsets.fromLTRB(20, 12, 12, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                'Steam launch settings',
                style: gs(16, weight: 500, lineHeight: 22 / 16),
              ),
              const SizedBox(height: 2),
              Text(
                'Change Proton and launch options for an installed Steam game.',
                style: gs(14, lineHeight: 20 / 14, color: C.onSurfaceVariant),
              ),
            ],
          ),
        ),
        const SizedBox(height: 8),
        Choice(
          label: 'Steam game',
          options: [for (final game in _games) game.name],
          value: selected.name,
          onChange: (name) {
            for (final game in _games) {
              if (game.name == name) {
                setState(() => _selected = game.appid);
                break;
              }
            }
          },
        ),
        const SizedBox(height: 8),
        SteamLaunchSettings(
          key: ValueKey(selected.appid),
          appid: selected.appid,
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
