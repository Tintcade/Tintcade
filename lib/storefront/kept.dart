part of '../storefront.dart';

/// Answers of the stores on disk, so that a page is there at once and nothing
/// of it stays in memory.
class _Kept {
  _Kept(this._folder, this._now);

  final Directory Function() _folder;
  final DateTime Function() _now;

  /// What is older is deleted.
  static const _oldest = Duration(days: 8);
  bool _cleaned = false;

  File _file(String name) => File('${_folder().path}/$name.json');

  /// Null when there is none, or it is older than [age].
  Future<String?> read(String name, Duration age) async {
    try {
      final file = _file(name);
      final old = _now().difference(await file.lastModified());
      return old < age ? await file.readAsString() : null;
    } on IOException {
      return null;
    } on FormatException {
      return null;
    }
  }

  Future<void> write(String name, String body) async {
    try {
      final file = _file(name);
      await file.parent.create(recursive: true);
      // A half written answer could not be read.
      final fresh = File('${file.path}.$pid.new');
      await fresh.writeAsString(body);
      await fresh.rename(file.path);
      if (_cleaned) return;
      _cleaned = true;
      await for (final entry in file.parent.list()) {
        if (entry is File &&
            _now().difference(await entry.lastModified()) > _oldest) {
          await entry.delete();
        }
      }
    } on IOException {
      // It is asked for again the next time.
    }
  }
}
