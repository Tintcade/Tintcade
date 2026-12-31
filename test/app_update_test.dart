import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tintcade/pages/app_update.dart';
import 'package:tintcade/background.dart';
import 'package:tintcade/paths.dart';
import 'package:tintcade/updates/updates.dart';

late Directory _temp;
late HttpServer _server;
late Map<String, List<int>> _pages;
late int _asked;

String get _base => 'http://127.0.0.1:${_server.port}';

/// A copy of the program that is only a script. [ends] is what it does once it
/// said that it runs.
Future<Directory> _copy(String path, String version, String script) async {
  final folder = Directory(path)..createSync(recursive: true);
  for (final name in [
    'lib/libapp.so',
    'lib/libflutter_linux_gtk.so',
    'libexec/tintcade-game-overlay',
  ]) {
    File('$path/$name').createSync(recursive: true);
  }
  File('$path/data/flutter_assets/version.json')
    ..createSync(recursive: true)
    ..writeAsStringSync('{"version":"$version"}');
  File('$path/tintcade').writeAsStringSync('#!/bin/sh\n$script\n');
  await Process.run('chmod', ['+x', '$path/tintcade']);
  return folder;
}

Future<void> _publish(String version, String script, {String? sum}) async {
  await _copy('${_temp.path}/make/tintcade', version, script);
  final name = packageNameOf(version);
  final made = await Process.run(
    'tar',
    ['-czf', '${_temp.path}/$name', '-C', '${_temp.path}/make', 'tintcade'],
  );
  expect(made.exitCode, 0);
  final bytes = File('${_temp.path}/$name').readAsBytesSync();
  _pages['/dl/$name'] = bytes;
  _pages['/dl/SHA256SUMS'] =
      utf8.encode('${sum ?? sha256.convert(bytes)}  $name\n');
  _pages['/latest'] = utf8.encode(jsonEncode({
    'tag_name': 'v$version',
    'body': 'New things',
    'assets': [
      for (final name in [name, 'SHA256SUMS'])
        {'name': name, 'browser_download_url': '$_base/dl/$name'},
    ],
  }));
}

AppUpdates _updates({Map<String, String> environment = const {}}) => AppUpdates(
      address: '$_base/latest',
      downloads: '$_base/dl/',
      folder: '${_temp.path}/app',
      environment: environment,
      quit: () async {},
    );

Future<void> _until(bool Function() done) async {
  for (var i = 0; i < 100 && !done(); i++) {
    await Future<void>.delayed(const Duration(milliseconds: 100));
  }
  expect(done(), isTrue);
}

class _RealWeb extends HttpOverrides {}

void main() {
  setUp(() async {
    // The server below is on this computer.
    HttpOverrides.global = _RealWeb();
    _temp = Directory.systemTemp.createTempSync('tintcade-update-');
    _pages = {};
    _asked = 0;
    _server = await HttpServer.bind('127.0.0.1', 0);
    _server.listen((request) {
      _asked++;
      final page = _pages[request.uri.path];
      request.response.statusCode = page == null ? 404 : 200;
      if (page != null) request.response.add(page);
      request.response.close();
    });
    await _copy('${_temp.path}/app', '0.1.0', 'echo old >> "\$0.ran"');
    File('${_temp.path}/app/${AppUpdates.installMark}').createSync();
  });
  tearDown(() async {
    await _server.close(force: true);
    _temp.deleteSync(recursive: true);
  });

  test('versions', () {
    expect(isNewer('0.10.0', '0.9.9'), isTrue);
    expect(isNewer('v1.0', '1.0.0'), isFalse);
    expect(isNewer('0.1.0', '0.2.0'), isFalse);
    expect(isNewer('1.0.0-beta', '0.1.0'), isFalse);
    expect(isNewer('1.0.0', ''), isFalse);
  });

  test('downloads from elsewhere and drafts are not used', () {
    final elsewhere = AppRelease.parse({
      'tag_name': 'v2.0.0',
      'assets': [
        {
          'name': packageNameOf('2.0.0'),
          'browser_download_url': 'https://example.com/x.tar.gz',
        },
      ],
    });
    expect(elsewhere!.complete, isFalse);
    expect(AppRelease.parse({'tag_name': 'v2.0.0', 'draft': true}), isNull);
  });

  test('nothing published yet is no error', () async {
    final updates = _updates();
    expect(await updates.check(), isFalse);
    expect(updates.error, isEmpty);
  });

  test('asks once a day', () async {
    final state = File('${configDir().path}/updates.json');
    if (state.existsSync()) state.deleteSync();
    _updates().begin(enabled: false);
    await Future<void>.delayed(const Duration(milliseconds: 300));
    expect(_asked, 0);
    final first = _updates()..begin(enabled: true);
    await _until(() => _asked == 1);
    await Future<void>.delayed(const Duration(milliseconds: 200));
    final second = _updates()..begin(enabled: true);
    await Future<void>.delayed(const Duration(milliseconds: 400));
    expect(_asked, 1);
    first.dispose();
    second.dispose();
    state.deleteSync();
  });

  test('downloads, waits for the program, swaps and drops the old one',
      () async {
    await _publish(
      '0.2.0',
      'echo new > "\$0.ran"; : > "\$TINTCADE_UPDATE_STARTED"; sleep 1',
    );
    final updates = _updates();
    expect(await updates.check(), isTrue);
    expect(updates.release!.notes, 'New things');
    await updates.download();
    expect(updates.error, isEmpty);
    expect(updates.step, UpdateStep.ready);
    final app = '${_temp.path}/app';
    expect(await appVersion(app), '0.1.0');

    final running = await Process.start('sleep', ['60']);
    await updates.swapAfter(running.pid);
    await Future<void>.delayed(const Duration(milliseconds: 600));
    expect(await appVersion(app), '0.1.0');
    running.kill();
    await running.exitCode;
    await _until(() => File('$app/tintcade.ran').existsSync());
    expect(await appVersion(app), '0.2.0');
    await _until(() => !Directory('$app.old').existsSync());
    expect(File('$app.started').existsSync(), isFalse);
  });

  test('a new version that does not start makes way for the old one', () async {
    await _publish('0.2.0', 'exit 1');
    final updates = _updates();
    await updates.check();
    await updates.download();
    expect(updates.step, UpdateStep.ready);
    final gone = await Process.start('true', []);
    await gone.exitCode;
    await updates.swapAfter(gone.pid);
    final app = '${_temp.path}/app';
    await _until(() => File('$app/tintcade.ran').existsSync());
    expect(File('$app/tintcade.ran').readAsStringSync(), 'old\n');
    expect(await appVersion(app), '0.1.0');
    expect(Directory('$app.new').existsSync(), isFalse);
  });

  test('a wrong checksum leaves everything as it was', () async {
    await _publish('0.2.0', '', sum: 'a' * 64);
    final updates = _updates();
    await updates.check();
    await updates.download();
    expect(updates.step, UpdateStep.available);
    expect(updates.error, contains('checksum'));
    expect(
      _temp.listSync().map((entry) => entry.path.split('/').last).toSet(),
      {'app', 'make', packageNameOf('0.2.0')},
    );
  });

  testWidgets('tells what is new, and only downloads on a click',
      (tester) async {
    final updates = _updates();
    await tester.runAsync(() async {
      await _publish('0.2.0', '');
      await updates.check();
    });
    final asked = _asked;
    expect(updates.release, isNotNull);
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(body: AppUpdateDialog(updates: updates)),
    ));
    for (var i = 0; i < 40; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 5)),
      );
      await tester.pump();
    }
    expect(find.text('New things'), findsOneWidget);
    expect(find.text('Download'), findsOneWidget);
    expect(_asked, asked);
  });

  testWidgets('the page asks before it says that this is the newest',
      (tester) async {
    await tester.runAsync(() async {
      await _copy('${_temp.path}/app', '1.0.0', 'exit 0');
      _pages.remove('/latest');
    });
    final updates = AppUpdates(
      address: 'http://127.0.0.1:1/latest',
      downloads: '$_base/dl/',
      folder: '${_temp.path}/app',
      environment: const {},
      quit: () async {},
    );
    Future<void> settle() async {
      for (var i = 0; i < 100 && updates.checking; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump();
      }
    }

    await tester.pumpWidget(MaterialApp(
      home: Scaffold(body: AppUpdateDialog(updates: updates)),
    ));
    await tester.pump();
    expect(find.text('You have the newest version.'), findsNothing);
    await settle();
    expect(find.text('Could not reach GitHub.'), findsOneWidget);
    expect(find.text('Try again'), findsOneWidget);
  });

  test('waits while something runs', () async {
    await _publish('0.2.0', '');
    var quit = false;
    final updates = AppUpdates(
      address: '$_base/latest',
      downloads: '$_base/dl/',
      folder: '${_temp.path}/app',
      environment: const {},
      quit: () async => quit = true,
    );
    await updates.check();
    await updates.download();
    final owner = Object();
    backgroundWork.set(owner, true);
    await updates.restart();
    expect(quit, isFalse);
    expect(updates.error, contains('Close your game'));
    backgroundWork.set(owner, false);
  });

  test('copies that are not its own are left alone', () async {
    expect(await _updates().obstacle(), isEmpty);
    expect(
      await _updates(environment: {'APPIMAGE': '/x'}).obstacle(),
      contains('AppImage'),
    );
    expect(
      await _updates(environment: {'FLATPAK_ID': 'x'}).obstacle(),
      isNotEmpty,
    );
    File('${_temp.path}/app/${AppUpdates.installMark}').deleteSync();
    expect(await _updates().obstacle(), contains('installer'));
  });

  test('the package installs, updates and leaves without a trace', () async {
    final home = '${_temp.path}/home dir';
    Directory(home).createSync();
    final bundle = await _copy('${_temp.path}/bundle', '0.3.0', 'true');
    for (final name in ['legendary', 'tintcade-nest', 'tintcade-recorder',
      'tintcade-servers', 'tintcade-tray', 'tintcade-video']) {
      File('${bundle.path}/libexec/$name').createSync();
    }
    // package.sh reads the kind of processor from the program.
    File('/bin/true').copySync('${bundle.path}/tintcade');
    // Tests may run as root of a sandbox, which the installer refuses.
    File('${_temp.path}/bin/id')
      ..createSync(recursive: true)
      ..writeAsStringSync('#!/bin/sh\necho 1000\n');
    await Process.run('chmod', ['+x', '${_temp.path}/bin/id']);
    Future<ProcessResult> sh(List<String> command) => Process.run(
          command.first,
          command.sublist(1),
          environment: {
            'HOME': home,
            'XDG_DATA_HOME': '$home/data',
            'PATH': '${_temp.path}/bin:${Platform.environment['PATH']}',
          },
        );
    final made = await sh(
      ['packaging/linux/package.sh', bundle.path, '${_temp.path}/dist'],
    );
    expect(made.exitCode, 0, reason: '${made.stderr}');
    final package = '${_temp.path}/dist/${packageNameOf('0.3.0')}';
    expect(File(package).existsSync(), isTrue);
    final open = Directory('${_temp.path}/open')..createSync();
    await sh(['tar', '-xzf', package, '-C', open.path]);
    final install = '${open.path}/tintcade/install.sh';
    for (var i = 0; i < 2; i++) {
      final done = await sh([install]);
      expect(done.exitCode, 0, reason: '${done.stderr}');
    }
    final app = '$home/.local/lib/tintcade';
    expect(File('$app/${AppUpdates.installMark}').existsSync(), isTrue);
    final entry = File(
      '$home/data/applications/dev.noxygalaxy.tintcade.desktop',
    );
    expect(entry.readAsStringSync(), contains('Exec="$app/tintcade"\n'));
    expect(Directory('$home/.local/lib').listSync(), hasLength(1));

    // Someone else's folder is not touched.
    final other = Directory('$home/other')..createSync();
    File('${other.path}/mine').createSync();
    expect((await sh([install, other.path])).exitCode, isNot(0));
    expect(File('${other.path}/mine').existsSync(), isTrue);

    expect((await sh(['${open.path}/tintcade/uninstall.sh'])).exitCode,
        isNot(0));
    expect((await sh(['$app/uninstall.sh'])).exitCode, 0);
    expect(Directory(app).existsSync(), isFalse);
    expect(entry.existsSync(), isFalse);
  });
}
