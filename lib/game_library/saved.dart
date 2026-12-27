part of '../game_library.dart';

Future<List<SavedGame>> loadSaved() async {
  try {
    final file = savedGamesFile();
    if (!await file.exists()) return [];
    final raw = jsonDecode(await file.readAsString());
    final list = raw is Map ? raw['games'] : raw;
    if (list is! List) return [];
    return [for (final item in list) SavedGame.fromJson(item)];
  } catch (_) {
    return [];
  }
}

Future<void> _writeSaved(List<SavedGame> games) async {
  final file = savedGamesFile();
  await file.parent.create(recursive: true);
  final json = const JsonEncoder.withIndent('  ')
      .convert({'games': [for (final g in games) g.toJson()]});
  final temp = File('${file.path}.tmp');
  await temp.writeAsString('$json\n');
  await temp.rename(file.path);
}

Future<void> _saveRecord(SavedGame record) async {
  final saved = await loadSaved();
  final index = saved.indexWhere((g) => g.id == record.id);
  if (index >= 0) {
    saved[index] = record;
  } else {
    saved.add(record);
  }
  await _writeSaved(saved);
}

