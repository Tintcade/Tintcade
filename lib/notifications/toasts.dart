import 'dart:async';

import 'package:audioplayers/audioplayers.dart';
import 'package:material_ui/material_ui.dart';

import '../couch_mode/hints.dart';
import '../couch_mode/pad.dart';
import '../couch_mode/scale.dart';
import '../css.dart';
import '../easings.dart';
import '../tokens.dart';
import '../widgets.dart';
import 'center.dart';
import 'setup_progress.dart';

class NotificationToasts extends StatefulWidget {
  const NotificationToasts({
    super.key,
    required this.enabled,
    required this.soundEnabled,
    required this.volume,
    this.maxVisible = 3,
    this.duration = const Duration(seconds: 5),
  });

  final bool enabled;
  final bool soundEnabled;
  final double volume;
  final int maxVisible;
  final Duration duration;

  @override
  State<NotificationToasts> createState() => _NotificationToastsState();
}

class _NotificationToastsState extends State<NotificationToasts> {
  final List<AppNotification> _toasts = [];
  final Set<AudioPlayer> _sounds = {};
  int _lastId = 0;

  @override
  void initState() {
    super.initState();
    _lastId = notifications.latestId;
    notifications.addListener(_onChange);
  }

  @override
  void didUpdateWidget(covariant NotificationToasts oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.enabled && _toasts.isNotEmpty) {
      setState(_toasts.clear);
      _tellShowing();
    }
  }

  void _tellShowing() => notifications.showing =
      _toasts.where((item) => item.target != null).lastOrNull;

  @override
  void dispose() {
    notifications.removeListener(_onChange);
    notifications.showing = null;
    for (final player in _sounds) {
      player.dispose();
    }
    _sounds.clear();
    super.dispose();
  }

  void _onChange() {
    if (!mounted) return;
    final fresh = [
      for (final item in notifications.items.reversed)
        if (item.id > _lastId) item,
    ];
    _lastId = notifications.latestId;
    if (fresh.isEmpty) {
      final kept = {for (final item in notifications.items) item.id};
      if (_toasts.any((item) => !kept.contains(item.id))) {
        setState(() => _toasts.removeWhere((item) => !kept.contains(item.id)));
        _tellShowing();
      }
      return;
    }
    if (!widget.enabled) return;
    setState(() {
      _toasts.addAll(fresh);
      if (_toasts.length > widget.maxVisible) {
        _toasts.removeRange(0, _toasts.length - widget.maxVisible);
      }
    });
    _tellShowing();
    if (widget.soundEnabled) _playSound();
  }

  Future<void> _playSound() async {
    final player = AudioPlayer();
    _sounds.add(player);
    player.onPlayerComplete.listen((_) {
      _sounds.remove(player);
      player.dispose();
    }, onError: (_) {});
    try {
      await player.play(
        AssetSource('sounds/ui/couchmode/notification.wav'),
        volume: widget.volume.clamp(0.0, 1.0),
      );
    } catch (_) {
      _sounds.remove(player);
      player.dispose();
    }
  }

  void _remove(int id) {
    if (!mounted) return;
    setState(() => _toasts.removeWhere((item) => item.id == id));
    _tellShowing();
  }

  @override
  Widget build(BuildContext context) {
    final reduced = MediaQuery.maybeOf(context)?.disableAnimations ?? false;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        ListenableBuilder(
          listenable: notifications,
          builder: (context, _) {
            final pinned = notifications.pinned;
            if (pinned == null) return const SizedBox.shrink();
            return SetupProgress(
              message: pinned.message,
              progress: pinned.progress,
            );
          },
        ),
        for (final item in _toasts)
          _ToastTile(
            key: ValueKey(item.id),
            item: item,
            duration: couchMode.value && item.target != null
                ? widget.duration * 2
                : widget.duration,
            hint: couchMode.value &&
                item.target != null &&
                item.id == notifications.showing?.id &&
                (ModalRoute.of(context)?.isCurrent ?? true),
            reducedMotion: reduced,
            onGone: () => _remove(item.id),
          ),
      ],
    );
  }
}

class _ToastTile extends StatefulWidget {
  const _ToastTile({
    super.key,
    required this.item,
    required this.duration,
    required this.hint,
    required this.reducedMotion,
    required this.onGone,
  });

  final AppNotification item;
  final Duration duration;
  final bool hint;
  final bool reducedMotion;
  final VoidCallback onGone;

  @override
  State<_ToastTile> createState() => _ToastTileState();
}

class _ToastTileState extends State<_ToastTile> {
  bool _shown = false;
  bool _closing = false;
  Timer? _timer;
  Timer? _exitTimer;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) setState(() => _shown = true);
    });
    _timer = Timer(widget.duration, _close);
  }

  @override
  void dispose() {
    _timer?.cancel();
    _exitTimer?.cancel();
    super.dispose();
  }

  void _close() {
    if (_closing || !mounted) return;
    _closing = true;
    _timer?.cancel();
    setState(() => _shown = false);
    _exitTimer = Timer(
      Duration(milliseconds: widget.reducedMotion ? 0 : 180),
      () {
        if (mounted) widget.onGone();
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final item = widget.item;
    final motion = widget.reducedMotion
        ? Duration.zero
        : Duration(milliseconds: _shown ? 460 : 180);
    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: AnimatedSlide(
        offset: _shown ? Offset.zero : const Offset(1, 0),
        duration: motion,
        curve: _shown ? easeOutBack : easeInCubic,
        child: AnimatedOpacity(
          opacity: _shown ? 1 : 0,
          duration: widget.reducedMotion
              ? Duration.zero
              : const Duration(milliseconds: 200),
          curve: M.emphasized,
          child: CssBox('toast',
            width: 340,
            padding: const EdgeInsets.fromLTRB(12, 12, 6, 12),
            decoration: BoxDecoration(
              color: C.surfaceContainerHighest,
              borderRadius: BorderRadius.circular(S.l),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                CssBox('toast-icon',
                  width: 38,
                  height: 38,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: C.primaryContainer,
                    shape: BoxShape.circle,
                  ),
                  child: SymbolIcon(item.icon,
                      size: 20, color: C.onPrimaryContainer),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        CssText(
                          item.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: gs(14,
                              weight: 600,
                              lineHeight: 20 / 14,
                              color: C.onSurface),
                        ),
                        if (item.body.isNotEmpty)
                          Padding(
                            padding: const EdgeInsets.only(top: 2),
                            child: CssText(
                              item.body,
                              maxLines: 3,
                              overflow: TextOverflow.ellipsis,
                              style: gs(13,
                                  lineHeight: 18 / 13,
                                  color: C.onSurfaceVariant),
                            ),
                          ),
                        if (widget.hint)
                          Padding(
                            padding: const EdgeInsets.only(top: 8),
                            child: Row(
                              children: [
                                const KeyGlyph(PadKey.view, size: 22),
                                const SizedBox(width: 8),
                                CssText(
                                  'Open',
                                  style: gs(13,
                                      weight: 600, color: C.onSurface),
                                ),
                              ],
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: 4),
                Pressable(
                  onTap: _close,
                  focusRadius: S.full,
                  semanticLabel: 'Dismiss notification',
                  builder: (context, state) {
                    final bg = state.pressed
                        ? fade(C.onSurface, 0.12)
                        : state.hovered
                            ? fade(C.onSurface, 0.08)
                            : Colors.transparent;
                    return CssBox('toast-close',
                      duration: const Duration(milliseconds: 140),
                      curve: M.emphasized,
                      width: 28,
                      height: 28,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: bg,
                        shape: BoxShape.circle,
                      ),
                      child: SymbolIcon('close',
                          size: 18, color: C.onSurfaceVariant),
                    );
                  },
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
