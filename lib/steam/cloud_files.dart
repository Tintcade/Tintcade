part of '../steam.dart';

/// The notes of a game that were written in Steam's own overlay.
Future<List<({String title, String text})>> steamGameNotes(int appid) async {
  final root = await _currentSteamRoot();
  if (root == null) return const [];
  final account = activeSteamLocalAccount(root).accountId;
  try {
    return parseSteamNotes(await File(
      '$root/userdata/$account/2371090/remote/notes_$appid',
    ).readAsString());
  } catch (_) {
    // This game has none.
    return const [];
  }
}

/// A file Steam's cloud has of a game, or is about to get.
typedef CloudFile = ({
  String name,
  int size,

  /// When it was changed, in Unix time.
  int changed,
  bool inCloud,
  bool here,
});

/// Steam puts where a file belongs in front of its name on one side only.
String _cloudName(String name) => name.replaceFirst(RegExp(r'^%\w+%/?'), '');

/// The files of `remotecache.vdf`, where Steam notes what it keeps in step.
List<CloudFile> parseRemoteCache(String text) {
  final root = _asMap(parseSteamVdf(text));
  final files = root.values.whereType<Map>().firstOrNull;
  int number(Object? value) => int.tryParse('$value') ?? 0;
  return [
    for (final MapEntry(:key, :value) in (files ?? const {}).entries)
      // Deleted ones stay in there, without a size.
      if (value is Map && number(value['persiststate']) == 0)
        (
          name: '$key',
          size: number(value['size']),
          changed: number(value['time']),
          // 0 when it was never uploaded.
          inCloud: number(value['remotetime']) > 0,
          here: number(value['localtime']) > 0,
        ),
  ];
}

/// The list of the cloud with what this computer knows about it.
List<CloudFile> mergeCloudFiles(List<CloudFile> cloud, List<CloudFile> local) {
  final here = {for (final file in local) _cloudName(file.name): file};
  return [
    for (final file in cloud)
      (
        name: file.name,
        size: file.size,
        changed: file.changed,
        inCloud: true,
        here: here.remove(_cloudName(file.name))?.here ?? false,
      ),
    // Those Steam has not uploaded yet.
    for (final file in here.values)
      if (file.here)
        (
          name: file.name,
          size: file.size,
          changed: file.changed,
          inCloud: false,
          here: true,
        ),
  ]..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
}

/// What Steam's cloud has of the game [appid]. It is only read. [live] is false
/// when Steam did not answer and this is what it noted the last time.
Future<({List<CloudFile> files, bool live})> steamCloudFiles(
  int appid, {
  SteamServiceCall call = SteamService.call,
  String? root,
}) async {
  final steam = root ?? await _currentSteamRoot();
  if (steam == null) throw PlatformExceptionText('Steam was not found.');
  var local = const <CloudFile>[];
  final account = activeSteamLocalAccount(steam).accountId;
  if (account != null) {
    try {
      local = parseRemoteCache(await File(
        '$steam/userdata/$account/$appid/remotecache.vdf',
      ).readAsString());
    } on FileSystemException {
      // Steam never kept anything of it on this computer.
    }
  }
  const page = 500, most = 5000;
  final cloud = <CloudFile>[];
  try {
    while (cloud.length < most) {
      final answer = await call('Cloud.EnumerateUserFiles', {
        1: appid,
        2: true,
        3: page,
        4: cloud.length,
      });
      final files = answer.messages(1).toList();
      for (final file in files) {
        cloud.add((
          name: file.text(3),
          size: file.number(5),
          changed: file.number(4),
          inCloud: true,
          here: false,
        ));
      }
      if (files.isEmpty || cloud.length >= answer.number(2)) break;
    }
  } on PlatformExceptionText {
    return (files: mergeCloudFiles(
      [for (final file in local) if (file.inCloud) file],
      local,
    ), live: false);
  }
  return (files: mergeCloudFiles(cloud, local), live: true);
}
