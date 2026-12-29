import 'package:material_ui/material_ui.dart';

import '../download_queue.dart';
import '../game_action.dart';
import '../game_detail/achievement_sets.dart' show storeLabel;
import '../game_library.dart';
import '../store_install.dart';
import '../tokens.dart';
import '../widgets.dart';
import 'dialogs/picker_dialog.dart';
import 'download_art.dart';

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
            trailing: const SymbolIcon(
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
  const DownloadsView({super.key, required this.queue});
  final DownloadQueue queue;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: queue,
      builder: (context, _) {
        final active = queue.active;
        final waiting = queue.waiting;
        final idle = active == null && waiting.isEmpty;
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
                    child: Text(
                      'Downloads',
                      style: gs(32, lineHeight: 40 / 32, color: C.onSurface),
                    ),
                  ),
                  Text(
                    [
                      '${active?.state == DownloadState.running ? active!.progress.speed.toStringAsFixed(1) : 0} MB/s',
                      if (queue.freeSpace != null) '${queue.freeSpace} free',
                    ].join(' · '),
                    style: gs(14, color: C.onSurfaceVariant),
                  ),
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
            if (idle && queue.completed.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 64),
                child: Text(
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
            child: Text(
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
              child: const Text('Clear completed'),
            ),
        ],
      ),
    );
  }
}

class _ActiveDownload extends StatelessWidget {
  const _ActiveDownload({super.key, required this.queue, required this.item});
  final DownloadQueue queue;
  final Download item;

  Future<void> _cancel(BuildContext context) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(
          'Cancel download of ${item.title}?',
          maxLines: 3,
          overflow: TextOverflow.ellipsis,
        ),
        content: Text(
          item.store == 'Steam'
              ? 'Steam stops the download and removes its files.'
              : 'The download will stop. The store may keep partial files.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Keep download'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Cancel download'),
          ),
        ],
      ),
    );
    if (context.mounted && confirmed == true) queue.remove(item);
  }

  @override
  Widget build(BuildContext context) {
    final (status, action, icon) = switch (item.state) {
      DownloadState.paused => ('Paused', 'Resume', 'play_arrow'),
      DownloadState.error => ('Download failed', 'Retry', 'refresh'),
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
    return Container(
      height: 176,
      decoration: BoxDecoration(
        color: C.downloadCard,
        borderRadius: BorderRadius.circular(S.xl),
      ),
      clipBehavior: Clip.antiAlias,
      child: Stack(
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
                      Text(
                        '$status · ${storeLabel(item.store)}',
                        style: caption,
                      ),
                      const SizedBox(height: 4),
                      Text(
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
                      Tooltip(
                        message: detail,
                        child: Text(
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
                DownloadButton(action, icon, busy ? null : queue.toggle),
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
      ),
    );
  }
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
      DownloadState.done => 'Installed',
      DownloadState.error => 'Download failed',
      DownloadState.paused => 'Paused',
      _ => 'Queued',
    };
    return Container(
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
                Text(
                  item.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: gs(16, lineHeight: 24 / 16, color: C.onSurface),
                ),
                Text(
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
