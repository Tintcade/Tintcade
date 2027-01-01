import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'config.dart';
import 'couch_mode/pad.dart' show keepAwake;
import 'couch_mode/scale.dart' show couchMode;
import 'download_queue.dart';
import 'game_action.dart';
import 'notifications.dart';
import 'steam_deck.dart';

bool _gameRuns() => anyGameActive;

class DeviceCare {
  DeviceCare(
    this.queue, {
    required this.config,
    required this.onCards,
    this.look = lookAtDevice,
    this.playing = _gameRuns,
  }) {
    queue.addListener(_follow);
    gameSessions.addListener(_follow);
    saveBattery.addListener(_follow);
    couchMode.addListener(_look);
    device.addListener(_cardsChanged);
    if (!Platform.isLinux) return;
    _look();
    _timer = Timer.periodic(const Duration(seconds: 5), (_) => _look());
  }

  final DownloadQueue queue;
  final Config Function() config;
  final VoidCallback onCards;
  final void Function({required bool saving}) look;
  final bool Function() playing;

  Timer? _timer;
  bool _awake = false;
  Download? _paused;
  List<String>? _cards;

  void _look() {
    if (!couchMode.value && !onSteamDeck) {
      saveBattery.value = false;
      return;
    }
    look(saving: config().saveBattery);
    _cards ??= device.value.cards;
  }

  void _follow() {
    final item = queue.active;
    final busy = item != null &&
        (item.state == DownloadState.running ||
            item.state == DownloadState.starting);
    if (busy != _awake) {
      _awake = busy;
      unawaited(keepAwake(busy));
    }
    final rest = saveBattery.value && playing();
    if (rest && item != null && item.state == DownloadState.running) {
      _paused = item;
      queue.toggle();
    } else if (!rest && _paused != null) {
      if (item == _paused && item!.state == DownloadState.stopping) return;
      final wanted = _paused == item && item!.state == DownloadState.paused;
      _paused = null;
      if (wanted) queue.toggle();
    }
  }

  void _cardsChanged() {
    final before = _cards;
    final now = device.value.cards;
    if (before == null || listEquals(before, now)) return;
    _cards = now;
    notifications.notify(
      title: 'SD card',
      body: now.length > before.length
          ? 'The SD card is ready.'
          : 'The SD card was taken out.',
      icon: 'sd_card',
    );
    onCards();
  }

  void dispose() {
    _timer?.cancel();
    queue.removeListener(_follow);
    gameSessions.removeListener(_follow);
    saveBattery.removeListener(_follow);
    couchMode.removeListener(_look);
    device.removeListener(_cardsChanged);
    if (_awake) unawaited(keepAwake(false));
  }
}
