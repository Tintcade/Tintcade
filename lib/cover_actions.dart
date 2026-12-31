import 'dart:io';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import 'game_detail/achievement_sets.dart' show SaveGame;
import 'game_detail/art_editor_dialog.dart';
import 'game_detail/art_source_tabs.dart';
import 'game_library.dart';
import 'notifications.dart';
import 'tokens.dart';

Future<void> editArt(
  BuildContext context,
  Game game,
  SaveGame save,
  String steamGridDbKey,
) =>
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      barrierColor: fade(C.scrim, 0.65),
      builder: (_) => ArtEditorDialog(
        game: game,
        save: save,
        steamGridDbKey: steamGridDbKey,
      ),
    );

/// The cover its store has for [game], when it shows another one now.
String? storeCover(Game game) {
  final cover =
      steamArtSource(game)['cover'] ?? epicArtSource(game)['cover'];
  return cover == game.art.cover ? null : cover;
}

Future<void> setCover(Game game, SaveGame save, String? url) async {
  try {
    await save(game.copyWith(art: game.art.copy()..cover = url));
  } catch (_) {
    notifications.notify(
      title: game.name,
      body: 'Could not save the cover.',
      icon: 'error',
    );
  }
}

/// Uses a picture from this computer as the cover.
Future<void> pickCover(Game game, SaveGame save) async {
  final String url;
  try {
    final path = await pickImagePath();
    if (path == null) return;
    final bytes = await File(path).readAsBytes();
    // Only pictures that can be shown.
    final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
    (await ui.ImageDescriptor.encoded(buffer)).dispose();
    buffer.dispose();
    url = await keepOwnArt(bytes);
  } catch (_) {
    notifications.notify(
      title: game.name,
      body: 'This image could not be opened. Choose another file.',
      icon: 'error',
    );
    return;
  }
  await setCover(game, save, url);
}
