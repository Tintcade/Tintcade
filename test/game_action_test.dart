import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tintcade/game_action.dart';
import 'package:tintcade/game_library.dart';
import 'package:tintcade/game_process.dart';

void main() {
  testWidgets('stop, cancel kill, confirm kill, then play again', (
    tester,
  ) async {
    final game = Game(
      id: 1,
      name: 'Test game',
      store: 'Local',
      installed: true,
      favorite: false,
      art: GameArt(),
      description: '',
      genres: [],
    );
    final exit = Completer<void>();
    final signals = <bool>[];
    final launchGate = Completer<GameProcess>();
    final control = GameAction(
      game: game,
      launch: (_) => launchGate.future,
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: Column(children: [control, control])),
      ),
    );
    await tester.tap(find.text('Play').first);
    await tester.pump();
    expect(find.text('Launching…'), findsNWidgets(2));
    launchGate.complete(
      GameProcess(exit.future, (force) async {
        signals.add(force);
        if (force) exit.complete();
        return true;
      }),
    );
    await tester.pumpAndSettle();
    expect(find.text('Stop'), findsNWidgets(2));
    await tester.tap(find.text('Stop').last);
    await tester.pumpAndSettle();
    expect(find.text('Stop'), findsNothing);
    expect(find.text('Kill'), findsNWidgets(2));
    await tester.tap(find.text('Kill').first);
    await tester.pumpAndSettle();
    expect(find.text('Cancel'), findsNothing);
    expect(signals, [false]);
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Kill').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(signals, [false]);
    await tester.tap(find.text('Kill').last);
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.text('Kill'),
      ),
    );
    await tester.pumpAndSettle();
    expect(signals, [false, true]);
    expect(find.text('Play'), findsNWidgets(2));
  });

  test('launcher handoff targets only the newly started image', () async {
    final dir = await Directory.systemTemp.createTemp();
    final binary = await File('/bin/sleep').copy('${dir.path}/game');
    final other = await Process.start(binary.path, ['30']);
    Process? launched;
    try {
      final game = await followGameImage(binary.path, () async {
        launched = await Process.start(binary.path, ['30']);
      });
      expect(await game.signal(false), isTrue);
      await game.exited.timeout(const Duration(seconds: 3));
      expect(await launched!.exitCode, -15);
      expect(await game.signal(true), isFalse);
      expect(other.kill(), isTrue);
    } finally {
      other.kill();
      launched?.kill();
      await dir.delete(recursive: true);
    }
  }, skip: !Platform.isLinux);
}
