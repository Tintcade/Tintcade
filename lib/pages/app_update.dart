import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../css.dart';
import '../platform.dart' show openExternalUrl;
import '../tokens.dart';
import '../updates/updates.dart';
import '../widgets.dart';
import 'dialogs/sheet_dialog.dart';
import 'reader.dart' show openSheet;
import 'report.dart' show SettingText;

Future<void> showAppUpdate(BuildContext context, {AppUpdates? updates}) =>
    openSheet(
      context,
      'Update',
      (_) => AppUpdateDialog(updates: updates ?? appUpdates),
    );

/// The switch for the daily look, with a button to look now.
class AppUpdateRow extends StatelessWidget {
  const AppUpdateRow({
    super.key,
    required this.on,
    required this.onChanged,
    this.updates,
  });

  final bool on;
  final ValueChanged<bool> onChanged;
  final AppUpdates? updates;

  @override
  Widget build(BuildContext context) {
    final updates = this.updates ?? appUpdates;
    return ListenableBuilder(
      listenable: updates,
      builder: (context, _) {
        final release = updates.release;
        return Column(
          children: [
            ToggleRow(
              settingsStyle: true,
              label: 'Look for new versions',
              title: 'Look for new versions',
              detail: 'Asks GitHub once a day. Nothing is downloaded before '
                  'you say so.',
              checked: on,
              onChanged: onChanged,
            ),
            const SizedBox(height: 8),
            SettingRow(
              padding: const EdgeInsets.fromLTRB(20, 12, 12, 12),
              child: Row(
                children: [
                  Expanded(
                    child: SettingText(
                      title: release == null
                          ? 'Tintcade'
                          : 'Tintcade ${release.version} is out',
                      detail: updates.error.isNotEmpty
                          ? updates.error
                          : release == null
                              ? 'No newer version is known.'
                              : 'See what is new and install it.',
                    ),
                  ),
                  const SizedBox(width: 16),
                  CssButton(
                    label: release != null
                        ? 'What is new'
                        : updates.checking
                            ? 'Looking…'
                            : 'Look now',
                    kind: CssButtonKind.tonal,
                    enabled: !updates.checking,
                    onTap: () => release != null
                        ? unawaited(showAppUpdate(context, updates: updates))
                        : unawaited(updates.check()),
                  ),
                ],
              ),
            ),
          ],
        );
      },
    );
  }
}

class AppUpdateDialog extends StatefulWidget {
  const AppUpdateDialog({super.key, required this.updates, this.open});

  final AppUpdates updates;
  final Future<bool> Function(String url)? open;

  @override
  State<AppUpdateDialog> createState() => _AppUpdateDialogState();
}

class _AppUpdateDialogState extends State<AppUpdateDialog> {
  /// Why this copy does not replace itself, once it is known.
  String? _obstacle;

  @override
  void initState() {
    super.initState();
    unawaited(widget.updates.obstacle().then((reason) {
      if (mounted) setState(() => _obstacle = reason);
    }));
    if (widget.updates.release == null) {
      // It tells its listeners at once, and this is still being built.
      scheduleMicrotask(() => unawaited(widget.updates.check()));
    }
  }

  /// The marks GitHub draws a text with say nothing here.
  static String plainNotes(String notes) => notes
      .replaceAll('\r', '')
      .replaceAll(RegExp(r'<!--.*?-->', dotAll: true), '')
      .replaceAll(RegExp(r'^#{1,6}\s*', multiLine: true), '')
      .replaceAll(RegExp(r'^\s*[-*]\s+', multiLine: true), '•  ')
      .replaceAll(RegExp(r'!\[[^\]]*\]\([^)]*\)'), '')
      .replaceAllMapped(
          RegExp(r'\[([^\]]+)\]\(([^)]+)\)'), (match) => match[1]!)
      .replaceAll(RegExp(r'\*\*|__|`'), '')
      .trim();

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: widget.updates,
        builder: (context, _) => _sheet(),
      );

  Widget _sheet() {
    final updates = widget.updates;
    final release = updates.release;
    final quiet = gs(14, lineHeight: 1.5, color: C.onSurfaceVariant);
    if (release == null) {
      return SheetDialog(
        title: 'Update',
        children: [
          CssText(
            updates.checking
                ? 'Looking for a new version…'
                : updates.error.isNotEmpty
                    ? updates.error
                    : 'You have the newest version.',
            style: quiet,
          ),
          if (!updates.checking && updates.error.isNotEmpty) ...[
            const SizedBox(height: 12),
            Align(
              alignment: Alignment.centerLeft,
              child: CssButton(
                label: 'Try again',
                kind: CssButtonKind.tonal,
                onTap: () => unawaited(updates.check()),
              ),
            ),
          ],
        ],
      );
    }
    final notes = plainNotes(release.notes);
    final obstacle = _obstacle;
    final note = updates.error.isNotEmpty
        ? updates.error
        : updates.step == UpdateStep.ready
            ? updates.busy.isNotEmpty
                ? updates.busy
                : 'Ready. Tintcade closes for a moment and opens again.'
            : obstacle ?? '';
    return SheetDialog(
      title: 'Tintcade ${release.version}',
      children: [
        Expanded(
          child: CssBox(
            'update-card',
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: C.surfaceContainerHigh,
              borderRadius: BorderRadius.circular(S.l),
            ),
            child: SingleChildScrollView(
              child: LinkText.raw(
                notes.isEmpty ? tr('Nothing was written about it.') : notes,
                style: quiet,
              ),
            ),
          ),
        ),
        const SizedBox(height: 12),
        if (updates.step == UpdateStep.downloading) ...[
          LinearProgressIndicator(
            value: updates.progress > 0 ? updates.progress : null,
            borderRadius: BorderRadius.circular(S.full),
          ),
          const SizedBox(height: 12),
        ] else if (note.isNotEmpty) ...[
          CssText(note, style: quiet),
          const SizedBox(height: 12),
        ],
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            if (updates.step == UpdateStep.downloading)
              CssButton(
                label: 'Cancel',
                kind: CssButtonKind.tonal,
                onTap: updates.cancel,
              )
            else if (updates.step == UpdateStep.ready)
              CssButton(
                label: 'Restart and update',
                kind: CssButtonKind.filled,
                onTap: () => unawaited(updates.restart()),
              )
            else if (obstacle == '')
              CssButton(
                label: release.size > 0
                    ? 'Download (${(release.size / 1048576).ceil()} MB)'
                    : 'Download',
                icon: 'download',
                iconSize: 18,
                kind: CssButtonKind.filled,
                onTap: () => unawaited(updates.download()),
              ),
            CssButton(
              label: 'Open on GitHub',
              kind: CssButtonKind.text,
              onTap: () => unawaited(
                (widget.open ?? openExternalUrl)(release.page),
              ),
            ),
          ],
        ),
      ],
    );
  }
}
