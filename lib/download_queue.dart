import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'game_library.dart';
import 'paths.dart';
import 'platform.dart';
import 'store_install.dart';

enum DownloadState { queued, starting, running, stopping, paused, error, done }

class Download {
  Download(this.game, this.store);

  Game game;
  final String store;
  String get title => game.name;
  DownloadState state = DownloadState.queued;
  String? error;
  Directory? destination;
  InstallProgress progress = InstallProgress();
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
  });

  final Future<StoreInstall> Function(Game, String) prepare;
  final ValueChanged<Game> onInstalled;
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

  void install(Game game, String store) {
    if (game.installed ||
        !installStores(game).contains(store) ||
        contains(game)) {
      return;
    }
    completed.removeWhere((item) => item.game.id == game.id);
    _pending.add(Download(game, store));
    _advance();
  }

  void _advance() {
    final item = active;
    if (item != null && item.state == DownloadState.queued) {
      unawaited(_run(item));
    } else {
      notifyListeners();
    }
  }

  Future<void> refreshSpace() async {
    if (!Platform.isLinux) return;
    final folder = active?.destination ?? tintcadeAppsDir();
    try {
      final result = await Process.run('df', ['-Pk', folder.path]);
      final columns = (result.stdout as String)
          .trim()
          .split('\n')
          .last
          .split(RegExp(r'\s+'));
      if (result.exitCode != 0 || columns.length < 4) return;
      final kb = int.tryParse(columns[3]);
      if (_disposed ||
          kb == null ||
          folder.path != (active?.destination ?? tintcadeAppsDir()).path) {
        return;
      }
      freeSpace = formatSizeBytes(kb * 1024);
      notifyListeners();
    } on ProcessException {
      // The disk meter is optional on systems without df.
    }
  }

  Future<void> _run(Download item) async {
    item.state = DownloadState.starting;
    item.error = null;
    _pauseRequested = null;
    notifyListeners();
    try {
      final transfer = await prepare(item.game, item.store);
      if (_disposed || active != item) return;
      _transfer = transfer;
      item.destination = transfer.destination;
      item.progress = transfer.progress;
      item.state = DownloadState.running;
      notifyListeners();
      unawaited(refreshSpace());
      final installed = await transfer.run(() {
        if (!_disposed) notifyListeners();
      });
      final pause = await _pauseRequested;
      if (_disposed) return;
      if (installed != null) {
        item.game = installed;
        item.state = DownloadState.done;
        _pending.remove(item);
        completed.insert(0, item);
        onInstalled(installed);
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
    if (active?.state == DownloadState.running) {
      unawaited(_transfer?.leave().catchError((_) {}));
    }
    super.dispose();
  }
}
