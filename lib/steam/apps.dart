part of '../steam.dart';

/// Bits of a game's state, in Steam's manifests and from Steam itself.
abstract final class SteamAppState {
  static const updateRequired = 2;
  static const installed = 4;
  static const running = 64;
  static const updateRunning = 256;
  static const updatePaused = 512;
  static const updateStarted = 1024;
  static const uninstalling = 2048;
  static const reconfiguring = 0x10000;
  static const validating = 0x20000;
  static const addingFiles = 0x40000;
  static const preallocating = 0x80000;
  static const downloading = 0x100000;
  static const staging = 0x200000;
  static const committing = 0x400000;
  static const stopping = 0x800000;

  static const _working = updateRunning |
      uninstalling |
      reconfiguring |
      validating |
      addingFiles |
      preallocating |
      downloading |
      staging |
      committing |
      stopping;

  /// Whether Steam is changing its files.
  static bool busy(int state) => state & _working != 0;

  static bool ready(int state) =>
      state & installed != 0 && state & updateRequired == 0 && !busy(state);
}

/// [free] is less than nothing when Steam does not say.
typedef SteamFolder = ({int index, String path, String label, int free});

/// What Steam's downloads are allowed to.
typedef SteamDownloads = ({
  List<SteamFolder> folders,
  int downloading,
  bool enabled,

  /// In kilobits a second, 0 for as fast as possible.
  int limit,
  bool restricted,
  int from,
  int to,
});

typedef SteamAppStatus = ({
  int state,
  int queue,
  int folder,
  int received,
  int toReceive,
  int written,
  int toWrite,
  int moved,

  /// 0 unless Steam is moving it.
  int toMove,
});

class SteamBeta {
  const SteamBeta(this.name, this.about, this.flags);

  final String name;
  final String about;
  final int flags;

  /// What everyone gets.
  bool get standard => flags & 1 != 0;

  /// It opens with a password.
  bool get locked => flags & 4 != 0 && flags & 2 == 0;
}

typedef SteamDlc = ({int appid, String name, bool available, bool enabled});

/// ERemoteStorageSyncState
enum SteamCloudState {
  disabled('Off'),
  unknown('Not checked yet'),
  synced('Up to date'),
  syncing('Syncing…'),
  newerThere('Newer saves in the cloud'),
  newerHere('Waiting to upload'),
  both('Changed in both places'),
  conflict('Conflict'),
  unready('Not checked yet');

  const SteamCloudState(this.label);

  final String label;
}

typedef SteamCloud = ({
  /// Whether the game has saves in the cloud at all.
  bool used,
  bool account,
  bool enabled,
  SteamCloudState state,
  int files,
  int size,

  /// When each side was changed last, in Unix time; 0 without a conflict.
  int here,
  int there,
});

class SteamAppDetail {
  const SteamAppDetail({
    required this.status,
    required this.size,
    required this.current,
    required this.movable,
    required this.beta,
    required this.betas,
    required this.lockedBetas,
    required this.dlc,
    required this.cloud,
    required this.workshop,
    this.updates,
  });

  final SteamAppStatus status;

  /// On disk, also of a game that is not installed. 0 when Steam does not say.
  final int size;
  final bool current;
  final bool movable;
  final String beta;
  final List<SteamBeta> betas;
  final int lockedBetas;
  final List<SteamDlc> dlc;
  final SteamCloud cloud;
  final bool workshop;

  /// Null when this Steam does not say.
  final SteamUpdates? updates;
}

SteamAppStatus _appStatus(Map<String, dynamic> raw) {
  int number(String key, [int fallback = 0]) => _asInt(raw[key]) ?? fallback;
  return (
    state: number('state'),
    queue: number('queue', -1),
    folder: number('folder', -1),
    received: number('downloadDone'),
    toReceive: number('downloadTotal'),
    written: number('stagingDone'),
    toWrite: number('stagingTotal'),
    moved: number('moved'),
    toMove: number('moveTotal'),
  );
}

SteamAppDetail parseSteamAppDetail(Map<String, dynamic> raw) {
  final cloud = _asMap(raw['cloud']);
  final state = _asInt(cloud['state']) ?? 1;
  final total = _asInt(cloud['total']) ?? 0;
  final conflict = _asInt(cloud['here']) != null;
  return SteamAppDetail(
    status: _appStatus(raw),
    size: _asInt(raw['size']) ?? 0,
    current: raw['current'] == true,
    movable: raw['movable'] == true,
    beta: '${raw['beta'] ?? ''}',
    betas: [
      for (final item in (_asList(raw['betas']) ?? const []).map(_asMap))
        if (_nonEmpty(item['name']) case final name?)
          SteamBeta(name, '${item['about'] ?? ''}', _asInt(item['flags']) ?? 0),
    ],
    lockedBetas: _asInt(raw['lockedBetas']) ?? 0,
    dlc: [
      for (final item in (_asList(raw['dlc']) ?? const []).map(_asMap))
        if (_asInt(item['app']) case final appid? when appid > 0)
          (
            appid: appid,
            name: _nonEmpty(item['name']) ?? 'DLC $appid',
            available: item['available'] == true,
            enabled: item['enabled'] == true,
          ),
    ],
    cloud: (
      used: total > 0,
      account: cloud['account'] == true,
      enabled: cloud['enabled'] == true,
      state: conflict
          ? SteamCloudState.conflict
          : SteamCloudState.values.elementAtOrNull(state) ??
              SteamCloudState.unknown,
      files: _asInt(cloud['files']) ?? 0,
      size: total - (_asInt(cloud['free']) ?? total),
      here: _asInt(cloud['here']) ?? 0,
      there: _asInt(cloud['there']) ?? 0,
    ),
    workshop: raw['workshop'] == true,
    updates: SteamUpdates.of(raw['autoUpdate']),
  );
}

/// EAppUpdateError
String steamAppError(int result) => switch (result) {
      5 => 'This Steam account does not own it.',
      6 || 7 || 21 => 'Steam has no connection.',
      10 || 11 || 39 => 'Steam could not use the disk.',
      12 => 'There is not enough space on the disk.',
      13 => 'Files of the game are damaged. Verify them first.',
      15 => 'Steam cannot use that folder.',
      16 => 'Close the game first.',
      20 => 'Steam is still busy with this game.',
      25 => 'It is not released yet.',
      26 => 'It is not available in your region.',
      29 => 'It does not run on this system.',
      33 => 'Someone else is playing from this library.',
      38 || 40 => 'Steam may not write to that folder.',
      46 => 'Parental controls do not allow it.',
      _ => 'Steam did not do it (error $result).',
    };

/// Sends a command of linux/runner/steam_apps.h. Null when Steam is closed or
/// does not know it.
typedef SteamAsk = Future<Map<String, dynamic>?> Function(String command);

/// What Steam's own library does with games, done by the running Steam. It
/// needs neither its window nor its browser.
/// Steam's languages, in the order of ELanguage.
const _languages = [
  'english', 'german', 'french', 'italian', 'koreana', 'spanish', //
  'schinese', 'tchinese', 'russian', 'thai', 'japanese', 'portuguese',
  'polish', 'danish', 'dutch', 'finnish', 'norwegian', 'swedish',
  'hungarian', 'czech', 'romanian', 'turkish', 'brazilian', 'bulgarian',
  'greek', 'arabic', 'ukrainian', 'latam', 'vietnamese', 'sc_schinese',
  'indonesian', 'malay',
];

/// The names people know them by.
String languageName(String language) => switch (language) {
      'koreana' => 'Korean',
      'schinese' || 'sc_schinese' => 'Chinese (Simplified)',
      'tchinese' => 'Chinese (Traditional)',
      'brazilian' => 'Portuguese (Brazil)',
      'latam' => 'Spanish (Latin America)',
      '' => '',
      _ => '${language[0].toUpperCase()}${language.substring(1)}',
    };

class SteamApps {
  const SteamApps([this._ask = SteamService.ask]);

  final SteamAsk _ask;

  static String _text(String value) => base64Encode(utf8.encode(value));

  Future<SteamDownloads?> downloads() async {
    final raw = await _ask('overview');
    if (raw == null) return null;
    int number(String key) => _asInt(raw[key]) ?? 0;
    return (
      folders: [
        for (final item in (_asList(raw['folders']) ?? const []).map(_asMap))
          if (_asInt(item['index']) case final index?)
            (
              index: index,
              path: '${item['path']}',
              label: '${item['label'] ?? ''}',
              // A disk that is not there has none.
              free: _asInt(item['free']) ?? -1,
            ),
      ],
      downloading: number('downloading'),
      enabled: raw['enabled'] == true,
      limit: number('limit'),
      restricted: raw['restricted'] == true,
      from: number('from'),
      to: number('to'),
    );
  }

  Future<SteamAppStatus?> status(int appid) async {
    final raw = await _ask('status $appid');
    final apps = _asList(raw?['apps']);
    return apps == null || apps.isEmpty ? null : _appStatus(_asMap(apps.first));
  }

  /// What the game [appid] speaks, as Steam names it, and what it is set to.
  Future<({List<String> all, String current})?> languages(int appid) async {
    final raw = await _ask('languages $appid');
    if (raw == null) return null;
    return (
      all: [
        for (final name in '${raw['all'] ?? ''}'.split(','))
          if (name.trim().isNotEmpty) name.trim(),
      ],
      current: '${raw['current'] ?? ''}',
    );
  }

  Future<void> setLanguage(int appid, String language) async {
    final number = _languages.indexOf(language);
    if (number < 0) throw PlatformExceptionText('Steam does not know it.');
    await _ask('language $appid $number');
    if ((await languages(appid))?.current != language) {
      throw PlatformExceptionText('Steam did not change the language.');
    }
  }

  Future<SteamAppDetail?> info(int appid) async {
    final raw = await _ask('app $appid');
    return raw == null ? null : parseSteamAppDetail(raw);
  }

  /// Throws what is wrong, in words.
  Future<void> _do(String command, {bool says = false}) async {
    final raw = await _ask(command);
    if (raw == null) {
      throw PlatformExceptionText(
        'Steam did not answer. Open Steam and try again.',
      );
    }
    if (raw['ok'] == true) return;
    final result = _asInt(raw['result']) ?? 0;
    logOverlay('steam apps: ${command.split(' ').first} gave $result');
    throw PlatformExceptionText(
      says ? steamAppError(result) : 'Steam did not do it.',
    );
  }

  Future<void> install(int appid, int folder) =>
      _do('install $appid $folder', says: true);
  Future<void> uninstall(int appid) => _do('uninstall $appid', says: true);

  /// Also goes on with a paused download.
  Future<void> update(int appid) => _do('update $appid');
  Future<void> validate(int appid) => _do('validate $appid');
  Future<void> stopValidating(int appid) => _do('stop-validate $appid');
  Future<void> move(int appid, int folder) =>
      _do('move $appid $folder', says: true);
  Future<void> stopMoving(int appid) => _do('stop-move $appid');
  Future<void> setDownloading(bool on) => _do('downloading ${on ? 1 : 0}');
  Future<void> setLimit(int kilobits) => _do('limit $kilobits');
  Future<void> setHours({required bool on, required int from, required int to}) =>
      _do('hours ${on ? 1 : 0} $from $to');
  Future<void> addFolder(String path) => _do('library ${_text(path)}');

  /// An empty [name] is the version everyone gets.
  Future<void> setBeta(int appid, String name) =>
      _do('beta $appid ${_text(name)}');
  Future<void> openBeta(int appid, String password) =>
      _do('password $appid ${_text(password)}');
  Future<void> setDlc(int appid, int dlc, bool on) =>
      _do('dlc $appid $dlc ${on ? 1 : 0}');
  Future<void> setUpdates(int appid, SteamUpdates updates) =>
      _do('auto-update $appid ${updates._number}');
  Future<void> setCloud(int appid, bool on) =>
      _do('cloud $appid ${on ? 1 : 0}');

  /// Ends a conflict with the saves of this computer, or those in the cloud.
  Future<void> keepSaves(int appid, {required bool here}) =>
      _do('keep $appid ${here ? 1 : 0}');

  /// Only the user sees it. Empty removes it.
  Future<void> setNickname(String id, String name) =>
      _do('nickname $id ${_text(name)}');
}

/// The one for the running Steam; tests put another in its place.
SteamApps steamApps = const SteamApps();
