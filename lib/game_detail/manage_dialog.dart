import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../css.dart';
import '../pages/backup.dart';
import '../pages/cloud_files.dart';
import '../pages/epic_saves.dart';
import '../game_library.dart';
import '../pages/dialogs/install_dialog.dart';
import '../pages/dialogs/picker_dialog.dart';
import '../platform.dart' show errorText;
import '../steam.dart';
import '../store_install.dart';
import '../tokens.dart';
import '../widgets.dart';

/// Files, version, DLC and cloud of an installed game. What goes into the
/// download queue is given to [onJob].
class ManageDialog extends StatefulWidget {
  const ManageDialog({super.key, required this.game, required this.onJob});

  final Game game;
  final ValueChanged<InstallJob> onJob;

  @override
  State<ManageDialog> createState() => _ManageDialogState();
}

class _ManageDialogState extends State<ManageDialog> {
  final _password = TextEditingController();
  SteamAppDetail? _info;

  ({List<String> all, String current})? _languages;

  /// Also known while Steam is closed.
  SteamUpdates? _updates;
  late bool _loading = _steam;
  bool _busy = false;
  String _error = '';

  bool get _steam => installedStore(widget.game) == 'Steam';
  int get _appid => widget.game.steamId!;

  static const _standard = 'None';

  @override
  void initState() {
    super.initState();
    if (_steam) unawaited(_load());
  }

  @override
  void dispose() {
    _password.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final info = await steamApps.info(_appid);
    final languages = info == null ? null : await steamApps.languages(_appid);
    final path = widget.game.installPath;
    final updates = info != null || path == null
        ? info?.updates
        : await savedSteamUpdates(_appid, path);
    if (!mounted) return;
    setState(() {
      _info = info;
      _languages = languages;
      _updates = updates;
      _loading = false;
    });
  }

  Future<void> _change(Future<void> Function() change) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = '';
    });
    try {
      await change();
      await _load();
    } catch (error) {
      if (mounted) setState(() => _error = errorText(error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Steam asks its servers, and lists the version when the code is right.
  Future<void> _openBeta() => _change(() async {
        final code = _password.text.trim();
        if (code.isEmpty) return;
        final before = _open(_info).length;
        await steamApps.openBeta(_appid, code);
        for (var tries = 0; tries < 10; tries++) {
          await Future<void>.delayed(const Duration(milliseconds: 500));
          if (_open(await steamApps.info(_appid)).length > before) {
            _password.clear();
            return;
          }
        }
        throw 'No beta opens with that code.';
      });

  static List<SteamBeta> _open(SteamAppDetail? info) => [
        for (final beta in info?.betas ?? const <SteamBeta>[])
          if (!beta.standard && !beta.locked) beta,
      ];

  Future<void> _move() async {
    try {
      final job = await chooseInstallPlace(
        context,
        widget.game,
        installedStore(widget.game)!,
        move: true,
      );
      if (job != null) _give(job);
    } catch (error) {
      if (mounted) setState(() => _error = errorText(error));
    }
  }

  Future<void> _backUp() async {
    setState(() => _error = '');
    try {
      final job = await askBackup(context, widget.game);
      if (job != null) _give(job);
    } catch (error) {
      if (mounted) setState(() => _error = errorText(error));
    }
  }

  Future<void> _setUpdates(SteamUpdates updates) => _change(
        () => _info == null
            ? saveSteamUpdates(_appid, widget.game.installPath!, updates)
            : steamApps.setUpdates(_appid, updates),
      );

  void _give(InstallJob job) {
    if (!mounted) return;
    Navigator.pop(context);
    widget.onJob(job);
  }

  Widget _heading(String text) => Padding(
        padding: const EdgeInsets.only(top: 14, bottom: 8),
        child: CssText(text,
            style: gs(16, weight: 500, color: C.onSurfaceVariant)),
      );

  @override
  Widget build(BuildContext context) {
    final info = _info;
    final betas = _open(info);
    final current = betas.where((beta) => beta.name == info?.beta).firstOrNull;
    return PickerDialog(
      title: 'Manage ${widget.game.name}',
      description: _loading
          ? 'Asking Steam…'
          : _steam && info == null
              ? 'Open Steam to see everything it can do with this game.'
              : [
                  if ((info?.size ?? 0) > 0) formatSizeBytes(info!.size),
                  widget.game.installPath ?? widget.game.epic?.installPath,
                ].nonNulls.join(' · '),
      close: 'Done',
      children: [
        if (!_steam || info != null) ...[
          PickerOption(
            label: 'Verify files',
            leading: SymbolIcon('verified', size: 22, color: C.onSurfaceVariant),
            onTap: () => _give(InstallJob.verify),
          ),
          if (!_steam || info!.movable)
            PickerOption(
              label: 'Move to another folder',
              leading:
                  SymbolIcon('folder_open', size: 22, color: C.onSurfaceVariant),
              onTap: () => unawaited(_move()),
            ),
        ],
        if (hasEpicSaves(widget.game))
          PickerOption(
            label: 'Cloud saves',
            leading: SymbolIcon('cloud', size: 22, color: C.onSurfaceVariant),
            onTap: () => unawaited(showEpicSaves(context, widget.game)),
          ),
        if (_updates case final updates?) ...[
          _heading('Automatic updates'),
          Choice(
            label: 'When',
            options: [for (final choice in SteamUpdates.values) choice.label],
            value: updates.label,
            onChange: (label) => unawaited(_setUpdates(
              SteamUpdates.values.firstWhere((choice) => choice.label == label),
            )),
          ),
        ],
        if (_languages case final languages? when languages.all.length > 1) ...[
          _heading('Language'),
          Choice(
            label: 'The game speaks',
            options: [for (final name in languages.all) languageName(name)],
            value: languageName(languages.current),
            onChange: (label) => unawaited(_change(
              () => steamApps.setLanguage(
                _appid,
                languages.all.firstWhere((name) => languageName(name) == label),
              ),
            )),
          ),
        ],
        if (info != null && (betas.isNotEmpty || info.lockedBetas > 0)) ...[
          _heading('Beta version'),
          if (betas.isNotEmpty)
            Choice(
              label: 'Version',
              options: [_standard, for (final beta in betas) beta.name],
              value: current?.name ?? _standard,
              onChange: (name) => unawaited(_change(
                () => steamApps.setBeta(_appid, name == _standard ? '' : name),
              )),
            ),
          if (current != null && current.about.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 6, 20, 0),
              child: CssText(current.about,
                  style: gs(14, color: C.onSurfaceVariant)),
            ),
          if (info.lockedBetas > 0)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _password,
                      style: gs(15, color: C.onSurface),
                      onSubmitted: (_) => unawaited(_openBeta()),
                      decoration: InputDecoration(
                        hintText: tr('Code of a private beta'),
                        hintStyle: gs(15, color: C.onSurfaceVariant),
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  CssButton(
                    label: 'Check',
                    kind: CssButtonKind.tonal,
                    enabled: !_busy,
                    onTap: () => unawaited(_openBeta()),
                  ),
                ],
              ),
            ),
        ],
        if (info != null && info.dlc.isNotEmpty) ...[
          _heading('DLC'),
          for (final dlc in info.dlc)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: ToggleRow(
                settingsStyle: true,
                label: dlc.name,
                title: dlc.name,
                detail: dlc.available ? null : 'Not available',
                checked: dlc.enabled,
                onChanged: (on) => unawaited(
                  _change(() => steamApps.setDlc(_appid, dlc.appid, on)),
                ),
              ),
            ),
        ],
        if (info != null && info.cloud.used) ...[
          _heading('Saves'),
          ToggleRow(
            settingsStyle: true,
            label: 'Steam Cloud',
            title: 'Steam Cloud',
            detail: info.cloud.account
                ? 'Keep the saves of this game on Steam too.'
                : 'Steam Cloud is off for your whole account.',
            checked: info.cloud.account && info.cloud.enabled,
            onChanged: (on) =>
                unawaited(_change(() => steamApps.setCloud(_appid, on))),
          ),
        ],
        if (_steam) const SizedBox(height: 12),
        if (_steam)
          PickerOption(
            label: 'Back up its files',
            leading: SymbolIcon('download', size: 22, color: C.onSurfaceVariant),
            onTap: () => unawaited(_backUp()),
          ),
        if (_steam)
          PickerOption(
            label: 'Cloud files',
            leading: SymbolIcon('cloud', size: 22, color: C.onSurfaceVariant),
            onTap: () => unawaited(
              openCloudFiles(context, _appid, widget.game.name),
            ),
          ),
        if (_error.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 10),
            child: CssText(_error, style: gs(14, color: C.error)),
          ),
      ],
    );
  }
}
