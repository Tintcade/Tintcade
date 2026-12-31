import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tintcade/pages/report.dart';
import 'package:tintcade/updates/app_log.dart';
import 'package:tintcade/updates/report.dart';

void main() {
  test('nothing personal is left', () {
    const text = '''
/home/someone/.config/x and /home/other/y and /var/home/someone/z
mail me@example.co.uk now
https://api.example.com/v1/find?key=abc&steamid=5 failed
https://me:pw@example.com/x
user 76561198000000001 [U:1:1234567] STEAM_0:1:7654321 userdata/1234567/config
Authorization: Bearer abc.def access_token="xyz123" password=hunter2
eyJhbGciOi.eyJzdWIi.c2lnbmF0
at 192.168.1.20 and fe80:0:0:0:1:2:3:4
Persona Name plays, SomeOne too, someoneelse not
id 0123456789abcdef0123456789abcdef''';
    final clean = withoutPersonal(
      text,
      home: '/home/someone',
      names: ['someone', 'Persona Name', 'ab'],
    );
    for (final secret in [
      '/home/', 'me@', 'key=abc', 'steamid', 'me:pw', '7656119', '1234567',
      '7654321', 'abc.def', 'xyz123', 'hunter2', 'eyJ', '192.168', 'fe80',
      'Persona', 'SomeOne', '0123456789abcdef',
    ]) {
      expect(clean, isNot(contains(secret)), reason: clean);
    }
    expect(clean, contains('https://api.example.com/v1/find'));
    expect(clean, contains('someoneelse not'));
  });

  test('ordinary errors stay readable', () {
    const text = 'package:tintcade/pages/library_sidebar.dart:506:12 '
        'RenderFlex overflowed by 12 pixels, version 0.1.0';
    expect(withoutPersonal(text, home: '/home/x'), text);
  });

  test('the report knows the system and the last errors', () async {
    final log = AppLog();
    for (var i = 0; i < 300; i++) {
      log.add('error $i in ${Platform.environment['HOME']}/x');
    }
    expect(log.lines, hasLength(120));
    final text = await problemReport(log: log);
    expect(text, contains('Tintcade: '));
    expect(text, contains('System: '));
    expect(text, contains('error 299 in ~/x'));
  });

  test('the link fits, and tells when the text was cut', () {
    final short = issueAddress('It broke & more', 'Tintcade: 1\nSystem: a');
    expect(short.cut, isFalse);
    expect(short.url.host, 'github.com');
    expect(short.url.queryParameters['what'], 'It broke & more');
    final long = issueAddress('x', 'ü' * 20000);
    expect(long.cut, isTrue);
    expect('${long.url}'.length, lessThan(6000));
  });

  testWidgets('what the user changed is what goes out', (tester) async {
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String;
        }
        return null;
      },
    );
    final opened = <String>[];
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: ReportDialog(
          gather: () async => 'Tintcade: 1\nsecret line',
          open: (url) async {
            opened.add(url);
            return true;
          },
        ),
      ),
    ));
    await tester.pumpAndSettle();
    expect(opened, isEmpty);
    await tester.enterText(find.byType(TextField).first, 'It broke');
    await tester.enterText(find.byType(TextField).last, 'Tintcade: 1');
    await tester.tap(find.text('Copy'));
    await tester.pumpAndSettle();
    expect(copied, 'It broke\n\nTintcade: 1');
    await tester.tap(find.text('Open on GitHub'));
    await tester.pumpAndSettle();
    expect(Uri.parse(opened.single).queryParameters['extra'], 'Tintcade: 1');
  });
}
