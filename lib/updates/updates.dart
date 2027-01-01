import 'dart:async';
import 'dart:convert';
import 'dart:ffi' show Abi;
import 'dart:io';
import 'dart:ui' show AppExitType;

import 'package:crypto/crypto.dart';
import 'package:flutter/widgets.dart';

import '../background.dart';
import '../files.dart';
import '../notifications.dart';
import '../paths.dart';
import '../platform.dart' show PlatformExceptionText, errorText;
import '../web.dart';
import 'app_version.dart';

export 'app_version.dart';

const appRepository = 'Tintcade/Tintcade';
const _latest = 'https://api.github.com/repos/$appRepository/releases/latest';
const _downloads = 'https://github.com/$appRepository/releases/download/';

/// A version that can be downloaded.
class AppRelease {
  const AppRelease({
    required this.version,
    required this.notes,
    required this.page,
    this.package = '',
    this.packageName = '',
    this.size = 0,
    this.sums = '',
  });

  /// Null when the answer has no release that can be used.
  static AppRelease? parse(Object? raw, {String downloads = _downloads}) {
    if (raw is! Map || raw['draft'] == true || raw['prerelease'] == true) {
      return null;
    }
    final tag = raw['tag_name'];
    if (tag is! String || versionNumbers(tag) == null) return null;
    final version = tag.startsWith('v') ? tag.substring(1) : tag;
    final wanted = packageNameOf(version);
    var package = '', sums = '', size = 0;
    if (raw['assets'] case final List assets) {
      for (final asset in assets) {
        if (asset is! Map) continue;
        final url = asset['browser_download_url'];
        if (url is! String || !url.startsWith(downloads)) continue;
        if (asset['name'] == wanted) {
          package = url;
          if (asset['size'] is int) size = asset['size'] as int;
        } else if (asset['name'] == 'SHA256SUMS') {
          sums = url;
        }
      }
    }
    return AppRelease(
      version: version,
      notes: raw['body'] is String ? raw['body'] as String : '',
      page: 'https://github.com/$appRepository/releases/tag/$tag',
      package: package,
      packageName: wanted,
      size: size,
      sums: sums,
    );
  }

  final String version;
  final String notes;
  final String page;
  final String package;
  final String packageName;
  final int size;
  final String sums;

  bool get complete => package.isNotEmpty && sums.isNotEmpty;
}

/// What packaging/linux/package.sh calls it.
String packageNameOf(String version) {
  final machine = switch (Abi.current()) {
    Abi.linuxArm64 => 'aarch64',
    _ => 'x86_64',
  };
  return 'tintcade-$version-linux-$machine.tar.gz';
}

enum UpdateStep { none, available, downloading, ready }

/// Looks for new versions of Tintcade, and puts them in the place of this one
/// when the user wants that.
class AppUpdates extends ChangeNotifier {
  AppUpdates({
    this.address = _latest,
    this.downloads = _downloads,
    this._folder,
    this.environment,
    this._quit,
  });

  final String address;
  final String downloads;
  final String? _folder;
  final Map<String, String>? environment;
  final Future<void> Function()? _quit;

  /// Written by packaging/linux/install.sh into the copy it makes.
  static const installMark = 'installed-by-tintcade';

  /// Set by [_swap] for the new version to answer.
  static const startedVariable = 'TINTCADE_UPDATE_STARTED';

  UpdateStep step = UpdateStep.none;
  AppRelease? release;
  double progress = 0;
  String error = '';
  bool checking = false;
  Timer? _again;
  HttpClient? _client;
  Process? _swapper;

  String get folder => _folder ?? File(Platform.resolvedExecutable).parent.path;
  Directory get _fresh => Directory('$folder.new');
  Directory get _old => Directory('$folder.old');

  static File _state() => File('${configDir().path}/updates.json');

  /// Looks for a version now when a day went by, and every day from then on.
  void begin({required bool enabled}) {
    _again?.cancel();
    _again = null;
    if (!enabled || !Platform.isLinux) return;
    unawaited(_daily());
    _again = Timer.periodic(
      const Duration(hours: 6),
      (_) => unawaited(_daily()),
    );
  }

  /// Tells the program that made way for this one that all is well.
  Future<void> started() async {
    final mark = Platform.environment[startedVariable];
    if (mark == null || mark != '$folder.started') return;
    try {
      await File(mark).writeAsString('');
    } on FileSystemException {
      // The old version is kept then.
    }
  }

  Future<void> _daily() async {
    Map<String, dynamic> state;
    try {
      state = jsonDecode(await _state().readAsString()) as Map<String, dynamic>;
    } catch (_) {
      state = {};
    }
    final now = DateTime.now().millisecondsSinceEpoch;
    final before = state['checkedAt'];
    if (before is int &&
        now >= before &&
        now - before < const Duration(days: 1).inMilliseconds) {
      return;
    }
    // Also when it fails: once a day is once a day.
    state['checkedAt'] = now;
    await replaceFile(_state(), jsonEncode(state));
    if (!await check()) return;
    final version = release!.version;
    if (state['told'] == version) return;
    state['told'] = version;
    await replaceFile(_state(), jsonEncode(state));
    notifications.notify(
      title: 'Tintcade $version is out',
      body: 'See what is new in Settings, under Startup.',
      icon: 'system_update',
      target: (page: 'Settings', id: ''),
    );
  }

  /// Whether there is a newer version.
  Future<bool> check() async {
    if (checking ||
        step == UpdateStep.downloading ||
        step == UpdateStep.ready) {
      return release != null;
    }
    checking = true;
    error = '';
    notifyListeners();
    try {
      final answer = await webGet(
        Uri.parse(address),
        headers: const {'Accept': 'application/vnd.github+json'},
        most: 2 * 1024 * 1024,
      );
      // Nothing was published yet.
      if (answer.status == 404) {
        release = null;
      } else if (answer.status != 200) {
        throw PlatformExceptionText('GitHub said error ${answer.status}.');
      } else {
        final found =
            AppRelease.parse(jsonDecode(answer.text), downloads: downloads);
        final own = await appVersion(folder);
        release = found != null && isNewer(found.version, own) ? found : null;
      }
      step = release == null ? UpdateStep.none : UpdateStep.available;
      return release != null;
    } catch (failure) {
      error = _reason(failure);
      return false;
    } finally {
      checking = false;
      notifyListeners();
    }
  }

  static String _reason(Object failure) => switch (failure) {
        SocketException() ||
        TimeoutException() ||
        HttpException() =>
          'Could not reach GitHub.',
        FormatException() => 'GitHub sent something unexpected.',
        FileSystemException(:final message) => message,
        _ => errorText(failure),
      };

  /// Why this copy cannot replace itself, or empty when it can.
  Future<String> obstacle() async {
    final env = environment ?? Platform.environment;
    if (env['FLATPAK_ID'] != null || env['SNAP'] != null) {
      return 'Your software center updates this copy of Tintcade.';
    }
    if (env['APPIMAGE'] != null) {
      return 'Download the new AppImage and put it in the place of this one.';
    }
    if (!await File('$folder/$installMark').exists()) {
      return 'This copy was not put here by the Tintcade installer, so it '
          'does not replace itself.';
    }
    if (await FileSystemEntity.isLink(folder)) {
      return 'The folder of Tintcade is a link.';
    }
    try {
      final probe = await Directory(folder).parent.createTemp('.tintcade-');
      await probe.delete();
    } on FileSystemException {
      return 'You may not write to the folder Tintcade is in.';
    }
    return release?.complete ?? true
        ? ''
        : 'This version has no download for your computer.';
  }

  /// Downloads the version, compares it with what was published and unpacks it
  /// beside this one. Nothing is replaced yet.
  Future<void> download() async {
    final release = this.release;
    if (release == null || step != UpdateStep.available) return;
    step = UpdateStep.downloading;
    progress = 0;
    error = '';
    notifyListeners();
    final package = File('$folder.download');
    final client = _client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 15)
      ..userAgent = 'Tintcade';
    try {
      final reason = await obstacle();
      if (reason.isNotEmpty) throw PlatformExceptionText(reason);
      final sums = await webGet(Uri.parse(release.sums), most: 64 * 1024);
      if (sums.status != 200) {
        throw PlatformExceptionText('The checksums could not be read.');
      }
      final expected = _sumOf(release.packageName, sums.text);
      final actual = await _fetch(client, release, package);
      if (actual != expected) {
        throw PlatformExceptionText(
          'The download is damaged: its checksum is another one.',
        );
      }
      await _unpack(package, release.version);
      step = UpdateStep.ready;
    } catch (failure) {
      step = UpdateStep.available;
      if (_client != null) error = _reason(failure);
      if (await _fresh.exists()) await _fresh.delete(recursive: true);
    } finally {
      client.close(force: true);
      _client = null;
      if (await package.exists()) await package.delete();
      notifyListeners();
    }
  }

  void cancel() {
    final client = _client;
    _client = null;
    client?.close(force: true);
  }

  static String _sumOf(String name, String sums) {
    for (final line in sums.split('\n')) {
      final found = RegExp(r'^([0-9a-f]{64}) [ *](.+)$').firstMatch(line.trim());
      if (found != null && found[2] == name) return found[1]!;
    }
    throw PlatformExceptionText('There is no checksum for this download.');
  }

  Future<String> _fetch(
    HttpClient client,
    AppRelease release,
    File into,
  ) async {
    const most = 400 * 1024 * 1024;
    const silence = Duration(seconds: 30);
    final request =
        await client.getUrl(Uri.parse(release.package)).timeout(silence);
    final response = await request.close().timeout(silence);
    if (response.statusCode != 200) {
      throw PlatformExceptionText(
        'The download failed (error ${response.statusCode}).',
      );
    }
    final total =
        response.contentLength > 0 ? response.contentLength : release.size;
    var received = 0, shown = 0;
    final sum = _Digest();
    final hash = sha256.startChunkedConversion(sum);
    final file = await into.open(mode: FileMode.write);
    try {
      await for (final chunk in response.timeout(silence)) {
        received += chunk.length;
        if (received > most) {
          throw PlatformExceptionText('The download is too large.');
        }
        hash.add(chunk);
        await file.writeFrom(chunk);
        if (total > 0 && received * 100 ~/ total != shown) {
          shown = received * 100 ~/ total;
          progress = (received / total).clamp(0, 1);
          notifyListeners();
        }
      }
      await file.flush();
    } finally {
      await file.close();
    }
    hash.close();
    return '${sum.value}';
  }

  Future<void> _unpack(File package, String version) async {
    if (await _fresh.exists()) await _fresh.delete(recursive: true);
    final room = await Directory('$folder.unpack').create();
    try {
      // tar itself refuses names that lead out of the folder.
      final result = await runFor(const Duration(minutes: 3), 'tar', [
        '-xzf',
        package.path,
        '-C',
        room.path,
        '--no-same-owner',
      ]);
      if (result.exitCode != 0) {
        throw PlatformExceptionText('The download could not be unpacked.');
      }
      final inside = Directory('${room.path}/tintcade');
      for (final file in const [
        'tintcade',
        'lib/libapp.so',
        'lib/libflutter_linux_gtk.so',
        'libexec/tintcade-game-overlay',
      ]) {
        if (!await File('${inside.path}/$file').exists()) {
          throw PlatformExceptionText('The download is not complete.');
        }
      }
      if (await appVersion(inside.path) != version) {
        throw PlatformExceptionText('The download is another version.');
      }
      await File('${inside.path}/$installMark').writeAsString('');
      await inside.rename(_fresh.path);
    } finally {
      await room.delete(recursive: true);
    }
  }

  /// Why it has to wait, or empty.
  String get busy => backgroundWork.busy
      ? 'Close your game and let downloads finish first.'
      : '';

  /// Closes Tintcade, puts the new version in its place and starts that. The
  /// old one comes back when the new one does not start.
  Future<void> restart() async {
    if (step != UpdateStep.ready) return;
    if (busy.isNotEmpty) {
      error = busy;
      notifyListeners();
      return;
    }
    // The user may have stayed the last time.
    _swapper?.kill();
    try {
      _swapper = await swapAfter(pid);
    } catch (failure) {
      error = _reason(failure);
      notifyListeners();
      return;
    }
    await (_quit ??
        () => WidgetsBinding.instance
            .exitApplication(AppExitType.cancelable))();
  }

  /// Leaves a small script behind that waits until [program] is gone.
  Future<Process> swapAfter(int program, {int patience = 60}) => Process.start(
        '/bin/sh',
        [
          '-c',
          _swap,
          'tintcade-update',
          '$program',
          folder,
          _fresh.path,
          _old.path,
          '$folder.started',
          installMark,
          '$patience',
        ],
        workingDirectory: Directory(folder).parent.path,
        mode: ProcessStartMode.detached,
      );

  static const _swap = r'''
program=$1 dir=$2 new=$3 old=$4 started=$5 mark=$6 patience=$7
drop() { if [ -f "$1/$mark" ] && [ ! -L "$1" ]; then rm -rf -- "$1"; fi; }
# One that ended stays in the list until whoever started it takes note.
open() {
  kill -0 "$1" 2>/dev/null || return 1
  ! grep -q '^State:[[:space:]]*Z' "/proc/$1/status" 2>/dev/null
}
tries=0
while open "$program"; do
  tries=$((tries + 1))
  # The user stayed after all.
  [ "$tries" -gt 100 ] && exit 1
  sleep 0.2
done
[ -f "$new/$mark" ] && [ -f "$dir/$mark" ] || exit 1
drop "$old"
[ -e "$old" ] && exit 1
rm -f -- "$started"
mv -T -- "$dir" "$old" || exit 1
if ! mv -T -- "$new" "$dir"; then
  mv -T -- "$old" "$dir"
  "$dir/tintcade" &
  exit 1
fi
TINTCADE_UPDATE_STARTED=$started "$dir/tintcade" &
child=$!
waited=0
while [ "$waited" -lt "$patience" ]; do
  if [ -e "$started" ]; then
    rm -f -- "$started"
    drop "$old"
    exit 0
  fi
  if ! open "$child"; then
    mv -T -- "$dir" "$new" && mv -T -- "$old" "$dir" && drop "$new"
    "$dir/tintcade" &
    exit 1
  fi
  sleep 1
  waited=$((waited + 1))
done
exit 0
''';

  @override
  void dispose() {
    _again?.cancel();
    cancel();
    super.dispose();
  }
}

class _Digest implements Sink<Digest> {
  Digest? value;

  @override
  void add(Digest data) => value = data;

  @override
  void close() {}
}

final appUpdates = AppUpdates();
