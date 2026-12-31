import 'package:material_ui/material_ui.dart';

import '../art_cache.dart';
import '../css.dart';
import '../download_queue.dart';
import '../game_action.dart';
import '../game_detail/achievement_sets.dart' show storeLabel;
import '../game_library.dart';
import '../store_install.dart';
import '../tokens.dart';
import '../widgets.dart';
import 'dialogs/picker_dialog.dart';
import 'download_art.dart';
import 'other_computers.dart';
import 'speed_graph.dart';

Future<String?> chooseInstallStore(BuildContext context, Game game) {
  final stores = installStores(game);
  return showDialog<String>(
    context: context,
    barrierColor: fade(C.scrim, 0.65),
    builder: (context) => PickerDialog(
      title: 'Install ${game.name}',
      description: stores.isEmpty
          ? 'No connected store offers this game.'
          : 'Choose a store to start the download.',
      children: [
        for (final store in stores)
          PickerOption(
            label: storeLabel(store),
            leading: StoreIcon(store, size: 24),
            trailing: SymbolIcon(
              'download',
              size: 20,
              color: C.onSurfaceVariant,
            ),
            onTap: () => Navigator.pop(context, store),
          ),
      ],
    ),
  );
}

class DownloadsView extends StatelessWidget {
  const DownloadsView({
    super.key,
    required this.queue,
    this.updates = const [],
    this.onUpdate,
    this.computers = false,
    this.onStorage,
  });
  final DownloadQueue queue;
  final VoidCallback? onStorage;

  /// Whether to look at the user's other computers as well.
  final bool computers;

  /// Installed games with an update.
  final List<Game> updates;
  final ValueChanged<List<Game>>? onUpdate;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: queue,
      builder: (context, _) {
        final active = queue.active;
        final waiting = queue.waiting;
        final idle = active == null && waiting.isEmpty;
        final updates = [
          for (final game in this.updates)
            if (!queue.contains(game)) game,
        ];
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(
              height: 40,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.baseline,
                textBaseline: TextBaseline.alphabetic,
                children: [
                  Expanded(
                    child: CssText(
                      'Downloads',
                      style: gs(32,
                          weight: 500,
                          lineHeight: 40 / 32,
                          letterSpacingEm: -0.035,
                          color: C.onSurface),
                    ),
                  ),
                  CssText(
                    [
                      if (active?.state == DownloadState.running)
                        '${active!.progress.speed.toStringAsFixed(1)} MB/s',
                      if (queue.freeSpace != null) '${queue.freeSpace} free',
                    ].join(' · '),
                    style: gs(14, color: C.onSurfaceVariant),
                  ),
                  if (onStorage != null) ...[
                    const SizedBox(width: 16),
                    TextButton(
                      onPressed: onStorage,
                      child: const CssText('Storage'),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 12),
            if (active != null)
              _ActiveDownload(
                key: ObjectKey(active),
                queue: queue,
                item: active,
              ),
            if (idle && queue.completed.isEmpty && updates.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 64),
                child: CssText(
                  'No downloads yet.',
                  textAlign: TextAlign.center,
                  style: gs(16, color: C.onSurfaceVariant),
                ),
              ),
            if (waiting.isNotEmpty) ...[
              _heading('Up next'),
              for (final item in waiting)
                _DownloadRow(key: ObjectKey(item), queue: queue, item: item),
            ],
            if (updates.isNotEmpty) ...[
              Padding(
                padding: EdgeInsets.only(top: idle ? 4 : 18, bottom: 4),
                child: Row(
                  children: [
                    Expanded(
                      child: CssText(
                        'Updates available',
                        style: gs(18,
                            weight: 500,
                            lineHeight: 24 / 18,
                            color: C.onSurface),
                      ),
                    ),
                    if (updates.length > 1)
                      CssButton(
                        label: 'Update all',
                        icon: 'download',
                        kind: CssButtonKind.tonal,
                        onTap: () => onUpdate?.call(updates),
                      ),
                  ],
                ),
              ),
              for (final game in updates)
                _UpdateRow(
                  key: ValueKey(game.id),
                  game: game,
                  onUpdate: () => onUpdate?.call([game]),
                ),
            ],
            if (computers && !css.hidden('other-computer'))
              const OtherComputers(),
            if (queue.completed.isNotEmpty) ...[
              _heading('Completed', top: 14, clear: idle),
              for (final item in queue.completed)
                _DownloadRow(
                  key: ObjectKey(item),
                  queue: queue,
                  item: item,
                  completed: true,
                ),
            ],
          ],
        );
      },
    );
  }

  Widget _heading(String label, {double top = 18, bool clear = false}) {
    return Padding(
      padding: EdgeInsets.only(top: top),
      child: Row(
        children: [
          Expanded(
            child: CssText(
              label,
              style: gs(
                18,
                weight: 500,
                lineHeight: 24 / 18,
                color: C.onSurface,
              ),
            ),
          ),
          if (clear)
            TextButton(
              onPressed: queue.clearCompleted,
              child: const CssText('Clear completed'),
            ),
        ],
      ),
    );
  }
}

class _UpdateRow extends StatelessWidget {
  const _UpdateRow({super.key, required this.game, required this.onUpdate});
  final Game game;
  final VoidCallback onUpdate;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(top: 8),
        child: SettingRow(
          child: Row(
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(S.s),
                child: SizedBox(
                  width: 86,
                  height: 40,
                  child: ArtImage(url: game.art.wide, fit: BoxFit.cover),
                ),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: CssText.raw(
                  game.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: gs(16, weight: 500, color: C.onSurface),
                ),
              ),
              CssButton(
                label: 'Update',
                kind: CssButtonKind.tonal,
                onTap: onUpdate,
              ),
            ],
          ),
        ),
      );
}

class _ActiveDownload extends StatelessWidget {
  const _ActiveDownload({super.key, required this.queue, required this.item});
  final DownloadQueue queue;
  final Download item;

  Future<void> _cancel(BuildContext context) async {
    final download = item.job.kind.downloads;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: CssText(
          switch (item.job.kind) {
            JobKind.install || JobKind.update =>
              'Cancel download of ${item.title}?',
            JobKind.verify => 'Stop checking ${item.title}?',
            JobKind.move => 'Stop moving ${item.title}?',
            JobKind.backup => 'Stop the backup of ${item.title}?',
            JobKind.restore => 'Stop restoring ${item.title}?',
          },
          maxLines: 3,
          overflow: TextOverflow.ellipsis,
        ),
        content: CssText(
          switch (item.job.kind) {
            JobKind.install when item.store == 'Steam' =>
              'Steam stops the download and removes its files.',
            JobKind.update when item.store == 'Steam' =>
              'Steam keeps what it has, and pauses its downloads until the '
                  'next one is started.',
            JobKind.verify => 'The files stay as they are.',
            JobKind.move => 'The game stays where it was.',
            JobKind.backup =>
              'What was copied so far is deleted. The game stays as it is.',
            JobKind.restore =>
              'What was copied so far is deleted. The backup stays as it is.',
            _ => 'The download will stop. The store may keep partial files.',
          },
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: CssText(download ? 'Keep download' : 'Go on'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: CssText(download ? 'Cancel download' : 'Stop'),
          ),
        ],
      ),
    );
    if (context.mounted && confirmed == true) queue.remove(item);
  }

  @override
  Widget build(BuildContext context) {
    final waits = queue.waitsUntil;
    final (status, action, icon) = switch (item.state) {
      _ when waits != null => (
        'Waiting until ${TimeOfDay.fromDateTime(waits).format(context)}',
        'Start now',
        'play_arrow',
      ),
      DownloadState.paused => ('Paused', 'Resume', 'play_arrow'),
      DownloadState.error => (item.job.kind.failed, 'Retry', 'refresh'),
      DownloadState.starting => ('Preparing', 'Pause', 'pause'),
      DownloadState.stopping => (
        item.progress.phase == 'Finishing' ? 'Finishing' : 'Stopping',
        'Pause',
        'pause',
      ),
      _ => (item.progress.phase, 'Pause', 'pause'),
    };
    final busy =
        item.state == DownloadState.stopping ||
        item.state == DownloadState.starting;
    final detail = item.error ?? item.detail;
    final caption = gs(14, lineHeight: 20 / 14, color: C.onPrimaryContainer);
    final graph = item.speeds.length > 1 && item.job.kind.downloads;
    return CssBox('active-download',
      decoration: BoxDecoration(
        color: C.downloadCard,
        borderRadius: BorderRadius.circular(S.xl),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          SizedBox(height: 176, child: _top(context, status, action, icon,
              busy, waits, detail, caption)),
          AnimatedSize(
            duration: MediaQuery.disableAnimationsOf(context)
                ? Duration.zero
                : const Duration(milliseconds: 360),
            curve: M.emphasized,
            alignment: Alignment.topCenter,
            child: graph
                ? Container(
                    color: fade(C.surfaceContainer, .55),
                    padding: const EdgeInsets.fromLTRB(24, 14, 24, 18),
                    child: SpeedGraph(speeds: item.speeds),
                  )
                : const SizedBox(width: double.infinity),
          ),
        ],
      ),
    );
  }

  Widget _top(
    BuildContext context,
    String status,
    String action,
    String icon,
    bool busy,
    DateTime? waits,
    String detail,
    TextStyle caption,
  ) => Stack(
        fit: StackFit.expand,
        children: [
          DownloadArt(item, background: true),
          Padding(
            padding: const EdgeInsets.only(left: 24, right: 40),
            child: Row(
              children: [
                DownloadArt(item),
                const SizedBox(width: 24),
                Expanded(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const SizedBox(height: 20),
                      CssText(
                        '$status · ${storeLabel(item.store)}',
                        style: caption,
                      ),
                      const SizedBox(height: 4),
                      CssText.raw(
                        item.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: gs(30, lineHeight: 38 / 30, color: C.artTitle),
                      ),
                      const SizedBox(height: 14),
                      TweenAnimationBuilder<double>(
                        tween: Tween(end: item.progress.fraction ?? 0),
                        duration: MediaQuery.disableAnimationsOf(context)
                            ? Duration.zero
                            : const Duration(milliseconds: 450),
                        curve: M.emphasized,
                        builder: (context, value, _) => LinearProgressIndicator(
                          value:
                              item.progress.fraction == null &&
                                  !MediaQuery.disableAnimationsOf(context) &&
                                  item.state == DownloadState.running
                              ? null
                              : value,
                          minHeight: 12,
                          borderRadius: BorderRadius.circular(S.full),
                          trackGap: 0,
                          stopIndicatorRadius: 0,
                          backgroundColor: C.surfaceContainer,
                          color: C.primary,
                          semanticsLabel: item.title,
                        ),
                      ),
                      const SizedBox(height: 12),
                      CssTip(
                        message: detail,
                        child: CssText(
                          detail,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: caption,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 32),
                DownloadButton(action, icon, busy ? null : waits != null ? queue.startNow : queue.toggle),
                const SizedBox(width: 12),
                DownloadButton(
                  'Cancel',
                  'close',
                  busy ? null : () => _cancel(context),
                ),
              ],
            ),
          ),
        ],
      );
}

class _DownloadRow extends StatelessWidget {
  const _DownloadRow({
    super.key,
    required this.queue,
    required this.item,
    this.completed = false,
  });
  final DownloadQueue queue;
  final Download item;
  final bool completed;

  @override
  Widget build(BuildContext context) {
    final first = queue.waiting.firstOrNull == item;
    final canStart =
        queue.active?.state == DownloadState.running ||
        queue.active?.state == DownloadState.paused ||
        queue.active?.state == DownloadState.error;
    final status = switch (item.state) {
      DownloadState.done => item.job.kind.done,
      DownloadState.error => 'Download failed',
      DownloadState.paused => 'Paused',
      _ => 'Queued',
    };
    return CssBox('download-row',
      height: 72,
      margin: const EdgeInsets.only(top: 8),
      padding: const EdgeInsets.only(left: 14, right: 30),
      decoration: BoxDecoration(
        color: C.surfaceContainer,
        borderRadius: BorderRadius.circular(S.downloadRow),
      ),
      child: Row(
        children: [
          DownloadArt(item, small: true),
          const SizedBox(width: 16),
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                CssText.raw(
                  item.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: gs(16, lineHeight: 24 / 16, color: C.onSurface),
                ),
                CssText(
                  [
                    storeLabel(item.store),
                    if (item.size.isNotEmpty) item.size,
                    status,
                  ].join(' · '),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: gs(13, lineHeight: 20 / 13, color: C.onSurfaceVariant),
                ),
              ],
            ),
          ),
          if (completed)
            GameAction(game: item.game, compact: true)
          else ...[
            if (!first || canStart) ...[
              DownloadButton(
                first ? 'Start now' : 'Move up',
                first ? 'download' : 'keyboard_arrow_up',
                () => queue.promote(item),
                title: item.title,
              ),
              const SizedBox(width: 14),
            ],
            DownloadButton(
              'Remove',
              'close',
              () => queue.remove(item),
              title: item.title,
            ),
          ],
        ],
      ),
    );
  }
}
