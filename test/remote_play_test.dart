import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tintcade/game_detail/remote_play_dialog.dart';
import 'package:tintcade/platform.dart';
import 'package:tintcade/steam.dart';

Map<String, Object?> _computer(
  String id,
  String name, {
  bool connected = true,
  bool enabled = true,
  int state = 4,
}) =>
    {
      'id': id,
      'name': name,
      'connected': connected,
      'local': true,
      'supported': true,
      'enabled': enabled,
      'session': 0,
      'state': state,
    };

void main() {
  late List<String> asked;
  late List<Map<String, Object?>> states;
  late bool on;
  late List<Map<String, Object?>> computers;

  setUp(() {
    asked = [];
    states = [];
    on = true;
    // More than fits into 63 bits.
    computers = [
      _computer('17446744073709551615', 'Attic'),
      _computer('2', 'Kitchen', state: 1),
      _computer('3', 'Cellar', connected: false),
    ];
    steamRemote = SteamRemote((command) async {
      if (command.startsWith('remote ')) {
        return {
          'supported': true,
          'blocked': false,
          'enabled': on,
          'computers': on ? computers : [],
        };
      }
      asked.add(command);
      if (command.startsWith('stream-state')) {
        return states.length > 1 ? states.removeAt(0) : states.single;
      }
      if (command.startsWith('remote-play')) on = command.endsWith('1');
      return {'ok': true, 'handle': '77'};
    }, const Duration(milliseconds: 1));
  });
  tearDown(() => steamRemote = SteamRemote((_) async => null));

  test('tells which computers can play the game', () async {
    final found = (await steamRemote.look(42))!.computers;
    expect([for (final computer in found) computer.ready], [true, false, false]);
    expect(found[1].note, contains('not installed'));
    expect(found[2].note, 'Not connected');
  });

  test('waits until the picture is there', () async {
    final attic = (await steamRemote.look(42))!.computers.first;
    states = [
      {'result': 0, 'starting': true, 'streaming': false},
      {'result': 1, 'starting': false, 'streaming': false},
    ];
    await steamRemote.stream(attic, 42);
    expect(asked, [
      'stream 17446744073709551615 42',
      'stream-state 77 17446744073709551615 42',
      'stream-state 77 17446744073709551615 42',
    ]);
  });

  test('says what is wrong, and does not wait forever', () async {
    final attic = (await steamRemote.look(42))!.computers.first;
    Matcher says(String text) => throwsA(isA<PlatformExceptionText>()
        .having((error) => errorText(error), 'text', contains(text)));
    states = [
      {'result': 18, 'starting': false, 'streaming': false},
    ];
    await expectLater(
      steamRemote.stream(attic, 42),
      says('The screen of Attic is locked'),
    );
    states = [
      {'result': 0, 'starting': false, 'streaming': false},
    ];
    await expectLater(steamRemote.stream(attic, 42), says('Attic did not'));
    await expectLater(
      SteamRemote((_) async => null).stream(attic, 42),
      says('Open Steam'),
    );
  });

  testWidgets('Remote Play only changes by a click', (tester) async {
    on = false;
    await tester.pumpWidget(const MaterialApp(
      home: Material(child: RemotePlayDialog(appid: 42, title: 'Lantern Coast')),
    ));
    await tester.pumpAndSettle();
    expect(asked, isEmpty);
    await tester.tap(find.text('Remote Play'));
    await tester.pumpAndSettle();
    expect(asked, ['remote-play 1']);
    expect(find.text('Attic'), findsOneWidget);
    // Only where the game is ready.
    expect(find.text('Stream'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });
}
