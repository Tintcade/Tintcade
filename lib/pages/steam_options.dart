import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../css.dart';
import '../game_library.dart' show formatSizeBytes;
import '../l10n/l10n.dart' show words;
import '../steam.dart';
import '../tokens.dart';
import '../widgets.dart';
import 'dialogs/steam_loader.dart';

/// A line that says something, where a setting would be.
class NoteRow extends StatelessWidget {
  const NoteRow(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) => SettingRow(
        child: Align(
          alignment: Alignment.centerLeft,
          child: CssText(
            text,
            style: gs(14, lineHeight: 20 / 14, color: C.onSurfaceVariant),
          ),
        ),
      );
}

/// From where Steam downloads, and what it does with shaders. Steam keeps
/// these itself.
class SteamDownloadOptions extends StatefulWidget {
  const SteamDownloadOptions({super.key, this.regions = steamRegions});

  final Future<List<SteamRegion>> Function({String language}) regions;

  @override
  State<SteamDownloadOptions> createState() => _SteamDownloadOptionsState();
}

class _SteamDownloadOptionsState extends State<SteamDownloadOptions> {
  SteamOptions? _now;
  List<SteamRegion> _regions = const [];

  /// The region that waits for the next start of Steam.
  bool _later = false;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    final now = await steamSettings.read();
    var regions = _regions;
    if (now?.region != null && regions.isEmpty) {
      try {
        regions = await widget.regions(language: words.language);
      } catch (_) {
        // Then there is no choice.
      }
    }
    if (!mounted) return;
    setState(() {
      _now = now;
      _regions = regions;
    });
  }

  Future<void> _change(Future<void> Function() change) async {
    await steamChange('Steam settings', change);
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    final now = _now;
    // The row about the speed limit already says that Steam is closed.
    if (now == null) return const SizedBox.shrink();
    final region =
        _regions.where((region) => region.id == now.region).firstOrNull;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 8,
      children: [
        if (region != null) ...[
          Choice(
            label: 'Download region',
            options: [for (final region in _regions) region.name],
            value: region.name,
            onChange: (name) {
              final next = _regions.firstWhere((region) => region.name == name);
              setState(() => _later = true);
              unawaited(_change(() => steamSettings.setRegion(next.id)));
            },
          ),
          if (_later)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: CssText(
                'Steam uses the region once it is started again.',
                style: gs(13, color: C.onSurfaceVariant),
              ),
            ),
        ],
        if (now.shaders case final on?)
          ToggleRow(
            settingsStyle: true,
            label: 'Shader pre-caching',
            title: 'Shader pre-caching',
            detail: now.shaderSize > 0
                ? 'Steam gets shaders that fit your graphics card before you '
                    'play, so games stutter less. '
                    'They take ${formatSizeBytes(now.shaderSize)} now.'
                : 'Steam gets shaders that fit your graphics card before you '
                    'play, so games stutter less.',
            checked: on,
            onChanged: (value) =>
                unawaited(_change(() => steamSettings.setShaders(value))),
          ),
        if (now.shaderWork case final on? when now.shaders ?? false)
          ToggleRow(
            settingsStyle: true,
            label: 'Prepare shaders in the background',
            title: 'Prepare shaders in the background',
            detail: 'Games start sooner, but the processor works while you do '
                'not play.',
            checked: on,
            onChanged: (value) =>
                unawaited(_change(() => steamSettings.setShaderWork(value))),
          ),
      ],
    );
  }
}

/// What Steam tells about, on every computer of the account.
class SteamNoticeRows extends StatefulWidget {
  const SteamNoticeRows({
    super.key,
    this.load = steamNoticePreferences,
    this.set = setSteamNotice,
  });

  final Future<Map<int, int>> Function() load;
  final Future<int> Function(int kind, int targets, bool on) set;

  @override
  State<SteamNoticeRows> createState() => _SteamNoticeRowsState();
}

class _SteamNoticeRowsState extends State<SteamNoticeRows> {
  Map<int, int>? _targets;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    Map<int, int>? targets;
    try {
      targets = await widget.load();
    } catch (_) {
      // Steam is closed.
    }
    if (!mounted) return;
    setState(() {
      _targets = targets;
      _failed = targets == null;
    });
  }

  Future<void> _set(int kind, bool on) async {
    final before = _targets![kind] ?? 0;
    // Shown at once, and put back when Steam does not take it.
    setState(() => _targets![kind] = on ? before | 9 : before & ~9);
    var now = before;
    await steamChange(
      'Steam notifications',
      () async => now = await widget.set(kind, before, on),
    );
    if (mounted) setState(() => _targets![kind] = now);
  }

  @override
  Widget build(BuildContext context) {
    final targets = _targets;
    if (targets == null) {
      return NoteRow(_failed
          ? 'Open Steam to choose what it tells you about.'
          : 'Asking Steam…');
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 8,
      children: [
        for (final MapEntry(key: kind, value: name) in steamNoticeKinds.entries)
          if (targets[kind] case final where?)
            ToggleRow(
              settingsStyle: true,
              label: name,
              checked: steamNoticeOn(where),
              onChanged: (on) => unawaited(_set(kind, on)),
            ),
      ],
    );
  }
}
