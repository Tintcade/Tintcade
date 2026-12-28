import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tintcade/config.dart';
import 'package:tintcade/game_library.dart';
import 'package:tintcade/steam.dart';

void main() {
  test('parse library folders and manifest', () {
    const folders = '''
"libraryfolders"
{
  "0"
  {
    "path" "/home/user/.local/share/Steam"
  }
}
''';
    expect(parseSteamLibraryFolders(folders), ['/home/user/.local/share/Steam']);
    const manifest = '''
"AppState"
{
  "appid" "4001890"
  "name" "How to Fish"
  "installdir" "How to Fish"
  "SizeOnDisk" "643047696"
}
''';
    final data = parseSteamManifest(manifest);
    expect(data['appid'], '4001890');
    expect(data['name'], 'How to Fish');
    expect(data['installdir'], 'How to Fish');
    expect(data['SizeOnDisk'], '643047696');
  });

  test('scans installed steam games', () async {
    final root = await Directory.systemTemp.createTemp();
    addTearDown(() => root.delete(recursive: true));
    final steamapps = Directory('${root.path}/steamapps');
    await steamapps.create();
    final gameDir = Directory('${steamapps.path}/common/My Game');
    await gameDir.create(recursive: true);
    await File('${steamapps.path}/appmanifest_123.acf').writeAsString('''
"AppState"
{
  "appid" "123"
  "name" "My Game"
  "installdir" "My Game"
  "SizeOnDisk" "2048"
}
''');
    final toolDir = Directory('${steamapps.path}/common/Proton - Experimental');
    await toolDir.create(recursive: true);
    await File('${steamapps.path}/appmanifest_456.acf').writeAsString('''
"AppState"
{
  "appid" "456"
  "name" "Proton Experimental"
  "installdir" "Proton - Experimental"
}
''');
    await File('${steamapps.path}/appmanifest_789.acf').writeAsString('''
"AppState"
{
  "appid" "789"
  "name" "Missing"
  "installdir" "Missing"
}
''');
    final games = scanInstalledSteamGames(libraryRoots: [root.path]);
    expect(games, hasLength(1));
    expect(games.single.appid, 123);
    expect(games.single.name, 'My Game');
    expect(games.single.installPath, '${steamapps.path}/common/My Game');
    expect(games.single.sizeBytes, 2048);
  });

  test('steam game uses install location', () {
    final game = steamGame(
      SteamGame(
        appid: 123,
        name: 'My Game',
        playtimeMinutes: 0,
        cover: 'cover',
        wide: 'wide',
      ),
      installed: const InstalledSteamGame(
        appid: 123,
        name: 'My Game',
        installPath: '/games/my game',
        sizeBytes: 1024 * 1024 * 1024,
      ),
    );
    expect(game.installed, isTrue);
    expect(game.steamId, 123);
    expect(game.installPath, '/games/my game');
    expect(game.size, '1.0 GB');
  });

  test('ignore Tintcade system setting round trips', () {
    final raw = Config.defaultConfig.toJson();
    expect((raw['library'] as Map)['ignoreTintcadeSystem'], isFalse);
    final on = normalizeConfig({
      'library': {'ignoreTintcadeSystem': true},
    });
    expect(on.library.ignoreTintcadeSystem, isTrue);
    expect(normalizeConfig(on.toJson()).library.ignoreTintcadeSystem, isTrue);
  });

  test('steam launch args', () {
    expect(steamLaunchArgs(730), ['-applaunch', '730']);
  });
}
