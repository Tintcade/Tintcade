import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../css.dart';
import '../game_library.dart' show formatSizeBytes;
import '../steam.dart';
import '../tokens.dart';
import '../widgets.dart';
import 'dialogs/sheet_dialog.dart';
import 'dialogs/steam_loader.dart';
import 'reader.dart' show openSheet;

typedef LoadCloudFiles = Future<({List<CloudFile> files, bool live})> Function();

/// Which files of a game Steam keeps in its cloud.
Future<void> openCloudFiles(BuildContext context, int appid, String title) =>
    openSheet(
      context,
      'Cloud files',
      (_) => CloudFilesPage(
        title: title,
        load: () => steamCloudFiles(appid),
      ),
    );

class CloudFilesPage extends StatelessWidget {
  const CloudFilesPage({super.key, required this.title, required this.load});

  final String title;
  final LoadCloudFiles load;

  static String _when(int time) => time == 0
      ? ''
      : '${DateTime.fromMillisecondsSinceEpoch(time * 1000)}'.substring(0, 16);

  /// Without where Steam puts it on each system.
  static String _name(String name) =>
      name.replaceFirst(RegExp(r'^%\w+%/?'), '');

  Widget _row(CloudFile file) => CssBox(
        'cloud-file',
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        margin: const EdgeInsets.only(bottom: 4),
        decoration: BoxDecoration(
          color: C.surfaceContainerHigh,
          borderRadius: BorderRadius.circular(S.m),
        ),
        child: Row(
          spacing: 14,
          children: [
            SymbolIcon(
              file.inCloud ? 'cloud' : 'upload',
              size: 20,
              color: C.onSurfaceVariant,
            ),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  CssText.raw(
                    _name(file.name),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: gs(15, color: C.onSurface),
                  ),
                  CssText(
                    !file.inCloud
                        ? 'Not uploaded yet'
                        : file.here
                            ? 'In the cloud and on this computer'
                            : 'Only in the cloud',
                    style: gs(13, color: C.onSurfaceVariant),
                  ),
                ],
              ),
            ),
            CssText(_when(file.changed),
                style: gs(13, color: C.onSurfaceVariant)),
            SizedBox(
              width: 80,
              child: CssText(
                formatSizeBytes(file.size),
                textAlign: TextAlign.end,
                style: gs(13, color: C.onSurfaceVariant),
              ),
            ),
          ],
        ),
      );

  @override
  Widget build(BuildContext context) => SheetDialog(
        title: 'Cloud files of $title',
        width: 760,
        children: [
          Expanded(
            child: SteamLoader(
              load: load,
              builder: (context, found, _) {
                final files = found.files;
                if (files.isEmpty) {
                  return Center(
                    child: SteamHint(
                      found.live
                          ? 'Steam keeps no files of this game.'
                          : 'Open Steam to see what it keeps of this game.',
                    ),
                  );
                }
                final cloud = files.where((file) => file.inCloud);
                final size = cloud.fold(0, (sum, file) => sum + file.size);
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    CssText(
                      [
                        cloud.length == 1
                            ? 'Steam keeps one file, ${formatSizeBytes(size)}.'
                            : 'Steam keeps ${cloud.length} files, '
                                '${formatSizeBytes(size)}.',
                        if (!found.live)
                          'Steam is closed, so this is from the last time it '
                              'was open.',
                      ].join(' '),
                      style: gs(14, color: C.onSurfaceVariant),
                    ),
                    const SizedBox(height: 12),
                    Expanded(
                      child: ListView.builder(
                        itemCount: files.length,
                        itemBuilder: (_, at) => _row(files[at]),
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
        ],
      );
}
