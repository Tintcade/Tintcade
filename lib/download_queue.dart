import 'dart:async';
import 'dart:io' show Directory;

import 'package:flutter/foundation.dart';

import 'game_library.dart';
import 'paths.dart';
import 'platform.dart';
import 'store_install.dart';

enum DownloadState { queued, starting, running, stopping, paused, error, done }

class Download {
  Download(this.game, this.store, [this.job = InstallJob.install]);

  Game game;
  final InstallJob job;
  final String store;
  String get title => game.name;
  DownloadState state = DownloadState.queued;
  String? error;
  Directory? destination;

  /// The last try, for cleaning up after it.
  StoreInstall? _left;
  InstallProgress progress = InstallProgress();
  int _retries = 0;

  /// MB each second, of the last minute and a half.
  final speeds = <double>[];
  final _clock = Stopwatch()..start();

  void _sample() {
    if (speeds.isNotEmpty && _clock.elapsedMilliseconds < 1000) return;
    _clock.reset();
    speeds.add(progress.speed);
    if (speeds.length > 90) speeds.removeAt(0);
  }

  String get size =>
      progress.total > 0 ? formatSizeBytes(progress.total) : game.size ?? '';

  String get detail {
    final eta = progress.seconds;
    return [
      if (progress.received > 0 || progress.total > 0)
        [
          formatSizeBytes(progress.received),
          if (size.isNotEmpty) size,
        ].join(' of '),
      if (progress.fraction case final percent?) '${(percent * 100).floor()}%',
      if (state == DownloadState.running && eta != null && eta > 0)
        eta < 60 ? '$eta sec left' : 'about ${(eta / 60).ceil()} min left',
    ].join(' · ');
  }
}

class DownloadQueue extends ChangeNotifier {
  DownloadQueue({
    this.prepare = StoreInstall.prepare,
    required this.onInstalled,
    this.waitUntil,
  });

  final Future<StoreInstall> Function(Game, String, InstallJob) prepare;
  final ValueChanged<Download> onInstalled;

  /// When the next download may begin, or null for now.
  final DateTime? Function()? waitUntil;
  Timer? _hours;

  /// The one the user did not want to wait for.
  Download? _hurried;

  /// Until when [active] waits, if it does.
  DateTime? get waitsUntil {
    final item = active;
    return item == null ||
            item.state != DownloadState.queued ||
            item == _hurried ||
            !item.job.kind.downloads
        ? null
        : waitUntil?.call();
  }

  void startNow() {
    _hurried = active;
    _advance();
  }

  /// The hours for downloads changed.
  void hoursChanged() => _advance();

  final _pending = <Download>[];
  final completed = <Download>[];
  Download? get active => _pending.firstOrNull;
  Iterable<Download> get waiting => _pending.skip(1);
  StoreInstall? _transfer;
  Future<bool?>? _pauseRequested;
  Download? _next;
  bool _disposed = false;
  String? freeSpace;

  bool contains(Game game) => _pending.any((item) => item.game.id == game.id);

  void install(Game game, String store, [InstallJob job = InstallJob.install]) {
    final possible = job.kind.installs
        ? !game.installed && installStores(game).contains(store)
        : installedStore(game) == store;
    if (!possible || contains(game)) return;
    completed.removeWhere((item) => item.game.id == game.id);
    _pending.add(Download(game, store, job));
    _advance();
  }

  void _advance() {
    _hours?.cancel();
    if (_disposed) return;
    final item = active;
    if (waitsUntil != null) {
      // The clock can be changed, and the computer can sleep.
      _hours = Timer(const Duration(minutes: 1), _advance);
      notifyListeners();
    } else if (item != null && item.state == DownloadState.queued) {
      unawaited(_run(item));
    } else {
      notifyListeners();
    }
  }

  Future<void> refreshSpace() async {
    final folder = active?.destination ?? tintcadeAppsDir();
    final free = await freeBytes(folder.path);
    if (_disposed ||
        free == null ||
        folder.path != (active?.destination ?? tintcadeAppsDir()).path) {
      return;
    }
    freeSpace = formatSizeBytes(free);
    notifyListeners();
  }

  Future<void> _run(Download item) async {
    item.state = DownloadState.starting;
    item.error = null;
    final began = DateTime.now();
    final awake = Stopwatch()..start();
    _pauseRequested = null;
    notifyListeners();
    try {
      final transfer = await prepare(item.game, item.store, item.job);
      if (_disposed || active != item) return;
      _transfer = item._left = transfer;
      item.destination = transfer.destination;
      item.progress = transfer.progress;
      item.state = DownloadState.running;
      notifyListeners();
      unawaited(refreshSpace());
      final installed = await transfer.run(() {
        item._sample();
        if (!_disposed) notifyListeners();
      });
      final pause = await _pauseRequested;
      if (_disposed) return;
      if (installed != null) {
        item.game = installed;
        item._left = null;
        item.state = DownloadState.done;
        _pending.remove(item);
        completed.insert(0, item);
        onInstalled(item);
      } else if (pause == false) {
        _pending.remove(item);
      } else {
        final next = _next;
        if (next != null && _pending.remove(next)) {
          item.state = DownloadState.queued;
          _pending.insert(0, next);
        } else {
          item.state = DownloadState.paused;
        }
      }
    } catch (error) {
      item.state = DownloadState.error;
      item.error = errorText(error);
      final slept = DateTime.now().difference(began) - awake.elapsed;
      if (slept > const Duration(seconds: 10)) item._retries = 5;
      if (item._retries > 0) {
        item._retries--;
        Timer(const Duration(seconds: 10), () {
          if (_disposed || active != item) return;
          if (item.state == DownloadState.error) unawaited(_run(item));
        });
      }
    } finally {
      _next = null;
      _transfer = null;
      if (!_disposed) {
        unawaited(refreshSpace());
        _advance();
      }
    }
  }

  Future<bool?> _interrupt(Download item, bool pause) async {
    item.state = DownloadState.stopping;
    item.error = null;
    notifyListeners();
    try {
      await _transfer!.stop(pause: pause);
      return pause;
    } catch (error) {
      _next = null;
      item.state = DownloadState.running;
      item.error = errorText(error);
      if (!_disposed) notifyListeners();
      return null;
    }
  }

  void toggle() {
    final item = active;
    if (item == null) return;
    if (item.state == DownloadState.running) {
      _pauseRequested = _interrupt(item, true);
    } else if (item.state == DownloadState.paused ||
        item.state == DownloadState.error) {
      unawaited(_run(item));
    }
  }

  void promote(Download item) {
    final index = _pending.indexOf(item);
    if (index < 1) return;
    if (index == 1) {
      if (active!.state == DownloadState.running) {
        _next = item;
        _pauseRequested = _interrupt(active!, true);
        return;
      }
      if (active!.state != DownloadState.paused &&
          active!.state != DownloadState.error) {
        return;
      }
    }
    if (index == 1) item.state = DownloadState.queued;
    _pending.insert(index - 1, _pending.removeAt(index));
    _advance();
  }

  void remove(Download item) {
    if (item == active && item.state == DownloadState.running) {
      _pauseRequested = _interrupt(item, false);
    } else if (item.state != DownloadState.stopping &&
        item.state != DownloadState.starting &&
        _pending.remove(item)) {
      unawaited(item._left?.discard().then((_) {}, onError: (_) {}));
      _advance();
    }
  }

  void clearCompleted() {
    completed.clear();
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _hours?.cancel();
    if (active?.state == DownloadState.running) {
      unawaited(_transfer?.leave().catchError((_) {}));
    }
    super.dispose();
  }
}
