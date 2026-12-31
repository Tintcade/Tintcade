part of '../game_library.dart';

enum UninstallMethod {
  /// Steam asks for confirmation and removes the files.
  steam,

  /// Tintcade asks, then Legendary removes the files.
  epic,

  /// Tintcade asks, then the plugin it is from removes the files.
  plugin,

  /// Only takes the game off the list. Its files were never ours.
  local,
}

UninstallMethod? uninstallMethod(Game game) {
  if (pluginGame(game) case final own?) {
    return own.installed && own.canUninstall ? UninstallMethod.plugin : null;
  }
  // It would come back as long as Steam has it.
  if (game.shortcut != null) return null;
  if (game.store == 'Local') return UninstallMethod.local;
  if (game.store == 'Steam' && game.steamId != null && game.installPath != null) {
    return Platform.isLinux ? UninstallMethod.steam : null;
  }
  final epic = game.epic;
  if (epic?.installPath != null && epic!.launcher == 'legendary') {
    return UninstallMethod.epic;
  }
  return null;
}

/// Returns false when the user decided against it in Steam.
Future<bool> uninstallGame(Game game) async {
  switch (uninstallMethod(game)) {
    case UninstallMethod.steam:
      return uninstallSteamGame(game.steamId!, game.installPath!);
    case UninstallMethod.epic:
      await game.epic!.uninstall();
      return true;
    case UninstallMethod.plugin:
      await uninstallPluginGame(pluginGame(game)!);
      return true;
    case UninstallMethod.local:
      await _updateLibrary(libraryFile(), (library) async {
        library.games.removeWhere((entry) => entry.id == game.id);
      });
      return true;
    case null:
      throw PlatformExceptionText('This game cannot be uninstalled from here.');
  }
}
