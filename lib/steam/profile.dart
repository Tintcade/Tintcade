part of '../steam.dart';

/// An element of a page. Its children are elements and text.
class _Element {
  _Element(this.tag, this.attributes)
    : classes = (attributes['class'] ?? '').split(RegExp(r'\s+')).toSet();

  final String tag;
  final Map<String, String> attributes;
  final Set<String> classes;
  final List<Object> children = [];

  /// What is inside, in the order of the page.
  Iterable<_Element> get inside sync* {
    for (final child in children) {
      if (child is! _Element) continue;
      yield child;
      yield* child.inside;
    }
  }

  Iterable<_Element> all(String name) =>
      inside.where((element) => element.classes.contains(name));

  _Element? first(String name) => all(name).firstOrNull;

  /// Some pictures only have a place for sharp screens.
  String get picture {
    for (final image in inside.where((element) => element.tag == 'img')) {
      final source =
          image.attributes['data-delayed-image'] ??
          image.attributes['src'] ??
          image.attributes['srcset']?.trim().split(RegExp(r'[\s,]')).first;
      final url = overlayImageUrl(source ?? '');
      if (url.isNotEmpty) return url;
    }
    return '';
  }

  /// The picture, also when a script would put it there or it is a background.
  String get source {
    for (final element in [this, ...inside]) {
      final style = RegExp(
        r'''background-image:\s*url\(\s*['"]?([^'")]+)''',
      ).firstMatch(htmlText(element.attributes['style'] ?? ''))?[1];
      if (style != null) return overlayImageUrl(style, width: 512);
      if (element.tag == 'img' && element.attributes['src'] != null) {
        return overlayImageUrl(element.attributes['src']!);
      }
    }
    return '';
  }

  String get link => switch (tag) {
    'a' => _profileLink(attributes['href']),
    _ => _profileLink(
      inside.where((element) => element.tag == 'a').firstOrNull?.attributes[
          'href'],
    ),
  };

  String get text => rich().text;

  /// The text, with U+FFFC where a little picture goes.
  ({String text, List<String> pictures}) rich() {
    final out = StringBuffer();
    final pictures = <String>[];
    void add(_Element element) {
      for (final child in element.children) {
        if (child is String) {
          out.write(child.replaceAll(RegExp(r'\s+'), ' '));
        } else if (child is _Element) {
          final block = const {'div', 'p', 'li', 'blockquote'}
              .contains(child.tag);
          if (child.tag == 'br' || block) out.write('\n');
          if (child.classes.contains('emoticon')) {
            final url = overlayImageUrl(child.attributes['src'] ?? '');
            if (url.isNotEmpty) {
              out.write('\uFFFC');
              pictures.add(url);
            }
          }
          add(child);
          if (block) out.write('\n');
        }
      }
    }

    add(this);
    final text = htmlText(out.toString())
        .split('\n')
        .map((line) => line.trim())
        .join('\n')
        .replaceAll(RegExp(r'\n{3,}'), '\n\n')
        .trim();
    return (text: text, pictures: pictures);
  }
}

String _profileLink(String? address) {
  final uri = Uri.tryParse(htmlText(address ?? ''));
  final host = uri?.host ?? '';
  final steam =
      host == 'steamcommunity.com' ||
      host.endsWith('.steamcommunity.com') ||
      host == 'store.steampowered.com';
  return uri != null && uri.scheme == 'https' && steam ? uri.toString() : '';
}

final _htmlPiece = RegExp(
  r'<!--.*?-->|<(script|style)\b.*?</\1\s*>|'
  r'''<(/?)([a-zA-Z][a-zA-Z0-9]*)((?:[^>"']|"[^"]*"|'[^']*')*)>''',
  dotAll: true,
  caseSensitive: false,
);
final _htmlAttribute = RegExp(
  r'''([a-zA-Z_:][-\w:.]*)\s*=\s*(?:"([^"]*)"|'([^']*)')''',
);
const _emptyTags = {
  'area', 'br', 'col', 'embed', 'hr', 'img', 'input', 'link', 'meta', //
  'source', 'track', 'wbr',
};

_Element _parseHtml(String html) {
  final root = _Element('', const {});
  final open = [root];
  var at = 0;
  for (final piece in _htmlPiece.allMatches(html)) {
    if (piece.start > at) open.last.children.add(html.substring(at, piece.start));
    at = piece.end;
    final tag = piece[3]?.toLowerCase();
    if (tag == null) continue;
    if (piece[2] == '/') {
      final match = open.lastIndexWhere((element) => element.tag == tag);
      if (match > 0) open.length = match;
      continue;
    }
    final element = _Element(tag, {
      for (final entry in _htmlAttribute.allMatches(piece[4]!))
        entry[1]!.toLowerCase(): entry[2] ?? entry[3] ?? '',
    });
    open.last.children.add(element);
    // Nothing a person made is nested this deep.
    if (!_emptyTags.contains(tag) && open.length < 200) open.add(element);
  }
  if (at < html.length) open.last.children.add(html.substring(at));
  return root;
}

/// The name in a tooltip, and what it says below that.
(String, String) _tooltip(_Element element) {
  final html = element.attributes['data-tooltip-html'];
  if (html == null) {
    return (htmlText(element.attributes['data-tooltip-text'] ?? ''), '');
  }
  final inside = _parseHtml(htmlText(html));
  final name = inside.first('achievement_tooltip_name')?.text;
  if (name != null) {
    return (name, inside.first('achievement_tooltip_desc')?.text ?? '');
  }
  final lines = inside.text.split('\n').where((line) => line.isNotEmpty);
  return (lines.firstOrNull ?? '', lines.skip(1).join(' '));
}

Map<String, dynamic> _profilePicture(
  _Element element, {
  String title = '',
  String text = '',
}) {
  final (name, about) = _tooltip(element);
  return {
    'image': element.picture,
    'title': title.isNotEmpty ? title : name,
    'text': text.isNotEmpty ? text : about,
    'url': element.link,
    if (element.classes.contains('rare')) 'rare': true,
  };
}

List<Map<String, dynamic>> _profileStats(_Element element) => [
  for (final stat in element.all('showcase_stat'))
    if ((stat.first('value')?.text, stat.first('label')?.text) case (
      final value?,
      final label?,
    ))
      {'value': value, 'label': label},
];

/// A game with what the user did in it.
Map<String, dynamic> _profileGame(_Element game) {
  final summary = game.first('game_info_achievement_summary');
  final count = RegExp(
    r'([\d.,]+)\s*/\s*([\d.,]+)',
  ).firstMatch(summary?.text ?? '');
  int whole(String? digits) =>
      int.tryParse((digits ?? '').replaceAll(RegExp(r'\D'), '')) ?? 0;
  final name =
      game.first('game_name') ?? game.first('showcase_item_detail_title');
  final capsule = game.first('game_info_cap') ?? game.first('favorite_game_cap');
  return {
    'title': name?.text ?? '',
    'image': capsule?.picture ?? '',
    'url': name?.link ?? '',
    'text': game.first('game_info_details')?.text ?? '',
    if (count != null) ...{
      'done': whole(count[1]),
      'total': whole(count[2]),
      'achievements': [
        for (final part in summary!.inside)
          if (part.tag == 'a' || part.classes.contains('num_rare')) part.text,
      ].join(' · '),
    },
    'icons': [
      for (final icon in game.all('game_info_achievement'))
        if (icon.picture.isNotEmpty) _profilePicture(icon),
    ],
    'more': [
      for (final link in game.all('published_file_link')) link.text,
    ].join(' · '),
  };
}

/// One of the boxes people fill their profile with. What it shows decides how
/// it is drawn, so kinds Steam adds later work too.
Map<String, dynamic>? _profileSection(_Element box) {
  final note = box.first('recentgame_recentplaytime')?.text ?? '';
  final title = (box.first('profile_customization_header')?.text ?? '')
      .replaceFirst(note, '')
      .replaceAll('\n', ' ')
      .trim();
  final games = [
    ...box.all('recent_game'),
    ...box.all('favoritegame_showcase'),
  ];
  final large = <Map<String, dynamic>>[];
  final small = <Map<String, dynamic>>[];
  final wide = <Map<String, dynamic>>[];
  final group = box.first('favoritegroup_showcase');
  if (games.isEmpty && group == null) {
    for (final slot in box.all('showcase_slot').followedBy(
      box.all('showcase_achievement').where(
        (element) => !element.classes.contains('showcase_slot'),
      ),
    )) {
      if (slot.picture.isEmpty) continue;
      final artwork = slot.first('screenshot_showcase_screenshot') != null;
      final capsule = slot.first('game_capsule') != null;
      (artwork
              ? large
              : capsule
              ? wide
              : small)
          .add(
            _profilePicture(
              slot,
              title: slot.first('screenshot_showcase_itemname')?.text ?? '',
              text: slot.first('num_achievements')?.text ?? '',
            ),
          );
    }
  }
  final notes = [
    ...box.all('showcase_notes'),
    ...box.all('favoritegroup_description'),
  ].firstOrNull?.rich();
  var words = notes?.text ?? '';
  final stats = _profileStats(box);
  // Reviews, guides and whatever else is mostly text.
  if (words.isEmpty &&
      games.isEmpty &&
      large.isEmpty &&
      small.isEmpty &&
      wide.isEmpty &&
      stats.isEmpty) {
    words = box.first('profile_customization_block')?.text ?? '';
  }
  final empty =
      words.isEmpty &&
      games.isEmpty &&
      large.isEmpty &&
      small.isEmpty &&
      wide.isEmpty &&
      stats.isEmpty;
  if (empty) return null;
  final name = group?.first('favoritegroup_name');
  return {
    'title': title,
    'note': note,
    'text': words,
    'pictures': notes?.pictures ?? const [],
    'large': large,
    'wide': wide,
    'small': small,
    'stats': stats,
    'games': games.map(_profileGame).toList(),
    if (group != null)
      'group': {
        'title': name?.text ?? '',
        'image': group.first('favoritegroup_avatar')?.picture ?? '',
        'url': name?.link ?? '',
      },
  };
}

/// Everything on the page of a profile, or null when it is not one.
Map<String, dynamic>? parseSteamProfilePage(String html) {
  final page = _parseHtml(html);
  // Steam's page leaves it empty for some names, such as "0".
  final name = page.first('actual_persona_name')?.text;
  if (name == null) return null;
  final header = page.first('profile_header') ?? page;
  final avatar = header.first('playerAvatarAutoSizeInner');
  final frame = avatar?.first('profile_avatar_frame')?.picture ?? '';
  final pictures = [
    for (final element in avatar?.inside ?? const <_Element>[])
      if (element.tag == 'picture') element.picture,
  ];
  final background =
      RegExp(r"profile_animated_background.*?poster=[']?\x22?([^'\x22\s>]+)",
              dotAll: true)
          .firstMatch(html)?[1] ??
      RegExp(
        r"has_profile_background[^>]*background-image:\s*url\(\s*'?([^')\s]+)",
      ).firstMatch(html)?[1];
  final moving = page.first('profile_animated_background');
  final videos = [
    for (final element in moving?.inside ?? const <_Element>[])
      if (element.tag == 'source')
        overlayImageUrl(element.attributes['src'] ?? ''),
  ];
  final status = page.first('profile_in_game');
  final playing = status?.classes.contains('in-game') ?? false;
  final favorite = header.first('favorite_badge');
  final summary = header.first('profile_summary')?.rich();
  Iterable<_Element> badges(String place) =>
      page.first(place)?.all('profile_badges_badge') ?? const [];
  return {
    'name': name,
    'avatar':
        pictures.where((url) => url.isNotEmpty && url != frame).lastOrNull ??
        header.first('playerAvatar')?.picture ??
        '',
    'frame': frame,
    'background': overlayImageUrl(background ?? ''),
    'backgroundVideo':
        videos.where((url) => url.endsWith('.webm')).firstOrNull ??
        videos.where((url) => url.endsWith('.mp4')).firstOrNull ??
        '',
    'realName':
        header
            .first('header_real_name')
            ?.inside
            .where((element) => element.tag == 'bdi')
            .firstOrNull
            ?.text ??
        '',
    'location': header.first('header_location')?.text ?? '',
    'summary': summary?.text ?? '',
    'summaryPictures': summary?.pictures ?? const [],
    'level': int.tryParse(
          header.first('friendPlayerLevelNum')?.text ?? '',
        ) ??
        0,
    'status': status?.first('profile_in_game_header')?.text ?? '',
    'state': playing
        ? 'ingame'
        : status?.classes.contains('online') ?? false
        ? 'online'
        : 'offline',
    'game': status?.first('profile_in_game_name')?.text ?? '',
    'private': page.first('profile_private_info')?.text ?? '',
    if (favorite != null)
      'badge': {
        'image': favorite.picture,
        'title': favorite.first('name')?.text ?? '',
        'text': favorite.first('xp')?.text ?? '',
      },
    'counts': [
      for (final count in page.all('profile_count_link'))
        if (count.first('count_link_label') case final label?)
          {
            'label': label.text,
            'value': count.first('profile_count_link_total')?.text ?? '',
            'url': count.link,
          },
    ],
    'awards': badges('profile_awards').map(_profilePicture).toList(),
    'badges': badges('profile_badges').map(_profilePicture).toList(),
    'groups': [
      for (final group in page.all('profile_group'))
        {
          'title': [
            for (final link in group.inside)
              if (link.tag == 'a' && link.text.isNotEmpty) link.text,
          ].firstOrNull ??
              '',
          'text': group.first('profile_group_membercount')?.text ?? '',
          'image': group.picture,
          'url': group.link,
        },
    ],
    'friends': [
      for (final friend in page.all('friendBlock'))
        if (int.tryParse(friend.attributes['data-miniprofile'] ?? '')
            case final account?)
          {
            'id': '${_steamId64Base + account}',
            'name':
                friend.first('friendBlockContent')?.text.split('\n').first ??
                '',
            'text': friend.first('friendSmallText')?.text ?? '',
            'level':
                int.tryParse(friend.first('friendPlayerLevelNum')?.text ?? '') ??
                0,
            'image': friend.first('playerAvatar')?.picture ?? '',
          },
    ],
    'sections': page
        .all('profile_customization')
        .map(_profileSection)
        .nonNulls
        .toList(),
    'comments': [
      for (final comment in page.all('commentthread_comment'))
        if (comment.first('commentthread_comment_text')?.rich()
            case final words?)
          {
            'gid': RegExp(r'^comment_content_(\d+)$')
                    .firstMatch(
                      comment
                              .first('commentthread_comment_text')
                              ?.attributes['id'] ??
                          '',
                    )
                    ?.group(1) ??
                '',
            'name': comment.first('commentthread_author_link')?.text ?? '',
            'id': switch (int.tryParse(
              comment
                      .first('commentthread_author_link')
                      ?.attributes['data-miniprofile'] ??
                  '',
            )) {
              final account? => '${_steamId64Base + account}',
              _ => '',
            },
            'image':
                comment
                    .first('commentthread_comment_avatar')
                    ?.inside
                    .where((element) => element.tag == 'a')
                    .firstOrNull
                    ?.picture ??
                '',
            'text': words.text,
            'pictures': words.pictures,
            'time': int.tryParse(
                  comment.inside
                          .map((e) => e.attributes['data-timestamp'])
                          .nonNulls
                          .firstOrNull ??
                      '',
                ) ??
                0,
          },
    ],
  };
}

const _communityImages =
    'https://shared.fastly.steamstatic.com/community_assets/images/';

/// What Steam tells friends about a profile that others cannot see.
Future<Map<String, dynamic>> steamProfileForFriends(
  String id, {
  SteamServiceCall call = SteamService.call,
}) async {
  final steamId = int.tryParse(id);
  if (steamId == null) return const {};
  Future<ProtoFields?> ask(String method, Map<int, Object> fields) async {
    try {
      return await call(method, fields);
    } catch (_) {
      return null;
    }
  }

  final (items, games) = await (
    ask('Player.GetProfileItemsEquipped', {1: SteamId(id)}),
    ask('Player.GetOwnedGames', {1: steamId, 2: true, 3: true}),
  ).wait;
  String item(int field) {
    // The small picture and the large one.
    final names = items?.messages(field).firstOrNull;
    final name = names?.text(field == 1 ? 3 : 2) ?? '';
    return RegExp(r'^items/\d+/[0-9a-f]+\.(jpg|png)$').hasMatch(name)
        ? '$_communityImages$name'
        : '';
  }

  final played = [
    for (final game in games?.messages(2) ?? const <ProtoFields>[])
      if (game.number(11) > 0) game,
  ]..sort((a, b) => b.number(11).compareTo(a.number(11)));
  final weeks = played.fold(0, (sum, game) => sum + game.number(3));
  return {
    'frame': item(3),
    'background': item(1),
    if (games != null && games.number(1) > 0)
      'counts': [
        {
          'label': 'Games',
          'value': '${games.number(1)}',
          'url': '${steamProfileUrl(id)}/games/',
        },
      ],
    if (played.isNotEmpty)
      'sections': [
        {
          'title': 'Recent Activity',
          'note': weeks > 0
              ? '${(weeks / 60).toStringAsFixed(1)} hours past 2 weeks'
              : '',
          'games': [
            for (final game in played.take(3))
              {
                'title': game.text(2),
                'image':
                    'https://shared.fastly.steamstatic.com/store_item_assets/'
                    'steam/apps/${game.number(1)}/capsule_184x69.jpg',
                'url': 'https://steamcommunity.com/app/${game.number(1)}',
                'text':
                    '${(game.number(4) / 60).toStringAsFixed(1)} hrs on record',
              },
          ],
        },
      ],
  };
}

/// The public page of [id], with the comments marked that the user may delete:
/// their own, and all on their own profile.
Future<Map<String, dynamic>?> _publicProfile(String id) async {
  final page = parseSteamProfilePage(
    await _httpGet(
      '${steamProfileUrl(id)}/?l=english',
      timeout: const Duration(seconds: 10),
    ),
  );
  final account = await steamAccount();
  final me = account?.id ?? '';
  for (final comment in _commentsOf(page)) {
    comment['canDelete'] = steamCommentIsMine(comment, id, me);
    if (comment['name'] == '' && comment['id'] == me) {
      comment['name'] = account?.name ?? '';
    }
  }
  if (page != null && page['name'] == '') {
    if (id == me) {
      page['name'] = account?.name ?? '';
    } else {
      await steamAvatars([id]);
      page['name'] = _personNames[id] ?? '';
    }
    if (page['name'] == '') page['name'] = 'Steam profile';
  }
  return page;
}

bool steamCommentIsMine(Map<String, dynamic> comment, String profile, String me) =>
    me.isNotEmpty &&
    '${comment['gid'] ?? ''}'.isNotEmpty &&
    (profile == me || comment['id'] == me);

/// The comments below a profile, the way Steam's own pages name them.
Map<int, Object> _profileThread(String id) => {
      1: SteamId(id),
      2: 10,
      3: const SteamId('-1'),
      4: const SteamId('-1'),
    };

/// Why the user cannot comment on the profile of [id], empty when they can.
Future<String> steamCommentRefusal(
  String id, {
  SteamServiceCall call = SteamService.call,
}) async {
  const refused = 'You cannot comment on this profile.';
  try {
    final thread = await call(
      'Community.GetCommentThread',
      {..._profileThread(id), 7: 1},
    ).timeout(const Duration(seconds: 5));
    return thread.number(15) == 1 ? '' : refused;
  } on SteamServiceError {
    return refused;
  } catch (_) {
    return 'Steam has to be running to write a comment.';
  }
}

List<Map<String, dynamic>> _commentsOf(Map<String, dynamic>? page) => [
      if (page?['comments'] case final List<Object?> comments)
        ...comments.whereType<Map<String, dynamic>>(),
    ];

/// Writes on the profile of [id] and returns its comments, given the ones
/// [known] until now.
Future<List<Map<String, dynamic>>> sendSteamComment(
  String id,
  String text, {
  Map<String, dynamic>? known,
  SteamServiceCall call = SteamService.call,
  Future<Map<String, dynamic>?> Function(String id) load = _publicProfile,
}) async {
  final words = text.trim();
  final ProtoFields answer;
  try {
    answer = await call(
      'Community.PostCommentToThread',
      {..._profileThread(id), 6: words},
    );
  } on SteamServiceError catch (error) {
    throw PlatformExceptionText(switch (error.result) {
      15 => 'Steam does not let you comment on this profile.',
      25 || 84 => 'Steam wants you to wait before you comment again.',
      _ => 'Steam did not take the comment.',
    });
  }
  final before = _commentsOf(known);
  int newest(List<Map<String, dynamic>> comments) =>
      comments.isEmpty ? 0 : comments.first['time'] as int? ?? 0;
  try {
    final now = _commentsOf(await load(id));
    if (newest(now) > newest(before)) return now;
  } catch (_) {}
  // Steam's page can be a little behind.
  final gid = answer.number(1);
  return [
    {
      'gid': gid == 0 ? '' : '$gid',
      'canDelete': gid != 0,
      'name': 'You',
      'id': '',
      'image': '',
      'text': words,
      'pictures': const <String>[],
      'time': DateTime.now().millisecondsSinceEpoch ~/ 1000,
    },
    ...before,
  ];
}

/// Takes the comment [gid] off the profile of [id], and returns the others of
/// the [known] ones.
Future<List<Map<String, dynamic>>> deleteSteamComment(
  String id,
  String gid, {
  Map<String, dynamic>? known,
  SteamServiceCall call = SteamService.call,
}) async {
  try {
    await call(
      'Community.DeleteCommentFromThread',
      {..._profileThread(id), 5: SteamId(gid)},
    );
  } on SteamServiceError {
    throw PlatformExceptionText('Steam did not delete the comment.');
  }
  return [
    for (final comment in _commentsOf(known))
      if (comment['gid'] != gid) comment,
  ];
}

/// A profile as Steam shows it. Null when Steam's page is not to be had.
Future<Map<String, dynamic>?> fetchSteamProfilePage(String id) async {
  final url = steamProfileUrl(id);
  if (url.isEmpty) return null;
  final asked = steamCommentRefusal(id);
  final page = await _publicProfile(id);
  if (page == null) return null;
  final refusal = await asked;
  page['canComment'] = refusal.isEmpty;
  page['commentHint'] = refusal;
  if ((page['private'] as String).isNotEmpty) {
    final more = await steamProfileForFriends(id);
    for (final MapEntry(:key, :value) in more.entries) {
      if (value != '') page[key] = value;
    }
    if (more['sections'] != null) page['private'] = '';
  }
  return page;
}
