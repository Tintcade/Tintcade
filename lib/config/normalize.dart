part of '../config.dart';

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
    storeCountry: RegExp(r'^[A-Z]{2}$').hasMatch('${accounts['country']}')
        ? accounts['country'] as String
        : d.storeCountry,
    library: LibraryConfig(
      hideUninstalled:
          _bool(library['hideUninstalled'], d.library.hideUninstalled),
      hideTools: _bool(library['hideTools'], d.library.hideTools),
      steamArtForEpic:
          _bool(library['steamArtForEpic'], d.library.steamArtForEpic),
      protonDb: _bool(library['protonDb'], d.library.protonDb),
      allSteamAccounts: _bool(
        library['allSteamAccounts'],
        d.library.allSteamAccounts,
      ),
      ignoreTintcadeSystem: _bool(
        library['ignoreTintcadeSystem'],
        d.library.ignoreTintcadeSystem,
      ),
      steamGridDbKey: _text(
        library['steamGridDbKey'],
        d.library.steamGridDbKey,
        128,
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
      logoOnRight: _bool(appearance['logoOnRight'], d.appearance.logoOnRight),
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
      integratedSteam: _bool(
        startup['integratedSteam'],
        d.startup.integratedSteam,
      ),
      steamSource: _oneOf(
        startup['steamSource'],
        steamSources,
        d.startup.steamSource,
      ),
      steamPromptDone: _bool(
        startup['steamPromptDone'],
        d.startup.steamPromptDone,
      ),
      steamWebHelperOff: _bool(
        startup['steamWebHelperOff'],
        d.startup.steamWebHelperOff,
      ),
      steamAutoStart: _bool(
        startup['steamAutoStart'],
        d.startup.steamAutoStart,
      ),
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

