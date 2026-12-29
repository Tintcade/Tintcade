import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tintcade/game_library.dart';
import 'package:tintcade/steam.dart';
import 'package:tintcade/steam/steam_ui.dart';

void main() {
  test('Steam is asked over its own debugging connection', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final port = server.port;
    addTearDown(() => server.close(force: true));
    var title = 'Steam';
    final expressions = <String>[];
    server.listen((request) async {
      if (WebSocketTransformer.isUpgradeRequest(request)) {
        final socket = await WebSocketTransformer.upgrade(request);
        socket.listen((data) {
          final message = jsonDecode(data as String) as Map;
          final expression = message['params']['expression'] as String;
          expressions.add(expression);
          if (expression.contains('never')) return;
          socket.add(jsonEncode({'method': 'Some.event'}));
          socket.add(jsonEncode({
            'id': message['id'],
            'result': expression.contains('throw')
                ? {'result': {}, 'exceptionDetails': {}}
                : {
                    'result': {'value': 42},
                  },
          }));
        });
        return;
      }
      request.response.write(jsonEncode([
        {
          'title': title,
          'webSocketDebuggerUrl': 'ws://localhost:$port/page/1',
        },
      ]));
      await request.response.close();
    });

    expect(await SteamUi.connect(port), isNull);
    title = 'SharedJSContext';
    final ui = (await SteamUi.connect(port))!;
    expect(await ui.run('return args.a', arguments: {'a': '"); evil('}), 42);
    expect(expressions.single, endsWith(r'''({"a":"\"); evil("})'''));
    await expectLater(ui.run('throw 1'), throwsA(isA<SteamUiException>()));
    await ui.close();
    await server.close(force: true);
    expect(await SteamUi.connect(port), isNull);
  });

  test('only the main browser process names the port', () {
    const port = '--remote-debugging-port=4321';
    expect(steamUiPortIn(['steamwebhelper', port]), 4321);
    expect(steamUiPortIn(['steamwebhelper', '--type=gpu', port]), isNull);
    expect(steamUiPortIn(['steamwebhelper']), isNull);
  });

  test('a balance only counts for the account it was asked for', () {
    final answer = {'id': '7', 'balance': r'$3.99'};
    expect(parseSteamUiWallet(answer, '7')?.balance, r'$3.99');
    expect(parseSteamUiWallet(answer, '8'), isNull);
    expect(parseSteamUiWallet({'id': '7', 'balance': ''}, '7'), isNull);
    expect(parseSteamUiWallet(<String, Object?>{}, '7'), isNull);
    expect(parseSteamUiWallet(null, '7'), isNull);
  });

  test('installed games know which account they need', () {
    SteamAccountLibrary library(String id, List<int> games) => (
          account: SteamAccount(id: id, name: 'Player $id', avatar: ''),
          games: [
            for (final appid in games)
              SteamGame(
                appid: appid,
                name: 'Game $appid',
                playtimeMinutes: 0,
                cover: '',
                wide: '',
              ),
          ],
        );
    InstalledSteamGame game(int appid, [String? owner]) => InstalledSteamGame(
          appid: appid,
          name: 'Game $appid',
          installPath: '/games/$appid',
          owner: owner,
        );
    final others = [library('2', [20]), library('3', [20, 30])];
    // Whoever installed it is the best guess, then whoever owns it.
    expect(steamOwnerOf(game(20, '3'), others)?.id, '3');
    expect(steamOwnerOf(game(20), others)?.id, '2');
    expect(steamOwnerOf(game(30, '9'), others)?.id, '3');
    expect(steamOwnerOf(game(40, '2'), others)?.id, '2');
    expect(steamOwnerOf(game(50), others), isNull);

    Game shown({bool installed = false}) => Game(
          id: -20,
          name: 'Game 20',
          store: 'Steam',
          installed: installed,
          favorite: false,
          art: GameArt(),
          description: '',
          genres: [],
          steamOwner: others.first.account,
        );
    expect(shown().elsewhere, isTrue);
    expect(shown().copyWith(name: 'Kept').elsewhere, isTrue);
    expect(shown(installed: true).elsewhere, isFalse);
  });
}
