part of '../game_library.dart';

Future<List<SavedGame>> loadSaved() async {
  try {
    return await _readSaved();
  } catch (_) {
    return [];
  }
}

Future<List<SavedGame>> _readSaved() async {
  final file = savedGamesFile();
  if (!await file.exists()) return [];
  final raw = jsonDecode(await file.readAsString());
  final list = raw is Map ? raw['games'] : raw;
  if (list is! List) return [];
  return [for (final item in list) SavedGame.fromJson(item)];
}

/// For changing it. What cannot be read is kept beside it, instead of being
/// replaced by a single game.
Future<List<SavedGame>> _savedForChange() async {
  try {
    return await _readSaved();
  } on FormatException {
    final file = savedGamesFile();
    await file.copy('${file.path}.invalid');
    return [];
  }
}

Future<void> _writeSaved(List<SavedGame> games) async {
  final json = const JsonEncoder.withIndent('  ')
      .convert({'games': [for (final g in games) g.toJson()]});
  await replaceFile(savedGamesFile(), '$json\n');
}

Future<void> _saveRecord(SavedGame record) =>
    inTurn(savedGamesFile().path, () async {
      final saved = await _savedForChange();
      final index = saved.indexWhere((g) => g.id == record.id);
      final before = index < 0 ? null : saved[index].art;
      if (index >= 0) {
        saved[index] = record;
      } else {
        saved.add(record);
      }
      await _writeSaved(saved);
      if (before != null) await _dropOldArt(before);
    });
