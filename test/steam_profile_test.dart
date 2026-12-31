import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:tintcade/steam.dart';

const _cdn = 'https://shared.fastly.steamstatic.com/community_assets/images';

String _page(String inside) =>
    '''
<!DOCTYPE html><html><head><title>Steam Community :: Mira</title>
<script>var x = "<div class='actual_persona_name'>no</div>";</script></head>
<body class="flat_page profile_page has_profile_background"
  style="background-image: url( '$_cdn/items/10/back.jpg' );">
<!-- <div class="actual_persona_name">not this</div> -->
$inside
</body></html>''';

const _header =
    '''
<div class="profile_header">
 <div class="playerAvatar profile_header_size in-game">
  <div class="playerAvatarAutoSizeInner">
   <div class="profile_avatar_frame"><picture>
     <source srcset="$_cdn/items/20/moving.png"><img src="$_cdn/items/20/frame.png">
   </picture></div>
   <picture><img srcset="https://avatars.fastly.steamstatic.com/face_full.jpg"></picture>
  </div>
 </div>
 <span class="actual_persona_name">Mira &amp; co</span>
 <div class="header_real_name ellipsis"><bdi>Mira M.</bdi>
  <div class="header_location"><img src="https://x.steamstatic.com/no.gif">Oslo, Norway</div></div>
 <div class="profile_summary">Hello<br>there
  <img class="emoticon" src="https://community.fastly.steamstatic.com/economy/emoticon/heart"></div>
 <div class="persona_level">Level <span class="friendPlayerLevelNum">42</span></div>
 <a class="favorite_badge" href="https://steamcommunity.com/id/mira/badges/1">
  <img class="badge_icon small" src="https://community.fastly.steamstatic.com/b.png">
  <div class="name ellipsis">Years of Service</div><div class="xp">300 XP</div></a>
</div>
<div class="profile_in_game persona in-game">
 <div class="profile_in_game_header">Currently In-Game</div>
 <div class="profile_in_game_name">Lantern Coast</div></div>
''';

void main() {
  test('who a profile belongs to', () {
    final page = parseSteamProfilePage(_page(_header))!;
    expect(page['name'], 'Mira & co');
    expect(page['avatar'], 'https://avatars.fastly.steamstatic.com/face_full.jpg');
    expect(page['frame'], '$_cdn/items/20/frame.png');
    expect(page['background'], '$_cdn/items/10/back.jpg');
    expect(page['realName'], 'Mira M.');
    expect(page['location'], 'Oslo, Norway');
    expect(page['summary'], 'Hello\nthere \uFFFC');
    expect(page['summaryPictures'], hasLength(1));
    expect(page['level'], 42);
    expect(page['badge'], containsPair('title', 'Years of Service'));
    expect(page['status'], 'Currently In-Game');
    expect(page['state'], 'ingame');
    expect(page['game'], 'Lantern Coast');
    expect(page['private'], '');
  });

  test('pages that are not a profile', () {
    expect(parseSteamProfilePage('<title>Error</title>'), isNull);
    expect(parseSteamProfilePage(''), isNull);
    // Steam shows no name for one that is "0".
    final unnamed = parseSteamProfilePage(
      '<span class="actual_persona_name"></span>',
    );
    expect(unnamed?['name'], '');
    // Tags that are never closed or never opened.
    final odd = parseSteamProfilePage(
      '</div><div><p><span class="actual_persona_name">A</div></p></section>',
    )!;
    expect(odd['name'], 'A');
    expect(odd['sections'], isEmpty);
  });

  test('showcases, activity and comments', () {
    final page = parseSteamProfilePage(
      _page('''
$_header
<div class="profile_customization">
 <div class="profile_customization_header">Achievement Showcase</div>
 <div class="profile_customization_block"><div class="achievement_showcase">
  <div class="showcase_slot showcase_achievement  rare"
   data-tooltip-html="&lt;div class=&quot;achievement_tooltip_name&quot;&gt;Keep off&lt;/div&gt;&lt;div class=&quot;achievement_tooltip_desc&quot;&gt;Cross it.&lt;/div&gt;">
   <a href="https://steamcommunity.com/id/mira/achievements/220"><img src="$_cdn/apps/220/a.jpg"></a></div>
  <div class="showcase_stat"><div class="value">3,514</div><div class="label">Achievements</div></div>
 </div></div></div>
<div class="profile_customization">
 <div class="profile_customization_header">Artwork Showcase</div>
 <div class="screenshot_showcase">
  <div class="screenshot_showcase_primary showcase_slot">
   <a class="screenshot_showcase_screenshot" href="https://steamcommunity.com/sharedfiles/filedetails/?id=1">
    <img src="https://images.steamusercontent.com/ugc/1/2/?imw=5000"></a>
   <div class="screenshot_showcase_itemname">Harbour</div></div></div></div>
<div class="profile_customization">
 <div class="profile_recentgame_header profile_customization_header">
  <div class="recentgame_recentplaytime"><div>36.3 hours past 2 weeks</div></div><div>Recent Activity</div></div>
 <div class="recent_game"><div class="game_info">
  <div class="game_info_cap"><a href="https://steamcommunity.com/app/220"><img class="game_capsule" src="$_cdn/apps/220/c.jpg"></a></div>
  <div class="game_info_details">1,430 hrs on record<br>last played on 29 Dec</div>
  <div class="game_name"><a href="https://steamcommunity.com/app/220">Half-Life 2</a></div></div>
  <span class="game_info_achievement_summary"><a href="#">1,077 / 1,188 Achievements</a><span class="num_rare">22 Rare</span></span>
 </div></div>
<div class="profile_customization"><div class="profile_customization_header">Empty</div></div>
<div class="commentthread_comment">
 <div class="commentthread_comment_avatar"><a href="https://steamcommunity.com/id/ines"><img src="https://avatars.fastly.steamstatic.com/i.jpg"></a></div>
 <a class="commentthread_author_link" data-miniprofile="1"><bdi>Ines</bdi></a>
 <div class="commentthread_comment_timestamp" data-timestamp="1370157709">2 Jun</div>
 <div class="commentthread_comment_text" id="comment_content_846954921901323573">+rep &lt;3</div></div>
'''),
    )!;
    final [showcase, artwork, activity] = page['sections'] as List;
    expect(showcase['small'], [
      {
        'image': '$_cdn/apps/220/a.jpg',
        'title': 'Keep off',
        'text': 'Cross it.',
        'url': 'https://steamcommunity.com/id/mira/achievements/220',
        'rare': true,
      },
    ]);
    expect(showcase['stats'], [
      {'value': '3,514', 'label': 'Achievements'},
    ]);
    expect(artwork['large'].single['title'], 'Harbour');
    // Not the picture in its full size.
    expect(artwork['large'].single['image'], contains('imw=1024'));
    expect(activity['title'], 'Recent Activity');
    expect(activity['note'], '36.3 hours past 2 weeks');
    expect(activity['games'].single, {
      'title': 'Half-Life 2',
      'image': '$_cdn/apps/220/c.jpg',
      'url': 'https://steamcommunity.com/app/220',
      'text': '1,430 hrs on record\nlast played on 29 Dec',
      'done': 1077,
      'total': 1188,
      'achievements': '1,077 / 1,188 Achievements · 22 Rare',
      'icons': isEmpty,
      'more': '',
    });
    expect(page['comments'], [
      {
        'gid': '846954921901323573',
        'name': 'Ines',
        'id': '76561197960265729',
        'image': 'https://avatars.fastly.steamstatic.com/i.jpg',
        'text': '+rep <3',
        'pictures': isEmpty,
        'time': 1370157709,
      },
    ]);
  });

  test('links only lead to Steam', () {
    final page = parseSteamProfilePage(
      _page('''
$_header
<div class="profile_group"><img src="http://example.com/a.png">
 <a href="javascript:alert(1)">Bad</a></div>
<div class="profile_group"><a href="https://steamcommunity.com.example.com/">Worse</a></div>
'''),
    )!;
    for (final group in page['groups'] as List) {
      expect(group['url'], '');
      expect(group['image'], '');
    }
  });

  test('what only friends can see', () async {
    final asked = <String>[];
    final more = await steamProfileForFriends(
      '76561197960265729',
      call: (method, fields) async {
        asked.add(method);
        return switch (method) {
          'Player.GetProfileItemsEquipped' => {
            1: [
              protoEncode({2: 'items/1/aa.jpg', 3: 'items/1/bb.jpg'}),
            ],
            3: [
              protoEncode({2: '../../evil.png'}),
            ],
          },
          _ => {
            1: [2],
            2: <Uint8List>[
              protoEncode({1: 10, 2: 'Old', 4: 60, 11: 5}),
              protoEncode({1: 20, 2: 'New', 3: 90, 4: 600, 11: 9}),
              protoEncode({1: 30, 2: 'Never', 4: 0}),
            ],
          },
        };
      },
    );
    expect(asked, hasLength(2));
    expect(more['background'], '$_cdn/items/1/bb.jpg');
    expect(more['frame'], '');
    final activity = (more['sections'] as List).single;
    expect(activity['note'], '1.5 hours past 2 weeks');
    expect([for (final game in activity['games']) game['title']], ['New', 'Old']);
    // Steam not answering is not an error.
    expect(
      await steamProfileForFriends('1', call: (_, _) async => throw 'gone'),
      {'frame': '', 'background': ''},
    );
  });
}
