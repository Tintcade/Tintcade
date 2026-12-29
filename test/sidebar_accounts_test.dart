import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tintcade/pages/dialogs/account_picker_dialog.dart';
import 'package:tintcade/paths.dart';
import 'package:tintcade/profile_sidebar/parts.dart';
import 'package:tintcade/steam.dart';

void main() {
  test('signing out forgets every saved sign-in', () async {
    final dir = await Directory.systemTemp.createTemp('tintcade-signout-');
    addTearDown(() => dir.delete(recursive: true));
    for (final id in ['1', '2']) {
      await aureliaAccountDir(id, dir).create(recursive: true);
    }
    await steamSessionFile(dir).writeAsString('{}');
    final other = await File('${dir.path}/config.json').writeAsString('{}');
    await forgetSteamSignIn(dir: dir);
    await forgetSteamSignIn(dir: dir);
    expect(dir.listSync().map((entry) => entry.path), [other.path]);
  });

  testWidgets('account rows can be clicked unless busy', (tester) async {
    var taps = 0;
    Widget row(VoidCallback? onTap) => MaterialApp(
          home: Scaffold(
            body: ProfileAccountRow(
              store: 'Epic',
              label: 'Epic Games',
              name: 'Click to log in',
              connected: false,
              onTap: onTap,
            ),
          ),
        );
    await tester.pumpWidget(row(() => taps++));
    await tester.tap(find.text('Epic Games'));
    await tester.pumpWidget(row(null));
    await tester.tap(find.text('Epic Games'), warnIfMissed: false);
    expect(taps, 1);
  });

  testWidgets('the picker offers to log out only when asked to',
      (tester) async {
    for (final label in [null, 'Log out']) {
      await tester.pumpWidget(MaterialApp(
        home: AccountPickerDialog(
          title: 'Switch',
          store: 'Epic',
          accounts: const [],
          currentId: '',
          signOutLabel: label,
        ),
      ));
      expect(
        find.text('Log out'),
        label == null ? findsNothing : findsOneWidget,
      );
    }
  });
}
