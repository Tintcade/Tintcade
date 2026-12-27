import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' show lerpDouble;

import 'package:audioplayers/audioplayers.dart';
import 'package:material_ui/material_ui.dart';

import 'art_cache.dart';
import 'config.dart';
import 'game_library.dart';
import 'epic.dart';
import 'logo.dart';
import 'notifications.dart';
import 'pages.dart';
import 'platform.dart' show errorText;
import 'setup.dart';
import 'steam.dart';
import 'tokens.dart';
import 'widgets.dart';

enum Phase {
  loading,
  loadingFade,
  welcome,
  expanding,
  dimming,
  setup,
  restoring,
  shrinking,
  branding,
  complete,
}

class BrandPose {
  const BrandPose({
    required this.left,
    required this.top,
    required this.size,
    required this.iconWidth,
    required this.gap,
    required this.font,
    required this.dx,
    required this.dy,
    required this.scale,
  });

  final double left;
  final double top;
  final double size;
  final double iconWidth;
  final double gap;
  final double font;
  final double dx;
  final double dy;
  final double scale;
}

class _Detail {
  const _Detail({required this.id, required this.origin, required this.trigger});
  final int id;
  final String origin;
  final String trigger;
}

double markHeightFor(double height) => clampNum(0.2 * height, 72, 156);

BrandPose brandPoseFor(Size size) {
  final h = markHeightFor(size.height);
  final iconWidth = h * 0.75;
  final gap = h * 10 / 28;
  final left = (size.width - iconWidth) / 2;
  final top = (size.height - h) / 2;
  return BrandPose(
    left: left,
    top: top,
    size: h,
    iconWidth: iconWidth,
    gap: gap,
    font: h * 18 / 28,
    dx: 76 - left,
    dy: 46 - top,
    scale: 28 / h,
  );
}

List<String> _collectArt(
  List<Game> games,
  List<String?> Function(GameArt art) pick,
) {
  final urls = <String>[];
  for (final game in games) {
    for (final url in pick(game.art)) {
      if (url != null && url.isNotEmpty && !url.startsWith('data:')) {
        urls.add(url);
      }
    }
  }
  return urls;
}

List<String> _artUrls(List<Game> games) => _collectArt(
      games,
      (art) => [art.wide, art.cover, art.icon],
    );


List<Game> _mergeFresh(List<Game> old, List<Game> fresh) {
  final byId = {for (final game in old) game.id: game};
  return [
    for (final game in fresh)
      if (byId[game.id] == null)
        game
      else
        game.copyWith(
          name: byId[game.id]!.name,
          favorite: byId[game.id]!.favorite,
          steamAppId: byId[game.id]!.steamAppId,
          installPath: byId[game.id]!.installPath,
          installed: byId[game.id]!.installed || game.installed,
          description: byId[game.id]!.description,
          genres: byId[game.id]!.genres,
          achievements: byId[game.id]!.achievements,
          achievementTotal: byId[game.id]!.achievementTotal,
          achievementSets: byId[game.id]!.achievementSets,
          achievementPriority: byId[game.id]!.achievementPriority,
          art: mergeArt(byId[game.id]!.art, game.art),
        ),
  ];
}

class TintcadeApp extends StatelessWidget {
  const TintcadeApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Tintcade',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        brightness: Brightness.dark,
        useMaterial3: true,
        fontFamily: 'Google Sans',
        scaffoldBackgroundColor: C.surface,
        splashFactory: NoSplash.splashFactory,
        highlightColor: Colors.transparent,
        hoverColor: Colors.transparent,
        colorScheme: const ColorScheme.dark(
          primary: C.primary,
          onPrimary: C.onPrimary,
          primaryContainer: C.primaryContainer,
          onPrimaryContainer: C.onPrimaryContainer,
          secondary: C.secondary,
          onSecondary: C.onSecondary,
          secondaryContainer: C.secondaryContainer,
          onSecondaryContainer: C.onSecondaryContainer,
          tertiary: C.tertiary,
          onTertiary: C.onTertiary,
          tertiaryContainer: C.tertiaryContainer,
          onTertiaryContainer: C.onTertiaryContainer,
          error: C.error,
          onError: C.onError,
          surface: C.surface,
          onSurface: C.onSurface,
          onSurfaceVariant: C.onSurfaceVariant,
          outline: C.outline,
          outlineVariant: C.outlineVariant,
        ),
        textSelectionTheme: TextSelectionThemeData(
          cursorColor: C.primary,
          selectionColor: C.primary.withValues(alpha: 0.35),
          selectionHandleColor: C.primary,
        ),
      ),
      builder: (context, child) {
        return MediaQuery(
          data: MediaQuery.of(context).copyWith(
            textScaler: TextScaler.noScaling,
          ),
          child: Material(
            color: C.surface,
            child: child ?? const SizedBox.shrink(),
          ),
        );
      },
      home: const AppScreen(),
    );
  }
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
  String _steamError = '';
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

  final AudioPlayer _player = AudioPlayer();
  StreamSubscription<PlayerState>? _playerSub;
  Future<void>? _sourceReady;
  bool _audioOk = true;
  bool _playing = false;
  bool _userPaused = false;
  bool _musicSyncing = false;

  @override
  void initState() {
    super.initState();
    _initAudio();
    _loadConfig();
  }

  void _initAudio() {
    _sourceReady = () async {
      try {
        await _player.setReleaseMode(ReleaseMode.loop);
        await _player.setSource(AssetSource('music/home.mp3'));
      } catch (_) {
        _audioOk = false;
      }
    }();
    _playerSub = _player.onPlayerStateChanged.listen((state) {
      if (!mounted) return;
      final playing = state == PlayerState.playing;
      if (playing != _playing) setState(() => _playing = playing);
    });
  }

  Future<void> _startMusic() async {
    if (!_audioOk) return;
    try {
      await _sourceReady;
      if (!_audioOk || _userPaused) return;
      await _player.resume();
    } catch (_) {
      if (mounted) setState(() => _playing = false);
    }
  }

  Future<void> _syncMusic() async {
    final config = _config;
    if (config == null || _musicSyncing) return;
    _musicSyncing = true;
    try {
      final vol = (config.volume / 100).clamp(0.0, 1.0);
      try {
        await _player.setVolume(vol);
      } catch (_) {
        _audioOk = false;
      }
      if (!config.home.backgroundMusic) {
        _userPaused = false;
        try {
          await _player.pause();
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
      _player.pause().catchError((_) {});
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
    _loadLibrary();
    _checkLoadingDone();
  }

  void _preloadArt(List<Game> games, int token) {
    ArtCache.preloadAll(_artUrls(games)).then((_) {
      if (!mounted || token != _loadToken) return;
      setState(() => _gamesLoaded = true);
      _checkLoadingDone();
    });
  }

  Future<void> _loadLibrary() async {
    final token = ++_loadToken;
    if (mounted) {
      setState(() {
        _steamError = '';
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
      final result = await loadGames(
        epic: epic,
        useSteamArtForEpic: steamArtForEpic,
        ignoreTintcadeSystem: ignoreTintcadeSystem,
      );
      if (!mounted || token != _loadToken) return;
      setState(() {
        _games = result.games;
        _steamError = result.steamError;
      });
      _preloadArt(result.games, token);
      unawaited(_resolveEpicSteamMatches(epic, token));
      refreshSteamGames(
        epic: epic,
        useSteamArtForEpic: steamArtForEpic,
        ignoreTintcadeSystem: ignoreTintcadeSystem,
      ).then((fresh) {
        if (!mounted || token != _loadToken || fresh == null) return;
        setState(() {
          _games = _mergeFresh(_games, fresh.games);
          _steamError = '';
        });
        ArtCache.preloadAll(_artUrls(fresh.games));
      }).catchError((Object error) {
        if (!mounted || token != _loadToken || result.steamCount > 0) return;
        setState(() => _steamError = errorText(error));
      });
    } catch (error) {
      if (!mounted || token != _loadToken) return;
      setState(() {
        _loadError = errorText(error);
        _gamesLoaded = true;
      });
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
        ArtCache.preloadAll(_artUrls([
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
  }

  void _switchPage(String next) {
    if (next == _page) return;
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
    final steamArtChanged =
        _config?.library.steamArtForEpic != next.library.steamArtForEpic;
    final ignoreTintcadeChanged = _config?.library.ignoreTintcadeSystem !=
        next.library.ignoreTintcadeSystem;
    notifications.enabled = next.soundNotifications;
    setState(() => _config = next);
    if (epicChanged || steamArtChanged || ignoreTintcadeChanged) {
      _reloadLibrary();
    }
    unawaited(saveConfig(next).catchError((_) => next));
  }

  void _reloadLibrary() {
    setState(() => _libraryVersion += 1);
    _loadLibrary();
  }

  @override
  void dispose() {
    _fadeTimer?.cancel();
    _pageTimer?.cancel();
    _playerSub?.cancel();
    _player.dispose();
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
            child: _WelcomeIntro(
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
            child: Setup(
              config: _config!,
              onChange: (next) => setState(() => _config = next),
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
            child: _Shell(
              config: _config!,
              games: _games,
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
              steamError: _steamError,
              libraryVersion: _libraryVersion,
              onReloadLibrary: _reloadLibrary,
            ),
          ));
        }

        if (_phase == Phase.complete && _config != null) {
          children.add(Positioned(
            key: const ValueKey('toasts'),
            top: 100,
            right: L.margin,
            child: NotificationToasts(
              enabled: _config!.soundNotifications,
              soundEnabled: _config!.soundUiSounds,
              volume: _config!.volume / 100,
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
        if (!hideSound) {
          children.add(Positioned(
            key: const ValueKey('sound'),
            right: 24,
            bottom: 24,
            child: _SoundButton(playing: _playing, onTap: _toggleMusic),
          ));
        }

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

class _WelcomeIntro extends StatelessWidget {
  const _WelcomeIntro({
    required this.screenWidth,
    required this.screenHeight,
    required this.markHeight,
    required this.onStart,
  });

  final double screenWidth;
  final double screenHeight;
  final double markHeight;
  final VoidCallback onStart;

  @override
  Widget build(BuildContext context) {
    final top = screenHeight * 0.5 +
        markHeight / 2 +
        clampNum(screenHeight * 0.04, 16, 32);
    final titleSize = clampNum(screenWidth * 0.04, 26, 40);
    final buttonGap = clampNum(screenHeight * 0.03, 12, 24);
    return Stack(
      children: [
        Positioned(
          left: 16,
          right: 16,
          top: top,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Text(
                'Welcome to Tintcade',
                textAlign: TextAlign.center,
                style: gs(titleSize,
                    weight: 450,
                    letterSpacingEm: -0.035,
                    lineHeight: 1.15,
                    color: C.onSurface),
              ),
              SizedBox(height: buttonGap),
              MDButton(
                label: 'Get Started',
                kind: MDButtonKind.filled,
                icon: 'arrow_forward',
                trailing: true,
                height: 48,
                textSize: 15,
                iconSize: 22,
                leadingSpace: 24,
                trailingSpace: 24,
                withTrailingIconTrailingSpace: 18,
                onTap: onStart,
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class MarkView extends StatefulWidget {
  const MarkView({
    super.key,
    required this.phase,
    required this.coverScale,
    required this.shrinkScale,
    required this.screenHeight,
    required this.reducedMotion,
    required this.onPhaseEnd,
  });

  final Phase phase;
  final double coverScale;
  final double shrinkScale;
  final double screenHeight;
  final bool reducedMotion;
  final ValueChanged<String> onPhaseEnd;

  @override
  State<MarkView> createState() => _MarkViewState();
}

class _MarkViewState extends State<MarkView> with TickerProviderStateMixin {
  late final AnimationController _land = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 900),
  );
  late final AnimationController _reveal = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 280),
  );
  late final AnimationController _playFade = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 240),
    value: 1,
  );
  late final AnimationController _drop = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1),
  );
  Timer? _revealTimer;
  Phase _dropPhase = Phase.welcome;
  bool _reported = false;

  @override
  void initState() {
    super.initState();
    _drop.addStatusListener(_onDropStatus);
    if (!widget.reducedMotion) {
      _land.forward();
      _revealTimer = Timer(const Duration(milliseconds: 900), () {
        if (mounted) _reveal.forward();
      });
    } else {
      _land.value = 1;
      _reveal.value = 1;
    }
    _configureDrop(widget.phase);
  }

  @override
  void didUpdateWidget(covariant MarkView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.phase != widget.phase) {
      _configureDrop(widget.phase);
      final suppress = widget.phase == Phase.expanding ||
          widget.phase == Phase.dimming ||
          widget.phase == Phase.setup;
      final target = suppress ? 0.0 : 1.0;
      if (widget.reducedMotion) {
        _playFade.value = target;
      } else if (_playFade.value != target) {
        _playFade.animateTo(
          target,
          duration: widget.phase == Phase.restoring
              ? const Duration(milliseconds: 650)
              : const Duration(milliseconds: 240),
          curve: M.easeOut,
        );
      }
    }
  }

  void _configureDrop(Phase phase) {
    _dropPhase = phase;
    _reported = false;
    _drop.stop();
    Duration? duration;
    switch (phase) {
      case Phase.expanding:
        duration = const Duration(milliseconds: 850);
      case Phase.dimming:
        duration = const Duration(milliseconds: 1000);
      case Phase.restoring:
        duration = const Duration(milliseconds: 700);
      case Phase.shrinking:
        duration = const Duration(milliseconds: 800);
      default:
        duration = null;
    }
    if (duration == null) {
      _drop.value = 0;
      return;
    }
    if (widget.reducedMotion) duration = const Duration(milliseconds: 1);
    _drop.duration = duration;
    _drop.forward(from: 0);
  }

  void _onDropStatus(AnimationStatus status) {
    if (status != AnimationStatus.completed || _reported) return;
    final name = switch (_dropPhase) {
      Phase.expanding => 'cover',
      Phase.dimming => 'soften-fill',
      Phase.restoring => 'restore-fill',
      Phase.shrinking => 'uncover',
      _ => '',
    };
    if (name.isEmpty) return;
    _reported = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) widget.onPhaseEnd(name);
    });
  }

  @override
  void dispose() {
    _revealTimer?.cancel();
    _land.dispose();
    _reveal.dispose();
    _playFade.dispose();
    _drop.dispose();
    super.dispose();
  }

  (double, double, double) _landAt(double t, double markSize) {
    if (t <= 0.72) {
      final k = M.land.transform((t / 0.72).clamp(0.0, 1.0));
      return (
        lerpDouble(-0.85 * widget.screenHeight, 0.03 * markSize, k)!,
        lerpDouble(0.84, 1.06, k)!,
        lerpDouble(1.14, 0.94, k)!,
      );
    }
    if (t <= 0.88) {
      final k = M.easeOut.transform(((t - 0.72) / 0.16).clamp(0.0, 1.0));
      return (
        lerpDouble(0.03 * markSize, -0.01 * markSize, k)!,
        lerpDouble(1.06, 0.99, k)!,
        lerpDouble(0.94, 1.01, k)!,
      );
    }
    final k = Curves.ease.transform(((t - 0.88) / 0.12).clamp(0.0, 1.0));
    return (
      lerpDouble(-0.01 * markSize, 0, k)!,
      lerpDouble(0.99, 1, k)!,
      lerpDouble(1.01, 1, k)!,
    );
  }

  double _uncoverScale(double v) {
    if (v <= 0.1) {
      return lerpDouble(
          widget.coverScale, widget.shrinkScale, (v / 0.1).clamp(0.0, 1.0))!;
    }
    final k = M.emphasized.transform(((v - 0.1) / 0.9).clamp(0.0, 1.0));
    return lerpDouble(widget.shrinkScale, 1, k)!;
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final markWidth = constraints.maxWidth;
        final markSize = constraints.maxHeight;
        return AnimatedBuilder(
          animation: Listenable.merge([_land, _reveal, _playFade, _drop]),
          builder: (context, _) {
            final (ty, sx, sy) = _landAt(
              widget.reducedMotion ? 1.0 : _land.value,
              markSize,
            );
            final v = _drop.value;
            double dropScale = 1;
            double dropOpacity = 1;
            switch (_dropPhase) {
              case Phase.expanding:
                dropScale = lerpDouble(
                    1, widget.coverScale, M.cover.transform(v))!;
              case Phase.dimming:
                dropScale = widget.coverScale;
                dropOpacity = lerpDouble(1, L.setupFillOpacity,
                    M.easeInOut.transform(v))!;
              case Phase.setup:
                dropScale = widget.coverScale;
                dropOpacity = L.setupFillOpacity;
              case Phase.restoring:
                dropScale = widget.coverScale;
                dropOpacity = lerpDouble(L.setupFillOpacity, 1,
                    M.easeInOut.transform(v))!;
              case Phase.shrinking:
                dropScale = _uncoverScale(v);
                dropOpacity = 1;
              default:
                dropScale = 1;
                dropOpacity = 1;
            }
            final revealValue = widget.reducedMotion
                ? 1.0
                : M.easeOut.transform(_reveal.value);
            final playOpacity =
                (revealValue * _playFade.value).clamp(0.0, 1.0);
            final landing = widget.reducedMotion && _land.value == 1
                ? (ty == 0 && sx == 1 && sy == 1)
                : false;

            Widget drop = Transform.scale(
              scale: dropScale,
              alignment: const Alignment(0, 0.26),
              child: Opacity(
                opacity: dropOpacity.clamp(0.0, 1.0),
                child: LogoMark(
                  width: markWidth,
                  height: markSize,
                  droplet: true,
                  play: false,
                ),
              ),
            );
            if (!landing) {
              drop = Transform.translate(
                offset: Offset(0, ty),
                child: Transform.scale(
                  scaleX: sx,
                  scaleY: sy,
                  child: drop,
                ),
              );
            }
            return Stack(
              clipBehavior: Clip.none,
              children: [
                drop,
                Positioned.fill(
                  child: Opacity(
                    opacity: playOpacity,
                    child: LogoMark(
                      width: markWidth,
                      height: markSize,
                      droplet: false,
                      play: true,
                    ),
                  ),
                ),
              ],
            );
          },
        );
      },
    );
  }
}

class LoadingScreen extends StatefulWidget {
  const LoadingScreen({
    super.key,
    required this.fading,
    required this.reducedMotion,
  });

  final bool fading;
  final bool reducedMotion;

  @override
  State<LoadingScreen> createState() => _LoadingScreenState();
}

class _LoadingScreenState extends State<LoadingScreen>
    with SingleTickerProviderStateMixin {
  late final AnimationController _spin = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 900),
  );

  @override
  void initState() {
    super.initState();
    if (!widget.reducedMotion) _spin.repeat();
  }

  @override
  void dispose() {
    _spin.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedOpacity(
      opacity: widget.fading ? 0 : 1,
      duration: widget.reducedMotion
          ? Duration.zero
          : const Duration(milliseconds: 400),
      curve: M.emphasized,
      child: ColoredBox(
        color: C.surface,
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox(
                height: 72,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const LogoMark(width: 54, height: 72),
                    const SizedBox(width: 18),
                    Text(
                      'Tintcade',
                      style: gs(46,
                          weight: 700,
                          lineHeight: 72 / 46,
                          color: C.onSurface),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 40),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  RotationTransition(
                    turns: widget.reducedMotion
                        ? const AlwaysStoppedAnimation(0)
                        : _spin,
                    child: const _Spinner(),
                  ),
                  const SizedBox(width: 12),
                  Text(
                    'Loading games…',
                    style: gs(15, color: C.onSurfaceVariant),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Spinner extends StatelessWidget {
  const _Spinner();

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      size: const Size(20, 20),
      painter: _SpinnerPainter(),
    );
  }
}

class _SpinnerPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    const center = Offset(10, 10);
    const radius = 8.5;
    final track = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3
      ..color = C.outlineVariant;
    canvas.drawCircle(center, radius, track);
    final top = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3
      ..color = C.primary;
    canvas.drawArc(
      Rect.fromCircle(center: center, radius: radius),
      -135 * math.pi / 180,
      90 * math.pi / 180,
      false,
      top,
    );
  }

  @override
  bool shouldRepaint(covariant _SpinnerPainter oldDelegate) => false;
}

class BrandIntro extends StatefulWidget {
  const BrandIntro({
    super.key,
    required this.pose,
    required this.falling,
    required this.screenHeight,
    required this.reducedMotion,
    required this.onComplete,
  });

  final BrandPose pose;
  final bool falling;
  final double screenHeight;
  final bool reducedMotion;
  final VoidCallback onComplete;

  @override
  State<BrandIntro> createState() => _BrandIntroState();
}

class _BrandIntroState extends State<BrandIntro> with TickerProviderStateMixin {
  late final AnimationController _land = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 900),
  );
  late final AnimationController _word = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 850),
  );
  late final AnimationController _move = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1250),
  );
  final List<Timer> _timers = [];
  bool _completed = false;

  @override
  void initState() {
    super.initState();
    _move.addStatusListener((status) {
      if (status == AnimationStatus.completed && !_completed) {
        _completed = true;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) widget.onComplete();
        });
      }
    });
    if (widget.reducedMotion) {
      _word.duration = const Duration(milliseconds: 1);
      _move.duration = const Duration(milliseconds: 1);
      _word.forward();
      _move.forward();
      return;
    }
    if (widget.falling) {
      _land.forward();
      _timers.add(Timer(const Duration(milliseconds: 900), () {
        if (mounted) _word.forward();
      }));
      _timers.add(Timer(const Duration(milliseconds: 1700), () {
        if (mounted) _move.forward();
      }));
    } else {
      _word.forward();
      _timers.add(Timer(const Duration(milliseconds: 800), () {
        if (mounted) _move.forward();
      }));
    }
  }

  @override
  void dispose() {
    for (final timer in _timers) {
      timer.cancel();
    }
    _land.dispose();
    _word.dispose();
    _move.dispose();
    super.dispose();
  }

  (double, double, double) _landAt(double t, double markSize) {
    if (t <= 0.72) {
      final k = M.land.transform((t / 0.72).clamp(0.0, 1.0));
      return (
        lerpDouble(-0.85 * widget.screenHeight, 0.03 * markSize, k)!,
        lerpDouble(0.84, 1.06, k)!,
        lerpDouble(1.14, 0.94, k)!,
      );
    }
    if (t <= 0.88) {
      final k = M.easeOut.transform(((t - 0.72) / 0.16).clamp(0.0, 1.0));
      return (
        lerpDouble(0.03 * markSize, -0.01 * markSize, k)!,
        lerpDouble(1.06, 0.99, k)!,
        lerpDouble(0.94, 1.01, k)!,
      );
    }
    final k = Curves.ease.transform(((t - 0.88) / 0.12).clamp(0.0, 1.0));
    return (
      lerpDouble(-0.01 * markSize, 0, k)!,
      lerpDouble(0.99, 1, k)!,
      lerpDouble(1.01, 1, k)!,
    );
  }

  @override
  Widget build(BuildContext context) {
    final pose = widget.pose;
    final size = pose.size;
    final iconWidth = pose.iconWidth;
    final gap = pose.gap;
    final P = 0.5 * iconWidth + gap;
    final textStyle = gs(pose.font,
        weight: 700, lineHeight: size / pose.font, color: C.onSurface);
    final painter = TextPainter(
      text: TextSpan(text: 'Tintcade', style: textStyle),
      textDirection: TextDirection.ltr,
      maxLines: 1,
      textScaler: TextScaler.noScaling,
    )..layout();
    final textWidth = painter.width;
    final wordWidth = P + textWidth;

    return AnimatedBuilder(
      animation: Listenable.merge([_land, _word, _move]),
      builder: (context, _) {
        final moveT = M.emphasized.transform(_move.value);
        final tx = pose.dx * moveT;
        final ty = pose.dy * moveT;
        final scale = 1 + (pose.scale - 1) * moveT;

        final wordT = M.emphasized.transform(_word.value);
        final wordX = -(wordWidth - 10) * (1 - wordT);
        final wordOpacity = _word.value > 0 ? 1.0 : 0.0;

        Widget mark = LogoMark(
          width: iconWidth,
          height: size,
          droplet: true,
          play: true,
        );
        if (widget.falling && !widget.reducedMotion) {
          final (ly, sx, sy) = _landAt(_land.value, size);
          mark = Transform.translate(
            offset: Offset(0, ly),
            child: Transform.scale(scaleX: sx, scaleY: sy, child: mark),
          );
        }

        final contentWidth = 0.5 * iconWidth + wordWidth;
        return Stack(
          children: [
            Positioned(
              left: pose.left,
              top: pose.top,
              child: Transform(
                transform: Matrix4.identity()
                  ..setEntry(0, 3, tx)
                  ..setEntry(1, 3, ty)
                  ..setEntry(0, 0, scale)
                  ..setEntry(1, 1, scale),
                alignment: Alignment.topLeft,
                child: SizedBox(
                  width: contentWidth,
                  height: size,
                  child: Stack(
                    clipBehavior: Clip.none,
                    children: [
                      Positioned(
                        left: 0.5 * iconWidth,
                        top: 0,
                        width: wordWidth,
                        height: size,
                        child: ClipRect(
                          child: Opacity(
                            opacity: wordOpacity,
                            child: Transform.translate(
                              offset: Offset(wordX, 0),
                              child: SizedBox(
                                width: wordWidth,
                                height: size,
                                child: Padding(
                                  padding: EdgeInsets.only(left: P),
                                  child: Text(
                                    'Tintcade',
                                    maxLines: 1,
                                    softWrap: false,
                                    style: textStyle,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                      Positioned(
                        left: 0,
                        top: 0,
                        width: iconWidth,
                        height: size,
                        child: mark,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

class _Shell extends StatefulWidget {
  const _Shell({
    required this.config,
    required this.games,
    required this.activeIndex,
    required this.previousPage,
    required this.detailId,
    required this.detailOrigin,
    required this.detailTrigger,
    required this.onOpenGame,
    required this.onBack,
    required this.onChange,
    required this.onNavigate,
    required this.onSelectDock,
    required this.updateGames,
    required this.loaded,
    required this.loadError,
    required this.steamError,
    required this.libraryVersion,
    required this.onReloadLibrary,
  });

  final Config config;
  final List<Game> games;
  final int activeIndex;
  final String? previousPage;
  final int? detailId;
  final String? detailOrigin;
  final String? detailTrigger;
  final void Function(int id, String trigger) onOpenGame;
  final VoidCallback onBack;
  final ValueChanged<Config> onChange;
  final ValueChanged<String> onNavigate;
  final ValueChanged<String> onSelectDock;
  final UpdateGames updateGames;
  final bool loaded;
  final String loadError;
  final String steamError;
  final int libraryVersion;
  final VoidCallback onReloadLibrary;

  @override
  State<_Shell> createState() => _ShellState();
}

class _ShellState extends State<_Shell> with SingleTickerProviderStateMixin {
  late final AnimationController _enter = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 400),
  );

  @override
  void initState() {
    super.initState();
    _enter.forward();
  }

  @override
  void dispose() {
    _enter.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final activeLabel = pageLabels[widget.activeIndex];
    Game? selected;
    if (widget.detailId != null) {
      for (final game in widget.games) {
        if (game.id == widget.detailId) {
          selected = game;
          break;
        }
      }
    }
    final mode = widget.config.appearance.gameBackgroundMode;
    final backdrop = widget.loaded && activeLabel == 'Library' && mode != 'Card'
        ? selected?.art.background
        : null;

    final pageCurve = CurvedAnimation(
      parent: _enter,
      curve: const Interval(0.2, 0.95, curve: M.emphasized),
    );
    final dockCurve = CurvedAnimation(
      parent: _enter,
      curve: const Interval(0.25, 1.0, curve: M.emphasized),
    );

    return Stack(
      fit: StackFit.expand,
      children: [
        if (backdrop != null && backdrop.isNotEmpty)
          Positioned.fill(
            child: IgnorePointer(
              child: ShellBackdrop(
                url: backdrop,
                banner: mode == 'Half-height banner',
              ),
            ),
          ),
        Column(
          children: [
            const SizedBox(height: 32),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: L.margin),
              child: SizedBox(
                height: 56,
                child: _Header(showBell: widget.config.soundNotifications),
              ),
            ),
            Expanded(
              child: AnimatedBuilder(
                animation: _enter,
                builder: (context, child) {
                  final t = pageCurve.value;
                  return Opacity(
                    opacity: t,
                    child: Transform.translate(
                      offset: Offset(0, 8 * (1 - t)),
                      child: child,
                    ),
                  );
                },
                child: PagesSection(
                  detailId: widget.detailId,
                  detailOrigin: widget.detailOrigin,
                  detailTrigger: widget.detailTrigger,
                  onOpenGame: widget.onOpenGame,
                  onBack: widget.onBack,
                  activeIndex: widget.activeIndex,
                  previousPage: widget.previousPage,
                  config: widget.config,
                  onChange: widget.onChange,
                  onNavigate: widget.onNavigate,
                  games: widget.games,
                  updateGames: widget.updateGames,
                  loaded: widget.loaded,
                  loadError: widget.loadError,
                  steamError: widget.steamError,
                  libraryVersion: widget.libraryVersion,
                  onReloadLibrary: widget.onReloadLibrary,
                ),
              ),
            ),
          ],
        ),
        Align(
          alignment: Alignment.bottomCenter,
          child: Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: AnimatedBuilder(
              animation: _enter,
              builder: (context, child) {
                final t = dockCurve.value;
                return Opacity(
                  opacity: t,
                  child: Transform.translate(
                    offset: Offset(0, 12 * (1 - t)),
                    child: child,
                  ),
                );
              },
              child: _Dock(
                activeIndex: widget.activeIndex,
                onSelect: widget.onSelectDock,
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _Header extends StatelessWidget {
  const _Header({required this.showBell});

  final bool showBell;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: Align(
            alignment: Alignment.centerLeft,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const LogoMark(width: 21, height: 28),
                const SizedBox(width: 10),
                Text(
                  'Tintcade',
                  style: gs(18,
                      weight: 700, lineHeight: 28 / 18, color: C.onSurface),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(width: 540, child: _SearchBox()),
        Expanded(
          child: Align(
            alignment: Alignment.centerRight,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (showBell) ...const [
                  NotificationBell(),
                  SizedBox(width: 12),
                ],
                Semantics(
                  label: 'Profile',
                  image: true,
                  child: Container(
                    width: 40,
                    height: 40,
                    alignment: Alignment.center,
                    decoration: const BoxDecoration(
                      color: C.primaryContainer,
                      shape: BoxShape.circle,
                    ),
                    child: const SymbolIcon('person',
                        size: 22, color: C.onPrimaryContainer),
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _SearchBox extends StatefulWidget {
  const _SearchBox();

  @override
  State<_SearchBox> createState() => _SearchBoxState();
}

class _SearchBoxState extends State<_SearchBox> {
  final FocusNode _focus = FocusNode();
  bool _hovered = false;
  bool _focused = false;

  @override
  void initState() {
    super.initState();
    _focus.addListener(() {
      if (_focused != _focus.hasFocus) {
        setState(() => _focused = _focus.hasFocus);
      }
    });
  }

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final bg = _hovered
        ? mix(C.onSurface, 0.06, C.surfaceContainer)
        : C.surfaceContainer;
    Widget box = AnimatedContainer(
      duration: const Duration(milliseconds: 180),
      curve: M.emphasized,
      height: 56,
      padding: const EdgeInsets.symmetric(horizontal: 20),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(S.full),
      ),
      child: Row(
        children: [
          const SymbolIcon('search', size: 22, color: C.onSurfaceVariant),
          const SizedBox(width: 12),
          Expanded(
            child: Transform.translate(
              offset: const Offset(0, -3),
              child: TextField(
                focusNode: _focus,
                style: gs(15, color: C.onSurface),
                cursorColor: C.primary,
                textAlignVertical: TextAlignVertical.center,
                decoration: InputDecoration.collapsed(
                  hintText: 'Search games',
                  hintStyle: gs(15, color: C.onSurfaceVariant),
                ),
              ),
            ),
          ),
        ],
      ),
    );
    if (_focused) {
      box = CustomPaint(
        foregroundPainter: _RingPainter(width: 3, offset: 2, radius: S.full),
        child: box,
      );
    }
    return MouseRegion(
      cursor: SystemMouseCursors.text,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => _focus.requestFocus(),
        child: box,
      ),
    );
  }
}

class _RingPainter extends CustomPainter {
  const _RingPainter({
    required this.width,
    required this.offset,
    required this.radius,
  });

  final double width;
  final double offset;
  final double radius;

  @override
  void paint(Canvas canvas, Size size) {
    final delta = -(offset + width / 2);
    final rect = Rect.fromLTWH(
      delta,
      delta,
      size.width - delta * 2,
      size.height - delta * 2,
    );
    final r = radius >= S.full
        ? rect.shortestSide / 2
        : (radius + offset).clamp(0.0, rect.shortestSide / 2);
    canvas.drawRRect(
      RRect.fromRectAndRadius(rect, Radius.circular(r)),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = width
        ..color = C.primary,
    );
  }

  @override
  bool shouldRepaint(covariant _RingPainter oldDelegate) =>
      oldDelegate.width != width ||
      oldDelegate.offset != offset ||
      oldDelegate.radius != radius;
}

class _Dock extends StatelessWidget {
  const _Dock({required this.activeIndex, required this.onSelect});

  final int activeIndex;
  final ValueChanged<String> onSelect;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: L.dockWidth,
      height: L.dockHeight,
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: C.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(L.dockRadius),
      ),
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          TweenAnimationBuilder<double>(
            tween: Tween(end: 6.0 + 56.0 * activeIndex),
            duration: M.pageSwipe,
            curve: M.emphasized,
            builder: (context, left, _) => Positioned(
              left: left,
              top: 0,
              width: L.dockItem,
              height: L.dockItem,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: C.primary,
                  borderRadius: BorderRadius.circular(L.dockItemRadius),
                ),
              ),
            ),
          ),
          Row(
            children: [
              for (var i = 0; i < pageLabels.length; i++)
                SizedBox(
                  width: 56,
                  height: L.dockItem,
                  child: Center(
                    child: _DockItem(
                      label: pageLabels[i],
                      icon: pageIcons[i],
                      active: i == activeIndex,
                      onTap: () => onSelect(pageLabels[i]),
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class _DockItem extends StatelessWidget {
  const _DockItem({
    required this.label,
    required this.icon,
    required this.active,
    required this.onTap,
  });

  final String label;
  final String icon;
  final bool active;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: label,
      waitDuration: const Duration(milliseconds: 500),
      child: Pressable(
        onTap: onTap,
        focusRadius: L.dockItemRadius,
        semanticLabel: label,
        builder: (context, state) {
          final Color bg;
          if (active) {
            bg = state.pressed
                ? fade(C.onPrimary, 0.12)
                : state.hovered
                    ? fade(C.onPrimary, 0.08)
                    : Colors.transparent;
          } else {
            bg = state.pressed
                ? fade(C.onSurface, 0.12)
                : state.hovered
                    ? fade(C.onSurface, 0.08)
                    : Colors.transparent;
          }
          final fg = active
              ? C.onPrimary
              : (state.hovered ? C.onSurface : C.onSurfaceVariant);
          return AnimatedContainer(
            duration: const Duration(milliseconds: 180),
            curve: M.emphasized,
            width: L.dockItem,
            height: L.dockItem,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: bg,
              borderRadius: BorderRadius.circular(L.dockItemRadius),
            ),
            child: TweenColor(
              color: fg,
              duration: const Duration(milliseconds: 180),
              child: SymbolIcon(icon, size: 24),
            ),
          );
        },
      ),
    );
  }
}

class _SoundButton extends StatelessWidget {
  const _SoundButton({required this.playing, required this.onTap});

  final bool playing;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Pressable(
      onTap: onTap,
      semanticLabel: playing ? 'Pause music' : 'Play music',
      builder: (context, state) {
        return Container(
          width: 48,
          height: 48,
          alignment: Alignment.center,
          decoration: const BoxDecoration(
            color: C.secondaryContainer,
            shape: BoxShape.circle,
          ),
          child: SymbolIcon(
            playing ? 'volume_up' : 'volume_off',
            size: 22,
            color: C.onSecondaryContainer,
          ),
        );
      },
    );
  }
}
