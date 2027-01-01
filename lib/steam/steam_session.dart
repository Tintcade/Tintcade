part of '../steam.dart';

/// The running Steam's interface, or null when Steam is closed or was started
/// by someone else, without a way to talk to it.
Future<SteamUi?> _runningSteamUi() async {
  final port = findSteamUiPort();
  return port == null ? null : SteamUi.connect(port);
}

/// Steam's interface with an account signed in, starting Steam in the
/// background when it is closed. Throws [SteamRestartRequired] when Steam runs
/// but cannot be talked to.
Future<SteamUi> openSteamUi({
  Duration timeout = const Duration(seconds: 90),
}) async {
  final config = await loadConfig();
  final root = await _currentSteamRoot();
  if (await steamAccount() == null || root == null) {
    throw PlatformExceptionText('Log in to Steam first, from Stores.');
  }
  if (config.startup.steamWebHelperOff) {
    throw PlatformExceptionText(_browserOffMessage);
  }
  await setSteamWebHelperRunning(true);
  if (!_steamProcessRunning()) {
    await steamClient.openWindow(
      source: config.startup.steamSource,
      silent: true,
    );
  } else if (findSteamUiPort() == null) {
    // It may only just have been started.
    await Future<void>.delayed(const Duration(seconds: 3));
    if (findSteamUiPort() == null) {
      if (steamSession) throw PlatformExceptionText(_steamIsGameMode);
      throw SteamRestartRequired(
        () => steamClient.shutdown(root),
        'Tintcade can only talk to a Steam that it started.',
      );
    }
  }
  final waiting = Stopwatch()..start();
  while (waiting.elapsed < timeout) {
    final ui = await _runningSteamUi();
    if (ui != null) {
      try {
        final ready = await ui.run(
          'return window.App?.BHasCurrentUser?.() === true',
        );
        if (ready == true) return ui;
      } catch (_) {}
      unawaited(ui.close());
    }
    await Future<void>.delayed(const Duration(seconds: 1));
  }
  throw PlatformExceptionText('Steam did not finish logging in. Try again.');
}

typedef SteamInstallStart = ({String result, int required, int available});

typedef SteamInstallProgress = ({
  bool active,
  bool paused,
  int received,
  int total,
  double bytesPerSecond,
  int seconds,
  String state,

  /// Steam shows a window of its own, such as a licence agreement.
  bool needsUser,
});

/// Installs through the running Steam, the way its own Install button does.
class SteamInstaller {
  SteamInstaller(this._run, {this.close = _nothing});

  factory SteamInstaller.on(SteamUi ui) =>
      SteamInstaller(ui.run, close: ui.close);

  static Future<void> _nothing() async {}

  final Future<void> Function() close;

  final Future<Object?> Function(String body, {Map<String, Object?> arguments})
      _run;

  // Steam only reports changes, so the last ones are kept on its side.
  static const _watch = '''
const watch = window.tintcade ??= (() => {
  const seen = {wizard: null, overview: null, items: []};
  SteamClient.Installs.RegisterForShowInstallWizard((wizard) => {
    seen.wizard = wizard;
  });
  SteamClient.Downloads.RegisterForDownloadOverview((overview) => {
    if ((overview.remote_client_id ?? '0') === '0') seen.overview = overview;
  });
  SteamClient.Downloads.RegisterForDownloadItems((_, clients) => {
    seen.items = clients
        .filter((client) => client.remote_client_id === '0')
        .flatMap((client) => client.item_data);
  });
  return seen;
})();
''';

  // Values of Steam's EInstallMgrState.
  static const _start = '''
$_watch
const config = 7, complete = 14, failed = 15, cancelled = 16;
const asks = [4, 6, 8, 11, 13];
watch.wizard = null;
SteamClient.Installs.OpenInstallWizard([args.appid], '0');
for (let i = 0; i < 100; i++) {
  await new Promise((done) => setTimeout(done, 150));
  const wizard = watch.wizard;
  if (!wizard?.rgApps?.some((app) => app.nAppID === args.appid)) continue;
  const answer = (result) => ({
    result,
    required: wizard.nDiskSpaceRequired,
    available: wizard.nDiskSpaceAvailable,
  });
  const state = wizard.eInstallState;
  if (state === config) {
    if (wizard.nDiskSpaceRequired >= wizard.nDiskSpaceAvailable) {
      await SteamClient.Installs.CancelInstall();
      return answer('space');
    }
    await SteamClient.Installs.ContinueInstall();
    return answer('started');
  }
  if (state === complete) return answer('started');
  if (state === failed || state === cancelled) return answer('failed');
  if (asks.includes(state)) return answer('window');
}
return {result: 'timeout'};
''';

  // The download is entry 2 of Steam's progress list.
  static const _progress = '''
$_watch
const item = watch.items.find((item) => item.appid === args.appid);
const overview = watch.overview;
const active = overview?.update_appid === args.appid;
const lists = active
    ? [overview.progress]
    : (item?.update_type_info ?? []).map((info) => info.progress);
const sum = (key) =>
    lists.reduce((total, list) => total + (list?.[2]?.[key] ?? 0), 0);
return {
  active,
  paused: Boolean(item?.paused || (active && overview.paused)),
  received: sum('bytes_in_progress'),
  total: sum('bytes_total'),
  speed: active ? overview.update_network_bytes_per_second : 0,
  seconds: active ? overview.overall_estimated_time_remaining_sec : 0,
  state: active ? overview.update_state : '',
  asks: [4, 6, 8, 11, 13].includes(watch.wizard?.eInstallState),
};
''';

  Future<SteamInstallStart> start(int appid) async {
    final answer = _asMap(await _run(_start, arguments: {'appid': appid}));
    return (
      result: '${answer['result']}',
      required: _asInt(answer['required']) ?? 0,
      available: _asInt(answer['available']) ?? 0,
    );
  }

  Future<SteamInstallProgress> progress(int appid) async {
    final answer = _asMap(await _run(_progress, arguments: {'appid': appid}));
    final speed = answer['speed'];
    return (
      active: answer['active'] == true,
      paused: answer['paused'] == true,
      received: _asInt(answer['received']) ?? 0,
      total: _asInt(answer['total']) ?? 0,
      bytesPerSecond: speed is num ? speed.toDouble() : 0.0,
      seconds: _asInt(answer['seconds']) ?? 0,
      state: '${answer['state'] ?? ''}',
      needsUser: answer['asks'] == true,
    );
  }

  Future<void> resume(int appid) => _run(
        "SteamClient.Downloads.ResumeAppUpdate(args.appid, '0');",
        arguments: {'appid': appid},
      );

  Future<void> pause(int appid) => _run(
        "SteamClient.Downloads.PauseAppUpdate(args.appid, '0');",
        arguments: {'appid': appid},
      );

  /// Takes the game off the disk again without asking.
  Future<void> cancel(int appid) => _run(
        "SteamClient.Installs.OpenUninstallWizard([args.appid], '0', true);",
        arguments: {'appid': appid},
      );
}
