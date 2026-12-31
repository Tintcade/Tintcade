import 'package:flutter/services.dart';

import 'package:material_ui/material_ui.dart';

import '../css.dart';
import '../tokens.dart';
import '../widgets.dart';
import 'center.dart';
import 'setup_progress.dart';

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
                  CssTip(
                    message: 'Notifications',
                    child: Pressable(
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
                        return CssBox('bell',
                          duration: const Duration(milliseconds: 160),
                          curve: M.emphasized,
                          width: 48,
                          height: 48,
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            color: bg,
                            shape: BoxShape.circle,
                          ),
                          child: SymbolIcon(
                            'notifications',
                            size: 22,
                            color: C.onSecondaryContainer,
                          ),
                        );
                      },
                    ),
                  ),
                  if (unread > 0)
                    Positioned(
                      right: -2,
                      top: -2,
                      child: IgnorePointer(
                        child: CssBox('bell-count',
                          constraints: const BoxConstraints(minWidth: 18),
                          height: 18,
                          padding: const EdgeInsets.symmetric(horizontal: 5),
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            color: C.primary,
                            borderRadius: BorderRadius.circular(S.full),
                          ),
                          child: CssText(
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
    final pinned = notifications.pinned;
    return CssBox('notifications',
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
                  child: CssText(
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
          if (pinned != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 0, 8, 10),
              child: SetupProgress(
                message: pinned.message,
                progress: pinned.progress,
              ),
            ),
          if (items.isEmpty && pinned == null)
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 28),
              child: Column(
                children: [
                  CssBox('notifications-empty',
                    width: 48,
                    height: 48,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: C.surfaceContainerHigh,
                      shape: BoxShape.circle,
                    ),
                    child: SymbolIcon('notifications',
                        size: 24, color: C.onSurfaceVariant),
                  ),
                  const SizedBox(height: 12),
                  CssText(
                    notifications.enabled
                        ? 'No notifications yet.'
                        : 'Notifications are off.',
                    style: gs(15,
                        weight: 500,
                        lineHeight: 20 / 15,
                        color: C.onSurface),
                  ),
                  const SizedBox(height: 4),
                  CssText(
                    notifications.enabled
                        ? 'Game and store updates show up here.'
                        : 'Turn them on in Settings to see updates here.',
                    textAlign: TextAlign.center,
                    style: gs(13,
                        lineHeight: 18 / 13, color: C.onSurfaceVariant),
                  ),
                ],
              ),
            ),
          if (items.isNotEmpty)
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
          CssBox('notification',
            width: 38,
            height: 38,
            alignment: Alignment.center,
            decoration: BoxDecoration(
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
                      child: CssText(
                        item.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: gs(14,
                            weight: 600, lineHeight: 20 / 14),
                      ),
                    ),
                    const SizedBox(width: 8),
                    CssText(
                      notificationAge(item.at, DateTime.now()),
                      style: gs(11, color: C.onSurfaceVariant),
                    ),
                  ],
                ),
                if (item.body.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: CssText(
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
