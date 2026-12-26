import 'dart:io';

Directory configDir() {
  final env = Platform.environment;
  final home = env['HOME'] ?? env['USERPROFILE'] ?? '.';
  String base;
  if (Platform.isWindows) {
    base = env['APPDATA'] ?? '$home\\AppData\\Roaming';
    return Directory('$base\\Tintcade');
  }
  if (Platform.isMacOS) {
    base = '$home/Library/Application Support';
    return Directory('$base/Tintcade');
  }
  base = env['XDG_CONFIG_HOME'] ?? '$home/.config';
  return Directory('$base/Tintcade');
}

File configFile() => File('${configDir().path}/config.json');
File libraryFile() => File('${configDir().path}/library.json');
File libraryLockFile() => File('${configDir().path}/library.lock');
File steamSessionFile() => File('${configDir().path}/steam.json');
File steamCacheFile() => File('${configDir().path}/steam-cache.json');
File savedGamesFile() => File('${configDir().path}/saved-games.json');
Directory artCacheDir() => Directory('${configDir().path}/art-cache');
