import 'dart:async';

import 'package:audioplayers/audioplayers.dart';
import 'package:material_ui/material_ui.dart';

enum CouchSound {
  move('hover'),
  select('click'),
  type('keyboard-click'),
  jump('wheel'),
  open('press-deep'),
  favorite('pop'),
  popupOpen('popup-open'),
  popupClose('popup-close'),
  toggleOn('toggle-on'),
  toggleOff('toggle-off'),
  launch('game-open');

  const CouchSound(this.file);

  final String file;
}

class CouchSounds {
  @visibleForTesting
  static void Function(CouchSound sound)? heard;

  static const _mostVoices = 6;

  final _voices = <CouchSound, List<_Voice>>{};
  bool _disposed = false;

  Future<void> play(CouchSound sound, double volume) async {
    if (heard case final heard?) return heard(sound);
    if (_disposed || volume <= 0) return;
    final voices = _voices[sound] ??= [];
    var voice = voices.where((voice) => !voice.busy).firstOrNull;
    if (voice == null) {
      if (voices.length >= _mostVoices) return;
      voices.add(voice = _Voice(sound, _replace));
    }
    await voice.play(volume);
  }

  void _replace(_Voice voice) {
    voice.dispose();
    final voices = _voices[voice.sound];
    if (_disposed || voices == null || !voices.remove(voice)) return;
    voices.add(_Voice(voice.sound, _replace));
  }

  void dispose() {
    _disposed = true;
    for (final voice in _voices.values.expand((voices) => voices)) {
      voice.dispose();
    }
    _voices.clear();
  }
}

class _Voice {
  _Voice(this.sound, void Function(_Voice voice) onPlayed) {
    _player.eventStream.listen((event) {
      if (event.eventType == AudioEventType.complete) onPlayed(this);
    }, onError: (_) {});
    _ready = _load();
  }

  final CouchSound sound;

  final _player = AudioPlayer();
  late final Future<bool> _ready;
  bool _disposed = false;
  bool busy = false;

  Future<bool> _load() async {
    try {
      await _player.setReleaseMode(ReleaseMode.stop);
      await _player.setSource(
        AssetSource('sounds/ui/couchmode/${sound.file}.wav'),
      );
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<void> play(double volume) async {
    busy = true;
    if (!await _ready || _disposed) return;
    try {
      await _player.setVolume(volume);
      if (!_disposed) await _player.resume();
    } catch (_) {}
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    unawaited(_ready.then((_) => _player.dispose()).catchError((_) {}));
  }
}
