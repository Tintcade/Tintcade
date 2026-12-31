import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'platform.dart' show PlatformExceptionText;

typedef FolderFile = ({
  /// From the folder on.
  String path,
  int size,
  DateTime changed,

  /// Whether it is a program.
  bool runs,
});

typedef FolderContents = ({
  List<String> folders,
  List<FolderFile> files,
  Map<String, String> links,
  int size,
});

/// Whether [name] is one of a file or folder, and no way to somewhere else.
bool isFileName(String name) =>
    name.isNotEmpty &&
    name != '.' &&
    name != '..' &&
    !name.contains('/') &&
    !name.contains('\u0000');

/// Whether [path] can only lead to something in the folder it starts from.
bool staysInside(String path) => path.split('/').every(isFileName);

FolderContents _list(String root) {
  final folders = <String>[];
  final files = <FolderFile>[];
  final links = <String, String>{};
  var size = 0;
  for (final entry
      in Directory(root).listSync(recursive: true, followLinks: false)) {
    final path = entry.path.substring(root.length + 1);
    switch (entry) {
      case Directory():
        folders.add(path);
      case Link():
        links[path] = entry.targetSync();
      case File():
        final stat = entry.statSync();
        size += stat.size;
        files.add((
          path: path,
          size: stat.size,
          changed: stat.modified,
          runs: stat.mode & 0x49 != 0,
        ));
    }
  }
  return (folders: folders, files: files, links: links, size: size);
}

// Separate, so the isolate gets nothing but the path.
Future<FolderContents> _listInBackground(String root) =>
    Isolate.run(() => _list(root));

/// Everything in [folder]. Links are not followed.
Future<FolderContents> listFolder(Directory folder) async {
  final path = folder.path;
  return _listInBackground(
    path.endsWith('/') ? path.substring(0, path.length - 1) : path,
  );
}

/// Copies files piece by piece, so that it can be stopped at any time and never
/// needs more memory than one piece. What is there from the last time stays.
class FolderCopy {
  FolderCopy(this.from, this.to, this.contents);

  static const _piece = 1024 * 1024;

  final Directory from;
  final Directory to;
  final FolderContents contents;

  /// In bytes, with what was there before.
  int done = 0;

  /// In bytes, only what was copied now.
  int written = 0;
  bool _stopped = false;
  final _there = <String>{};

  void stop() => _stopped = true;

  /// Finds what was copied before, and returns its size.
  Future<int> alreadyThere() async {
    if (!await to.exists()) return 0;
    var size = 0;
    for (final file in contents.files) {
      final stat = await FileStat.stat('${to.path}/${file.path}');
      if (stat.type == FileSystemEntityType.file &&
          stat.size == file.size &&
          // Some disks only know every other second.
          stat.modified.difference(file.changed).inSeconds.abs() <= 2) {
        _there.add(file.path);
        size += file.size;
      }
    }
    return size;
  }

  Future<void> run(void Function() onProgress) async {
    await to.create(recursive: true);
    for (final folder in contents.folders) {
      if (_stopped) return;
      await Directory('${to.path}/$folder').create(recursive: true);
    }
    final piece = Uint8List(_piece);
    final clock = Stopwatch()..start();
    void tell() {
      if (clock.elapsedMilliseconds < 250) return;
      clock.reset();
      onProgress();
    }

    for (final file in contents.files) {
      if (_stopped) return;
      if (_there.contains(file.path)) {
        done += file.size;
      } else {
        await _copy(file, piece, tell);
      }
      tell();
    }
    onProgress();
  }

  Future<void> _copy(
    FolderFile file,
    Uint8List piece,
    void Function() tell,
  ) async {
    final target = File('${to.path}/${file.path}');
    final input = await File('${from.path}/${file.path}').open();
    var size = 0;
    try {
      final output = await target.open(mode: FileMode.writeOnly);
      try {
        while (!_stopped) {
          final length = await input.readInto(piece);
          if (length == 0) break;
          await output.writeFrom(piece, 0, length);
          size += length;
          done += length;
          written += length;
          tell();
        }
      } finally {
        await output.close();
      }
    } finally {
      await input.close();
    }
    if (_stopped) return;
    if (size != file.size) {
      throw PlatformExceptionText('${file.path} changed while it was copied.');
    }
    try {
      await target.setLastModified(file.changed);
    } on FileSystemException {
      // It is only copied again when this is stopped and goes on.
    }
  }
}

const partEnding = '.tintcade-part';
const _mark = '.made-by-tintcade';

/// The folder something is copied to until it is complete. A mark in it tells
/// that Tintcade made it, and nothing without the mark is ever deleted.
class PartFolder {
  PartFolder(this.target) : folder = Directory('${target.path}$partEnding');

  /// Where it is once it is complete.
  final Directory target;
  final Directory folder;

  File get _marked => File('${folder.path}/$_mark');

  Future<bool> get _own async =>
      await FileSystemEntity.type(folder.path, followLinks: false) ==
          FileSystemEntityType.directory &&
      await _marked.exists();

  Future<void> claim() async {
    if (await _own) return;
    if (await FileSystemEntity.type(folder.path, followLinks: false) !=
        FileSystemEntityType.notFound) {
      throw PlatformExceptionText(
        'There is a folder at ${folder.path} that Tintcade did not make.',
      );
    }
    await folder.create();
    await _marked.create();
  }

  Future<void> remove() async {
    if (await _own) await folder.delete(recursive: true);
  }

  /// Gives it its name. With [replace] what had it before is deleted after.
  Future<void> finish({bool replace = false}) async {
    final old = Directory('${target.path}.tintcade-old');
    final there = await target.exists();
    if (there) {
      if (!replace) {
        throw PlatformExceptionText('There is a folder at ${target.path} already.');
      }
      await target.rename(old.path);
    }
    try {
      await _marked.delete();
      await folder.rename(target.path);
    } catch (_) {
      if (there) await old.rename(target.path);
      rethrow;
    }
    if (there) await old.delete(recursive: true);
  }
}

/// Lets the [paths] in [folder] be started again.
Future<void> markPrograms(Directory folder, List<String> paths) async {
  const most = 200;
  for (var at = 0; at < paths.length; at += most) {
    final some = [
      for (final path in paths.skip(at).take(most))
        if (staysInside(path)) '${folder.path}/$path',
    ];
    await Process.run('chmod', ['+x', '--', ...some]);
  }
}

/// Makes [links] again, those that stay in [folder].
Future<void> makeLinks(Directory folder, Map<String, String> links) async {
  for (final MapEntry(key: path, value: target) in links.entries) {
    if (!staysInside(path) || target.startsWith('/')) continue;
    // Each ".." has to be made up for by a folder on the way to the link.
    var depth = path.split('/').length - 1;
    var inside = true;
    for (final part in target.split('/')) {
      if (part == '..') depth--;
      if (part != '..' && part != '.' && part.isNotEmpty) depth++;
      inside &= depth >= 0;
    }
    if (!inside) continue;
    final link = Link('${folder.path}/$path');
    if (await FileSystemEntity.type(link.path, followLinks: false) ==
        FileSystemEntityType.notFound) {
      await link.create(target, recursive: true);
    }
  }
}

/// Has the disk of [folder] write everything down, so that it can be unplugged.
Future<void> writeOut(Directory folder) async {
  try {
    await Process.run('sync', ['-f', folder.path]);
  } on ProcessException {
    // The system does it soon by itself.
  }
}
