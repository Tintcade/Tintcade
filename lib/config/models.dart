part of '../config.dart';

const gameBackgroundModes = ['Card', 'Full window', 'Half-height banner'];
const themeOptions = ['Light', 'Dark', 'System'];
const accentTintcade = 'Tintcade';
const accentFromWallpaper = 'Desktop wallpaper';
const accentFromGame = 'Game art';
const accentCustom = 'Custom color';
const accentSources = [
  accentTintcade,
  accentFromWallpaper,
  accentFromGame,
  accentCustom,
];

/// Stands for the desktop's own wallpaper.
const desktopWallpaper = 'Sample wallpaper';
const tileSizes = ['Small', 'Medium', 'Large'];
const launchBehaviors = [
  'Keep launcher open',
  'Minimize launcher',
  'Hide in tray',
];
const steamSources = ['integrated', 'existing'];

/// In percent.
const uiScales = [80, 90, 100, 110, 125, 150];
const textSizes = [90, 100, 110, 120, 130];

/// The languages of Tintcade, each in its own words.
const appLanguages = {
  'System': 'System',
  'en': 'English',
  'tr': 'Türkçe',
  'de': 'Deutsch',
  'es': 'Español',
  'fr': 'Français',
  'pt-BR': 'Português (Brasil)',
  'ru': 'Русский',
};

/// What Tintcade tells about, and an example of each. Errors always show.
const noticeKinds = {
  'games': ('Games', 'A game was added, installed, or removed.'),
  'downloads': ('Downloads', 'A download finished or an update is there.'),
  'friends': ('Friends', 'Someone comes online, plays, or wants to be your friend.'),
  'chat': ('Chat', 'Someone wrote to you.'),
  'offers': ('Offers', 'A game you wish for got cheaper.'),
  'trades': ('Gifts and trades', 'A gift, a trade offer, or a new item.'),
};
const assistantServiceIds = ['off', 'gemini', 'ollama', 'other'];

class WallpaperConfig {
  const WallpaperConfig({required this.name, required this.color});

  final String name;
  final String color;

  /// Whether the user picked a picture of their own.
  bool get own => name != desktopWallpaper;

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
    this.scale = 100,
    this.bigScale = 100,
    this.textSize = 100,
    this.highContrast = false,
    this.reduceMotion = false,
  });

  /// How large everything is in the window and in couch mode, and the text
  /// alone on top of that, in percent.
  final int scale;
  final int bigScale;
  final int textSize;
  final bool highContrast;

  /// The system can ask for less motion too, which counts either way.
  final bool reduceMotion;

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
    int? scale,
    int? bigScale,
    int? textSize,
    bool? highContrast,
    bool? reduceMotion,
  }) {
    return AppearanceConfig(
      gameBackgroundMode: gameBackgroundMode ?? this.gameBackgroundMode,
      theme: theme ?? this.theme,
      accentSource: accentSource ?? this.accentSource,
      customColor: customColor ?? this.customColor,
      wallpaper: wallpaper ?? this.wallpaper,
      logoOnRight: logoOnRight ?? this.logoOnRight,
      scale: scale ?? this.scale,
      bigScale: bigScale ?? this.bigScale,
      textSize: textSize ?? this.textSize,
      highContrast: highContrast ?? this.highContrast,
      reduceMotion: reduceMotion ?? this.reduceMotion,
    );
  }

  Map<String, dynamic> toJson() => {
        'gameBackgroundMode': gameBackgroundMode,
        'theme': theme,
        'accentSource': accentSource,
        'customColor': customColor,
        'wallpaper': wallpaper.toJson(),
        'logoOnRight': logoOnRight,
        'scale': scale,
        'bigScale': bigScale,
        'textSize': textSize,
        'highContrast': highContrast,
        'reduceMotion': reduceMotion,
      };
}

class HomeConfig {
  const HomeConfig({
    required this.tileSize,
    required this.recentlyPlayed,
    required this.favorites,
    required this.allGames,
    required this.backgroundMusic,
    this.hidden = const [],
  });

  /// The parts of the home page that are not shown.
  final List<String> hidden;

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
    List<String>? hidden,
  }) {
    return HomeConfig(
      hidden: hidden ?? this.hidden,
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
        'hidden': hidden,
      };
}

class LibraryConfig {
  const LibraryConfig({
    required this.hideUninstalled,
    required this.hideTools,
    this.steamArtForEpic = true,
    this.protonDb = true,
    this.ignoreTintcadeSystem = false,
    this.allSteamAccounts = false,
    this.steamGridDbKey = '',
    this.news = true,
    this.filter = 'All',
    this.sort = '',
    this.covers = 'Medium',
    this.opened = const [],
    this.closed = const [],
    this.narrow = false,
  });

  /// The sections beside the library that are folded up.
  final List<String> closed;

  /// Whether only icons are beside the library.
  final bool narrow;

  /// How the library was left.
  final String filter;
  final String sort;

  /// One of [tileSizes].
  final String covers;

  /// The filters whose games are listed beside the library.
  final List<String> opened;

  /// Whether the library shows what is new in the games played last.
  final bool news;
  final bool hideUninstalled;
  final bool hideTools;
  final bool steamArtForEpic;
  final bool protonDb;
  final bool ignoreTintcadeSystem;
  final bool allSteamAccounts;
  final String steamGridDbKey;

  LibraryConfig copyWith({
    bool? hideUninstalled,
    bool? hideTools,
    bool? steamArtForEpic,
    bool? protonDb,
    bool? ignoreTintcadeSystem,
    bool? allSteamAccounts,
    String? steamGridDbKey,
    bool? news,
    String? filter,
    String? sort,
    String? covers,
    List<String>? opened,
    List<String>? closed,
    bool? narrow,
  }) {
    return LibraryConfig(
      hideUninstalled: hideUninstalled ?? this.hideUninstalled,
      hideTools: hideTools ?? this.hideTools,
      steamArtForEpic: steamArtForEpic ?? this.steamArtForEpic,
      protonDb: protonDb ?? this.protonDb,
      ignoreTintcadeSystem:
          ignoreTintcadeSystem ?? this.ignoreTintcadeSystem,
      allSteamAccounts: allSteamAccounts ?? this.allSteamAccounts,
      steamGridDbKey: steamGridDbKey ?? this.steamGridDbKey,
      news: news ?? this.news,
      filter: filter ?? this.filter,
      sort: sort ?? this.sort,
      covers: covers ?? this.covers,
      opened: opened ?? this.opened,
      closed: closed ?? this.closed,
      narrow: narrow ?? this.narrow,
    );
  }

  Map<String, dynamic> toJson() => {
        'hideUninstalled': hideUninstalled,
        'hideTools': hideTools,
        'steamArtForEpic': steamArtForEpic,
        'protonDb': protonDb,
        'allSteamAccounts': allSteamAccounts,
        'ignoreTintcadeSystem': ignoreTintcadeSystem,
        'steamGridDbKey': steamGridDbKey,
        'news': news,
        'filter': filter,
        'sort': sort,
        'covers': covers,
        'opened': opened,
        'closed': closed,
        'narrow': narrow,
      };
}

/// When Tintcade may download by itself what is in its queue.
class DownloadHours {
  const DownloadHours({this.on = false, this.from = 1, this.to = 8});

  final bool on;

  /// Hours of the day. With [to] before [from] the night is in between.
  final int from;
  final int to;

  DownloadHours copyWith({bool? on, int? from, int? to}) => DownloadHours(
        on: on ?? this.on,
        from: from ?? this.from,
        to: to ?? this.to,
      );

  /// When downloads may begin after [now], or null when they may already.
  DateTime? wait(DateTime now) {
    if (!on || from == to) return null;
    final open = from < to
        ? now.hour >= from && now.hour < to
        : now.hour >= from || now.hour < to;
    if (open) return null;
    final today = DateTime(now.year, now.month, now.day, from);
    return today.isAfter(now)
        ? today
        : DateTime(now.year, now.month, now.day + 1, from);
  }

  Map<String, dynamic> toJson() => {'on': on, 'from': from, 'to': to};
}

/// The AI that answers questions from the overlay, see assistant.dart.
class AssistantConfig {
  const AssistantConfig({
    this.service = 'off',
    this.address = '',
    this.model = '',
    this.key = '',
  });

  final String service;

  /// Only for a service of the user's own.
  final String address;

  /// Empty uses what fits the service.
  final String model;
  final String key;

  AssistantConfig copyWith({
    String? service,
    String? address,
    String? model,
    String? key,
  }) =>
      AssistantConfig(
        service: service ?? this.service,
        address: address ?? this.address,
        model: model ?? this.model,
        key: key ?? this.key,
      );

  Map<String, dynamic> toJson() => {
        'service': service,
        'address': address,
        'model': model,
        'key': key,
      };
}

class StartupConfig {
  const StartupConfig({
    this.integratedSteam = true,
    this.steamSource = 'integrated',
    this.steamPromptDone = false,
    this.steamWebHelperOff = true,
    this.steamAutoStart = true,
    required this.openAtLogin,
    required this.minimizeToTray,
    required this.whenGameLaunches,
  });

  final bool integratedSteam;
  final String steamSource;
  final bool steamPromptDone;
  final bool steamWebHelperOff;

  /// Whether Steam starts in the background with Tintcade.
  final bool steamAutoStart;
  final bool openAtLogin;
  final bool minimizeToTray;
  final String whenGameLaunches;

  StartupConfig copyWith({
    bool? integratedSteam,
    String? steamSource,
    bool? steamPromptDone,
    bool? steamWebHelperOff,
    bool? steamAutoStart,
    bool? openAtLogin,
    bool? minimizeToTray,
    String? whenGameLaunches,
  }) {
    return StartupConfig(
      integratedSteam: integratedSteam ?? this.integratedSteam,
      steamSource: steamSource ?? this.steamSource,
      steamPromptDone: steamPromptDone ?? this.steamPromptDone,
      steamWebHelperOff: steamWebHelperOff ?? this.steamWebHelperOff,
      steamAutoStart: steamAutoStart ?? this.steamAutoStart,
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
        'steamAutoStart': steamAutoStart,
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
    this.storeCountry = '',
    required this.library,
    required this.appearance,
    required this.home,
    required this.soundUiSounds,
    required this.soundNotifications,
    required this.volume,
    required this.startInCouchMode,
    this.bigArt = false,
    this.steamControls = true,
    this.vibration = true,
    this.saveBattery = true,
    this.tvScreen = '',
    this.tvResolution = '',
    this.tvAsked = false,
    this.screensaver = 10,
    required this.startup,
    this.assistant = const AssistantConfig(),
    this.downloadHours = const DownloadHours(),
    this.friendNotices = true,
    this.wishNotices = true,
    this.epicLimit = 0,
    this.checkUpdates = true,
    this.language = 'System',
    this.mutedNotices = const [],
  });

  /// "System" or one of [appLanguages].
  final String language;

  /// The kinds of notifications that are not shown, out of [noticeKinds].
  final List<String> mutedNotices;

  final int version;
  final bool firstSetupCompleted;
  final List<String> stores;

  /// Two-letter store region. Empty follows the Steam Wallet or the system.
  final String storeCountry;
  final LibraryConfig library;
  final AppearanceConfig appearance;
  final HomeConfig home;
  final bool soundUiSounds;
  final bool soundNotifications;
  final int volume;
  final bool startInCouchMode;

  /// Whether the art of a game fills the home page of couch mode.
  final bool bigArt;
  final bool steamControls;
  final bool vibration;
  final bool saveBattery;
  final String tvScreen;
  final String tvResolution;
  final bool tvAsked;

  /// Minutes until couch mode shows one, 0 for never.
  final int screensaver;
  final StartupConfig startup;
  final AssistantConfig assistant;
  final DownloadHours downloadHours;

  /// Whether to look for a new Tintcade once a day.
  final bool checkUpdates;

  /// In kilobits a second, 0 for none. Steam keeps its own.
  final int epicLimit;

  /// Whether to tell when a friend comes online or starts a game.
  final bool friendNotices;

  /// Whether to tell when a game on the wishlist gets cheaper.
  final bool wishNotices;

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
      accentSource: accentTintcade,
      customColor: '#a4dfcd',
      wallpaper: WallpaperConfig(name: desktopWallpaper, color: '#d3bcfd'),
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
    startInCouchMode: false,
    startup: StartupConfig(
      openAtLogin: false,
      minimizeToTray: false,
      whenGameLaunches: 'Minimize launcher',
    ),
  );

  Config copyWith({
    bool? firstSetupCompleted,
    List<String>? stores,
    String? storeCountry,
    LibraryConfig? library,
    AppearanceConfig? appearance,
    HomeConfig? home,
    bool? soundUiSounds,
    bool? soundNotifications,
    int? volume,
    bool? startInCouchMode,
    bool? bigArt,
    bool? steamControls,
    bool? vibration,
    bool? saveBattery,
    String? tvScreen,
    String? tvResolution,
    bool? tvAsked,
    int? screensaver,
    StartupConfig? startup,
    AssistantConfig? assistant,
    DownloadHours? downloadHours,
    bool? friendNotices,
    bool? wishNotices,
    int? epicLimit,
    bool? checkUpdates,
    String? language,
    List<String>? mutedNotices,
  }) {
    return Config(
      version: version,
      firstSetupCompleted: firstSetupCompleted ?? this.firstSetupCompleted,
      stores: stores ?? this.stores,
      storeCountry: storeCountry ?? this.storeCountry,
      library: library ?? this.library,
      appearance: appearance ?? this.appearance,
      home: home ?? this.home,
      soundUiSounds: soundUiSounds ?? this.soundUiSounds,
      soundNotifications:
          soundNotifications ?? this.soundNotifications,
      volume: volume ?? this.volume,
      startInCouchMode: startInCouchMode ?? this.startInCouchMode,
      bigArt: bigArt ?? this.bigArt,
      steamControls: steamControls ?? this.steamControls,
      vibration: vibration ?? this.vibration,
      saveBattery: saveBattery ?? this.saveBattery,
      tvScreen: tvScreen ?? this.tvScreen,
      tvResolution: tvResolution ?? this.tvResolution,
      tvAsked: tvAsked ?? this.tvAsked,
      screensaver: screensaver ?? this.screensaver,
      startup: startup ?? this.startup,
      assistant: assistant ?? this.assistant,
      downloadHours: downloadHours ?? this.downloadHours,
      friendNotices: friendNotices ?? this.friendNotices,
      wishNotices: wishNotices ?? this.wishNotices,
      epicLimit: epicLimit ?? this.epicLimit,
      checkUpdates: checkUpdates ?? this.checkUpdates,
      language: language ?? this.language,
      mutedNotices: mutedNotices ?? this.mutedNotices,
    );
  }

  Map<String, dynamic> toJson() => {
        'version': 1,
        'firstSetupCompleted': firstSetupCompleted,
        'accounts': {'stores': stores, 'country': storeCountry},
        'library': library.toJson(),
        'appearance': appearance.toJson(),
        'home': home.toJson(),
        'sound': {
          'uiSounds': soundUiSounds,
          'notifications': soundNotifications,
        },
        'couchMode': {
          'volume': volume,
          'startInCouchMode': startInCouchMode,
          'bigArt': bigArt,
          'steamControls': steamControls,
          'vibration': vibration,
          'saveBattery': saveBattery,
          'screen': tvScreen,
          'resolution': tvResolution,
          'screenAsked': tvAsked,
          'screensaver': screensaver,
        },
        'startup': startup.toJson(),
        'assistant': assistant.toJson(),
        'downloadHours': downloadHours.toJson(),
        'friendNotices': friendNotices,
        'wishNotices': wishNotices,
        'epicLimit': epicLimit,
        'checkUpdates': checkUpdates,
        'language': language,
        'mutedNotices': mutedNotices,
      };
}

