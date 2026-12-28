import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tintcade/game_mode.dart';

void main() {
  test('setup uses the system package manager through polkit', () {
    for (final name in ['pacman', 'apt-get', 'dnf', 'zypper']) {
      final installed = {'/usr/bin/pkexec', '/usr/bin/$name'};
      final command = gameModeInstaller(installed.contains)!;
      expect(command.first, '/usr/bin/pkexec');
      expect(command, contains('/usr/bin/$name'));
      expect(command.last, 'gamemode');
    }
    expect(gameModeInstaller((path) => path.endsWith('pacman')), isNull);
    expect(gameModeInstaller((path) => path.endsWith('pkexec')), isNull);
  });

  test('launch preserves PID, arguments, directory and environment', () async {
    final folder = await Directory.systemTemp.createTemp('game mode ');
    addTearDown(() => folder.delete(recursive: true));
    final process = await GameMode.start(
      '/bin/sh',
      [
        '-c',
        r'printf "%s\n" "$$" "$PWD" "$1" "$TEST_WINDOW"',
        'game',
        r'a b;$HOME',
      ],
      workingDirectory: folder.path,
      environment: {'TEST_WINDOW': 'resizable'},
    );
    final output = await process.stdout.transform(utf8.decoder).join();
    expect(await process.exitCode, 0);
    expect(const LineSplitter().convert(output), [
      '${process.pid}',
      folder.path,
      r'a b;$HOME',
      'resizable',
    ]);
  }, skip: !Platform.isLinux);
}
