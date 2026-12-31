import 'dart:async';
import 'dart:io';

import 'package:tintcade/controllers.dart';
import 'package:tintcade/paths.dart';
import 'package:tintcade/steam.dart';

/// Runs around every test file.
Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  final dir = Directory.systemTemp.createTempSync('tintcade-test-');
  configDirForTests = dir;
  // No test talks to the Steam of whoever runs it.
  SteamService.executableForTests = '${dir.path}/no-helper';
  steamApps = SteamApps((_) async => null);
  steamSettings = SteamSettings((_) async => null);
  controllers = Controllers(() async => const []);
  steamArt = SteamArt(root: () async => null, ask: (_) async => const {});
  // The tests only run after this returns, so the folder is left to /tmp when
  // one of them wrote to it.
  await testMain();
  if (dir.listSync().isEmpty) dir.deleteSync();
}
