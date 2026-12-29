import 'dart:async';
import 'dart:io' show Platform;
import 'dart:math' as math;
import 'dart:ui' show AppExitResponse;

import 'package:audioplayers/audioplayers.dart';
import 'package:material_ui/material_ui.dart';

import '../art_cache.dart';
import '../config.dart';
import '../epic.dart';
import '../game_library.dart';
import '../game_mode.dart';
import '../notifications.dart';
import '../pages.dart';
import '../platform.dart' show errorText, trimMemory;
import '../setup.dart';
import '../steam.dart';
import '../tokens.dart';
import 'brand.dart';
import 'brand_intro.dart';
import 'library_merge.dart';
import 'loading_screen.dart';
import 'mark_view.dart';
import 'shell.dart';
import 'sound_button.dart';
import 'welcome_intro.dart';

class _Detail {
  const _Detail({required this.id, required this.origin, required this.trigger});
  final int id;
  final String origin;
  final String trigger;
}

class AppScreen extends StatefulWidget {
  const AppScreen({super.key});

  @override
  State<AppScreen> createState() => _AppScreenState();
}

class _AppScreenState extends State<AppScreen> {
  Phase _phase = Phase.loading;
  String _page = 'Home';
  String? _previousPage;
  _Detail? _detail;
  Config? _config;
  List<Game> _games = [];
  bool _gamesLoaded = false;
  bool _installingGameMode = false;
  String _loadError = '';
  int _libraryVersion = 0;
  int _loadToken = 0;
  BrandPose? _brand;
  bool _brandFall = false;
  Size _size = const Size(1280, 720);
  double _coverScale = 1;
  double _shrinkScale = 1;
  Timer? _fadeTimer;
  Timer? _pageTimer;

  // Loads a whole media framework, so only once there is music to play.
  AudioPlayer? _player;
  StreamSubscription<PlayerState>? _playerSub;
  Future<void>? _sourceReady;
  bool _audioOk = true;
  bool _playing = false;
  bool _userPaused = false;
  bool _musicSyncing = false;
  late final AppLifecycleListener _lifecycle;
  Timer? _steamWatch;
  DateTime? _requestsAt;
  Timer? _idleTimer;
  Timer? _trimTimer;
  String? _steamStamp;
  bool _steamPromptOpen = false;
  bool _profileOpen = false;
  String? _lastSteamClientError;
  Future<void> _saving = Future.value();

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(
      onHide: _releaseMemory,
      // Another window, mostly the game, is in use.
      onInactive: () {
        _idleTimer?.cancel();
        _idleTimer = Timer(const Duration(seconds: 10), _releaseMemory);
      },
      onResume: () => _idleTimer?.cancel(),
      onExitRequested: () async {
        await Future.wait([
          _saving,
          steamClient.configure(enabled: false, source: steamSourceIntegrated),
        ]);
        return AppExitResponse.exit;
      },
    );
    steamClient.addListener(_checkSteamClient);
    _pinProgress();
    _loadConfig();
  }

  void _releaseMemory() {
    _idleTimer?.cancel();
    ArtCache.releaseMemory();
    _trimSoon();
  }

  /// Once Dart has let go of what was used until now.
  void _trimSoon() {
    _trimTimer?.cancel();
    _trimTimer = Timer(const Duration(seconds: 3), trimMemory);
  }

  AudioPlayer _audio() {
    final existing = _player;
    if (existing != null) return existing;
    final player = _player = AudioPlayer();
    _sourceReady = () async {
      try {
        await player.setReleaseMode(ReleaseMode.loop);
        await player.setSource(AssetSource('music/home.mp3'));
      } catch (_) {
        _audioOk = false;
      }
    }();
    _playerSub = player.onPlayerStateChanged.listen((state) {
      if (!mounted) return;
      final playing = state == PlayerState.playing;
      if (playing != _playing) setState(() => _playing = playing);
    });
    return player;
  }

  double get _volume =>
      ((_config?.volume ?? 100) / 100).clamp(0.0, 1.0).toDouble();

  Future<void> _startMusic() async {
    if (!_audioOk) return;
    try {
      final player = _audio();
      await _sourceReady;
      if (!_audioOk || _userPaused) return;
      await player.setVolume(_volume);
      await player.resume();
    } catch (_) {
      if (mounted) setState(() => _playing = false);
    }
  }

  Future<void> _syncMusic() async {
    final config = _config;
    if (config == null || _musicSyncing) return;
    _musicSyncing = true;
    try {
      try {
        await _player?.setVolume(_volume);
      } catch (_) {
        _audioOk = false;
      }
      if (!config.home.backgroundMusic) {
        _userPaused = false;
        try {
          await _player?.pause();
        } catch (_) {}
        return;
      }
      final loading = _phase == Phase.loading || _phase == Phase.loadingFade;
      if (!loading && !_userPaused && !_playing) {
        await _startMusic();
      }
    } finally {
      _musicSyncing = false;
    }
  }

  void _toggleMusic() {
    if (_playing) {
      _userPaused = true;
      _player?.pause().catchError((_) {});
    } else {
      _userPaused = false;
      _startMusic();
    }
  }

  Future<void> _loadConfig() async {
    Config loaded;
    try {
      loaded = await loadConfig();
    } catch (_) {
      loaded = Config.defaultConfig;
    }
    notifications.enabled = loaded.soundNotifications;
    if (!mounted) return;
    setState(() => _config = loaded);
    final ready = await GameMode.setup(() {
      _installingGameMode = true;
      _pinProgress();
    });
    if (!mounted) return;
    _installingGameMode = false;
    _pinProgress();
    if (!ready) {
      notifications.notify(
        title: 'GameMode unavailable',
        body: 'Games can still run. Install gamemode to enable it.',
        icon: 'error',
      );
    }
    _loadLibrary();
    _checkLoadingDone();
  }

  void _pinProgress() {
    final client = steamClient.value;
    final message = _installingGameMode
        ? 'Installing GameMode…'
        : client.message;
    final progress = client.progress;
    final settingUp = _phase == Phase.loading ||
        _phase == Phase.loadingFade ||
        _phase == Phase.setup;
    notifications.pinProgress(
      message ?? (settingUp ? 'Setting up Tintcade…' : null),
      progress,
    );
  }

  void _checkSteamClient() {
    _pinProgress();
    final error = steamClient.value.error;
    if (error == null) {
      _lastSteamClientError = null;
      return;
    }
    if (_phase != Phase.complete || error == _lastSteamClientError) return;
    _lastSteamClientError = error;
    notifications.notify(
      title: 'Steam client',
      body: error,
      icon: 'error',
    );
  }

  Future<void> _syncSteamClient(Config config) async {
    if (_phase != Phase.complete) return;
    await steamClient.configure(
      enabled: config.firstSetupCompleted && config.stores.contains('Steam'),
      source: config.startup.steamSource,
    );
  }

  /// Opens Steam in the background, once it is set up and someone has logged
  /// in to it.
  Future<void> _autoStartSteam() async {
    await _saving;
    final config = _config;
    if (!mounted ||
        !Platform.isLinux ||
        config == null ||
        !config.startup.steamAutoStart ||
        !config.stores.contains('Steam') ||
        steamClient.value.error != null) {
      return;
    }
    try {
      if (await steamAccount() == null) return;
      await startSteamSilently();
    } catch (error) {
      notifications.notify(
        title: 'Could not open Steam',
        body: errorText(error),
        icon: 'error',
      );
    }
  }

  Future<void> _prepareSteamClient() async {
    if (_phase != Phase.complete) return;
    var config = _config;
    if (config == null) return;
    _steamWatch ??= Timer.periodic(
      const Duration(seconds: 5),
      (_) => unawaited(_checkSteamFiles()),
    );
    if (!config.stores.contains('Steam')) {
      unawaited(_syncSteamClient(config));
      return;
    }
    if (!config.startup.steamPromptDone) {
      final existing = findExistingSteamRoot();
      var source = steamSourceIntegrated;
      if (existing != null) {
        final useExisting = await _askSteamSource(existing);
        if (!mounted || useExisting == null) return;
        source = useExisting ? steamSourceExisting : steamSourceIntegrated;
      }
      config = config.copyWith(
        startup: config.startup.copyWith(
          steamSource: source,
          steamPromptDone: true,
        ),
      );
      _changeConfig(config);
      unawaited(_askSteamLogin(config));
    } else if (config.startup.steamSource == steamSourceExisting &&
        findExistingSteamRoot() == null) {
      config = config.copyWith(
        startup: config.startup.copyWith(
          steamSource: steamSourceIntegrated,
          steamPromptDone: true,
        ),
      );
      _changeConfig(config);
    }
    await _syncSteamClient(config);
    await _autoStartSteam();
  }

  Future<bool?> _askSteamSource(String root) {
    if (_steamPromptOpen) return Future.value(null);
    _steamPromptOpen = true;
    return showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (context) => AlertDialog(
        elevation: 0,
        shadowColor: Colors.transparent,
        surfaceTintColor: Colors.transparent,
        backgroundColor: C.surfaceContainerHigh,
        title: const Text('Use your installed Steam?'),
        content: Text(
          'Tintcade found Steam at $root. Use your Steam instead of downloading Tintcade Steam into Apps?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Download Tintcade Steam'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Use installed Steam'),
          ),
        ],
      ),
    ).whenComplete(() => _steamPromptOpen = false);
  }

  Future<void> _askSteamLogin(Config config) async {
    await _saving;
    if (!mounted || await steamAccount() != null || !mounted) return;
    final open = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        elevation: 0,
        shadowColor: Colors.transparent,
        surfaceTintColor: Colors.transparent,
        backgroundColor: C.surfaceContainerHigh,
        title: const Text('Log in to Steam once'),
        content: const Text(
          'Steam opens so you can log in there. Tintcade then reads your games '
          'from it and never asks for your password.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Later'),
          ),
          FilledButton(
            autofocus: true,
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Open Steam'),
          ),
        ],
      ),
    );
    if (open != true) return;
    try {
      await steamClient.openWindow(
        source: config.startup.steamSource,
        login: true,
      );
    } catch (error) {
      notifications.notify(
        title: 'Could not open Steam',
        body: errorText(error),
        icon: 'error',
      );
    }
  }

  /// Tells about friend requests that came in since the last look.
  Future<void> _checkFriendRequests() async {
    final config = _config;
    final last = _requestsAt;
    final now = DateTime.now();
    if (config?.stores.contains('Steam') != true ||
        !notifications.enabled ||
        last != null && now.difference(last) < const Duration(minutes: 5)) {
      return;
    }
    _requestsAt = now;
    try {
      final people = await steamPeople();
      if (people == null) return;
      final fresh = await newSteamRequests(people);
      if (!mounted || fresh.isEmpty) return;
      notifications.notify(
        title: fresh.length == 1
            ? 'Friend request'
            : '${fresh.length} friend requests',
        body: fresh.length == 1
            ? '${fresh.single.name} wants to be your friend on Steam.'
            : 'Open Friends to see who wants to be your friend on Steam.',
        icon: 'person_add',
      );
    } catch (_) {
      // Looked at again later.
    }
  }

  /// Logging in, switching accounts and buying games all happen in Steam, so
  /// its files tell when the library is out of date.
  Future<void> _checkSteamFiles() async {
    unawaited(_checkFriendRequests());
    if (_config?.startup.steamWebHelperOff == true) {
      unawaited(keepSteamBrowserOff());
    }
    if (_config?.stores.contains('Steam') != true) return;
    final String stamp;
    try {
      stamp = await steamFilesStamp();
    } catch (_) {
      return;
    }
    final before = _steamStamp;
    _steamStamp = stamp;
    if (mounted && before != null && before != stamp) _reloadLibrary();
  }

  void _preloadArt(List<Game> games, int token) {
    ArtCache.preloadAll(artUrls(games)).then((_) {
      if (!mounted || token != _loadToken) return;
      setState(() => _gamesLoaded = true);
      _checkLoadingDone();
    });
  }

  Future<void> _loadLibrary() async {
    final token = ++_loadToken;
    if (mounted) {
      setState(() {
        _loadError = '';
      });
    }
    try {
      final config = _config;
      final epic = config?.stores.contains('Epic') == true
          ? await loadEpicLibrary() : <EpicEntry>[];
      final steamArtForEpic = config?.library.steamArtForEpic ?? true;
      final ignoreTintcadeSystem =
          config?.library.ignoreTintcadeSystem ?? false;
      final ownedSteamGames = config?.stores.contains('Steam') ?? false;
      final result = await loadGames(
        epic: epic,
        useSteamArtForEpic: steamArtForEpic,
        ignoreTintcadeSystem: ignoreTintcadeSystem,
        ownedSteamGames: ownedSteamGames,
      );
      if (!mounted || token != _loadToken) return;
      setState(() {
        _games = result.games;
      });
      if (result.steamError.isNotEmpty) {
        notifications.notify(
          title: 'Steam',
          body: result.steamError,
          icon: 'error',
        );
      }
      _preloadArt(result.games, token);
      unawaited(_resolveEpicSteamMatches(epic, token));
      refreshSteamGames(
        epic: epic,
        useSteamArtForEpic: steamArtForEpic,
        ignoreTintcadeSystem: ignoreTintcadeSystem,
        ownedSteamGames: ownedSteamGames,
      ).then((fresh) {
        if (!mounted || token != _loadToken || fresh == null) return;
        setState(() {
          _games = mergeFresh(_games, fresh.games);
        });
        ArtCache.preloadAll(artUrls(fresh.games));
      }).catchError((Object error) {
        if (!mounted || token != _loadToken || result.steamCount > 0) return;
        notifications.notify(
          title: 'Steam',
          body: errorText(error),
          icon: 'error',
        );
      });
    } catch (error) {
      if (!mounted || token != _loadToken) return;
      final message = errorText(error);
      setState(() {
        _loadError = message;
        _gamesLoaded = true;
      });
      notifications.notify(
        title: 'Library',
        body: message,
        icon: 'error',
      );
      _checkLoadingDone();
    }
  }

  Future<void> _resolveEpicSteamMatches(List<EpicEntry> epic, int token) async {
    if (_config?.library.steamArtForEpic != true) return;
    final queue = [
      for (final entry in epic)
        if (_games.any((game) =>
            game.epic?.app == entry.app &&
            game.store == 'Epic' &&
            game.steamAppId == null))
          entry,
    ];
    if (queue.isEmpty) return;
    Future<void> worker() async {
      while (true) {
        if (!mounted || token != _loadToken || queue.isEmpty) return;
        if (_config?.library.steamArtForEpic != true) return;
        final entry = queue.removeAt(0);
        final appid = await matchSteamStoreTitle(entry.title);
        if (appid == null || !mounted || token != _loadToken) continue;
        List<Game>? updated;
        setState(() {
          updated = [
            for (final game in _games)
              if (game.epic?.app == entry.app &&
                  game.store == 'Epic' &&
                  game.steamAppId == null)
                game.copyWith(
                  steamAppId: appid,
                  art: steamStoreArt(
                    appid,
                    logo: game.epic?.logo,
                    icon: game.art.icon,
                  ),
                )
              else
                game,
          ];
          _games = updated!;
        });
        ArtCache.preloadAll(artUrls([
          for (final game in updated!)
            if (game.epic?.app == entry.app) game,
        ]));
      }
    }

    await Future.wait([for (var i = 0; i < 4; i++) worker()]);
  }

  void _checkLoadingDone() {
    if (_phase == Phase.loading && _config != null && _gamesLoaded) {
      _setPhase(Phase.loadingFade);
    }
  }

  void _setPhase(Phase next) {
    if (!mounted) return;
    setState(() => _phase = next);
    _pinProgress();
    if (next == Phase.complete) unawaited(_prepareSteamClient());
    if (next == Phase.loadingFade) {
      _fadeTimer?.cancel();
      _fadeTimer = Timer(const Duration(milliseconds: 420), _afterLoadingFade);
    }
  }

  void _afterLoadingFade() {
    if (!mounted || _phase != Phase.loadingFade) return;
    if (_config?.firstSetupCompleted == true) {
      setState(() {
        _brand = brandPoseFor(_size);
        _brandFall = true;
        _phase = Phase.branding;
      });
      _pinProgress();
    } else {
      _setPhase(Phase.welcome);
    }
  }

  void _start() {
    if (_phase != Phase.welcome) return;
    final markHeight = markHeightFor(_size.height);
    final dropWidth = markHeight * 0.75;
    final scale = 6 * math.sqrt(_size.width * _size.width +
            _size.height * _size.height) /
        dropWidth;
    _coverScale = scale;
    _shrinkScale = scale * 0.24;
    _setPhase(Phase.expanding);
  }

  void _onMarkPhaseEnd(String name) {
    switch (name) {
      case 'cover':
        _setPhase(Phase.dimming);
      case 'soften-fill':
        _setPhase(Phase.setup);
      case 'restore-fill':
        _setPhase(Phase.shrinking);
      case 'uncover':
        _startBranding();
    }
  }

  void _startBranding() {
    if (!mounted) return;
    setState(() {
      _brand = brandPoseFor(_size);
      _brandFall = false;
      _phase = Phase.branding;
    });
    _pinProgress();
  }

  void _switchPage(String next) {
    if (next == _page) return;
    _trimSoon();
    final reduced = MediaQuery.of(context).disableAnimations;
    setState(() {
      _previousPage = reduced ? null : _page;
      _page = next;
    });
    _pageTimer?.cancel();
    if (_previousPage != null) {
      _pageTimer = Timer(const Duration(milliseconds: 360), () {
        if (mounted && _previousPage != null) {
          setState(() => _previousPage = null);
        }
      });
    }
  }

  void _openGame(int id, String trigger) {
    setState(() {
      _detail = _Detail(id: id, origin: _page, trigger: trigger);
    });
    _switchPage('Library');
  }

  void _back() {
    final detail = _detail;
    if (detail == null) return;
    setState(() => _detail = null);
    _switchPage(detail.origin);
  }

  void _changeConfig(Config next) {
    final epicChanged = _config?.stores.contains('Epic') != next.stores.contains('Epic');
    final steamChanged =
        _config?.stores.contains('Steam') != next.stores.contains('Steam');
    final steamArtChanged =
        _config?.library.steamArtForEpic != next.library.steamArtForEpic;
    final ignoreTintcadeChanged = _config?.library.ignoreTintcadeSystem !=
        next.library.ignoreTintcadeSystem;
    final webHelperChanged = _config != null &&
        _config!.startup.steamWebHelperOff != next.startup.steamWebHelperOff;
    final steamAutoStarted = _config?.startup.steamAutoStart == false &&
        next.startup.steamAutoStart;
    notifications.enabled = next.soundNotifications;
    unawaited(_syncSteamClient(next));
    setState(() => _config = next);
    if (epicChanged || steamChanged || steamArtChanged || ignoreTintcadeChanged) {
      _reloadLibrary();
    }
    _saving = _saving.then((_) async {
      try {
        await saveConfig(next);
      } catch (error) {
        notifications.notify(
          title: 'Could not save settings',
          body: errorText(error),
          icon: 'error',
        );
        return;
      }
      if (webHelperChanged) unawaited(_restartSteam(next));
      if (steamAutoStarted) unawaited(_autoStartSteam());
    });
  }

  /// Steam only keeps running without its web helper, or with it, for good
  /// when it was started that way.
  Future<void> _restartSteam(Config config) async {
    try {
      await steamClient.restart(
        source: config.startup.steamSource,
        onWaiting: () async {
          notifications.notify(
            title: 'Steam restarts after your game',
            body: 'The Steam Web Helper setting is fully applied then.',
          );
          await setSteamWebHelperRunning(!config.startup.steamWebHelperOff);
        },
      );
    } catch (error) {
      notifications.notify(
        title: 'Could not restart Steam',
        body: errorText(error),
        icon: 'error',
      );
    }
  }

  void _reloadLibrary() {
    setState(() => _libraryVersion += 1);
    _loadLibrary();
  }

  @override
  void dispose() {
    steamClient.removeListener(_checkSteamClient);
    notifications.pinProgress(null);
    _lifecycle.dispose();
    unawaited(steamClient.configure(
      enabled: false,
      source: steamSourceIntegrated,
    ));
    _steamWatch?.cancel();
    _idleTimer?.cancel();
    _trimTimer?.cancel();
    _fadeTimer?.cancel();
    _pageTimer?.cancel();
    _playerSub?.cancel();
    _player?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _syncMusic();
    });
    final reduced = MediaQuery.of(context).disableAnimations;
    return LayoutBuilder(
      builder: (context, constraints) {
        _size = Size(constraints.maxWidth, constraints.maxHeight);
        final markHeight = markHeightFor(_size.height);
        final markWidth = markHeight * 0.75;
        final activeIndex = pageLabels.indexOf(_page);

        final children = <Widget>[];

        if (_phase == Phase.welcome) {
          children.add(Positioned.fill(
            key: const ValueKey('intro'),
            child: WelcomeIntro(
              screenWidth: _size.width,
              screenHeight: _size.height,
              markHeight: markHeight,
              onStart: _start,
            ),
          ));
        }

        final markVisible = _phase == Phase.welcome ||
            _phase == Phase.expanding ||
            _phase == Phase.dimming ||
            _phase == Phase.setup ||
            _phase == Phase.restoring ||
            _phase == Phase.shrinking;
        if (markVisible) {
          children.add(Positioned(
            key: const ValueKey('mark'),
            left: (_size.width - markWidth) / 2,
            top: (_size.height - markHeight) / 2,
            width: markWidth,
            height: markHeight,
            child: MarkView(
              phase: _phase,
              coverScale: _coverScale,
              shrinkScale: _shrinkScale,
              screenHeight: _size.height,
              reducedMotion: reduced,
              onPhaseEnd: _onMarkPhaseEnd,
            ),
          ));
        }

        if (_phase == Phase.setup && _config != null) {
          children.add(Positioned.fill(
            key: const ValueKey('setup'),
            top: (720.0 - _size.height).clamp(0.0, 52.0),
            child: Setup(
              config: _config!,
              onChange: (next) {
                setState(() => _config = next);
                          },
              onFinish: () {
                _reloadLibrary();
                _setPhase(Phase.restoring);
              },
            ),
          ));
        }

        if (_phase == Phase.loading || _phase == Phase.loadingFade) {
          children.add(Positioned.fill(
            key: const ValueKey('loading'),
            child: LoadingScreen(
              fading: _phase == Phase.loadingFade,
              reducedMotion: reduced,
            ),
          ));
        }

        if (_phase == Phase.branding && _brand != null) {
          children.add(Positioned.fill(
            key: const ValueKey('brand'),
            child: BrandIntro(
              pose: _brand!,
              falling: _brandFall,
              screenHeight: _size.height,
              reducedMotion: reduced,
              onComplete: () => _setPhase(Phase.complete),
            ),
          ));
        }

        if (_phase == Phase.complete && _config != null) {
          children.add(Positioned.fill(
            key: const ValueKey('shell'),
            child: Shell(
              config: _config!,
              games: _config!.library.allSteamAccounts
                  ? _games
                  : _games.where((game) => !game.elsewhere).toList(),
              otherAccounts: _games.any((game) => game.elsewhere),
              activeIndex: activeIndex,
              previousPage: _previousPage,
              detailId: _detail?.id,
              detailOrigin: _detail?.origin,
              detailTrigger: _detail?.trigger,
              onOpenGame: _openGame,
              onBack: _back,
              onChange: _changeConfig,
              onNavigate: _switchPage,
              onSelectDock: (label) {
                setState(() => _detail = null);
                _switchPage(label);
              },
              updateGames: (update) {
                setState(() => _games = update(_games));
              },
              loaded: _gamesLoaded,
              loadError: _loadError,
              libraryVersion: _libraryVersion,
              onReloadLibrary: _reloadLibrary,
              onProfileOpenChanged: (open) {
                if (!mounted || _profileOpen == open) return;
                setState(() => _profileOpen = open);
              },
            ),
          ));
        }

        final hideSound = _phase == Phase.loading ||
            _phase == Phase.loadingFade ||
            _phase == Phase.expanding ||
            _phase == Phase.dimming ||
            _phase == Phase.restoring ||
            _phase == Phase.shrinking ||
            _phase == Phase.branding;
        if (!hideSound && !_profileOpen) {
          children.add(Positioned(
            key: const ValueKey('sound'),
            right: 24,
            bottom: 24,
            child: SoundButton(playing: _playing, onTap: _toggleMusic),
          ));
        }

        final inShell = _phase == Phase.complete;
        children.add(Positioned(
          key: const ValueKey('notifications'),
          top: inShell ? 100 : 16,
          right: inShell && _size.width >= 520 ? L.margin : 16,
          width: math.min(340.0, math.max(0.0, _size.width - 32)),
          child: NotificationToasts(
            enabled: inShell && _config!.soundNotifications,
            soundEnabled: _config?.soundUiSounds ?? false,
            volume: (_config?.volume ?? 0) / 100,
          ),
        ));

        return SizedBox.expand(
          child: ColoredBox(
            color: C.surface,
            child: Stack(children: children),
          ),
        );
      },
    );
  }
}

