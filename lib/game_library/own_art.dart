part of '../game_library.dart';

const _artSlots = ['cover', 'background', 'logo', 'wide', 'icon'];

/// Keeps a copy of a picture the user picked and returns its address.
Future<String> keepOwnArt(Uint8List bytes) async {
  var hash = 0xcbf29ce484222325;
  for (final byte in bytes) {
    hash = ((hash ^ byte) * 0x100000001b3) & 0x7fffffffffffffff;
  }
  final file = File(
    '${ownArtDir().path}/${hash.toRadixString(16)}-${bytes.length}',
  );
  if (!await file.exists()) {
    await file.parent.create(recursive: true);
    final fresh = File('${file.path}.new');
    await fresh.writeAsBytes(bytes, flush: true);
    await fresh.rename(file.path);
  }
  return '${file.uri}';
}

Iterable<String> _ownArt(GameArt art) => [
      for (final slot in _artSlots)
        if (art[slot] case final url?
            when url.startsWith('${ownArtDir().uri}'))
          url,
    ];

/// Older versions wrote whole pictures between the names of the games, which
/// then stayed in memory. Returns whether there were any.
Future<bool> _moveOutArt(GameArt art) async {
  var moved = false;
  for (final slot in _artSlots) {
    final url = art[slot];
    if (url == null || !url.startsWith('data:')) continue;
    try {
      art.set(slot, await keepOwnArt(UriData.parse(url).contentAsBytes()));
      moved = true;
    } catch (_) {
      // It stays as it is.
    }
  }
  return moved;
}

/// Deletes the pictures of [before] that nobody uses any longer.
Future<void> _dropOldArt(GameArt before) async {
  final own = _ownArt(before).toSet();
  if (own.isEmpty) return;
  final used = {
    for (final game in await _readSaved()) ..._ownArt(game.art),
    for (final game in await loadLocalGames()) ..._ownArt(game.art),
  };
  for (final url in own.difference(used)) {
    final file = File.fromUri(Uri.parse(url));
    if (await file.exists()) await file.delete();
  }
}

bool _movedOutArt = false;

Future<void> _moveOutAllArt() async {
  if (_movedOutArt) return;
  _movedOutArt = true;
  Future<bool> needed(File file) async =>
      await file.exists() && (await file.readAsString()).contains('"data:');
  try {
    if (await needed(savedGamesFile())) {
      await inTurn(savedGamesFile().path, () async {
        final saved = await _readSaved();
        var moved = false;
        for (final game in saved) {
          if (await _moveOutArt(game.art)) moved = true;
        }
        if (moved) await _writeSaved(saved);
      });
    }
    if (await needed(libraryFile())) {
      await _updateLibrary(libraryFile(), (library) async {
        for (final game in library.games) {
          await _moveOutArt(game.art);
        }
      });
    }
  } catch (_) {
    // The pictures are shown from where they are.
  }
}
