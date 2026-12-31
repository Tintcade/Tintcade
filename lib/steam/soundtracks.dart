part of '../steam.dart';

/// The music of a game. [folder] is empty until it is installed.
typedef SteamSoundtrack = ({
  int appid,
  String name,
  String folder,
  List<String> tracks,
});

const _musicEndings = ['.mp3', '.flac', '.ogg', '.oga', '.opus', '.m4a', '.wav'];

/// The soundtracks the user has. Steam keeps them apart from the games.
Future<List<SteamSoundtrack>> steamSoundtracks() async {
  final root = await _currentSteamRoot();
  if (root == null) return const [];
  return Isolate.run(() => readSoundtracks(root, steamLibraryRoots()));
}

List<SteamSoundtrack> readSoundtracks(String root, List<String> libraries) {
  final files = _readLibraryFiles(root);
  final albums = <SteamSoundtrack>[];
  for (final appid in (files.packages ?? const <int, bool>{}).keys) {
    final app = files.apps[appid];
    if (app == null || app.type != 'music') continue;
    var folder = '';
    var tracks = const <String>[];
    // Nothing but a name, so that it stays in the folder for music.
    if (app.installDir.isNotEmpty &&
        !app.installDir.contains('/') &&
        app.installDir != '..') {
      for (final library in libraries) {
        final place = '$library/steamapps/music/${app.installDir}';
        tracks = _tracks(place);
        if (tracks.isEmpty) continue;
        folder = place;
        break;
      }
    }
    albums.add((appid: appid, name: app.name, folder: folder, tracks: tracks));
  }
  return albums
    ..sort((a, b) {
      final here = (a.folder.isEmpty ? 1 : 0) - (b.folder.isEmpty ? 1 : 0);
      return here != 0
          ? here
          : a.name.toLowerCase().compareTo(b.name.toLowerCase());
    });
}

/// Albums often come once as MP3 and once as FLAC. The first kind that is
/// there counts.
List<String> _tracks(String folder) {
  final byKind = <String, List<String>>{};
  try {
    for (final entry in Directory(folder).listSync(recursive: true)) {
      final name = entry.path.toLowerCase();
      for (final kind in _musicEndings) {
        if (entry is File && name.endsWith(kind)) {
          (byKind[kind] ??= []).add(entry.path);
        }
      }
    }
  } on IOException {
    return const [];
  }
  for (final kind in _musicEndings) {
    if (byKind[kind] case final found?) return found..sort();
  }
  return const [];
}

/// "03 - Some Song.mp3" is called "Some Song".
String trackName(String path) {
  final name = path.split('/').last;
  final dot = name.lastIndexOf('.');
  final bare = dot > 0 ? name.substring(0, dot) : name;
  final short = bare.replaceFirst(RegExp(r'^\d{1,3}(\s*[-._)]+\s*|\s+)'), '').trim();
  return short.isEmpty ? bare : short;
}
