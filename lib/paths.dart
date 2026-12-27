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
File steamSearchCacheFile() => File('${configDir().path}/steam-search-cache.json');
File savedGamesFile() => File('${configDir().path}/saved-games.json');
File steamInstalledFile() =>
    File('${configDir().path}/steam-installed.json');
Directory artCacheDir() => Directory('${configDir().path}/art-cache');

Directory tintcadeAppsDir() {
  final env = Platform.environment;
  final home = env['HOME'] ?? env['USERPROFILE'] ?? '.';
  if (Platform.isWindows) {
    final base = env['LOCALAPPDATA'] ?? '$home\\AppData\\Local';
    return Directory('$base\\Tintcade\\Apps');
  }
  if (Platform.isMacOS) {
    return Directory('$home/Library/Application Support/Tintcade/Apps');
  }
  final data = env['XDG_DATA_HOME'] ?? '$home/.local/share';
  return Directory('$data/Tintcade/Apps');
}
