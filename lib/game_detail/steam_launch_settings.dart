import 'package:material_ui/material_ui.dart';

import '../css.dart';
import '../notifications.dart';
import '../platform.dart' show errorText;
import '../steam.dart';
import '../tokens.dart';
import '../widgets.dart';

class SteamLaunchSettings extends StatefulWidget {
  const SteamLaunchSettings({super.key, required this.appid});

  final int appid;

  @override
  State<SteamLaunchSettings> createState() => _SteamLaunchSettingsState();
}

class _SteamLaunchSettingsState extends State<SteamLaunchSettings> {
  final TextEditingController _options = TextEditingController();
  List<SteamProtonTool> _tools = const [];
  String? _proton;
  String? _initialProton;
  String _initialOptions = '';
  bool _loading = true;
  bool _saving = false;
  bool _available = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(covariant SteamLaunchSettings oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.appid != widget.appid) _load();
  }

  @override
  void dispose() {
    _options.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _available = true;
    });
    try {
      final root = await selectedSteamRoot();
      final settings =
          await readSteamGameLaunchSettings(widget.appid, root: root);
      final tools = scanSteamProtonTools(root);
      final proton = settings.proton;
      if (proton != null && !tools.any((tool) => tool.name == proton)) {
        tools.insert(
          0,
          SteamProtonTool(name: proton, displayName: proton),
        );
      }
      if (!mounted) return;
      setState(() {
        _tools = tools;
        _proton = proton;
        _initialProton = proton;
        _initialOptions = settings.launchOptions;
        _options.text = settings.launchOptions;
        _loading = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _available = false;
      });
      notifications.notify(
        title: 'Steam settings',
        body: errorText(error),
        icon: 'error',
      );
    }
  }

  List<String> get _protonOptions => [
        'Default',
        for (final tool in _tools) tool.displayName,
      ];

  String get _protonLabel {
    final proton = _proton;
    if (proton == null) return 'Default';
    for (final tool in _tools) {
      if (tool.name == proton) return tool.displayName;
    }
    return proton;
  }

  bool get _dirty =>
      _proton != _initialProton || _options.text.trim() != _initialOptions;

  Future<void> _save() async {
    if (_saving || !_dirty) return;
    setState(() => _saving = true);
    final options = _options.text.trim();
    try {
      await saveSteamGameLaunchSettings(
        widget.appid,
        proton: _proton,
        launchOptions: options,
      );
      if (!mounted) return;
      setState(() {
        _initialProton = _proton;
        _initialOptions = options;
        _options.text = options;
      });
      notifications.notify(
        title: 'Steam settings',
        body: 'Saved Proton and launch options.',
        icon: 'settings',
      );
    } catch (error) {
      if (!mounted) return;
      notifications.notify(
        title: 'Steam settings',
        body: errorText(error),
        icon: 'error',
      );
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 12),
        child: CssText(
          'Loading Steam settings…',
          style: gs(14, color: C.onSurfaceVariant),
        ),
      );
    }
    if (!_available) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Choice(
          label: 'Proton version',
          options: _protonOptions,
          value: _protonLabel,
          onChange: (label) {
            String? proton;
            if (label != 'Default') {
              for (final tool in _tools) {
                if (tool.displayName == label) {
                  proton = tool.name;
                  break;
                }
              }
              proton ??= label;
            }
            setState(() => _proton = proton);
          },
        ),
        const SizedBox(height: 8),
        SettingRow(
          padding: const EdgeInsets.fromLTRB(20, 12, 12, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              CssText(
                'Launch options',
                style: gs(16, weight: 500, lineHeight: 22 / 16),
              ),
              const SizedBox(height: 2),
              CssText(
                'Steam launch options for this game. Use %command% to wrap the game '
                'command. If Steam is open, it restarts when you save.',
                style: gs(14, lineHeight: 20 / 14, color: C.onSurfaceVariant),
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _options,
                      style: gs(15, color: C.onSurface),
                      cursorColor: C.primary,
                      decoration: InputDecoration(
                        hintText: '%command%',
                        hintStyle: gs(15, color: C.onSurfaceVariant),
                        filled: true,
                        fillColor: C.surfaceContainerLow,
                        isDense: true,
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 10,
                        ),
                        enabledBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(S.s),
                          borderSide:
                              BorderSide(color: C.outline, width: 1),
                        ),
                        focusedBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(S.s),
                          borderSide:
                              BorderSide(color: C.primary, width: 2),
                        ),
                      ),
                      onChanged: (_) => setState(() {}),
                      onSubmitted: (_) => _save(),
                    ),
                  ),
                  const SizedBox(width: 12),
                  CssButton(
                    label: _saving ? 'Saving…' : 'Save',
                    kind: CssButtonKind.tonal,
                    enabled: _dirty && !_saving,
                    onTap: _save,
                  ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }
}
