part of '../steam.dart';

/// Another computer the user is signed in to Steam on.
class RemoteComputer {
  const RemoteComputer({
    required this.id,
    required this.name,
    required this.connected,
    required this.local,
    required this.supported,
    required this.enabled,
    required this.state,
    required this.streaming,
  });

  final String id;
  final String name;
  final bool connected;

  /// In the same network.
  final bool local;
  final bool supported;

  /// Whether Remote Play is on there.
  final bool enabled;

  /// How far the game is there, as [SteamAppState].
  final int state;
  final bool streaming;

  bool get installed => state & SteamAppState.installed != 0;
  bool get ready => connected && supported && enabled && installed;

  /// What keeps the game from being played from there.
  String get note => !connected
      ? 'Not connected'
      : !supported
          ? 'Cannot stream games'
          : !enabled
              ? 'Remote Play is off there'
              : !installed
                  ? 'The game is not installed there'
                  : SteamAppState.busy(state)
                      ? 'Steam is updating the game there'
                      : local
                          ? 'Ready, in your network'
                          : 'Ready, over the internet';
}

typedef RemotePlay = ({
  bool supported,

  /// By whoever manages this computer.
  bool blocked,
  bool enabled,
  List<RemoteComputer> computers,
});

/// ERemoteClientLaunchResult. Null when the user stopped it.
String? remotePlayError(int result, String computer) => switch (result) {
      26 => null,
      3 || 5 || 13 => 'Steam on $computer has a question first. Look at its '
          'screen, then try again.',
      4 => 'The game asks how to start. Start it on $computer once.',
      6 || 7 => '$computer took too long to answer.',
      9 => 'Another game is running on $computer.',
      10 => 'Steam is still downloading the game on $computer.',
      11 => 'There is not enough space on $computer.',
      14 || 29 => '$computer does not allow it. Pair the two in Steam first.',
      17 => 'Parental controls do not allow it.',
      18 => 'The screen of $computer is locked.',
      19 => 'This game cannot be streamed.',
      20 => 'Remote Play is off on this computer.',
      21 => 'Remote Play is off on $computer.',
      22 => '$computer is broadcasting.',
      23 || 30 => '$computer is busy.',
      24 => 'Steam on $computer needs its streaming drivers first.',
      15 || 25 => 'There is no connection to $computer.',
      28 => 'It is not available in your region.',
      _ => 'Steam could not start the stream (error $result).',
    };

/// Playing a game that runs on another of the user's computers. The running
/// Steam does it, without its window or browser; see
/// linux/runner/steam_remote.h.
class SteamRemote {
  const SteamRemote([
    this._ask = SteamService.ask,
    this._interval = const Duration(seconds: 1),
  ]);

  final SteamAsk _ask;
  final Duration _interval;

  static const _tries = 90;

  /// ERemoteClientLaunchResult: still starting, started, on its way.
  static const _waiting = 0;
  static const _started = 1;
  static const _progress = 16;

  /// Null when Steam is closed.
  Future<RemotePlay?> look(int appid) async {
    final raw = await _ask('remote $appid');
    if (raw == null) return null;
    return (
      supported: raw['supported'] == true,
      blocked: raw['blocked'] == true,
      enabled: raw['enabled'] == true,
      computers: [
        for (final item in (_asList(raw['computers']) ?? const []).map(_asMap))
          if (_nonEmpty(item['id']) case final id?)
            RemoteComputer(
              id: id,
              name: _nonEmpty(item['name']) ?? 'Your other computer',
              connected: item['connected'] == true,
              local: item['local'] == true,
              supported: item['supported'] == true,
              enabled: item['enabled'] == true,
              state: _asInt(item['state']) ?? 0,
              streaming: (_asInt(item['session']) ?? 0) != 0,
            ),
      ],
    );
  }

  Future<void> setEnabled(bool on) => _expect('remote-play ${on ? 1 : 0}');

  Future<void> stop(RemoteComputer computer) =>
      _expect('stop-stream ${computer.id}');

  /// Ends once the picture is there, and throws what is wrong in words.
  Future<void> stream(RemoteComputer computer, int appid) async {
    final raw = await _ask('stream ${computer.id} $appid');
    if (raw == null) throw PlatformExceptionText(_noAnswer);
    final handle = _nonEmpty(raw['handle']);
    if (raw['ok'] != true || handle == null) {
      throw PlatformExceptionText('Steam could not start the stream.');
    }
    var idle = 0;
    for (var tries = 0; tries < _tries; tries++) {
      await Future<void>.delayed(_interval);
      final now = await _ask('stream-state $handle ${computer.id} $appid');
      if (now == null) throw PlatformExceptionText(_noAnswer);
      final result = _asInt(now['result']) ?? 0;
      if (result == _started || now['streaming'] == true) return;
      if (result != _waiting && result != _progress) {
        final error = remotePlayError(result, computer.name);
        if (error == null) return;
        throw PlatformExceptionText(error);
      }
      // It ended without a word.
      idle = now['starting'] == true ? 0 : idle + 1;
      if (idle >= 10) break;
    }
    throw PlatformExceptionText('${computer.name} did not start the game.');
  }

  static const _noAnswer = 'Steam did not answer. Open Steam and try again.';

  Future<void> _expect(String command) async {
    final raw = await _ask(command);
    if (raw == null) throw PlatformExceptionText(_noAnswer);
    if (raw['ok'] != true) throw PlatformExceptionText('Steam did not do it.');
  }
}

/// The one for the running Steam; tests put another in its place.
SteamRemote steamRemote = const SteamRemote();
