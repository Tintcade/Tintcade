import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tintcade/steam.dart';

List<(String, String)> pairs(List<OverlayBlock> blocks) => [
  for (final block in blocks) (block.type, block.text),
];

void main() {
  test('joins achievement definitions with what the player has', () {
    final items = parseLocalAchievements(
      480,
      {
        '480': {
          'stats': {
            '1': {'type': 'INT', 'name': 'lamps'},
            '2': {
              'bits': {
                '0': {
                  'name': 'FIRST',
                  'display': {
                    'name': {'english': 'First light'},
                    'desc': {'english': 'Light a lamp'},
                    'icon': 'a.jpg',
                    'icon_gray': 'b.jpg',
                  },
                },
                '1': {
                  'name': 'ALL',
                  'display': {
                    'name': {'english': 'All lamps'},
                    'desc': {'english': 'Light every lamp'},
                    'icon': 'c.jpg',
                    'icon_gray': 'd.jpg',
                  },
                  'progress': {
                    'max_val': '50',
                    'value': {'operation': 'statvalue', 'operand1': 'lamps'},
                  },
                },
                '2': {
                  'name': 'SECRET',
                  'display': {
                    'name': {'english': 'Secret'},
                    'desc': {'english': 'The ending'},
                    'hidden': '1',
                  },
                },
              },
            },
          },
        },
      },
      {
        'cache': {
          '1': {'data': 41},
          '2': {
            'data': 1,
            'AchievementTimes': {'0': 1700000000},
          },
        },
      },
    );
    expect(items.map((item) => item.id), ['FIRST', 'ALL', 'SECRET']);
    expect(items[0].unlocked, isTrue);
    expect(items[0].unlockedAt, 1700000000);
    expect(items[0].icon, endsWith('/480/a.jpg'));
    expect((items[1].progress, items[1].goal), (41, 50));
    expect(items[1].icon, endsWith('/480/d.jpg'));
    expect(items[2].description, 'Hidden achievement');
    expect(nextAchievement(items)?.id, 'ALL');
  });

  test('keeps an unlock that only one source knows about', () {
    const local = [
      SteamOverlayAchievement(title: 'One'),
      SteamOverlayAchievement(title: 'Two', unlocked: true),
    ];
    const known = [SteamOverlayAchievement(title: 'One', unlocked: true)];
    expect(
      mergeAchievements(local, known).map((item) => item.unlocked),
      [true, true],
    );
    expect(mergeAchievements(const [], known), known);
    expect(nextAchievement(known), isNull);
  });

  test('lists screenshots newest first and stays inside the folder', () {
    final shots = parseSteamScreenshots('''
"screenshots"
{
  "480"
  {
    "0" { "filename" "480/screenshots/a.jpg" "thumbnail" "480/screenshots/thumbnails/a.jpg" "creation" "100" }
    "1" { "filename" "480/screenshots/b.jpg" "creation" "200" }
    "2" { "filename" "../../secret.jpg" "creation" "300" }
    "3" { "filename" "/etc/passwd" "creation" "400" }
  }
  "570" { "0" { "filename" "570/screenshots/c.jpg" "creation" "500" } }
}
''', 480, '/shots');
    expect(shots.map((shot) => shot.path), [
      '/shots/480/screenshots/b.jpg',
      '/shots/480/screenshots/a.jpg',
    ]);
    expect(shots[0].thumbnail, shots[0].path);
    expect(shots[1].thumbnail, '/shots/480/screenshots/thumbnails/a.jpg');
  });

  test('lists subscriptions newest first', () {
    expect(
      parseSteamSubscriptions('''
"subscribedfiles"
{
  "count" "3"
  "0" { "publishedfileid" "11" "time_subscribed" "100" }
  "1" { "publishedfileid" "22" "time_subscribed" "200" }
  "2" { "publishedfileid" "x&y" "time_subscribed" "300" }
}
'''),
      ['22', '11'],
    );
  });

  test('shows notes from Steam as plain text', () {
    final notes = parseSteamNotes(
      jsonEncode({
        'notes': [
          {'title': 'Route', 'content': '[p]Go [b]left[/b][/p][list][*]Lamp[/*][/list]'},
          {'title': 'Empty', 'content': ''},
        ],
      }),
    );
    expect(notes, hasLength(1));
    expect(notes[0].title, 'Route');
    expect(notes[0].text, 'Go left\n• Lamp');
  });

  test('describes play time and the last session', () {
    expect(overlayDuration(45), '45 min');
    expect(overlayDuration(120), '2 h');
    expect(overlayDuration(760), '12 h 40 min');
    final now = DateTime(2026, 6, 15, 0, 30);
    String last(DateTime date) =>
        overlayLastSession(date.millisecondsSinceEpoch ~/ 1000, now);
    expect(last(DateTime(2026, 6, 15)), 'Last session today');
    expect(last(DateTime(2026, 6, 14, 23)), 'Last session yesterday');
    expect(last(DateTime(2026, 6, 5)), 'Last session 10 days ago');
    expect(last(DateTime(2026, 5, 10)), 'Last session 1 month ago');
    expect(last(DateTime(2024, 1, 1)), 'Last session 2 years ago');
  });

  test('keeps settings and notes, one save after the other', () async {
    final directory = await Directory.systemTemp.createTemp('overlay-store-');
    addTearDown(() => directory.delete(recursive: true));
    final store = OverlayStore(directory);
    expect(store.readState(), isEmpty);
    expect(store.readNotes(480), isEmpty);
    store
      ..writeNote(480, 'old')
      ..writeNote(480, '# New')
      ..writeState({'shortcut': '<Control>O', 'opacity': 0.5});
    await store.flush();
    expect(store.readNotes(480), [(id: '', text: '# New')]);
    expect(store.readNotes(570), isEmpty);
    expect(store.readState()['opacity'], 0.5);
    expect(savedOverlayShortcut(store.readState()), '<Control>O');
    expect(savedOverlayShortcut(const {}), isNull);
  });

  test('keeps several notes for a game and deletes empty ones', () async {
    final directory = await Directory.systemTemp.createTemp('overlay-notes-');
    addTearDown(() => directory.delete(recursive: true));
    final store = OverlayStore(directory);
    expect(store.readNotes(480), isEmpty);
    store
      ..writeNote(480, '# First')
      ..writeNote(480, '# Second', id: '2')
      ..writeNote(4801, '# Another game')
      ..writeNote(480, 'outside', id: '../2');
    await store.flush();
    File('${directory.path}/overlay-notes/480-2.md')
        .setLastModifiedSync(DateTime.now().add(const Duration(minutes: 1)));
    expect(store.readNotes(480), [
      (id: '2', text: '# Second'),
      (id: '', text: '# First'),
    ]);
    await store.writeNote(480, '', id: '2');
    await store.writeNote(480, '', id: '3');
    expect(store.readNotes(480), [(id: '', text: '# First')]);
  });

  test('reads how many players have an achievement', () {
    expect(
      parseAchievementRates(
        '{"achievementpercentages":{"achievements":['
        '{"name":"A","percent":"12.5"},{"name":"B","percent":3},'
        '{"name":"C"},{"percent":"1"}]}}',
      ),
      {'A': 12.5, 'B': 3.0},
    );
    expect(parseAchievementRates('{}'), isEmpty);
    const item = SteamOverlayAchievement(id: 'A', title: 'First');
    expect(item.toJson().containsKey('rate'), isFalse);
    expect(item.copyWith(rate: 12.5).toJson()['rate'], 12.5);
  });

  test('splits a page into blocks and drops scripts', () {
    final blocks = parseOverlayBlocks(
      '<div class="bb_h1">Harbour &amp; town</div>First<br>second<br><br>third'
      '<script>alert("x")</script>'
      '<ul class="bb_ul"><li><b>One</b></li><li>Two</li></ul>'
      '<img src="https://images.steamusercontent.com/ugc/1/A/?imw=5000&amp;x=1">'
      '<img src="http://example.com/a.png">'
      '<img class="emoticon" src="https://example.com/smile.png">',
    );
    expect(pairs(blocks), [
      ('h', 'Harbour & town'),
      ('p', 'First\nsecond'),
      ('p', 'third'),
      ('li', 'One'),
      ('li', 'Two'),
      (
        'img',
        'https://images.steamusercontent.com/ugc/1/A/'
            '?imw=1024&ima=fit&impolicy=Letterbox&letterbox=false',
      ),
    ]);
    expect(htmlText('&#8364; &#x41; &bogus; &#xD800;'), '€ A &bogus; ');
  });

  test('reads the markup of announcements', () {
    expect(
      pairs(
        parseOverlayBlocks(
          steamBbCodeToHtml(
            '[h2]Fixes[/h2][list][*]A [url=https://x.y]link[/url][/*][/list]'
            r'[p]Use \[brackets][/p]'
            '[img]{STEAM_CLAN_IMAGE}/1/a.png[/img]',
          ),
        ),
      ),
      [
        ('h', 'Fixes'),
        ('li', 'A link'),
        ('p', 'Use [brackets]'),
        ('img', 'https://clan.fastly.steamstatic.com/images/1/a.png'),
      ],
    );
  });

  test('reads guides', () {
    final guides = parseSteamGuideList('''
<a class="workshopItemCollection ugc" href="x" data-publishedfileid="77">
<img class="workshopItemPreviewImage aspect" src="https://images.steamusercontent.com/ugc/2/B/">
<div class="workshopItemTitle">Every &quot;lamp&quot;</div>
<div class="workshopItemShortDesc">All of <div>them</div></div>
<span class="workshopItemAuthorName x">by&nbsp;<a>Kestrel</a></span></a>
<a class="workshopItemCollection ugc" data-publishedfileid="78"></a>
''');
    expect(guides, hasLength(1));
    expect(guides[0].id, '77');
    expect(guides[0].title, 'Every "lamp"');
    expect(guides[0].text, 'All of them');
    expect(guides[0].image, contains('imw=128'));

    final guide = parseSteamGuide('77', '''
<div class="workshopItemTitle">Every lamp</div>
<div class="guideTopDescription">Intro</div>
<div class="guide subSections">
<div class="subSection detailBox"><div class="subSectionTitle">Harbour</div>
<div class="subSectionDesc">Turn <div>left</div></div></div></div>
''')!;
    expect(guide.url, steamGuideUrl('77'));
    expect(pairs(guide.blocks), [
      ('p', 'Intro'),
      ('h', 'Harbour'),
      ('p', 'Turn'),
      ('p', 'left'),
    ]);
    expect(parseSteamGuide('77', '<html>Sorry</html>'), isNull);
  });

  test('reads discussions', () {
    final topics = parseSteamTopics('''
<div class="forum_topic  sticky" id="a">
<a class="forum_topic_overlay" href="https://steamcommunity.com/app/480/discussions/0/1/"></a>
<div class="forum_topic_reply_count"><img> 1,204</div>
<div class="forum_topic_op">Juno</div>
<div class="forum_topic_name "><span class="forum_topic_label">PINNED: </span>Rules</div></div>
<div class="forum_topic " id="b"><a class="forum_topic_overlay" href="https://evil.example/"></a>
<div class="forum_topic_name ">Bad</div></div>
''');
    expect(topics, hasLength(1));
    expect(topics[0].title, 'Rules');
    expect((topics[0].replies, topics[0].pinned), (1204, true));

    final topic = parseSteamTopic('https://steamcommunity.com/t', '''
<a class="hoverunderline forum_op_author" href="x">Juno</a>
<div id="forum_op_topic_1">Which oil?</div><div id="forum_op_content_1">I tried two.</div>
<a class="commentthread_author_link" href="y"><bdi>Pavel</bdi></a>
<div class="commentthread_comment_text" id="comment_content_5">Seed oil.</div>
''')!;
    expect(topic.author, 'By Juno');
    expect(pairs(topic.blocks), [
      ('p', 'I tried two.'),
      ('by', 'Pavel'),
      ('p', 'Seed oil.'),
    ]);
  });

  test('reads news, Workshop items and presence', () {
    final news = parseSteamNews(
      jsonEncode({
        'appnews': {
          'newsitems': [
            {'title': 'Patch', 'url': 'http://a.b/1', 'date': 5, 'contents': '[b]Hi[/b]'},
            {'title': 'No link', 'url': 'javascript:1'},
          ],
        },
      }),
    );
    expect(news, hasLength(1));
    expect(news[0].url, 'https://a.b/1');
    expect(pairs(news[0].page.blocks), [('p', 'Hi')]);

    expect(parseSteamWorkshop('<html></html>'), isEmpty);
    expect(
      parsePublishedFiles(
        '{"response":{"publishedfiledetails":'
        '[{"publishedfileid":"9","title":"Bigger map"},{"publishedfileid":"8"}]}}',
      ),
      [(id: '9', title: 'Bigger map', subscribed: true)],
    );

    expect(
      parseSteamPresence(
        '<span class="persona in-game">A</span>'
        '<span class="miniprofile_game_name">Lamps &amp; oil</span>',
      ),
      (state: 'ingame', game: 'Lamps & oil'),
    );
    expect(
      parseSteamPresence('<span class="persona offline">A</span>')?.state,
      'offline',
    );
    expect(parseSteamPresence('<html></html>'), isNull);
  });
}
