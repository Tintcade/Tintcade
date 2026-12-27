import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/services.dart';

const _channel = MethodChannel('tintcade/platform');

class PlatformExceptionText implements Exception {
  PlatformExceptionText(this.message);
  final String message;
  @override
  String toString() => message;
}

String errorText(Object error) {
  if (error is PlatformException) return error.message ?? error.code;
  if (error is Exception) {
    final text = error.toString();
    if (text.startsWith('Exception: ')) return text.substring(11);
    return text;
  }
  return error.toString();
}

Future<String?> pickFile({required String title, List<String>? extensions}) async {
  if (Platform.isLinux) {
    try {
      return await _channel.invokeMethod<String>('pickFile', {
        'title': title,
        'extensions': extensions ?? <String>[],
      });
    } on MissingPluginException {
      // Use file_selector when the runner has no channel.
    } on PlatformException catch (e) {
      throw PlatformExceptionText(e.message ?? e.code);
    }
  }
  final group = extensions == null
      ? const XTypeGroup(label: 'Files')
      : XTypeGroup(label: title, extensions: extensions);
  final file = await openFile(acceptedTypeGroups: [group]);
  return file?.path;
}

Future<String?> pickImageFile() =>
    pickFile(title: 'Choose image', extensions: ['png', 'jpg', 'jpeg', 'webp', 'gif', 'bmp']);

Future<String> steamLoginCookie() async {
  if (!Platform.isLinux) {
    throw PlatformExceptionText(
      'Steam login is not available on this platform yet.',
    );
  }
  try {
    final cookie = await _channel.invokeMethod<String>('steamLogin');
    if (cookie == null || cookie.isEmpty) {
      throw PlatformExceptionText('Steam login was cancelled.');
    }
    return cookie;
  } on MissingPluginException {
    throw PlatformExceptionText('Steam login is not available in this window.');
  } on PlatformException catch (e) {
    throw PlatformExceptionText(e.message ?? e.code);
  }
}

Future<String> epicLoginResult() async {
  if (!Platform.isLinux) {
    throw PlatformExceptionText(
      'Epic login is not available on this platform yet.',
    );
  }
  try {
    final result = await _channel.invokeMethod<String>('epicLogin');
    if (result == null || result.isEmpty) {
      throw PlatformExceptionText('Epic login was cancelled.');
    }
    return result;
  } on MissingPluginException {
    throw PlatformExceptionText('Epic login is not available in this window.');
  } on PlatformException catch (e) {
    throw PlatformExceptionText(e.message ?? e.code);
  }
}

Future<bool> openExternalUrl(String url) async {
  final uri = Uri.tryParse(url);
  if (uri == null ||
      !(uri.scheme == 'http' || uri.scheme == 'https') ||
      uri.host.isEmpty) {
    return false;
  }
  try {
    if (Platform.isLinux) {
      await Process.start(
        'xdg-open',
        [uri.toString()],
        mode: ProcessStartMode.detached,
      );
      return true;
    }
    if (Platform.isWindows) {
      await Process.start(
        'rundll32.exe',
        ['url.dll,FileProtocolHandler', uri.toString()],
        mode: ProcessStartMode.detached,
      );
      return true;
    }
    if (Platform.isMacOS) {
      await Process.start(
        'open',
        [uri.toString()],
        mode: ProcessStartMode.detached,
      );
      return true;
    }
  } catch (_) {}
  return false;
}

Future<void> revealInFolder(String path) async {
  final isDir = Directory(path).existsSync();
  if (Platform.isLinux) {
    try {
      final result = await Process.run('dbus-send', [
        '--session',
        '--print-reply',
        '--dest=org.freedesktop.FileManager1',
        '/org/freedesktop/FileManager1',
        'org.freedesktop.FileManager1.ShowItems',
        'array:string:${Uri.file(path)}',
        'string:',
      ]);
      if (result.exitCode == 0) return;
    } catch (_) {}
    final target = isDir ? path : File(path).parent.path;
    await Process.start(
      'xdg-open',
      [target],
      mode: ProcessStartMode.detached,
    );
    return;
  }
  if (Platform.isWindows) {
    await Process.start(
      'explorer',
      [isDir ? path : '/select,$path'],
    );
    return;
  }
  if (Platform.isMacOS) {
    await Process.start('open', [if (isDir) path else '-R', if (!isDir) path]);
    return;
  }
  throw PlatformExceptionText('Could not open the game folder.');
}
