import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../css.dart';
import '../game_library.dart';
import '../notifications.dart';
import '../platform.dart' show errorText, pickFile, pickFolder;
import '../plugins/games.dart';
import '../plugins/plugins.dart';
import '../tokens.dart';
import '../widgets.dart';
import 'dialogs/picker_dialog.dart';
import 'dialogs/sheet_dialog.dart';
import 'reader.dart' show openInside, openSheet;
import 'report.dart' show SettingText;

Future<void> showPlugins(BuildContext context) =>
    openSheet(context, 'Plugins', (_) => const PluginsDialog());

/// For the settings.
class PluginsRow extends StatelessWidget {
  const PluginsRow({super.key});

  @override
  Widget build(BuildContext context) => SettingRow(
        padding: const EdgeInsets.fromLTRB(20, 12, 12, 12),
        child: Row(
          children: [
            const Expanded(
              child: SettingText(
                title: 'Plugins',
                detail: 'More stores, game page cards, commands and looks, '
                    'made by others.',
              ),
            ),
            const SizedBox(width: 16),
            CssButton(
              label: 'Manage',
              kind: CssButtonKind.tonal,
              onTap: () => unawaited(showPlugins(context)),
            ),
          ],
        ),
      );
}

class PluginsDialog extends StatefulWidget {
  const PluginsDialog({super.key});

  @override
  State<PluginsDialog> createState() => _PluginsDialogState();
}

class _PluginsDialogState extends State<PluginsDialog> {
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    unawaited(plugins.load(again: true));
  }

  void _tell(String title, String body, {String icon = 'extension'}) =>
      notifications.notify(title: title, body: body, icon: icon);

  Future<void> _do(String title, Future<void> Function() work) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await work();
    } catch (error) {
      _tell(title, errorText(error), icon: 'error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _install({required bool folder}) =>
      _do('Plugins', () async {
        final path = folder
            ? await pickFolder(title: 'Choose the folder of the plugin')
            : await pickFile(
                title: 'Choose a plugin',
                extensions: ['zip', 'gz', 'tgz', 'tar'],
              );
        if (path == null) return;
        final plugin = await plugins.install(path);
        if (plugin.on) {
          _tell(plugin.name, 'It is installed.');
        } else if (mounted) {
          await _allow(plugin);
        }
      });

  /// Shows what it asks for, and turns it on when that is fine.
  Future<void> _allow(Plugin plugin) async {
    final manifest = plugin.manifest;
    if (manifest == null) return;
    final fine = await showDialog<bool>(
      context: context,
      barrierColor: fade(C.scrim, .65),
      builder: (context) => PickerDialog(
        title: 'Turn on ${manifest.name}?',
        description: plugin.state == PluginState.changed
            ? 'It changed since you turned it on.'
            : '',
        width: 480,
        children: [
          for (final kind in manifest.provides)
            _Line(pluginKinds[kind]!, icon: 'check'),
          for (final use in manifest.uses)
            _Line('It says it uses: $use', icon: 'info'),
          const SizedBox(height: 10),
          CssText(
            manifest.run.isEmpty
                ? 'It only has colors and shapes, and runs nothing.'
                : 'A plugin is a program. It can do everything you can do on '
                    'this computer, so only turn on what you trust.',
            style: gs(14, lineHeight: 20 / 14, color: C.onSurfaceVariant),
          ),
          const SizedBox(height: 16),
          CssButton(
            label: 'Turn on',
            kind: CssButtonKind.filled,
            onTap: () => Navigator.pop(context, true),
          ),
        ],
      ),
    );
    if (fine != true) return;
    await plugins.allow(plugin);
    if (manifest.provides.contains('library')) {
      unawaited(refreshPluginGames());
    }
  }

  Future<void> _remove(Plugin plugin) async {
    final sure = await showDialog<bool>(
      context: context,
      barrierColor: fade(C.scrim, .65),
      builder: (context) => PickerDialog(
        title: 'Remove ${plugin.name}?',
        description: 'Its folder and what it kept for itself are deleted. '
            'Your games stay on your computer.',
        children: [
          CssButton(
            label: 'Remove',
            kind: CssButtonKind.filled,
            onTap: () => Navigator.pop(context, true),
          ),
        ],
      ),
    );
    if (sure != true) return;
    await _do(plugin.name, () async {
      await plugins.remove(plugin);
      pluginGamesChanged.value++;
    });
  }

  Future<void> _switch(Plugin plugin, bool on) => _do(plugin.name, () async {
        if (on) return _allow(plugin);
        await plugins.turnOff(plugin);
        pluginGamesChanged.value++;
      });

  Widget _row(Plugin plugin) {
    final manifest = plugin.manifest;
    final about = [
      if (manifest != null && manifest.version.isNotEmpty) manifest.version,
      if (manifest != null && manifest.author.isNotEmpty) manifest.author,
      if (manifest != null && manifest.about.isNotEmpty) manifest.about,
    ].join(' · ');
    return CssBox(
      'plugin-row',
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.fromLTRB(20, 12, 12, 12),
      decoration: BoxDecoration(
        color: C.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(S.l),
      ),
      child: Row(
        spacing: 8,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 2,
              children: [
                SettingText(title: plugin.name, detail: about),
                if (plugin.error.isNotEmpty)
                  CssText(
                    plugin.error,
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                    style: gs(13, color: C.error),
                  ),
              ],
            ),
          ),
          CssButton(
            label: 'Remove',
            kind: CssButtonKind.text,
            enabled: !_busy,
            onTap: () => unawaited(_remove(plugin)),
          ),
          if (manifest != null)
            CssButton(
              label: plugin.on ? 'Turn off' : 'Turn on',
              kind: plugin.on ? CssButtonKind.tonal : CssButtonKind.filled,
              enabled: !_busy,
              onTap: () => unawaited(_switch(plugin, !plugin.on)),
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) => SheetDialog(
        title: 'Plugins',
        width: 760,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              CssButton(
                label: 'Install from an archive',
                icon: 'add',
                iconSize: 18,
                kind: CssButtonKind.tonal,
                enabled: !_busy,
                onTap: () => unawaited(_install(folder: false)),
              ),
              CssButton(
                label: 'Install from a folder',
                icon: 'folder_open',
                iconSize: 18,
                kind: CssButtonKind.tonal,
                enabled: !_busy,
                onTap: () => unawaited(_install(folder: true)),
              ),
            ],
          ),
          const SizedBox(height: 16),
          Expanded(
            child: ListenableBuilder(
              listenable: plugins,
              builder: (context, _) => plugins.all.isEmpty
                  ? Center(
                      child: CssText(
                        'No plugins yet. They do not run before you turn '
                        'them on.',
                        style: gs(14, color: C.onSurfaceVariant),
                      ),
                    )
                  : ListView.builder(
                      padding: EdgeInsets.zero,
                      itemCount: plugins.all.length,
                      itemBuilder: (context, index) => _row(plugins.all[index]),
                    ),
            ),
          ),
        ],
      );
}

class _Line extends StatelessWidget {
  const _Line(this.text, {required this.icon});

  final String text;
  final String icon;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 10,
          children: [
            SymbolIcon(icon, size: 18, color: C.primary),
            Expanded(
              child: CssText(
                text,
                style: gs(14, lineHeight: 20 / 14, color: C.onSurface),
              ),
            ),
          ],
        ),
      );
}

/// What plugins say about a game, for its page. Takes no room without any.
class PluginCards extends StatefulWidget {
  const PluginCards({super.key, required this.game});

  final Game game;

  @override
  State<PluginCards> createState() => _PluginCardsState();
}

class _PluginCardsState extends State<PluginCards> {
  List<PluginCard> _cards = const [];

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void didUpdateWidget(PluginCards old) {
    super.didUpdateWidget(old);
    if (old.game.id == widget.game.id) return;
    _cards = const [];
    unawaited(_load());
  }

  Future<void> _load() async {
    final game = widget.game;
    final cards = await pluginCards(game);
    if (mounted && widget.game.id == game.id && cards.isNotEmpty) {
      setState(() => _cards = cards);
    }
  }

  Widget _card(PluginCard card) => RiseIn(
        child: CssBox(
          'plugin-card',
          padding: const EdgeInsets.all(20),
          decoration: BoxDecoration(
            color: C.surfaceContainerHigh,
            borderRadius: BorderRadius.circular(S.xl),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 8,
            children: [
              CssText.raw(
                card.title.isEmpty ? card.plugin.name : card.title,
                style: gs(18, weight: 600, color: C.onSurface),
              ),
              if (card.text.isNotEmpty)
                CssText.raw(
                  card.text,
                  style: gs(14, lineHeight: 1.5, color: C.onSurfaceVariant),
                ),
              for (final (label, value) in card.rows)
                Row(
                  spacing: 12,
                  children: [
                    Expanded(
                      child: CssText(label,
                          style: gs(14, color: C.onSurfaceVariant)),
                    ),
                    Flexible(
                      child: CssText.raw(
                        value,
                        textAlign: TextAlign.right,
                        style: gs(14, weight: 600, color: C.onSurface),
                      ),
                    ),
                  ],
                ),
              if (card.links.isNotEmpty)
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final (label, url) in card.links)
                      CssButton(
                        label: label,
                        kind: CssButtonKind.tonal,
                        onTap: () => unawaited(openInside(context, url)),
                      ),
                  ],
                ),
              CssText('From ${card.plugin.name}',
                  style: gs(12, color: C.onSurfaceVariant)),
            ],
          ),
        ),
      );

  @override
  Widget build(BuildContext context) => _cards.isEmpty
      ? const SizedBox.shrink()
      : Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 16,
          children: [for (final card in _cards) _card(card)],
        );
}

/// Runs a command of the quick search and tells what came of it.
Future<void> runPluginCommand(BuildContext context, PluginCommand command) async {
  try {
    final (:message, :url) = await command.run();
    if (message.isNotEmpty) {
      notifications.notify(
        title: command.title,
        body: message,
        icon: 'extension',
      );
    }
    if (url.isNotEmpty && context.mounted) await openInside(context, url);
  } catch (error) {
    notifications.notify(
      title: command.title,
      body: errorText(error),
      icon: 'error',
    );
  }
}
