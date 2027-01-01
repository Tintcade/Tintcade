import 'dart:async';

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/foundation.dart';

import 'background.dart';
import 'steam.dart';

/// Plays the soundtracks of games. Nothing of it is there before the first
/// one, or after it was stopped.
class SoundtrackPlayer extends ChangeNotifier {
  SoundtrackPlayer({this._make = AudioPlayer.new});

  final AudioPlayer Function() _make;

  AudioPlayer? _player;
  final _heard = <StreamSubscription<void>>[];
  SteamSoundtrack? _album;
  int _track = 0;
  bool _playing = false;
  bool _failed = false;

  SteamSoundtrack? get album => _album;
  int get track => _track;
  bool get playing => _playing;
  bool get failed => _failed;

  Future<void> play(SteamSoundtrack album, int track) async {
    if (track < 0 || track >= album.tracks.length) return stop();
    _album = album;
    _track = track;
    _playing = true;
    _failed = false;
    _changed();
    try {
      final player = _player ?? _open();
      await player.play(DeviceFileSource(album.tracks[track]));
    } catch (_) {
      _playing = false;
      _failed = true;
      _changed();
    }
  }

  AudioPlayer _open() {
    final player = _player = _make();
    _heard
      ..add(player.onPlayerComplete.listen((_) => unawaited(skip(1)),
          onError: (_) {}))
      ..add(player.onPlayerStateChanged.listen((state) {
        final playing = state == PlayerState.playing;
        // Between two songs it stands still for a moment.
        if (state == PlayerState.completed || playing == _playing) return;
        _playing = playing;
        _changed();
      }, onError: (_) {}));
    windowClosed.addListener(_onWindow);
    return player;
  }

  void _onWindow() {
    if (windowClosed.value) unawaited(stop());
  }

  Future<void> toggle() async {
    final player = _player;
    if (player == null) return;
    await (_playing ? player.pause() : player.resume());
  }

  Future<void> skip(int by) async {
    if (_album case final album?) await play(album, _track + by);
  }

  Future<void> stop() async {
    final player = _player;
    _player = null;
    _album = null;
    _playing = false;
    windowClosed.removeListener(_onWindow);
    for (final heard in _heard) {
      unawaited(heard.cancel());
    }
    _heard.clear();
    _changed();
    try {
      await player?.dispose();
    } catch (_) {
      // It is gone either way.
    }
  }

  void _changed() {
    otherSound.set(this, _playing);
    notifyListeners();
  }
}

final soundtrackPlayer = SoundtrackPlayer();
