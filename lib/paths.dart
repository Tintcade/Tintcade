import 'dart:io';

/// Keeps tests away from the user's own settings.
Directory? configDirForTests;

Directory configDir() {
  if (configDirForTests case final dir?) return dir;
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
File steamSessionFile([Directory? dir]) =>
    File('${(dir ?? configDir()).path}/steam.json');
File steamCacheFile([Directory? dir]) =>
    File('${(dir ?? configDir()).path}/steam-cache.json');
File steamAccountsFile([Directory? dir]) =>
    File('${(dir ?? configDir()).path}/steam-accounts.json');
File epicAccountsFile([Directory? dir]) =>
    File('${(dir ?? configDir()).path}/epic-accounts.json');
File steamSearchCacheFile() => File('${configDir().path}/steam-search-cache.json');
File savedGamesFile() => File('${configDir().path}/saved-games.json');
File steamRequestsFile() => File('${configDir().path}/steam-requests.json');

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

Directory aureliaRootDir([Directory? dir]) =>
    Directory('${(dir ?? configDir()).path}/aurelia');

Directory aureliaAccountDir(String accountId, [Directory? dir]) =>
    Directory('${aureliaRootDir(dir).path}/accounts/$accountId');
