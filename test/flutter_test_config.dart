import 'dart:async';
import 'dart:io';

import 'package:tintcade/paths.dart';

/// Runs around every test file.
Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  final dir = Directory.systemTemp.createTempSync('tintcade-test-');
  configDirForTests = dir;
  // The tests only run after this returns, so the folder is left to /tmp when
  // one of them wrote to it.
  await testMain();
  if (dir.listSync().isEmpty) dir.deleteSync();
}
