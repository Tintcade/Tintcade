import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tintcade/game_library.dart';
import 'package:tintcade/pages/servers.dart';
import 'package:tintcade/steam.dart';

GameServer server(String name, int ping, int players, {bool password = false}) =>
    (
      address: '10.0.0.$ping:27015',
      queryPort: 27015,
      ping: ping,
      appid: 440,
      players: players,
      most: 24,
      bots: 0,
      password: password,
      secure: true,
      map: 'cp_$name',
      name: name,
    );

final game = Game(
  id: -440,
  name: 'Fortress',
  store: 'Steam',
  steamAppId: 440,
  installed: true,
  favorite: false,
  art: GameArt(),
  description: '',
  genres: [],
);

List<int> info({bool more = true}) => [
      ...[0xff, 0xff, 0xff, 0xff, 0x49, 17],
      ...utf8.encode('Dünya'), 0, //
      ...ascii.encode('de_dust2'), 0,
      ...ascii.encode('csgo'), 0,
      ...ascii.encode('Counter-Strike 2'), 0,
      0xda, 0x02, 12, 32, 2, 0x64, 0x6c, 1, 1, //
      ...ascii.encode('1.0'), 0,
      if (more) ...[
        0x80 | 0x10 | 0x20 | 0x01, 0x8a, 0x69, 1, 2, 3, 4, 5, 6, 7, 8, //
        ...ascii.encode('tags'), 0, 0xc8, 0x23, 0x44, 0, 0, 0, 0, 0,
      ],
    ];

void main() {
  test('lines of the helper become servers, others do not', () {
    final found = parseGameServer(
      'server\t1.2.3.4\t27015\t27016\t12\t730\t4\t30\t1\t0\t1\tde_mirage\t A | b ',
    )!;
    expect((found.address, found.queryPort, found.ping), ('1.2.3.4:27015', 27016, 12));
    expect((found.appid, found.players, found.most, found.bots), (730, 4, 30, 1));
    expect((found.password, found.secure, found.map, found.name),
        (false, true, 'de_mirage', 'A | b'));
    expect(parseGameServer('done'), isNull);
    expect(parseGameServer('../csteamnetworkingsockets_steam.cpp (469)'), isNull);
    expect(parseGameServer('server\t1\tx\t1\t1\t1\t1\t1\t1\t1\t1\t1\t1'), isNull);
  });

  test('addresses are checked before Steam gets them', () {
    expect(serverAddress(' 1.2.3.4 '), '1.2.3.4:27015');
    expect(serverAddress('play.example.com:27020'), 'play.example.com:27020');
    for (final bad in ['', 'a b', '1.2.3.4:99999', 'x/../y', 'a:1/quit', '-a']) {
      expect(serverAddress(bad), isNull, reason: bad);
    }
    expect(serverUrl('1.2.3.4:27015'), 'steam://connect/1.2.3.4:27015');
    expect(serverUrl('1.2.3.4:27015', password: 'a/b c'),
        'steam://connect/1.2.3.4:27015/a%2Fb%20c');
  });

  test('a server is asked with its challenge', () async {
    final socket =
        await RawDatagramSocket.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(socket.close);
    var questions = 0;
    socket.listen((event) {
      final asked = event == RawSocketEvent.read ? socket.receive() : null;
      if (asked == null) return;
      questions++;
      final solved = asked.data.length == 29 &&
          asked.data.sublist(25).join(',') == '9,8,7,6';
      socket.send(
        solved ? info() : [0xff, 0xff, 0xff, 0xff, 0x41, 9, 8, 7, 6],
        asked.address,
        asked.port,
      );
    });
    final found = await askServer('127.0.0.1:${socket.port}');
    expect(questions, 2);
    expect((found!.name, found.map, found.players, found.most, found.bots),
        ('Dünya', 'de_dust2', 12, 32, 2));
    // The port to play on and the whole number of the game come at the end.
    expect((found.address, found.appid), ('127.0.0.1:27018', 0x4423c8));
    expect((found.password, found.secure), (true, true));
    socket.close();
    expect(
      await askServer(
        '127.0.0.1:${socket.port}',
        patience: const Duration(milliseconds: 100),
      ),
      isNull,
    );
  });

  test('cut off answers are ignored', () {
    final whole = info();
    for (var length = 0; length < whole.length; length++) {
      parseServerInfo(
        Uint8List.fromList(whole.sublist(0, length)),
        '1.1.1.1',
        1,
        1,
      );
    }
    expect(
      parseServerInfo(Uint8List.fromList(info(more: false)), '1.1.1.1', 5, 1)!
          .appid,
      730,
    );
  });

  test('favorites are kept for each game', () async {
    final temp = await Directory.systemTemp.createTemp('tintcade-servers');
    addTearDown(() => temp.delete(recursive: true));
    final kept = ServerFavorites(File('${temp.path}/servers.json'));
    expect(await kept.of(440), isEmpty);
    await Future.wait([
      kept.put(440, '1.1.1.1:1', 'One', true),
      kept.put(440, '2.2.2.2:2', 'Two', true),
      kept.put(730, '3.3.3.3:3', 'Three', true),
    ]);
    await kept.put(440, '1.1.1.1:1', 'One', false);
    expect(await kept.of(440), [(address: '2.2.2.2:2', name: 'Two')]);
    expect((await kept.of(730)).single.name, 'Three');
  });

  testWidgets('servers are searched, sorted, kept and joined', (tester) async {
    tester.view.physicalSize = const Size(1280, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final temp = Directory.systemTemp.createTempSync('tintcade-servers');
    addTearDown(() => temp.deleteSync(recursive: true));
    final asked = <(ServerList, Map<String, String>)>[];
    final joined = <(String, String)>[];
    var listening = 0;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: ServersPage(
          game: game,
          favorites: ServerFavorites(File('${temp.path}/servers.json')),
          ask: (_) async => null,
          join: (_, _, address, password) async =>
              joined.add((address, password)),
          find: (list, appid, {filters = const {}, most = 300}) {
            asked.add((list, filters));
            late final StreamController<GameServer> out;
            out = StreamController(
              onListen: () {
                listening++;
                out
                  ..add(server('far', 90, 20))
                  ..add(server('near', 10, 3, password: true));
              },
              onCancel: () => listening--,
            );
            return out.stream;
          },
        ),
      ),
    ));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump();
    expect(asked.single.$1, ServerList.internet);
    expect(asked.single.$2, {'hasplayers': '1'});
    expect(tester.getTopLeft(find.text('near')).dy,
        lessThan(tester.getTopLeft(find.text('far')).dy));
    await tester.tap(find.text('Most players first'));
    await tester.pump();
    expect(tester.getTopLeft(find.text('near')).dy,
        greaterThan(tester.getTopLeft(find.text('far')).dy));

    await tester.tap(find.text('Join').first);
    await tester.pump();
    expect(joined, [('10.0.0.90:27015', '')]);
    await tester.tap(find.text('Join').last);
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, 'secret');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(joined.last, ('10.0.0.10:27015', 'secret'));

    await tester.enterText(find.byType(TextField).first, 'dust');
    await tester.pump(const Duration(seconds: 1));
    expect(asked.last.$2, {'name_match': '*dust*', 'hasplayers': '1'});
    // The older question is not waited for any more.
    expect(listening, 1);
    await tester.tap(find.text('Played before'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(asked.last.$1, ServerList.history);
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
    expect(listening, 0);
  });

  test('whether a game has servers is asked once', () async {
    var asked = 0;
    Stream<GameServer> find(ServerList list, int appid,
        {Map<String, String> filters = const {}, int most = 300}) {
      asked++;
      return appid == 1
          ? const Stream.empty()
          : Stream.fromIterable([server('a', 1, 1)]);
    }

    expect(await hasGameServers(900001, find: find), isTrue);
    expect(await hasGameServers(900001, find: find), isTrue);
    expect(await hasGameServers(1, find: find), isFalse);
    expect(asked, 2);
  });
}
