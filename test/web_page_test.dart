import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tintcade/pages/reader.dart';
import 'package:tintcade/platform.dart' show PlatformExceptionText;
import 'package:tintcade/steam.dart';
import 'package:tintcade/widgets.dart';

const _cdn = 'https://images.steamusercontent.com/ugc';

/// Answers from [pages] and notes what was asked for.
WebPageRead _site(Map<String, String> pages, [List<String>? asked]) =>
    (url, {cookies = const {}}) async {
      asked?.add('$url');
      final body = pages['$url'];
      return (status: body == null ? 404 : 200, body: body ?? '', url: url);
    };

void main() {
  test('only reads addresses of the web', () {
    expect(webPageUrl('http://example.org/a?b=1'), 'https://example.org/a?b=1');
    expect(
      webPageUrl(
        'https://steamcommunity.com/linkfilter/?u=https%3A%2F%2Fexample.org%2F',
      ),
      'https://example.org/',
    );
    for (final address in [
      '', 'steam://run/1', 'file:///etc/passwd', 'https://localhost/',
      'https://192.168.1.1/', 'http://127.0.0.1:8080/', 'https://[::1]/',
      'https://router.lan/', 'https://a:b@example.org/', 'javascript:alert(1)',
      'https://steamcommunity.com/linkfilter/?u=http%3A%2F%2F10.0.0.1%2F', //
    ]) {
      expect(webPageUrl(address), '', reason: address);
    }
  });

  test('finds people by code, id, address and name', () {
    const mira = 'https://steamcommunity.com/profiles/76561197960265729';
    expect(steamPersonAddress(' 1 '), startsWith(mira));
    expect(steamPersonAddress('76561197960265729'), startsWith(mira));
    expect(
      steamPersonAddress('steamcommunity.com/id/mira'),
      'https://steamcommunity.com/id/mira',
    );
    expect(steamPersonAddress('mira & co'), endsWith('#text=mira%20%26%20co'));
    expect(steamPersonAddress(''), '');
  });

  test('people of one name', () {
    final page = parseSteamPeopleSearch(
      'https://steamcommunity.com/search/users/',
      'Mira',
      jsonEncode({
        'success': 1,
        'html':
            '<div class="search_row"><div class="avatarMedium">'
            '<a href="https://steamcommunity.com/id/mira">'
            '<img src="https://avatars.fastly.steamstatic.com/m.jpg"></a></div>'
            '<div class="searchPersonaInfo">'
            '<a class="searchPersonaName" href="https://steamcommunity.com/id/mira">'
            'Mira</a><br>Mira M.<br>Norway</div></div>',
      }),
    );
    final row = page.blocks.single;
    expect((row.type, row.text), ('row', 'Mira'));
    expect(row.url, 'https://steamcommunity.com/id/mira');
    expect(row.image, 'https://avatars.fastly.steamstatic.com/m.jpg');
    expect(row.detail, contains('Norway'));
    expect(
      () => parseSteamPeopleSearch('', 'x', '{"success":1,"html":""}'),
      throwsA(isA<Exception>()),
    );
  });

  test('a picture of the community', () {
    final page = parseSteamFile('5', '''
<div class="actualmediactn"><img src="$_cdn/1/full/"></div>
<div class="workshopItemTitle">Harbour</div>
<div class="nonScreenshotDescription">"At dusk"</div>
<div class="creatorsBlock"><div class="friendBlock" data-miniprofile="1">
<img src="https://avatars.fastly.steamstatic.com/m.jpg">
<div class="friendBlockContent">Mira<br><span>Online</span></div></div></div>''')!;
    expect(page.title, 'Harbour');
    expect(page.blocks.first.type, 'img');
    expect(page.blocks.first.text, startsWith('$_cdn/1/full'));
    expect(page.blocks[1].text, 'At dusk');
    expect(page.blocks[2].text, 'Mira');
    expect(page.blocks[2].url, contains('/profiles/76561197960265729'));
    expect(parseSteamFile('5', '<p>gone</p>'), isNull);
  });

  test('a group and what it announced', () {
    const url = 'https://steamcommunity.com/groups/lamps';
    final page = parseSteamGroup(url, '''
<div class="grouppage_header_name">Lamplighters
<span class="grouppage_header_abbrev">LAMP</span></div>
<div class="group_summary"><h1>Welcome</h1>
<div class="formatted_group_summary">We light lamps.</div></div>
<div class="membercounts"><div class="membercount members"><span class="count">1,204</span>
<span class="label">Members</span></div></div>''')!;
    expect(page.title, 'Lamplighters');
    expect(page.author, contains('1,204'));
    expect(page.blocks.map((block) => block.text), [
      'Welcome', 'We light lamps.', 'Announcements', 'Discussions', //
    ]);

    const rss = '''<rss><channel><title>x</title><item>
<title>Meeting &amp; cake</title><link><![CDATA[$url/announcements/detail/77]]></link>
<pubDate>Mon, 01 Dec 2025 10:00:00 +0000</pubDate>
<description><![CDATA[<p>At the pier.</p>]]></description></item></channel></rss>''';
    final list = parseSteamGroupPosts(url, rss);
    expect(list.blocks.single.text, 'Meeting & cake');
    expect(list.blocks.single.url, '$url/announcements/detail/77');
    final post = parseSteamGroupPosts(url, rss, wanted: '77');
    expect(post.blocks.single.text, 'At the pier.');
    expect(
      () => parseSteamGroupPosts(url, rss, wanted: '78'),
      throwsA(isA<Exception>()),
    );
  });

  test('an inventory counts what is there twice', () {
    const url = 'https://steamcommunity.com/id/mira/inventory/';
    final page = parseSteamInventory(
      url,
      jsonEncode({
        'total_inventory_count': 3,
        'more_items': 1,
        'last_assetid': '9',
        'assets': [
          {'classid': '1', 'instanceid': '0', 'amount': '1'},
          {'classid': '1', 'instanceid': '0', 'amount': '1'},
          {'classid': '2', 'instanceid': '0', 'amount': '1'},
        ],
        'descriptions': [
          {'classid': '1', 'instanceid': '0', 'name': 'Lamp', 'icon_url': 'a'},
          {'classid': '2', 'instanceid': '0', 'name': 'Oil', 'type': 'Rare'},
        ],
      }),
    );
    expect(page.blocks.map((block) => block.text), [
      '2 × Lamp', 'Oil', 'Next page', //
    ]);
    expect(page.blocks.last.url, '$url?start=9');
    expect(() => parseSteamInventory(url, 'null'), throwsA(isA<Exception>()));
  });

  test('a store page with prices of the country', () async {
    final asked = <String>[];
    final read = await fetchWebPage(
      'https://store.steampowered.com/app/480/Lantern/',
      country: 'NO',
      read: _site({
        'https://store.steampowered.com/api/appdetails?appids=480&l=english&cc=NO':
            jsonEncode({
          '480': {
            'success': true,
            'data': {
              'name': 'Lantern Coast',
              'developers': ['Fogwick'],
              'short_description': 'Light it.',
              'price_overview': {
                'discount_percent': 50,
                'initial_formatted': '200 kr',
                'final_formatted': '100 kr',
              },
              'about_the_game': '<h2>Story</h2><p>Dusk.</p>',
            },
          },
        }),
        steamPlayersUrl(480): '{"response":{"player_count":12345}}',
      }, asked),
    );
    expect(read.page.title, 'Lantern Coast');
    expect(read.page.author, contains('12,345 playing now'));
    expect(
      read.page.blocks.map((block) => block.text),
      containsAll(['100 kr  (−50%, was 200 kr)', 'Guides', 'Story', 'Dusk.']),
    );
    expect(asked, hasLength(2));
  });

  test('the games of a player', () async {
    const url = 'https://steamcommunity.com/profiles/76561197960265729/games/';
    Map<int, Object>? sent;
    final page = await steamGamesPage(
      url,
      '76561197960265729',
      call: (method, fields) async {
        // What is sent has to be something that can be written.
        sent = protoDecode(protoEncode(fields));
        return protoDecode(protoEncode({
          1: 1,
          2: {1: 480, 2: 'Lantern Coast', 4: 90},
        }));
      },
    );
    expect(sent, {
      1: [76561197960265729],
      2: [1],
      3: [1],
    });
    expect(page.author, '1 game · 1 hour');
    expect(page.blocks.single.text, 'Lantern Coast');
    expect(page.blocks.single.detail, '1.5 hours');

    Future<String> fails(Object error) async {
      try {
        await steamGamesPage(url, '1', call: (_, _) async => throw error);
        return '';
      } catch (shown) {
        return '$shown';
      }
    }

    expect(await fails(SteamServiceError(15)), contains('does not show'));
    expect(
      await fails(PlatformExceptionText('Steam is not running.')),
      contains('not running'),
    );
  });

  test('says when a page needs a login or is not there', () async {
    for (final url in [
      'https://store.steampowered.com/cart',
      'https://steamdb.info/sales/',
      'https://example.org/missing',
      'https://10.0.0.1/',
    ]) {
      final asked = <String>[];
      await expectLater(
        fetchWebPage(url, read: _site(const {}, asked)),
        throwsA(isA<Exception>()),
        reason: url,
      );
      expect(asked, url.contains('missing') ? [url] : isEmpty);
    }
  });

  test('any other site is an article', () async {
    const url = 'https://example.org/post';
    final read = await fetchWebPage(url, read: _site({
      url: '<html><head><title>Lamps</title></head><body><nav>Menu</nav>'
          '<article><h1>Lamps</h1><p>Seed oil burns slower in the rain than '
          'whale oil does, says the keeper of the lighthouse.</p>'
          '<script>track()</script></article></body></html>',
    }));
    expect(read.page.title, 'Lamps');
    final text = read.page.blocks.map((block) => block.text).join(' ');
    expect(text, contains('Seed oil'));
    expect(text, isNot(contains('track')));
  });

  testWidgets('pages open inside, with a way back', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1100, 760));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final opened = <String>[];
    final links = readerLinks;
    final (page, profile) = (links.page, links.profile);
    addTearDown(() => links
      ..page = page
      ..profile = profile);
    links.page = (url, {country = ''}) async {
      opened.add(url);
      return SteamWebPage(OverlayPage(
        title: url.endsWith('/a') ? 'First' : 'Second',
        url: url,
        blocks: const [
          OverlayBlock('p', 'Something to read'),
          OverlayBlock('row', 'More', url: 'https://example.org/b'),
        ],
      ));
    };
    await tester.pumpWidget(MaterialApp(
      home: Builder(
        builder: (context) => CssButton(
          label: 'Open',
          onTap: () => openInside(context, 'https://example.org/a'),
        ),
      ),
    ));
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    expect(find.text('First'), findsWidgets);
    await tester.tap(find.text('More'));
    await tester.pumpAndSettle();
    expect(find.text('Second'), findsWidgets);
    expect(opened, ['https://example.org/a', 'https://example.org/b']);
    await tester.tap(find.bySemanticsLabel('Back'));
    await tester.pumpAndSettle();
    expect(find.text('First'), findsWidgets);
  });
}
