import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tintcade/game_library.dart';
import 'package:tintcade/notifications.dart';
import 'package:tintcade/open_files.dart';
import 'package:tintcade/platform.dart';

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('tintcade/platform');
  final calls = <Map<Object?, Object?>>[];
  String? answer;
  late Directory folder;

  setUp(() {
    calls.clear();
    answer = null;
    folder = Directory.systemTemp.createTempSync('tintcade open ');
    binding.defaultBinaryMessenger.setMockMethodCallHandler(channel,
        (call) async {
      expect(call.method, 'open');
      calls.add(call.arguments as Map<Object?, Object?>);
      return answer;
    });
  });

  tearDown(() {
    binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null);
    folder.deleteSync(recursive: true);
  });

  test('opens a folder itself and points at a file', () async {
    final file = File('${folder.path}/a #1.png')..writeAsStringSync('');
    await revealInFolder(folder.path);
    await revealInFolder(file.path);
    expect(calls, [
      {'uri': '${Uri.directory(folder.path)}', 'select': false},
      {'uri': '${Uri.file(file.path)}', 'select': true},
    ]);
    expect(calls[1]['uri'], endsWith('a%20%231.png'));
  });

  test('says what is wrong', () async {
    await showInFiles('${folder.path}/gone');
    expect(calls, isEmpty);
    expect(notifications.items.first.body, contains('is not there any more'));
    answer = 'No application is registered';
    await showInFiles(folder.path);
    expect(notifications.items.first.body,
        contains('No application is registered'));
  });

  test('opens web addresses only', () async {
    expect(await openExternalUrl('file:///etc/passwd'), false);
    expect(await openExternalUrl('steam://run/1'), false);
    expect(calls, isEmpty);
    expect(await openExternalUrl('https://example.com/a?b=c'), true);
    answer = 'No browser';
    expect(await openExternalUrl('https://example.com'), false);
  });

  test('finds what a Windows game saved', () {
    Game game(String path) =>
        Game(
          id: -70,
          name: 'A',
          store: 'Steam',
          installed: true,
          favorite: false,
          art: GameArt(),
          description: '',
          genres: [],
          installPath: path,
        );
    final path = '${folder.path}/steamapps/common/A';
    expect(protonFilesOf(game(path)), null);
    final files = '${folder.path}/steamapps/compatdata/70/pfx/drive_c/users'
        '/steamuser';
    Directory(files).createSync(recursive: true);
    expect(protonFilesOf(game(path)), files);
    expect(protonFilesOf(game('/elsewhere/A')), null);
  });
}
