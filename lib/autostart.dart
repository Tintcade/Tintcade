import 'dart:io';

import 'files.dart';
import 'paths.dart';

/// Opens Tintcade when the user signs in to the desktop, or stops to. Nothing
/// is written when it is already that way.
Future<void> setAutostart(bool on, {String? program}) async {
  if (!Platform.isLinux) return;
  final file = autostartFile();
  if (!on) {
    if (await file.exists()) await file.delete();
    return;
  }
  // Inside an AppImage the program is in a folder that is gone tomorrow.
  final path = program ??
      Platform.environment['APPIMAGE'] ??
      Platform.resolvedExecutable;
  final command = 'Exec=${desktopArgument(path)}';
  String? before;
  try {
    before = await file.readAsString();
  } on FileSystemException {
    // It was not made yet.
  }
  if (before != null) {
    final lines = before.split('\n');
    final at = lines.indexWhere((line) => line.startsWith('Exec='));
    if (at >= 0) {
      if (lines[at] == command) return;
      // What a desktop's settings added to it stays.
      lines[at] = command;
      return replaceFile(file, lines.join('\n'));
    }
  }
  await replaceFile(
    file,
    '[Desktop Entry]\n'
    'Type=Application\n'
    'Name=Tintcade\n'
    'Comment=Your games in one place\n'
    '$command\n'
    'Terminal=false\n'
    'X-GNOME-Autostart-enabled=true\n',
  );
}

/// As the desktop entry specification wants it: quoted for the command, and
/// that once more as the value of a key.
String desktopArgument(String path) {
  final argument = path
      .replaceAllMapped(RegExp(r'["`$\\]'), (match) => '\\${match[0]}')
      .replaceAll('%', '%%');
  return '"$argument"'.replaceAll(r'\', r'\\');
}
