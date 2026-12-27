import 'dart:async';

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'tokens.dart';
import 'widgets.dart';

class AppNotification {
  const AppNotification({
    required this.id,
    required this.title,
    required this.body,
    required this.icon,
    required this.at,
  });

  final int id;
  final String title;
  final String body;
  final String icon;
  final DateTime at;
}

class NotificationCenter extends ChangeNotifier {
  NotificationCenter({this.maxItems = 40});

  final int maxItems;
  bool enabled = true;
  final List<AppNotification> _items = [];
  int _nextId = 1;
  int _unread = 0;

  List<AppNotification> get items => List.unmodifiable(_items);
  int get unread => _unread;
  int get latestId => _nextId - 1;

  void notify({
    required String title,
    String body = '',
    String icon = 'notifications',
  }) {
    if (!enabled) return;
    final item = AppNotification(
      id: _nextId++,
      title: title,
      body: body,
      icon: icon,
      at: DateTime.now(),
    );
    _items.insert(0, item);
    if (_items.length > maxItems) {
      _items.removeRange(maxItems, _items.length);
    }
    _unread += 1;
    notifyListeners();
  }

  void markAllRead() {
    if (_unread == 0) return;
    _unread = 0;
    notifyListeners();
  }

  void clear() {
    if (_items.isEmpty && _unread == 0) return;
    _items.clear();
    _unread = 0;
    notifyListeners();
  }
}

final notifications = NotificationCenter();

String notificationAge(DateTime at, DateTime now) {
  final diff = now.difference(at);
  if (diff.inSeconds < 45) return 'Just now';
  if (diff.inMinutes < 60) return '${diff.inMinutes} min ago';
  if (diff.inHours < 24) return '${diff.inHours} h ago';
  return '${diff.inDays} d ago';
}

class NotificationBell extends StatefulWidget {
  const NotificationBell({super.key});

  @override
  State<NotificationBell> createState() => _NotificationBellState();
}

class _NotificationBellState extends State<NotificationBell> {
  final OverlayPortalController _portal = OverlayPortalController();
  final LayerLink _link = LayerLink();
  final Object _tapGroup = Object();
  final FocusNode _focus = FocusNode();
  bool _open = false;

  @override
  void initState() {
    super.initState();
    notifications.addListener(_onChange);
  }

  @override
  void dispose() {
    notifications.removeListener(_onChange);
    _focus.dispose();
    super.dispose();
  }

  void _onChange() {
    if (!mounted) return;
    if (_open && notifications.unread > 0) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _open) notifications.markAllRead();
      });
    }
  }

  void _toggle() {
    if (_open) {
      _close();
      return;
    }
    setState(() => _open = true);
    notifications.markAllRead();
    _portal.show();
  }

  void _close() {
    if (!_open) return;
    _portal.hide();
    setState(() => _open = false);
    _focus.requestFocus();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: notifications,
      builder: (context, _) {
        final unread = notifications.unread;
        return CompositedTransformTarget(
          link: _link,
          child: TapRegion(
            groupId: _tapGroup,
            child: OverlayPortal(
              controller: _portal,
              overlayChildBuilder: (context) {
                return Align(
                  alignment: Alignment.topRight,
                  child: CompositedTransformFollower(
                    link: _link,
                    showWhenUnlinked: false,
                    targetAnchor: Alignment.bottomRight,
                    followerAnchor: Alignment.topRight,
                    offset: const Offset(52, 12),
                    child: TapRegion(
                      groupId: _tapGroup,
                      onTapOutside: (_) => _close(),
                      child: Focus(
                        autofocus: true,
                        onKeyEvent: (node, event) {
                          if (event is KeyDownEvent &&
                              event.logicalKey == LogicalKeyboardKey.escape) {
                            _close();
                            return KeyEventResult.handled;
                          }
                          return KeyEventResult.ignored;
                        },
                        child: AnimatedBuilder(
                          animation: notifications,
                          builder: (context, _) => _NotificationPanel(),
                        ),
                      ),
                    ),
                  ),
                );
              },
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                  Pressable(
                    onTap: _toggle,
                    focusNode: _focus,
                    focusRadius: S.full,
                    semanticLabel: unread > 0
                        ? 'Notifications, $unread new'
                        : 'Notifications',
                    builder: (context, state) {
                      final bg = state.pressed
                          ? mix(C.onSecondaryContainer, 0.12,
                              C.secondaryContainer)
                          : state.hovered
                              ? mix(C.onSecondaryContainer, 0.08,
                                  C.secondaryContainer)
                              : C.secondaryContainer;
                      return AnimatedContainer(
                        duration: const Duration(milliseconds: 160),
                        curve: M.emphasized,
                        width: 48,
                        height: 48,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: bg,
                          shape: BoxShape.circle,
                        ),
                        child: const SymbolIcon(
                          'notifications',
                          size: 22,
                          color: C.onSecondaryContainer,
                        ),
                      );
                    },
                  ),
                  if (unread > 0)
                    Positioned(
                      right: -2,
                      top: -2,
                      child: IgnorePointer(
                        child: Container(
                          constraints: const BoxConstraints(minWidth: 18),
                          height: 18,
                          padding: const EdgeInsets.symmetric(horizontal: 5),
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            color: C.primary,
                            borderRadius: BorderRadius.circular(S.full),
                          ),
                          child: Text(
                            unread > 9 ? '9+' : '$unread',
                            style: gs(11,
                                weight: 700,
                                lineHeight: 1,
                                color: C.onPrimary),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

class _NotificationPanel extends StatelessWidget {
  const _NotificationPanel();

  @override
  Widget build(BuildContext context) {
    final items = notifications.items;
    return Container(
      width: 380,
      constraints: const BoxConstraints(maxHeight: 440),
      decoration: BoxDecoration(
        color: C.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(S.xl),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 16, 12, 12),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    'Notifications',
                    style: gs(18,
                        weight: 500,
                        lineHeight: 24 / 18,
                        color: C.onSurface),
                  ),
                ),
                if (items.isNotEmpty)
                  CssButton(
                    label: 'Clear all',
                    kind: CssButtonKind.text,
                    height: 32,
                    textSize: 13,
                    horizontalPadding: 10,
                    onTap: notifications.clear,
                  ),
              ],
            ),
          ),
          if (items.isEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 28),
              child: Column(
                children: [
                  Container(
                    width: 48,
                    height: 48,
                    alignment: Alignment.center,
                    decoration: const BoxDecoration(
                      color: C.surfaceContainerHigh,
                      shape: BoxShape.circle,
                    ),
                    child: const SymbolIcon('notifications',
                        size: 24, color: C.onSurfaceVariant),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    'No notifications yet.',
                    style: gs(15,
                        weight: 500,
                        lineHeight: 20 / 15,
                        color: C.onSurface),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'Game and store updates show up here.',
                    textAlign: TextAlign.center,
                    style: gs(13,
                        lineHeight: 18 / 13, color: C.onSurfaceVariant),
                  ),
                ],
              ),
            )
          else
            Flexible(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(8, 0, 8, 10),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (final item in items) _NotificationRow(item: item),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _NotificationRow extends StatelessWidget {
  const _NotificationRow({required this.item});

  final AppNotification item;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 38,
            height: 38,
            alignment: Alignment.center,
            decoration: const BoxDecoration(
              color: C.secondaryContainer,
              shape: BoxShape.circle,
            ),
            child: SymbolIcon(item.icon,
                size: 20, color: C.onSecondaryContainer),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Text(
                        item.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: gs(14,
                            weight: 600, lineHeight: 20 / 14),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      notificationAge(item.at, DateTime.now()),
                      style: gs(11, color: C.onSurfaceVariant),
                    ),
                  ],
                ),
                if (item.body.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Text(
                      item.body,
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                      style: gs(13,
                          lineHeight: 18 / 13, color: C.onSurfaceVariant),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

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
    }
  }

  @override
  void dispose() {
    notifications.removeListener(_onChange);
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
      if (notifications.items.isEmpty && _toasts.isNotEmpty) {
        setState(_toasts.clear);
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
    if (widget.soundEnabled) _playSound();
  }

  Future<void> _playSound() async {
    final player = AudioPlayer();
    _sounds.add(player);
    player.onPlayerComplete.listen((_) {
      _sounds.remove(player);
      player.dispose();
    });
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
  }

  @override
  Widget build(BuildContext context) {
    if (_toasts.isEmpty) return const SizedBox.shrink();
    final reduced = MediaQuery.maybeOf(context)?.disableAnimations ?? false;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        for (final item in _toasts)
          _ToastTile(
            key: ValueKey(item.id),
            item: item,
            duration: widget.duration,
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
    required this.reducedMotion,
    required this.onGone,
  });

  final AppNotification item;
  final Duration duration;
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
        : const Duration(milliseconds: 240);
    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: AnimatedSlide(
        offset: _shown ? Offset.zero : const Offset(1, 0),
        duration: motion,
        curve: M.emphasized,
        child: AnimatedOpacity(
          opacity: _shown ? 1 : 0,
          duration: widget.reducedMotion
              ? Duration.zero
              : const Duration(milliseconds: 200),
          curve: M.emphasized,
          child: Container(
            width: 340,
            padding: const EdgeInsets.fromLTRB(12, 12, 6, 12),
            decoration: BoxDecoration(
              color: C.surfaceContainerHighest,
              borderRadius: BorderRadius.circular(S.l),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: 38,
                  height: 38,
                  alignment: Alignment.center,
                  decoration: const BoxDecoration(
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
                        Text(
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
                            child: Text(
                              item.body,
                              maxLines: 3,
                              overflow: TextOverflow.ellipsis,
                              style: gs(13,
                                  lineHeight: 18 / 13,
                                  color: C.onSurfaceVariant),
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
                    return AnimatedContainer(
                      duration: const Duration(milliseconds: 140),
                      curve: M.emphasized,
                      width: 28,
                      height: 28,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: bg,
                        shape: BoxShape.circle,
                      ),
                      child: const SymbolIcon('close',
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
