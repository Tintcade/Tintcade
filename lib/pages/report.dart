import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../css.dart';
import '../notifications.dart';
import '../platform.dart' show errorText, openExternalUrl, pickFolder;
import '../tokens.dart';
import '../updates/report.dart';
import '../widgets.dart';
import 'dialogs/sheet_dialog.dart';
import 'reader.dart' show openSheet;

/// Lets the user see and change every word of a report before it goes
/// anywhere.
Future<void> showReport(BuildContext context) => openSheet(
      context,
      'Report a problem',
      (_) => const ReportDialog(),
    );

class ReportDialog extends StatefulWidget {
  const ReportDialog({
    super.key,
    this.gather = problemReport,
    this.open = openExternalUrl,
    this.folder = pickFolder,
  });

  final Future<String> Function() gather;
  final Future<bool> Function(String url) open;
  final Future<String?> Function({required String title}) folder;

  @override
  State<ReportDialog> createState() => _ReportDialogState();
}

class _ReportDialogState extends State<ReportDialog> {
  final _what = TextEditingController();
  final _details = TextEditingController();
  bool _ready = false;

  @override
  void initState() {
    super.initState();
    unawaited(_gather());
  }

  Future<void> _gather() async {
    var text = '';
    try {
      text = await widget.gather();
    } catch (error) {
      text = 'Nothing could be gathered: ${errorText(error)}';
    }
    if (!mounted) return;
    setState(() {
      _details.text = text;
      _ready = true;
    });
  }

  @override
  void dispose() {
    _what.dispose();
    _details.dispose();
    super.dispose();
  }

  String get _all => [_what.text.trim(), _details.text.trim()]
      .where((part) => part.isNotEmpty)
      .join('\n\n');

  void _tell(String body, {String icon = 'check'}) => notifications.notify(
        title: 'Report a problem',
        body: body,
        icon: icon,
      );

  Future<void> _copy() async {
    await Clipboard.setData(ClipboardData(text: _all));
    _tell('The report is copied.');
  }

  Future<void> _save() async {
    try {
      final folder = await widget.folder(title: 'Save the report in');
      if (folder == null) return;
      var file = File('$folder/tintcade-report.txt');
      for (var i = 2; await file.exists(); i++) {
        file = File('$folder/tintcade-report-$i.txt');
      }
      await file.writeAsString('$_all\n');
      _tell('Saved as ${file.path.split('/').last}.');
    } catch (error) {
      _tell(errorText(error), icon: 'error');
    }
  }

  Future<void> _github() async {
    final (:url, :cut) = issueAddress(_what.text.trim(), _details.text.trim());
    if (cut) {
      await Clipboard.setData(ClipboardData(text: _all));
      _tell('The report is too long for the link, so all of it is copied too.');
    }
    if (!await widget.open('$url')) {
      _tell('Could not open the browser.', icon: 'error');
    }
  }

  Widget _field(
    TextEditingController text,
    String label,
    String hint, {
    TextStyle? style,
  }) =>
      Semantics(
        label: label,
        child: CssBox(
          'report-text',
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(
            color: C.surfaceContainerHigh,
            borderRadius: BorderRadius.circular(S.m),
          ),
          child: TextField(
            controller: text,
            maxLines: null,
            expands: true,
            textAlignVertical: TextAlignVertical.top,
            style: style ?? gs(14, lineHeight: 1.45, color: C.onSurface),
            decoration: InputDecoration.collapsed(
              hintText: tr(hint),
              hintStyle: gs(14, color: C.onSurfaceVariant),
            ),
          ),
        ),
      );

  @override
  Widget build(BuildContext context) => SheetDialog(
        title: 'Report a problem',
        width: 760,
        children: [
          SizedBox(
            height: 92,
            child: _field(_what, 'What happened', 'What happened, and what '
                'did you do before that?'),
          ),
          const SizedBox(height: 10),
          CssText(
            'Nothing is sent by itself. Names, folders of yours, Steam ids and '
            'keys are taken out; look over the rest and change what you like.',
            style: gs(13, color: C.onSurfaceVariant),
          ),
          const SizedBox(height: 10),
          Expanded(
            child: _ready
                ? _field(
                    _details,
                    'Details',
                    '',
                    style: gs(13, lineHeight: 1.45, color: C.onSurfaceVariant)
                        .copyWith(fontFamily: 'monospace'),
                  )
                : const Center(child: CircularProgressIndicator()),
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              CssButton(
                label: 'Open on GitHub',
                icon: 'open_in_new',
                iconSize: 18,
                kind: CssButtonKind.filled,
                enabled: _ready,
                onTap: () => unawaited(_github()),
              ),
              CssButton(
                label: 'Copy',
                kind: CssButtonKind.tonal,
                enabled: _ready,
                onTap: () => unawaited(_copy()),
              ),
              CssButton(
                label: 'Save as file',
                kind: CssButtonKind.tonal,
                enabled: _ready,
                onTap: () => unawaited(_save()),
              ),
            ],
          ),
        ],
      );
}

/// For the settings.
class ReportRow extends StatelessWidget {
  const ReportRow({super.key});

  @override
  Widget build(BuildContext context) => SettingRow(
        padding: const EdgeInsets.fromLTRB(20, 12, 12, 12),
        child: Row(
          children: [
            Expanded(
              child: SettingText(
                title: 'Report a problem',
                detail: 'Puts together what helps to find a mistake. You see '
                    'all of it before you send it yourself.',
              ),
            ),
            const SizedBox(width: 16),
            CssButton(
              label: 'Write a report',
              kind: CssButtonKind.tonal,
              onTap: () => unawaited(showReport(context)),
            ),
          ],
        ),
      );
}

/// The two lines on the left of a row in the settings.
class SettingText extends StatelessWidget {
  const SettingText({super.key, required this.title, required this.detail});

  final String title;
  final String detail;

  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        spacing: 2,
        children: [
          CssText(title, style: gs(16, weight: 500, lineHeight: 22 / 16)),
          if (detail.isNotEmpty)
            CssText(
              detail,
              style: gs(14, lineHeight: 20 / 14, color: C.onSurfaceVariant),
            ),
        ],
      );
}
