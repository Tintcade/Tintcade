import 'package:material_ui/material_ui.dart';

import '../css.dart';
import '../download_queue.dart';
import '../easings.dart';
import '../tokens.dart';
import '../widgets.dart';

/// Leads to the downloads from a corner of its own. While something is
/// downloaded it grows, and tells what and how far.
class DownloadsButton extends StatelessWidget {
  const DownloadsButton({
    super.key,
    required this.queue,
    required this.updates,
    required this.active,
    required this.onTap,
  });

  /// Null until the pages are there.
  final DownloadQueue? queue;

  /// How many games could be updated.
  final int updates;

  /// Whether the downloads are shown now.
  final bool active;
  final VoidCallback onTap;

  static const _size = 48.0;
  static const _text = 190.0;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: queue ?? const AlwaysStoppedAnimation(0),
        builder: (context, _) => _button(context, queue?.active),
      );

  Widget _button(BuildContext context, Download? item) {
    final waiting = queue?.waiting.length ?? 0;
    final fraction = item?.progress.fraction;
    final state = switch (item?.state) {
      null => '',
      DownloadState.paused => 'Paused',
      DownloadState.error => 'Needs a look',
      DownloadState.queued => 'Waiting',
      _ => fraction == null
          ? item!.progress.phase
          : '${(fraction * 100).floor()}%',
    };
    final about = [
      state,
      if (waiting > 0) '$waiting more',
    ].join(' · ');
    final hint = item != null
        ? '${item.game.name}, $about'
        : updates > 0
            ? 'Downloads, $updates ${updates == 1 ? 'update' : 'updates'}'
            : 'Downloads';
    final back = active ? C.primary : C.secondaryContainer;
    final ink = active ? C.onPrimary : C.onSecondaryContainer;
    final calm = MediaQuery.disableAnimationsOf(context);
    return CssTip(
      message: hint,
      waitDuration: const Duration(milliseconds: 500),
      child: Pressable(
        onTap: onTap,
        focusRadius: S.full,
        semanticLabel: hint,
        builder: (context, press) => CssBox(
          'downloads-button',
          checked: active,
          duration: calm ? Duration.zero : const Duration(milliseconds: 420),
          curve: easeOutCubic,
          width: item == null ? _size : _size + _text,
          height: _size,
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(
            color: mix(
              ink,
              press.pressed ? .12 : press.hovered ? .08 : 0,
              back,
            ),
            borderRadius: BorderRadius.circular(S.full),
          ),
          child: OverflowBox(
            alignment: Alignment.centerLeft,
            minWidth: _size + _text,
            maxWidth: _size + _text,
            child: Row(
              children: [
                SizedBox.square(
                  dimension: _size,
                  child: Stack(
                    alignment: Alignment.center,
                    children: [
                      if (item != null)
                        SizedBox.square(
                          dimension: 38,
                          child: CircularProgressIndicator(
                            // Only what runs moves.
                            value: fraction ??
                                (item.state == DownloadState.running
                                    ? null
                                    : 0),
                            strokeWidth: 3,
                            color: active ? C.onPrimary : C.primary,
                            backgroundColor: fade(ink, .18),
                          ),
                        ),
                      Badge(
                        isLabelVisible: item == null && updates > 0,
                        label: CssText('$updates'),
                        backgroundColor: C.tertiary,
                        textColor: C.onTertiary,
                        child: SymbolIcon(
                          'download',
                          size: item == null ? 23 : 19,
                          color: ink,
                        ),
                      ),
                    ],
                  ),
                ),
                if (item != null)
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.only(left: 6, right: 20),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          CssText.raw(
                            item.game.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: gs(13,
                                weight: 600, lineHeight: 1.3, color: ink),
                          ),
                          CssText(
                            about,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: gs(12,
                                lineHeight: 1.3, color: fade(ink, .8)),
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
