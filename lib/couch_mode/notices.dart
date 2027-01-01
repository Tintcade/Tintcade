import 'package:material_ui/material_ui.dart';

import '../css.dart';
import '../notifications.dart';
import '../notifications/setup_progress.dart';
import '../pages/dialogs/sheet_dialog.dart';
import '../tokens.dart';
import '../widgets.dart';
import 'tile.dart';

Future<AppNotification?> showNotices(BuildContext context) =>
    showDialog<AppNotification>(
      context: context,
      barrierColor: fade(C.scrim, .7),
      builder: (_) => const NoticesDialog(),
    );

class NoticesDialog extends StatefulWidget {
  const NoticesDialog({super.key});

  @override
  State<NoticesDialog> createState() => _NoticesDialogState();
}

class _NoticesDialogState extends State<NoticesDialog> {
  @override
  void initState() {
    super.initState();
    notifications.addListener(_readSoon);
    _readSoon();
  }

  @override
  void dispose() {
    notifications.removeListener(_readSoon);
    super.dispose();
  }

  void _readSoon() {
    if (notifications.unread == 0) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) notifications.markAllRead();
    });
  }

  Widget _row(AppNotification item, bool first) => OnFocus(
        key: ValueKey(item.id),
        onFocus: bringIntoView,
        child: Pressable(
          autofocus: first,
          onTap: () {
            if (item.target != null) Navigator.pop(context, item);
          },
          focusRadius: S.l,
          semanticLabel: item.title,
          builder: (context, state) => CssBox(
            'big-notice',
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: C.surfaceContainerHigh,
              borderRadius: BorderRadius.circular(S.l),
            ),
            child: Row(
              children: [
                SymbolIcon(item.icon, size: 26, color: C.primary),
                const SizedBox(width: 16),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      CssText(
                        item.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: gs(17,
                            weight: 600, lineHeight: 1.3, color: C.onSurface),
                      ),
                      if (item.body.isNotEmpty)
                        CssText(
                          item.body,
                          maxLines: 8,
                          overflow: TextOverflow.ellipsis,
                          style: gs(15,
                              lineHeight: 1.4, color: C.onSurfaceVariant),
                        ),
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                CssText(
                  notificationAge(item.at, DateTime.now()),
                  style: gs(13, color: C.onSurfaceVariant),
                ),
                if (item.target != null) ...[
                  const SizedBox(width: 8),
                  SymbolIcon('chevron_right',
                      size: 24, color: C.onSurfaceVariant),
                ],
              ],
            ),
          ),
        ),
      );

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: notifications,
        builder: (context, _) {
          final items = notifications.items;
          final pinned = notifications.pinned;
          return SheetDialog(
            title: 'Notifications',
            width: 760,
            children: [
              if (pinned != null) ...[
                SetupProgress(
                  message: pinned.message,
                  progress: pinned.progress,
                ),
                const SizedBox(height: 12),
              ],
              if (items.isEmpty)
                Expanded(
                  child: CssText(
                    notifications.enabled
                        ? 'No notifications yet.'
                        : 'Notifications are off.',
                    style: gs(16, color: C.onSurfaceVariant),
                  ),
                )
              else ...[
                Expanded(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.all(5),
                    child: Column(
                      spacing: 10,
                      children: [
                        for (final (at, item) in items.indexed)
                          _row(item, at == 0),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                Align(
                  alignment: Alignment.centerLeft,
                  child: CssButton(
                    label: 'Clear all',
                    icon: 'delete',
                    kind: CssButtonKind.tonal,
                    onTap: notifications.clear,
                  ),
                ),
              ],
            ],
          );
        },
      );
}

class NoticeBell extends StatelessWidget {
  const NoticeBell({super.key, required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: notifications,
        builder: (context, _) {
          final unread = notifications.unread;
          return Pressable(
            onTap: onTap,
            focusRadius: S.full,
            semanticLabel: 'Notifications',
            builder: (context, state) => CssBox(
              'big-bell',
              height: 44,
              constraints: const BoxConstraints(minWidth: 44),
              padding: const EdgeInsets.symmetric(horizontal: 10),
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: unread > 0
                    ? C.primaryContainer
                    : state.hovered
                        ? fade(C.onSurface, .08)
                        : null,
                borderRadius: BorderRadius.circular(S.full),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SymbolIcon(
                    'notifications',
                    size: 24,
                    color:
                        unread > 0 ? C.onPrimaryContainer : C.onSurfaceVariant,
                  ),
                  if (unread > 0) ...[
                    const SizedBox(width: 6),
                    CssText(
                      unread > 9 ? '9+' : '$unread',
                      style: gs(15,
                          weight: 700,
                          lineHeight: 1,
                          color: C.onPrimaryContainer),
                    ),
                  ],
                ],
              ),
            ),
          );
        },
      );
}
