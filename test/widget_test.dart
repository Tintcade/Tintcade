import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:tintcade/config.dart';
import 'package:tintcade/steam.dart';

void main() {
  group('config', () {
    test('defaults_round_trip', () {
      final raw = Config.defaultConfig.toJson();
      expect(raw.keys.toList(), [
        'version',
        'firstSetupCompleted',
        'accounts',
        'library',
        'appearance',
        'home',
        'sound',
        'couchMode',
        'startup',
        'assistant',
        'downloadHours',
        'friendNotices',
        'wishNotices',
        'epicLimit',
        'checkUpdates',
        'language',
        'mutedNotices',
      ]);
      expect(normalizeConfig(raw).toJson(), raw);
      expect(normalizeConfig(jsonDecode(jsonEncode(raw))).toJson(), raw);
    });

    test('bad_values', () {
      final config = normalizeConfig({
        'firstSetupCompleted': 'yes',
        'accounts': {
          'stores': ['Steam', 'Unknown', 'Epic', 'Steam'],
        },
        'appearance': {
          'theme': 'Neon',
          'gameBackgroundMode': 'Giant',
          'accentSource': 'Custom color',
          'customColor': '#123456',
          'wallpaper': {'name': 'x' * 200, 'color': 'oops'},
        },
        'library': {'hideUninstalled': 1},
        'home': {'tileSize': 'Huge', 'backgroundMusic': false},
        'sound': {'uiSounds': 'no'},
        'couchMode': {'volume': 999, 'startInCouchMode': true},
        'startup': {'whenGameLaunches': 'Explode'},
        'version': 42,
      });
      expect(config.version, 1);
      expect(config.firstSetupCompleted, isFalse);
      expect(config.stores, ['Steam', 'Epic']);
      expect(config.appearance.theme, 'System');
      expect(config.appearance.gameBackgroundMode, 'Card');
      expect(config.appearance.accentSource, 'Custom color');
      expect(config.appearance.customColor, '#123456');
      expect(config.appearance.wallpaper.name.length, 80);
      expect(config.appearance.wallpaper.color, '#d3bcfd');
      expect(config.library.hideUninstalled, isFalse);
      expect(config.home.tileSize, 'Medium');
      expect(config.home.backgroundMusic, isFalse);
      expect(config.soundUiSounds, isFalse);
      expect(config.volume, 100);
      expect(config.startInCouchMode, isTrue);
      expect(config.startup.whenGameLaunches, 'Minimize launcher');
    });

    test('legacy_big_picture', () {
      final config = normalizeConfig({
        'bigPicture': {
          'volume': 33,
          'startInBigPicture': true,
          'bigArt': true,
          'steamControls': false,
          'vibration': false,
          'screen': 'HDMI-A-1',
          'resolution': '1920x1080; reboot',
          'screenAsked': true,
          'screensaver': 20,
        },
      });
      expect(config.volume, 33);
      expect(config.startInCouchMode, true);
      expect(config.bigArt, true);
      expect(config.steamControls, false);
      expect(config.vibration, false);
      expect(Config.defaultConfig.vibration, true);
      expect(config.tvScreen, 'HDMI-A-1');
      expect(config.tvResolution, '');
      expect(config.tvAsked, true);
      expect(
          normalizeConfig(config.copyWith(tvResolution: '1920x1080').toJson())
              .tvResolution,
          '1920x1080');
      expect(Config.defaultConfig.steamControls, true);
      expect(config.screensaver, 20);
      final saved = config.toJson();
      expect(saved.containsKey('bigPicture'), false);
      expect(normalizeConfig(saved).startInCouchMode, true);
    });

    test('legacy_background_flag', () {
      final config = normalizeConfig({
        'appearance': {'useGameBackground': true},
      });
      expect(config.appearance.gameBackgroundMode, 'Full window');
      final off = normalizeConfig({
        'appearance': {'useGameBackground': false},
      });
      expect(off.appearance.gameBackgroundMode, 'Card');
    });
  });

  group('steam', () {
    test('credentials_and_percent_coding', () {
      const id = '76561198000000000';
      final encoded = percentEncode('$id||token value');
      final creds = steamCredentials(encoded);
      expect(creds, (id, 'token value'));
      expect(steamCredentials('not-a-cookie'), isNull);
      expect(steamCredentials('$id||'), isNull);
      expect(percentDecode('a%20b+c%7C%7Cd'), 'a b c||d');
    });

    test('xml_and_description', () {
      expect(
        tagValue('<profile><steamID><![CDATA[Test &amp; Co]]></steamID></profile>',
            'steamID'),
        'Test & Co',
      );
      expect(
        cleanDescription('<p>Hello\u00a0<b>world</b></p>\n\n  <br>'),
        'Hello world',
      );
    });

    test('owned_games', () {
      final body = jsonEncode({
        'response': {
          'game_count': 2,
          'games': [
            {
              'appid': 20,
              'name': 'Zeta',
              'playtime_forever': 90,
              'img_icon_url': 'abc',
              'rtime_last_played': 1700000000,
            },
            {
              'appid': 10,
              'name': 'Alpha',
              'playtime_forever': 0,
              'img_icon_url': '',
              'rtime_last_played': 0,
            },
            {'appid': -1, 'name': 'Bad'},
          ],
        },
      });
      final games = parseOwnedGames(body);
      expect(games.map((g) => g.appid).toList(), [10, 20]);
      expect(games[1].playtimeMinutes, 90);
      expect(games[1].lastPlayedAt, 1700000000);
      expect(games[1].icon,
          'https://media.steampowered.com/steamcommunity/public/images/apps/20/abc.jpg');
      expect(games[0].icon, isNull);
      expect(games[0].lastPlayedAt, isNull);
      expect(
        () => parseOwnedGames('{"response":{}}'),
        throwsA(isA<Exception>()),
      );
    });

    test('store_details', () {
      final body = jsonEncode({
        '620': {
          'success': true,
          'data': {
            'short_description': '<p>Portal <b>two</b></p>',
            'genres': [
              {'description': 'Puzzle'},
              {'description': '  '},
            ],
            'achievements': {'total': 51},
          },
        },
      });
      final details = parseStoreDetails(620, body);
      expect(details.description, 'Portal two');
      expect(details.genres, ['Puzzle']);
      expect(details.achievementTotal, 51);
      expect(
        details.background,
        'https://shared.akamai.steamstatic.com/store_item_assets/steam/apps/620/library_hero.jpg',
      );
      expect(details.logo, isNotNull);
      expect(() => parseStoreDetails(1, '{}'), throwsA(isA<Exception>()));
    });

    test('family_games', () {
      final body = jsonEncode({
        'response': {
          'apps': [
            {
              'appid': 10,
              'name': 'Owned',
              'rt_playtime': 30,
              'owner_steamids': ['765'],
              'exclude_reason': 1,
            },
            {
              'appid': 11,
              'name': 'Shared',
              'rt_playtime': 5,
              'owner_steamids': ['111'],
              'exclude_reason': 0,
            },
            {
              'appid': 12,
              'name': 'Excluded',
              'owner_steamids': ['111'],
              'exclude_reason': 2,
            },
          ],
        },
      });
      final games = parseFamilyGames(body, '765');
      expect(games.map((g) => g.name).toList(), ['Owned', 'Shared']);
    });
  });
}
