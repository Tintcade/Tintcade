import 'dart:convert';
import 'dart:io';

import 'paths.dart';

const gameBackgroundModes = ['Card', 'Full window', 'Half-height banner'];
const themeOptions = ['Light', 'Dark', 'System'];
const accentSources = ['Wallpaper', 'Custom color'];
const tileSizes = ['Small', 'Medium', 'Large'];
const launchBehaviors = [
  'Keep launcher open',
  'Minimize launcher',
  'Hide in tray',
];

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
  });

  final String gameBackgroundMode;
  final String theme;
  final String accentSource;
  final String customColor;
  final WallpaperConfig wallpaper;

  AppearanceConfig copyWith({
    String? gameBackgroundMode,
    String? theme,
    String? accentSource,
    String? customColor,
    WallpaperConfig? wallpaper,
  }) {
    return AppearanceConfig(
      gameBackgroundMode: gameBackgroundMode ?? this.gameBackgroundMode,
      theme: theme ?? this.theme,
      accentSource: accentSource ?? this.accentSource,
      customColor: customColor ?? this.customColor,
      wallpaper: wallpaper ?? this.wallpaper,
    );
  }

  Map<String, dynamic> toJson() => {
        'gameBackgroundMode': gameBackgroundMode,
        'theme': theme,
        'accentSource': accentSource,
        'customColor': customColor,
        'wallpaper': wallpaper.toJson(),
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
    this.ignoreTintcadeSystem = false,
  });

  final bool hideUninstalled;
  final bool hideTools;
  final bool steamArtForEpic;
  final bool ignoreTintcadeSystem;

  LibraryConfig copyWith({
    bool? hideUninstalled,
    bool? hideTools,
    bool? steamArtForEpic,
    bool? ignoreTintcadeSystem,
  }) {
    return LibraryConfig(
      hideUninstalled: hideUninstalled ?? this.hideUninstalled,
      hideTools: hideTools ?? this.hideTools,
      steamArtForEpic: steamArtForEpic ?? this.steamArtForEpic,
      ignoreTintcadeSystem:
          ignoreTintcadeSystem ?? this.ignoreTintcadeSystem,
    );
  }

  Map<String, dynamic> toJson() => {
        'hideUninstalled': hideUninstalled,
        'hideTools': hideTools,
        'steamArtForEpic': steamArtForEpic,
        'ignoreTintcadeSystem': ignoreTintcadeSystem,
      };
}

class StartupConfig {
  const StartupConfig({
    required this.openAtLogin,
    required this.minimizeToTray,
    required this.whenGameLaunches,
  });

  final bool openAtLogin;
  final bool minimizeToTray;
  final String whenGameLaunches;

  StartupConfig copyWith({
    bool? openAtLogin,
    bool? minimizeToTray,
    String? whenGameLaunches,
  }) {
    return StartupConfig(
      openAtLogin: openAtLogin ?? this.openAtLogin,
      minimizeToTray: minimizeToTray ?? this.minimizeToTray,
      whenGameLaunches: whenGameLaunches ?? this.whenGameLaunches,
    );
  }

  Map<String, dynamic> toJson() => {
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
    ),
    appearance: AppearanceConfig(
      gameBackgroundMode: 'Card',
      theme: 'System',
      accentSource: 'Wallpaper',
      customColor: '#a4dfcd',
      wallpaper: WallpaperConfig(name: 'Sample wallpaper', color: '#d3bcfd'),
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

Map<String, dynamic> _record(dynamic value) {
  return value is Map ? Map<String, dynamic>.from(value) : <String, dynamic>{};
}

bool _bool(dynamic value, bool fallback) => value is bool ? value : fallback;

String _oneOf(dynamic value, List<String> options, String fallback) =>
    value is String && options.contains(value) ? value : fallback;

bool _isHexColor(String value) =>
    RegExp(r'^#[0-9a-f]{6}$', caseSensitive: false).hasMatch(value);

bool _isRgbColor(String value) {
  final match =
      RegExp(r'^rgb\(\s*([^,]+),\s*([^,]+),\s*([^)]+)\)$').firstMatch(value);
  if (match == null) return false;
  for (final part in [match.group(1)!, match.group(2)!, match.group(3)!]) {
    final p = part.trim();
    if (!RegExp(r'^\d{1,3}$').hasMatch(p)) return false;
    if (int.parse(p) > 255) return false;
  }
  return true;
}

String _text(dynamic value, String fallback, int maxLength) {
  if (value is! String) return fallback;
  final trimmed = value.trim();
  if (trimmed.isEmpty) return fallback;
  final runes = trimmed.runes.toList();
  return String.fromCharCodes(runes.take(maxLength));
}

int _number(dynamic value, int fallback) {
  double? n;
  if (value is num) {
    n = value.toDouble();
  } else if (value is String) {
    n = double.tryParse(value.trim());
  } else if (value is bool) {
    n = value ? 1 : 0;
  }
  if (n == null || n.isNaN || n.isInfinite) return fallback;
  return n.round().clamp(0, 100);
}

Config normalizeConfig(dynamic raw) {
  final root = _record(raw);
  final accounts = _record(root['accounts']);
  final library = _record(root['library']);
  final appearance = _record(root['appearance']);
  final wallpaper = _record(appearance['wallpaper']);
  final home = _record(root['home']);
  final sound = _record(root['sound']);
  final bigPicture = _record(root['bigPicture']);
  final startup = _record(root['startup']);
  const d = Config.defaultConfig;

  final stores = <String>[];
  if (accounts['stores'] is List) {
    for (final store in accounts['stores'] as List) {
      if ((store == 'Steam' || store == 'Epic') && !stores.contains(store)) {
        stores.add(store as String);
      }
    }
  }

  final customColorRaw = appearance['customColor'] is String
      ? (appearance['customColor'] as String).trim().toLowerCase()
      : '';
  final wallpaperColorRaw =
      wallpaper['color'] is String ? (wallpaper['color'] as String).trim() : '';
  final backgroundModeRaw =
      appearance.containsKey('gameBackgroundMode')
          ? appearance['gameBackgroundMode']
          : appearance['useGameBackground'];

  return Config(
    version: 1,
    firstSetupCompleted: _bool(root['firstSetupCompleted'], false),
    stores: stores,
    library: LibraryConfig(
      hideUninstalled:
          _bool(library['hideUninstalled'], d.library.hideUninstalled),
      hideTools: _bool(library['hideTools'], d.library.hideTools),
      steamArtForEpic:
          _bool(library['steamArtForEpic'], d.library.steamArtForEpic),
      ignoreTintcadeSystem: _bool(
        library['ignoreTintcadeSystem'],
        d.library.ignoreTintcadeSystem,
      ),
    ),
    appearance: AppearanceConfig(
      gameBackgroundMode: backgroundModeRaw == true
          ? 'Full window'
          : _oneOf(backgroundModeRaw, gameBackgroundModes, 'Card'),
      theme: _oneOf(appearance['theme'], themeOptions, 'System'),
      accentSource: _oneOf(appearance['accentSource'], accentSources, 'Wallpaper'),
      customColor: _isHexColor(customColorRaw)
          ? customColorRaw
          : d.appearance.customColor,
      wallpaper: WallpaperConfig(
        name: _text(wallpaper['name'], 'Sample wallpaper', 80),
        color: _isHexColor(wallpaperColorRaw) || _isRgbColor(wallpaperColorRaw)
            ? wallpaperColorRaw
            : d.appearance.wallpaper.color,
      ),
    ),
    home: HomeConfig(
      tileSize: _oneOf(home['tileSize'], tileSizes, 'Medium'),
      recentlyPlayed: _bool(home['recentlyPlayed'], d.home.recentlyPlayed),
      favorites: _bool(home['favorites'], d.home.favorites),
      allGames: _bool(home['allGames'], d.home.allGames),
      backgroundMusic: _bool(home['backgroundMusic'], d.home.backgroundMusic),
    ),
    soundUiSounds: _bool(sound['uiSounds'], d.soundUiSounds),
    soundNotifications:
        _bool(sound['notifications'], d.soundNotifications),
    volume: _number(bigPicture['volume'], d.volume),
    startInBigPicture:
        _bool(bigPicture['startInBigPicture'], d.startInBigPicture),
    startup: StartupConfig(
      openAtLogin: _bool(startup['openAtLogin'], d.startup.openAtLogin),
      minimizeToTray: _bool(startup['minimizeToTray'], d.startup.minimizeToTray),
      whenGameLaunches: _oneOf(
        startup['whenGameLaunches'],
        launchBehaviors,
        'Minimize launcher',
      ),
    ),
  );
}

Future<Config> loadConfig() async {
  final path = configFile();
  String text;
  try {
    text = await path.readAsString();
  } on FileSystemException catch (e) {
    if (e.osError?.errorCode == 2 || !await path.exists()) {
      return Config.defaultConfig;
    }
    return Config.defaultConfig;
  }
  try {
    return normalizeConfig(jsonDecode(text));
  } catch (_) {
    try {
      final backup = File(path.path.replaceFirst(
        RegExp(r'\.json$'),
        '.invalid.json',
      ));
      await path.copy(backup.path);
    } catch (_) {}
    return Config.defaultConfig;
  }
}

Future<Config> saveConfig(Config config) async {
  final normalized = normalizeConfig(config.toJson());
  final path = configFile();
  await path.parent.create(recursive: true);
  final json = const JsonEncoder.withIndent('  ').convert(normalized.toJson());
  final temp = File(path.path.replaceFirst(RegExp(r'\.json$'), '.json.tmp'));
  await temp.writeAsString('$json\n');
  await temp.rename(path.path);
  return normalized;
}
