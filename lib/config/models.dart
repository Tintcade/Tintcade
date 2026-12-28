part of '../config.dart';

const gameBackgroundModes = ['Card', 'Full window', 'Half-height banner'];
const themeOptions = ['Light', 'Dark', 'System'];
const accentSources = ['Wallpaper', 'Custom color'];
const tileSizes = ['Small', 'Medium', 'Large'];
const launchBehaviors = [
  'Keep launcher open',
  'Minimize launcher',
  'Hide in tray',
];
const steamSources = ['integrated', 'existing'];

class WallpaperConfig {
  const WallpaperConfig({required this.name, required this.color});

  final String name;
  final String color;

  WallpaperConfig copyWith({String? name, String? color}) =>
      WallpaperConfig(name: name ?? this.name, color: color ?? this.color);

  Map<String, dynamic> toJson() => {'name': name, 'color': color};
}

class AppearanceConfig {
  const AppearanceConfig({
    required this.gameBackgroundMode,
    required this.theme,
    required this.accentSource,
    required this.customColor,
    required this.wallpaper,
    this.logoOnRight = false,
  });

  final String gameBackgroundMode;
  final String theme;
  final String accentSource;
  final String customColor;
  final WallpaperConfig wallpaper;
  final bool logoOnRight;

  AppearanceConfig copyWith({
    String? gameBackgroundMode,
    String? theme,
    String? accentSource,
    String? customColor,
    WallpaperConfig? wallpaper,
    bool? logoOnRight,
  }) {
    return AppearanceConfig(
      gameBackgroundMode: gameBackgroundMode ?? this.gameBackgroundMode,
      theme: theme ?? this.theme,
      accentSource: accentSource ?? this.accentSource,
      customColor: customColor ?? this.customColor,
      wallpaper: wallpaper ?? this.wallpaper,
      logoOnRight: logoOnRight ?? this.logoOnRight,
    );
  }

  Map<String, dynamic> toJson() => {
        'gameBackgroundMode': gameBackgroundMode,
        'theme': theme,
        'accentSource': accentSource,
        'customColor': customColor,
        'wallpaper': wallpaper.toJson(),
        'logoOnRight': logoOnRight,
      };
}

class HomeConfig {
  const HomeConfig({
    required this.tileSize,
    required this.recentlyPlayed,
    required this.favorites,
    required this.allGames,
    required this.backgroundMusic,
  });

  final String tileSize;
  final bool recentlyPlayed;
  final bool favorites;
  final bool allGames;
  final bool backgroundMusic;

  HomeConfig copyWith({
    String? tileSize,
    bool? recentlyPlayed,
    bool? favorites,
    bool? allGames,
    bool? backgroundMusic,
  }) {
    return HomeConfig(
      tileSize: tileSize ?? this.tileSize,
      recentlyPlayed: recentlyPlayed ?? this.recentlyPlayed,
      favorites: favorites ?? this.favorites,
      allGames: allGames ?? this.allGames,
      backgroundMusic: backgroundMusic ?? this.backgroundMusic,
    );
  }

  Map<String, dynamic> toJson() => {
        'tileSize': tileSize,
        'recentlyPlayed': recentlyPlayed,
        'favorites': favorites,
        'allGames': allGames,
        'backgroundMusic': backgroundMusic,
      };
}

class LibraryConfig {
  const LibraryConfig({
    required this.hideUninstalled,
    required this.hideTools,
    this.steamArtForEpic = true,
    this.protonDb = true,
    this.ignoreTintcadeSystem = false,
    this.steamGridDbKey = '',
  });

  final bool hideUninstalled;
  final bool hideTools;
  final bool steamArtForEpic;
  final bool protonDb;
  final bool ignoreTintcadeSystem;
  final String steamGridDbKey;

  LibraryConfig copyWith({
    bool? hideUninstalled,
    bool? hideTools,
    bool? steamArtForEpic,
    bool? protonDb,
    bool? ignoreTintcadeSystem,
    String? steamGridDbKey,
  }) {
    return LibraryConfig(
      hideUninstalled: hideUninstalled ?? this.hideUninstalled,
      hideTools: hideTools ?? this.hideTools,
      steamArtForEpic: steamArtForEpic ?? this.steamArtForEpic,
      protonDb: protonDb ?? this.protonDb,
      ignoreTintcadeSystem:
          ignoreTintcadeSystem ?? this.ignoreTintcadeSystem,
      steamGridDbKey: steamGridDbKey ?? this.steamGridDbKey,
    );
  }

  Map<String, dynamic> toJson() => {
        'hideUninstalled': hideUninstalled,
        'hideTools': hideTools,
        'steamArtForEpic': steamArtForEpic,
        'protonDb': protonDb,
        'ignoreTintcadeSystem': ignoreTintcadeSystem,
        'steamGridDbKey': steamGridDbKey,
      };
}

class StartupConfig {
  const StartupConfig({
    this.integratedSteam = true,
    this.steamSource = 'integrated',
    this.steamPromptDone = false,
    this.steamWebHelperOff = false,
    required this.openAtLogin,
    required this.minimizeToTray,
    required this.whenGameLaunches,
  });

  final bool integratedSteam;
  final String steamSource;
  final bool steamPromptDone;
  final bool steamWebHelperOff;
  final bool openAtLogin;
  final bool minimizeToTray;
  final String whenGameLaunches;

  StartupConfig copyWith({
    bool? integratedSteam,
    String? steamSource,
    bool? steamPromptDone,
    bool? steamWebHelperOff,
    bool? openAtLogin,
    bool? minimizeToTray,
    String? whenGameLaunches,
  }) {
    return StartupConfig(
      integratedSteam: integratedSteam ?? this.integratedSteam,
      steamSource: steamSource ?? this.steamSource,
      steamPromptDone: steamPromptDone ?? this.steamPromptDone,
      steamWebHelperOff: steamWebHelperOff ?? this.steamWebHelperOff,
      openAtLogin: openAtLogin ?? this.openAtLogin,
      minimizeToTray: minimizeToTray ?? this.minimizeToTray,
      whenGameLaunches: whenGameLaunches ?? this.whenGameLaunches,
    );
  }

  Map<String, dynamic> toJson() => {
        'integratedSteam': integratedSteam,
        'steamSource': steamSource,
        'steamPromptDone': steamPromptDone,
        'steamWebHelperOff': steamWebHelperOff,
        'openAtLogin': openAtLogin,
        'minimizeToTray': minimizeToTray,
        'whenGameLaunches': whenGameLaunches,
      };
}

class Config {
  const Config({
    required this.version,
    required this.firstSetupCompleted,
    required this.stores,
    required this.library,
    required this.appearance,
    required this.home,
    required this.soundUiSounds,
    required this.soundNotifications,
    required this.volume,
    required this.startInBigPicture,
    required this.startup,
  });

  final int version;
  final bool firstSetupCompleted;
  final List<String> stores;
  final LibraryConfig library;
  final AppearanceConfig appearance;
  final HomeConfig home;
  final bool soundUiSounds;
  final bool soundNotifications;
  final int volume;
  final bool startInBigPicture;
  final StartupConfig startup;

  static const Config defaultConfig = Config(
    version: 1,
    firstSetupCompleted: false,
    stores: [],
    library: LibraryConfig(
      hideUninstalled: false,
      hideTools: false,
      steamArtForEpic: true,
      ignoreTintcadeSystem: false,
      steamGridDbKey: '',
    ),
    appearance: AppearanceConfig(
      gameBackgroundMode: 'Card',
      theme: 'System',
      accentSource: 'Wallpaper',
      customColor: '#a4dfcd',
      wallpaper: WallpaperConfig(name: 'Sample wallpaper', color: '#d3bcfd'),
      logoOnRight: false,
    ),
    home: HomeConfig(
      tileSize: 'Medium',
      recentlyPlayed: true,
      favorites: true,
      allGames: true,
      backgroundMusic: true,
    ),
    soundUiSounds: false,
    soundNotifications: true,
    volume: 35,
    startInBigPicture: false,
    startup: StartupConfig(
      openAtLogin: false,
      minimizeToTray: false,
      whenGameLaunches: 'Minimize launcher',
    ),
  );

  Config copyWith({
    bool? firstSetupCompleted,
    List<String>? stores,
    LibraryConfig? library,
    AppearanceConfig? appearance,
    HomeConfig? home,
    bool? soundUiSounds,
    bool? soundNotifications,
    int? volume,
    bool? startInBigPicture,
    StartupConfig? startup,
  }) {
    return Config(
      version: version,
      firstSetupCompleted: firstSetupCompleted ?? this.firstSetupCompleted,
      stores: stores ?? this.stores,
      library: library ?? this.library,
      appearance: appearance ?? this.appearance,
      home: home ?? this.home,
      soundUiSounds: soundUiSounds ?? this.soundUiSounds,
      soundNotifications:
          soundNotifications ?? this.soundNotifications,
      volume: volume ?? this.volume,
      startInBigPicture: startInBigPicture ?? this.startInBigPicture,
      startup: startup ?? this.startup,
    );
  }

  Map<String, dynamic> toJson() => {
        'version': 1,
        'firstSetupCompleted': firstSetupCompleted,
        'accounts': {'stores': stores},
        'library': library.toJson(),
        'appearance': appearance.toJson(),
        'home': home.toJson(),
        'sound': {
          'uiSounds': soundUiSounds,
          'notifications': soundNotifications,
        },
        'bigPicture': {
          'volume': volume,
          'startInBigPicture': startInBigPicture,
        },
        'startup': startup.toJson(),
      };
}

