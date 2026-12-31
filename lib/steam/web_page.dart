part of '../steam.dart';

/// A page to read inside Tintcade. Some are more than text: a profile has its
/// own view, and so does a game's store page in the app.
class SteamWebPage {
  const SteamWebPage(this.page, {this.profile = '', this.appid = 0});

  final OverlayPage page;

  /// The Steam id when the address is a profile.
  final String profile;

  /// The game when the address is its store page.
  final int appid;

  Map<String, dynamic> toJson() => {
    'page': page.toJson(),
    if (profile.isNotEmpty) 'profile': profile,
    if (appid > 0) 'appid': appid,
  };
}

const _pageBytes = 4 * 1024 * 1024;

/// The address without Steam's stop before other sites. Empty when it is not
/// one Tintcade reads.
String webPageUrl(String address) {
  var uri = Uri.tryParse(address.trim());
  if (uri == null) return '';
  if (uri.path.startsWith('/linkfilter') &&
      (uri.host == 'steamcommunity.com' ||
          uri.host == 'store.steampowered.com')) {
    uri = Uri.tryParse(
      uri.queryParameters['u'] ?? uri.queryParameters['url'] ?? '',
    );
    if (uri == null) return '';
  }
  if (uri.scheme == 'http') uri = uri.replace(scheme: 'https', port: 443);
  // Nothing on this computer or in the home network is a page of the web.
  final host = uri.host;
  final web =
      uri.scheme == 'https' &&
      host.contains('.') &&
      !host.contains(':') &&
      InternetAddress.tryParse(host) == null &&
      !const ['.local', '.localhost', '.internal', '.lan', '.home.arpa'].any(
        host.endsWith,
      );
  return web && uri.userInfo.isEmpty ? uri.toString() : '';
}

Future<({int status, String body, Uri url})> _readWebPage(
  Uri url, {
  Map<String, String> cookies = const {},
}) async {
  final client = HttpClient()
    ..connectionTimeout = const Duration(seconds: 12)
    ..userAgent = 'Tintcade/0.1';
  try {
    var at = url;
    for (var hop = 0; hop < 6; hop++) {
      final request = await client.getUrl(at);
      request
        ..followRedirects = false
        ..headers.set('Accept-Language', 'en');
      // Only for the site it is meant for.
      if (at.host == url.host) {
        request.cookies.addAll([
          for (final MapEntry(:key, :value) in cookies.entries)
            Cookie(key, value),
        ]);
      }
      final response = await request.close().timeout(
        const Duration(seconds: 15),
      );
      final next = response.headers.value('location');
      if (response.isRedirect && next != null) {
        // Checked again: a page may point anywhere.
        final clean = webPageUrl(at.resolve(next).toString());
        if (clean.isEmpty) break;
        at = Uri.parse(clean);
        continue;
      }
      final type = response.headers.contentType?.mimeType ?? 'text/html';
      if (type.startsWith('image/')) return (status: 299, body: '', url: at);
      if (!type.startsWith('text/') &&
          !type.contains('json') &&
          !type.contains('xml')) {
        return (status: 415, body: '', url: at);
      }
      final bytes = BytesBuilder(copy: false);
      await for (final chunk in response.timeout(const Duration(seconds: 15))) {
        bytes.add(chunk);
        if (bytes.length > _pageBytes) break;
      }
      return (
        status: response.statusCode,
        body: utf8.decode(bytes.takeBytes(), allowMalformed: true),
        url: at,
      );
    }
    return (status: 310, body: '', url: at);
  } finally {
    client.close(force: true);
  }
}

typedef WebPageRead =
    Future<({int status, String body, Uri url})> Function(
      Uri url, {
      Map<String, String> cookies,
    });

Never _needsLogin() => throw PlatformExceptionText(
  'Steam only shows this page after a login on its website.',
);

/// Reads any page: Steam's own the way they are meant, others as an article.
///
/// [country] is the one whose prices a store page shows.
Future<SteamWebPage> fetchWebPage(
  String address, {
  String country = '',
  WebPageRead read = _readWebPage,
}) async {
  final url = webPageUrl(address);
  if (url.isEmpty) {
    throw PlatformExceptionText('This is not the address of a web page.');
  }
  final uri = Uri.parse(url);
  final path = [
    for (final part in uri.pathSegments)
      if (part.isNotEmpty) part,
  ];
  Future<String> load(String address) async {
    final reply = await read(Uri.parse(address));
    final (:status, :body, url: at) = reply;
    if (at.path.startsWith('/login')) _needsLogin();
    if (status == 299) throw _IsPicture(at.toString());
    if (status == 415) {
      throw PlatformExceptionText('This is a file, not a page.');
    }
    if (status != 200) {
      throw PlatformExceptionText('${uri.host} did not answer (error $status).');
    }
    return body;
  }

  final app = int.tryParse(path.elementAtOrNull(1) ?? '') ?? 0;
  switch (uri.host) {
    case 'steamcommunity.com' || 'www.steamcommunity.com':
      if (marketItem(url) case final item?) {
        return SteamWebPage(_marketPage(
          url,
          item.item,
          await load(_marketPriceUrl(item.appid, item.item, country)),
        ));
      }
      if (path.firstOrNull == 'search') {
        final name = Uri.decodeComponent(
          RegExp(r'^text=(.*)$').firstMatch(uri.fragment)?[1] ?? '',
        );
        // A friend code or an address leads straight to someone.
        final person = steamPersonAddress(name);
        if (person.isNotEmpty && !person.contains('/search/')) {
          return fetchWebPage(person, country: country, read: read);
        }
        return SteamWebPage(
          await _steamPeopleSearch(url, name, read),
        );
      }
      return _steamCommunityPage(uri, path, country, load);
    case 'store.steampowered.com':
      if (path.firstOrNull == 'app' && app > 0) {
        return _steamStorePage(url, app, country, load);
      }
      if (path.firstOrNull == 'news') {
        final game = int.tryParse(path.elementAtOrNull(2) ?? '') ?? 0;
        if (path.elementAtOrNull(1) == 'app' && game > 0) {
          return SteamWebPage(
            await _steamNewsPage(url, game, path.lastOrNull ?? '', load),
          );
        }
      }
      if (const {'cart', 'checkout', 'account', 'wishlist'}
          .contains(path.firstOrNull)) {
        _needsLogin();
      }
    case 'www.protondb.com' || 'protondb.com':
      if (path.firstOrNull == 'app' && app > 0) {
        return SteamWebPage(await _protonPage(url, app, load));
      }
    case 'steamdb.info':
      // It asks programs not to read it, so the numbers come from elsewhere.
      if (path.firstOrNull == 'app' && app > 0) {
        return SteamWebPage(await _numbersPage(url, app, load));
      }
      throw PlatformExceptionText('SteamDB does not let programs read it.');
  }
  try {
    final page = parseWebArticle(url, await load(url));
    if (page == null) {
      throw PlatformExceptionText('There is nothing to read on this page.');
    }
    return SteamWebPage(page);
  } on _IsPicture catch (picture) {
    return SteamWebPage(
      OverlayPage(
        title: 'Picture',
        url: url,
        blocks: [OverlayBlock('img', picture.url)],
      ),
    );
  }
}

class _IsPicture implements Exception {
  const _IsPicture(this.url);

  final String url;
}

/// Where to find someone: by a friend code, an id, an address or a name.
String steamPersonAddress(String text) {
  final clean = text.trim();
  final code = int.tryParse(clean.replaceAll(' ', ''));
  if (code != null && code > 0) {
    if (code < 1 << 32) return steamProfileUrl('${_steamId64Base + code}');
    final url = steamProfileUrl('$code');
    if (url.isNotEmpty) return url;
  }
  if (clean.contains('steamcommunity.com/')) {
    return webPageUrl(clean.contains('://') ? clean : 'https://$clean');
  }
  return clean.isEmpty
      ? ''
      : 'https://steamcommunity.com/search/users/'
            '#text=${Uri.encodeComponent(clean)}';
}

/// Steam lets everyone search. It only wants the number it gives each visitor.
Future<OverlayPage> _steamPeopleSearch(
  String url,
  String name,
  WebPageRead read,
) async {
  final visitor = [
    for (var i = 0; i < 12; i++)
      math.Random.secure().nextInt(256).toRadixString(16).padLeft(2, '0'),
  ].join();
  final reply = await read(
    Uri.https('steamcommunity.com', '/search/SearchCommunityAjax', {
      'text': name,
      'filter': 'users',
      'sessionid': visitor,
      'steamid_user': 'false',
      'page': '1',
      'l': 'english',
    }),
    cookies: {'sessionid': visitor},
  );
  if (reply.status != 200) {
    throw PlatformExceptionText(
      'Steam did not search (error ${reply.status}).',
    );
  }
  return parseSteamPeopleSearch(url, name, reply.body);
}

OverlayPage parseSteamPeopleSearch(String url, String name, String body) {
  var html = '';
  try {
    html = _nonEmpty(_asMap(jsonDecode(body))['html']) ?? '';
  } on FormatException {
    // Nothing was found.
  }
  final rows = [
    for (final person in _parseHtml(html).all('search_row'))
      if (person.first('searchPersonaName') case final link?)
        OverlayBlock(
          'row',
          link.text,
          detail: _words(
            person.first('searchPersonaInfo')?.text.split('\n').skip(1) ??
                const [],
          ),
          image: person.picture,
          url: link.link,
        ),
  ];
  if (rows.isEmpty) {
    throw PlatformExceptionText('Nobody on Steam is called "$name".');
  }
  return OverlayPage(title: 'People called "$name"', url: url, blocks: rows);
}

/// What a game costs and who plays it.
Future<OverlayPage> _numbersPage(
  String url,
  int app,
  Future<String> Function(String) load,
) async {
  final (players, game, shops) = await (
    load(steamPlayersUrl(app)).then(_playersNow, onError: (_) => ''),
    load('https://www.cheapshark.com/api/1.0/games?steamAppID=$app').then(
      (body) async {
        final id = _asMap(
          (_asList(jsonDecode(body)) ?? const []).firstOrNull,
        )['gameID'];
        return id == null
            ? ''
            : await load('https://www.cheapshark.com/api/1.0/games?id=$id');
      },
      onError: (_) => '',
    ),
    load(
      'https://www.cheapshark.com/api/1.0/stores',
    ).then((body) => body, onError: (_) => ''),
  ).wait;
  return parseGameNumbers(url, players, game, shops);
}

OverlayPage parseGameNumbers(
  String url,
  String players,
  String game,
  String shops,
) {
  dynamic decode(String body) {
    try {
      return body.isEmpty ? null : jsonDecode(body);
    } on FormatException {
      return null;
    }
  }

  final data = _asMap(decode(game));
  final names = {
    for (final shop in _asList(decode(shops)) ?? const [])
      '${_asMap(shop)['storeID']}': _nonEmpty(_asMap(shop)['storeName']),
  };
  double money(dynamic value) => double.tryParse('$value') ?? 0;
  final lowest = _asMap(data['cheapestPriceEver']);
  final day = _asInt(lowest['date']) ?? 0;
  final deals = [
    for (final deal in _asList(data['deals']) ?? const []) _asMap(deal),
  ]..sort((a, b) => money(a['price']).compareTo(money(b['price'])));
  if (players.isEmpty && deals.isEmpty) {
    throw PlatformExceptionText('Nobody could tell about this game right now.');
  }
  return OverlayPage(
    title: _nonEmpty(_asMap(data['info'])['title']) ?? 'Prices and players',
    url: url,
    author: 'From Steam and CheapShark',
    blocks: [
      if (players.isNotEmpty) OverlayBlock('h', players),
      if (day > 0)
        OverlayBlock(
          'row',
          'Lowest price ever: \$${lowest['price']}',
          detail: DateTime.fromMillisecondsSinceEpoch(day * 1000)
              .toIso8601String()
              .substring(0, 10),
        ),
      if (deals.isNotEmpty) const OverlayBlock('h', 'In stores now'),
      for (final deal in deals)
        OverlayBlock(
          'row',
          names['${deal['storeID']}'] ?? 'Another store',
          detail: money(deal['savings']) >= 1
              ? '\$${deal['price']} · ${money(deal['savings']).round()}% off '
                    '\$${deal['retailPrice']}'
              : '\$${deal['price']}',
        ),
      if (deals.isNotEmpty) const OverlayBlock('p', 'Prices in the US.'),
    ],
  );
}

String _steamPageAddress(Uri uri, [Map<String, String> more = const {}]) => uri
    .replace(
      queryParameters: {...uri.queryParameters, ...more, 'l': 'english'},
    )
    .removeFragment()
    .toString();

Future<SteamWebPage> _steamCommunityPage(
  Uri uri,
  List<String> path,
  String country,
  Future<String> Function(String) load,
) async {
  final url = uri.toString();
  final kind = path.firstOrNull ?? '';
  if (const {'id', 'profiles'}.contains(kind) && path.length > 1) {
    return _steamProfilePart(uri, path, load);
  }
  if (const {'groups', 'gid'}.contains(kind) && path.length > 1) {
    final home = 'https://steamcommunity.com/$kind/${path[1]}';
    if (path.length == 2) {
      final page = parseSteamGroup(home, await load('$home?l=english'));
      if (page != null) return SteamWebPage(page);
      throw PlatformExceptionText('Steam does not show this group.');
    }
    if (path[2] == 'announcements') {
      final wanted = path.elementAtOrNull(3) == 'detail' ? path.last : '';
      return SteamWebPage(
        parseSteamGroupPosts(url, await load('$home/rss/'), wanted: wanted),
      );
    }
  }
  if (path.contains('filedetails')) {
    final id = uri.queryParameters['id'] ?? '';
    if (RegExp(r'^\d+$').hasMatch(id)) {
      final html = await load('${steamGuideUrl(id)}&l=english');
      final page = parseSteamGuide(id, html) ?? parseSteamFile(id, html);
      if (page != null) return SteamWebPage(page);
      throw PlatformExceptionText('Steam does not show this to everyone.');
    }
  }
  final discussions = path.indexOf('discussions');
  if (discussions >= 0) {
    final html = await load(_steamPageAddress(uri));
    final topic = parseSteamTopic(url, html);
    if (topic != null) return SteamWebPage(topic);
    final topics = parseSteamTopics(html);
    if (topics.isEmpty) {
      throw PlatformExceptionText('Nobody has started a discussion here.');
    }
    return SteamWebPage(
      OverlayPage(
        title: 'Discussions',
        url: url,
        blocks: [
          for (final topic in topics)
            OverlayBlock(
              'row',
              topic.title,
              detail: [
                if (topic.pinned) 'Pinned',
                topic.replies == 1 ? '1 reply' : '${topic.replies} replies',
                if (topic.author.isNotEmpty) topic.author,
              ].join(' · '),
              url: topic.url,
            ),
          ..._nextPage(uri, _parseHtml(html)),
        ],
      ),
    );
  }
  final app = int.tryParse(path.elementAtOrNull(1) ?? '') ?? 0;
  if (kind == 'app' && app > 0) {
    if (path.length == 2) return _steamStorePage(url, app, country, load);
    final html = await load(_steamPageAddress(uri));
    if (path[2] == 'guides') {
      return SteamWebPage(
        OverlayPage(
          title: 'Guides',
          url: url,
          blocks: [
            for (final guide in parseSteamGuideList(html))
              OverlayBlock(
                'row',
                guide.title,
                detail: guide.author.isEmpty ? '' : 'By ${guide.author}',
                image: guide.image,
                url: steamGuideUrl(guide.id),
              ),
          ],
        ),
      );
    }
    final cards = [
      for (final card in _parseHtml(html).all('apphub_Card'))
        if (card.attributes['data-modal-content-url'] case final target?)
          OverlayBlock(
            card.first('apphub_CardContentPreviewImage') == null
                ? 'row'
                : 'tile',
            card.first('apphub_CardContentTitle')?.text ??
                card.first('apphub_CardTextContent')?.text ??
                '',
            image: card.first('apphub_CardContentPreviewImage')?.source ?? '',
            url: _profileLink(target),
          ),
    ];
    if (cards.isNotEmpty) {
      return SteamWebPage(
        OverlayPage(title: 'Community', url: url, blocks: cards),
      );
    }
  }
  if (const {'tradeoffer', 'my', 'login', 'market'}.contains(kind) &&
      kind != 'market') {
    _needsLogin();
  }
  final page = parseWebArticle(url, await load(_steamPageAddress(uri)));
  if (page == null) {
    throw PlatformExceptionText('There is nothing to read on this page.');
  }
  return SteamWebPage(page);
}

/// The way to the following page of a long list.
List<OverlayBlock> _nextPage(Uri uri, _Element page) {
  for (final button in page.all('pagebtn')) {
    final target = button.attributes['href'];
    if (button.text == '>' && target != null && target.isNotEmpty) {
      return [
        OverlayBlock(
          'row',
          'Next page',
          url: uri.resolve(htmlText(target)).toString(),
        ),
      ];
    }
  }
  return const [];
}

Future<SteamWebPage> _steamProfilePart(
  Uri uri,
  List<String> path,
  Future<String> Function(String) load,
) async {
  final home = 'https://steamcommunity.com/${path[0]}/${path[1]}';
  Future<String> steamId() async {
    if (path[0] == 'profiles') return path[1];
    return RegExp(
          r'<steamID64>(\d{17})</steamID64>',
        ).firstMatch(await load('$home/?xml=1'))?[1] ??
        '';
  }

  final part = path.elementAtOrNull(2) ?? '';
  if (part.isEmpty) {
    final id = await steamId();
    if (id.isEmpty) {
      throw PlatformExceptionText('Steam knows no profile at this address.');
    }
    return SteamWebPage(
      OverlayPage(title: 'Profile', url: uri.toString()),
      profile: id,
    );
  }
  if (part == 'tradeoffers') _needsLogin();
  if (part == 'games') {
    return SteamWebPage(await steamGamesPage(uri.toString(), await steamId()));
  }
  if (part == 'inventory') {
    return SteamWebPage(await _steamInventory(uri, home, steamId, load));
  }
  final html = await load(_steamPageAddress(uri));
  final page = part == 'achievements' || part == 'stats'
      ? parseSteamAchievementsPage(uri.toString(), html)
      : parseSteamProfilePart(uri, part, html);
  if (page == null || page.blocks.isEmpty) {
    throw PlatformExceptionText('There is nothing here that others may see.');
  }
  return SteamWebPage(page);
}

/// Some name their pictures with characters nobody sees.
String _visible(String text) =>
    text.replaceAll(RegExp('[\u200b-\u200f\u2800\u3164\\s]'), '');

String _words(Iterable<String?> parts) => [
  for (final part in parts)
    if (part != null && part.isNotEmpty) part.replaceAll('\n', ' ').trim(),
].join(' · ');

/// The lists behind the numbers on a profile.
OverlayPage? parseSteamProfilePart(Uri uri, String part, String html) {
  final page = _parseHtml(html);
  final blocks = <OverlayBlock>[];
  final title = switch (part) {
    'badges' => 'Badges',
    'screenshots' => 'Screenshots',
    'images' => 'Artwork',
    'videos' => 'Videos',
    'myworkshopfiles' => 'Workshop items',
    'recommended' || 'reviews' => 'Reviews',
    'groups' => 'Groups',
    'friends' => 'Friends',
    'awards' => 'Awards',
    'allcomments' => 'Comments',
    _ => '',
  };
  switch (part) {
    case 'badges':
      for (final badge in page.all('badge_row')) {
        final info = badge.first('badge_info_description');
        blocks.add(
          OverlayBlock(
            'row',
            badge.first('badge_info_title')?.text ??
                badge.first('badge_title')?.text.split('\n').first ??
                '',
            detail: _words(info?.text.split('\n').skip(1) ?? const []),
            image: badge.first('badge_info_image')?.picture ?? '',
            url: badge.first('badge_row_overlay')?.link ?? '',
          ),
        );
      }
      if (blocks.isEmpty) {
        final info = page.first('badge_info');
        if (info != null) {
          blocks.add(
            OverlayBlock(
              'row',
              info.first('badge_info_title')?.text ?? '',
              detail: _words(
                info
                        .first('badge_info_description')
                        ?.text
                        .split('\n')
                        .skip(1) ??
                    const [],
              ),
              image: info.picture,
            ),
          );
          final about = page.first('badge_description')?.text ?? '';
          if (about.isNotEmpty) blocks.add(OverlayBlock('p', about));
        }
        for (final card in page.all('badge_card_set_card')) {
          blocks.add(
            OverlayBlock(
              'tile',
              card.first('badge_card_set_title')?.text ?? '',
              image: card.picture,
            ),
          );
        }
      }
    case 'screenshots' || 'images' || 'videos':
      for (final item in page.all('profile_media_item')) {
        blocks.add(
          OverlayBlock(
            'tile',
            switch (item.first('imgWallHoverDescription')?.text) {
              final text? when _visible(text).isNotEmpty => text,
              _ => '',
            },
            image: item.source,
            url: item.link,
          ),
        );
      }
    case 'myworkshopfiles':
      for (final item in page.all('workshopItem')) {
        blocks.add(
          OverlayBlock(
            'row',
            item.first('workshopItemTitle')?.text ?? '',
            image: item.picture,
            url: item.link,
          ),
        );
      }
    case 'recommended' || 'reviews':
      for (final review in page.all('review_box')) {
        final image = review.first('game_capsule_ctn')?.picture ?? '';
        final app = RegExp(r'/app/(\d+)').firstMatch(
          review.first('game_capsule_ctn')?.link ?? '',
        )?[1];
        blocks
          ..add(
            OverlayBlock(
              'row',
              review.first('title')?.text ?? '',
              detail: _words([
                review.first('hours')?.text,
                review.first('posted')?.text.split('\n').first,
              ]),
              image: image,
              url: app == null
                  ? ''
                  : 'https://store.steampowered.com/app/$app/',
            ),
          )
          ..add(OverlayBlock('p', review.first('content')?.text ?? ''));
      }
    case 'groups':
      for (final group in page.all('group_block')) {
        blocks.add(
          OverlayBlock(
            'row',
            group.first('linkTitle')?.text ?? '',
            detail: _words(
              group.all('groupMemberStat').map((stat) => stat.text),
            ),
            image: group.picture,
            url: group.first('linkTitle')?.link ?? '',
          ),
        );
      }
    case 'friends':
      for (final friend in page.all('friend_block_v2')) {
        final account = int.tryParse(
          friend.attributes['data-miniprofile'] ?? '',
        );
        final lines = friend.first('friend_block_content')?.text.split('\n');
        blocks.add(
          OverlayBlock(
            'row',
            lines?.firstOrNull ?? '',
            detail: _words(lines?.skip(1) ?? const []),
            image: friend.picture,
            url: account == null
                ? ''
                : steamProfileUrl('${_steamId64Base + account}'),
          ),
        );
      }
    case 'awards':
      for (final award in page.all('profile_award')) {
        blocks.add(
          OverlayBlock(
            'row',
            award.first('profile_award_name')?.text ?? '',
            image: award.picture,
          ),
        );
      }
    case 'allcomments':
      _addComments(blocks, page);
    default:
      return parseWebArticle(uri.toString(), html);
  }
  blocks.removeWhere((block) => block.text.isEmpty && block.image.isEmpty);
  final owner = page.first('whiteLink')?.text ?? '';
  return OverlayPage(
    title: title,
    author: owner,
    url: uri.toString(),
    blocks: [...blocks.take(_overlayBlockLimit), ..._nextPage(uri, page)],
  );
}

void _addComments(List<OverlayBlock> blocks, _Element page) {
  for (final comment in page.all('commentthread_comment')) {
    final text = comment.first('commentthread_comment_text')?.text ?? '';
    if (text.isEmpty) continue;
    blocks
      ..add(
        OverlayBlock(
          'by',
          comment.first('commentthread_author_link')?.text ?? '',
        ),
      )
      ..add(OverlayBlock('p', text.replaceAll('\uFFFC', '')));
  }
}

/// A screenshot, artwork, video or Workshop item.
OverlayPage? parseSteamFile(String id, String html) {
  final page = _parseHtml(html);
  final media = page.first('actualmediactn');
  final video = RegExp(
    r'youtube\.com/(?:embed|vi)/([-\w]{11})',
  ).firstMatch(html)?[1];
  final image = video != null
      ? 'https://img.youtube.com/vi/$video/hqdefault.jpg'
      : media?.picture ??
      page
          .inside
          .where((e) => e.attributes['id'] == 'previewImageMain')
          .firstOrNull
          ?.source ??
      page
          .inside
          .where((e) => e.attributes['id'] == 'previewImage')
          .firstOrNull
          ?.source ??
      '';
  final title = page.first('workshopItemTitle')?.text ?? '';
  final about =
      page.first('workshopItemDescription') ??
      page.first('nonScreenshotDescription') ??
      page.first('screenshotDescription');
  if (image.isEmpty && title.isEmpty) return null;
  final blocks = <OverlayBlock>[
    if (image.isNotEmpty) OverlayBlock('img', image),
    for (final part in (about?.text ?? '').split('\n\n'))
      if (_visible(part.replaceAll('"', '')).isNotEmpty)
        OverlayBlock('p', part.replaceAll(RegExp(r'^"|"$'), '').trim()),
  ];
  final creator = page.first('creatorsBlock')?.first('friendBlock');
  final account = int.tryParse(creator?.attributes['data-miniprofile'] ?? '');
  if (creator != null && account != null) {
    blocks.add(
      OverlayBlock(
        'row',
        creator.first('friendBlockContent')?.text.split('\n').first ?? '',
        detail: 'Made this',
        image: creator.picture,
        url: steamProfileUrl('${_steamId64Base + account}'),
      ),
    );
  }
  final game = page.first('screenshotAppName');
  if (game != null) {
    blocks.add(
      OverlayBlock(
        'row',
        game.text,
        detail: 'Game',
        image: page.first('screenshotApp')?.picture ?? '',
        url: game.link.replaceFirst(RegExp(r'/(images|videos|screenshots)/?$'), ''),
      ),
    );
  }
  if (video != null) {
    blocks.insert(
      1,
      OverlayBlock(
        'row',
        'Video on YouTube',
        url: 'https://www.youtube.com/watch?v=$video',
      ),
    );
  }
  final facts = _words(page.all('detailsStatRight').map((fact) => fact.text));
  if (facts.isNotEmpty) blocks.add(OverlayBlock('by', facts));
  _addComments(blocks, page);
  return OverlayPage(
    title: _visible(title).isEmpty ? 'Picture' : title,
    url: steamGuideUrl(id),
    blocks: blocks,
  );
}

OverlayPage? parseSteamGroup(String url, String html) {
  final page = _parseHtml(html);
  final heading = page.first('grouppage_header_name');
  final short = page.first('grouppage_header_abbrev')?.text ?? '';
  var name = heading?.text ?? '';
  if (short.isNotEmpty && name.endsWith(short) && name != short) {
    name = name.substring(0, name.length - short.length).trim();
  }
  if (name.isEmpty) return null;
  final about = page.first('formatted_group_summary')?.text ?? '';
  final blocks = <OverlayBlock>[
    if (page.first('group_summary')?.inside
            .where((element) => element.tag == 'h1')
            .firstOrNull
            ?.text
        case final headline? when headline.isNotEmpty)
      OverlayBlock('h', headline),
    for (final part in about.split('\n\n'))
      if (part.isNotEmpty) OverlayBlock('p', part),
    OverlayBlock('row', 'Announcements', url: '$url/announcements'),
    OverlayBlock('row', 'Discussions', url: '$url/discussions/'),
  ];
  for (final post in page.all('group_overview_announcement')) {
    final title = post.first('large_title');
    if (title == null || title.text.isEmpty) continue;
    blocks.add(
      OverlayBlock(
        'row',
        title.text,
        detail: _words([
          post.first('group_overview_announcement_footer')?.text,
        ]),
        url: title.link,
      ),
    );
  }
  return OverlayPage(
    title: name,
    url: url,
    author: _words({
      for (final count in page.all('membercount'))
        [
          count.first('count')?.text ?? '',
          (count.first('label')?.text ?? '').toLowerCase(),
        ].join(' ').trim(),
    }),
    blocks: [
      if (page.first('grouppage_logo')?.picture case final logo?
          when logo.isNotEmpty)
        OverlayBlock('icon', '', image: logo),
      ...blocks,
    ],
  );
}

/// What a group announced: one post, or all of them.
OverlayPage parseSteamGroupPosts(
  String url,
  String rss, {
  String wanted = '',
}) {
  String part(String item, String tag) {
    final text =
        RegExp('<$tag[^>]*>(.*?)</$tag>', dotAll: true).firstMatch(item)?[1] ??
        '';
    final raw = RegExp(
      r'^\s*<!\[CDATA\[(.*)\]\]>\s*$',
      dotAll: true,
    ).firstMatch(text)?[1];
    return raw ?? htmlText(text).trim();
  }

  final rows = <OverlayBlock>[];
  for (final match in RegExp(
    r'<item>(.*?)</item>',
    dotAll: true,
  ).allMatches(rss)) {
    final item = match[1]!;
    final title = part(item, 'title');
    final link = part(item, 'link');
    final day = part(item, 'pubDate').split(' ').take(4).join(' ');
    if (wanted.isNotEmpty && link.endsWith(wanted)) {
      return OverlayPage(
        title: title,
        url: url,
        author: day,
        blocks: parseOverlayBlocks(
          part(item, 'description').replaceAll('{LINK REMOVED}', ''),
        ),
      );
    }
    if (title.isNotEmpty) {
      rows.add(OverlayBlock('row', title, detail: day, url: link));
    }
  }
  if (rows.isEmpty || wanted.isNotEmpty) {
    throw PlatformExceptionText('Steam no longer has this announcement.');
  }
  return OverlayPage(title: 'Announcements', url: url, blocks: rows);
}

/// Someone's achievements in a game. Steam sends them as data for a script.
OverlayPage? parseSteamAchievementsPage(String url, String html) {
  final json = RegExp(
    r'<script[^>]*id="valve-ssr-data"[^>]*>(.*?)</script>',
    dotAll: true,
  ).firstMatch(html)?[1];
  if (json == null) return null;
  Map<String, dynamic> unpack(dynamic value) {
    try {
      return _asMap(value is String ? jsonDecode(value) : value);
    } on FormatException {
      return const {};
    }
  }

  final root = unpack(json);
  final about = {
    for (final part in _asList(root['loaderData']) ?? const [])
      ...unpack(part),
  };
  final queries = _asList(
    unpack(_asMap(root['renderContext'])['queryData'])['queries'],
  );
  var own = <String, dynamic>{};
  var groups = const <dynamic>[];
  var share = <String, dynamic>{};
  for (final query in queries ?? const []) {
    final key = _asMap(query)['queryKey'];
    final data = _asMap(_asMap(_asMap(query)['state'])['data']);
    if (key is! List || key.length < 3 || key[0] != 'achievements') continue;
    switch (key[2]) {
      case 'user_achievements':
        own = _asMap(data['achievements']);
      case 'schema_v2':
        groups = _asList(data['groups']) ?? const [];
      case 'globalpercentages':
        share = _asMap(data['percentages']);
    }
  }
  final app = _asInt(about['appid']) ?? 0;
  final done = <(int, OverlayBlock)>[];
  final open = <(double, OverlayBlock)>[];
  for (final group in groups) {
    for (final value in _asList(_asMap(group)['achievements']) ?? const []) {
      final item = _asMap(value);
      final key = '${item['internal_key']}';
      final mine = _asMap(own[key]);
      final unlocked = mine['unlocked'] == true;
      final time = _asInt(mine['unlock_time']) ?? 0;
      final part = share[key];
      final percent = part is num ? part.toDouble() : 0.0;
      final hidden = item['hidden'] == true && !unlocked;
      final icon = _nonEmpty(
        unlocked ? item['icon_achieved'] : item['icon_unachieved'],
      );
      final block = OverlayBlock(
        'row',
        _nonEmpty(item['name']) ?? '',
        detail: _words([
          hidden ? 'Hidden' : _nonEmpty(item['description']),
          if (time > 0)
            DateTime.fromMillisecondsSinceEpoch(time * 1000)
                .toIso8601String()
                .substring(0, 10),
          if (percent > 0) '${percent.toStringAsFixed(1)}% of players',
        ]),
        image: icon == null ? '' : '$steamAchievementIcons/$app/$icon',
      );
      unlocked ? done.add((time, block)) : open.add((percent, block));
    }
  }
  if (done.isEmpty && open.isEmpty) return null;
  done.sort((a, b) => b.$1.compareTo(a.$1));
  open.sort((a, b) => b.$1.compareTo(a.$1));
  return OverlayPage(
    title: _nonEmpty(about['appName']) ?? 'Achievements',
    url: url,
    author: _words([
      _nonEmpty(about['targetName']),
      '${done.length} of ${done.length + open.length} achievements',
    ]),
    blocks: [
      for (final (_, block) in done) block,
      if (done.isNotEmpty && open.isNotEmpty) const OverlayBlock('h', 'Locked'),
      for (final (_, block) in open) block,
    ],
  );
}

/// Every game of a player, for Steam itself as its page wants a login.
Future<OverlayPage> steamGamesPage(
  String url,
  String id, {
  SteamServiceCall call = SteamService.call,
}) async {
  final steamId = int.tryParse(id);
  ProtoFields? reply;
  try {
    reply = steamId == null
        ? null
        : await call('Player.GetOwnedGames', {1: steamId, 2: true, 3: true});
  } on SteamServiceError catch (error) {
    // Refused: the list is private.
    if (error.result != 15) rethrow;
  }
  final games = [...?reply?.messages(2)]
    ..sort((a, b) => b.number(4).compareTo(a.number(4)));
  if (games.isEmpty) {
    throw PlatformExceptionText('This player does not show their games.');
  }
  final hours = games.fold(0, (sum, game) => sum + game.number(4)) ~/ 60;
  return OverlayPage(
    title: 'Games',
    url: url,
    author: '${games.length} ${games.length == 1 ? 'game' : 'games'}'
        ' · $hours ${hours == 1 ? 'hour' : 'hours'}',
    blocks: [
      for (final game in games.take(_overlayBlockLimit))
        OverlayBlock(
          'row',
          game.text(2),
          detail: game.number(4) == 0
              ? 'Never played'
              : '${(game.number(4) / 60).toStringAsFixed(1)} hours',
          image: '$steamFastly/${game.number(1)}/capsule_184x69.jpg',
          url: 'https://store.steampowered.com/app/${game.number(1)}/',
        ),
    ],
  );
}

Future<OverlayPage> _steamInventory(
  Uri uri,
  String home,
  Future<String> Function() steamId,
  Future<String> Function(String) load,
) async {
  final url = uri.toString();
  final chosen = RegExp(r'^(\d+)_(\d+)$').firstMatch(uri.fragment);
  if (chosen == null) {
    final html = await load('$home/inventory/?l=english');
    return parseSteamInventoryGames('$home/inventory/', html) ??
        (throw PlatformExceptionText('This inventory is private.'));
  }
  final id = await steamId();
  final start = uri.queryParameters['start'];
  return parseSteamInventory(
    url,
    await load(
      'https://steamcommunity.com/inventory/$id/${chosen[1]}/${chosen[2]}'
      '?l=english&count=100${start == null ? '' : '&start_assetid=$start'}',
    ),
  );
}

OverlayPage? parseSteamInventoryGames(String url, String html) {
  final json = RegExp(
    r'g_rgAppContextData\s*=\s*(\{.*?\});\s*[\r\n]',
  ).firstMatch(html)?[1];
  if (json == null) return null;
  final Map<String, dynamic> apps;
  try {
    apps = _asMap(jsonDecode(json));
  } on FormatException {
    return null;
  }
  final rows = <OverlayBlock>[];
  for (final MapEntry(key: app, :value) in apps.entries) {
    final game = _asMap(value);
    for (final MapEntry(key: context, value: part)
        in _asMap(game['rgContexts']).entries) {
      final count = _asInt(_asMap(part)['asset_count']) ?? 0;
      if (count == 0) continue;
      rows.add(
        OverlayBlock(
          'row',
          _nonEmpty(game['name']) ?? app,
          detail: _words([
            _nonEmpty(_asMap(part)['name']),
            count == 1 ? '1 item' : '$count items',
          ]),
          image: overlayImageUrl(_nonEmpty(game['icon']) ?? ''),
          url: '$url#${app}_$context',
        ),
      );
    }
  }
  if (rows.isEmpty) return null;
  return OverlayPage(title: 'Inventory', url: url, blocks: rows);
}

OverlayPage parseSteamInventory(String url, String body) {
  Map<String, dynamic> root;
  try {
    root = _asMap(jsonDecode(body));
  } on FormatException {
    root = const {};
  }
  String key(Map<String, dynamic> item) =>
      '${item['classid']}_${item['instanceid']}';
  final kinds = {
    for (final value in _asList(root['descriptions']) ?? const [])
      key(_asMap(value)): _asMap(value),
  };
  final counts = <String, int>{};
  for (final value in _asList(root['assets']) ?? const []) {
    final item = _asMap(value);
    counts.update(
      key(item),
      (count) => count + (_asInt(item['amount']) ?? 1),
      ifAbsent: () => _asInt(item['amount']) ?? 1,
    );
  }
  if (counts.isEmpty) {
    throw PlatformExceptionText('This inventory is empty or private.');
  }
  final next = _nonEmpty(root['last_assetid']);
  final uri = Uri.parse(url);
  return OverlayPage(
    title: 'Inventory',
    url: url,
    author: '${root['total_inventory_count'] ?? counts.length} items',
    blocks: [
      for (final MapEntry(key: id, value: count) in counts.entries)
        if (kinds[id] case final kind?)
          OverlayBlock(
            'tile',
            '${count > 1 ? '$count × ' : ''}${_nonEmpty(kind['name']) ?? ''}',
            detail: _nonEmpty(kind['type']) ?? '',
            url: switch (_nonEmpty(kind['market_hash_name'])) {
              final item? when kind['marketable'] == 1 =>
                marketUrl(_asInt(kind['appid']) ?? 0, item),
              _ => '',
            },
            image:
                'https://community.fastly.steamstatic.com/economy/image/'
                '${_nonEmpty(kind['icon_url']) ?? ''}/192fx192f',
          ),
      if (root['more_items'] == 1 && next != null)
        OverlayBlock(
          'row',
          'Next page',
          url: uri.replace(queryParameters: {'start': next}).toString(),
        ),
    ],
  );
}

String _playersNow(String body) {
  try {
    final count = _asInt(
      _asMap(_asMap(jsonDecode(body))['response'])['player_count'],
    );
    if (count == null) return '';
    return '${'$count'.replaceAllMapped(
      RegExp(r'\B(?=(\d{3})+$)'),
      (_) => ',',
    )} playing now';
  } on FormatException {
    return '';
  }
}

String steamPlayersUrl(int appid) =>
    'https://api.steampowered.com/ISteamUserStats/GetNumberOfCurrentPlayers/'
    'v1/?appid=$appid';

/// How many people play a game right now, or nothing when Steam is silent.
Future<String> steamPlayersNow(int appid) async {
  try {
    final reply = await _readWebPage(Uri.parse(steamPlayersUrl(appid)));
    return reply.status == 200 ? _playersNow(reply.body) : '';
  } catch (_) {
    return '';
  }
}

Future<SteamWebPage> _steamStorePage(
  String url,
  int app,
  String country,
  Future<String> Function(String) load,
) async {
  final (body, players) = await (
    load(
      'https://store.steampowered.com/api/appdetails?appids=$app&l=english'
      '${country.isEmpty ? '' : '&cc=$country'}',
    ),
    load(steamPlayersUrl(app)).then(_playersNow, onError: (_) => ''),
  ).wait;
  return SteamWebPage(parseSteamStorePage(url, app, body, players), appid: app);
}

OverlayPage parseSteamStorePage(
  String url,
  int app,
  String body,
  String players,
) {
  Map<String, dynamic> data;
  try {
    data = _asMap(_asMap(_asMap(jsonDecode(body))['$app'])['data']);
  } on FormatException {
    data = const {};
  }
  final name = _nonEmpty(data['name']);
  if (name == null) {
    throw PlatformExceptionText('Steam has no store page for this game.');
  }
  final price = _asMap(data['price_overview']);
  final off = _asInt(price['discount_percent']) ?? 0;
  final hub = 'https://steamcommunity.com/app/$app';
  return OverlayPage(
    title: name,
    url: url,
    image: _nonEmpty(data['header_image']) ?? '',
    author: _words([
      for (final maker in _asList(data['developers']) ?? const []) '$maker',
      _nonEmpty(_asMap(data['release_date'])['date']),
      players,
    ]),
    blocks: [
      if (cleanDescription(_nonEmpty(data['short_description']) ?? '')
          case final about when about.isNotEmpty)
        OverlayBlock('p', about),
      if (data['is_free'] == true)
        const OverlayBlock('h', 'Free to play')
      else if (_nonEmpty(price['final_formatted']) case final cost?)
        OverlayBlock(
          'h',
          off > 0 ? '$cost  (−$off%, was ${price['initial_formatted']})' : cost,
        ),
      for (final shot in (_asList(data['screenshots']) ?? const []).take(9))
        OverlayBlock(
          'tile',
          '',
          image: _nonEmpty(_asMap(shot)['path_thumbnail']) ?? '',
          url: _nonEmpty(_asMap(shot)['path_full']) ?? '',
        ),
      OverlayBlock('row', 'News', url:
          'https://store.steampowered.com/news/app/$app'),
      OverlayBlock('row', 'Guides', url: '$hub/guides/'),
      OverlayBlock('row', 'Discussions', url: '$hub/discussions/'),
      OverlayBlock('row', 'Artwork', url: '$hub/images/'),
      OverlayBlock('row', 'Screenshots', url: '$hub/screenshots/'),
      const OverlayBlock('h', 'About this game'),
      ...parseOverlayBlocks(_nonEmpty(data['about_the_game']) ?? '').take(120),
    ],
  );
}

Future<OverlayPage> _steamNewsPage(
  String url,
  int app,
  String wanted,
  Future<String> Function(String) load,
) async {
  final news = parseSteamNews(
    await load(
      'https://api.steampowered.com/ISteamNews/GetNewsForApp/v2/'
      '?appid=$app&count=20&maxlength=0&format=json',
    ),
  );
  String number(OverlayNews item) =>
      Uri.parse(item.url).pathSegments.lastOrNull ?? '';
  for (final item in news) {
    if (wanted.length > 8 && number(item) == wanted) return item.page;
  }
  return OverlayPage(
    title: 'News',
    url: url,
    blocks: [
      for (final item in news)
        OverlayBlock(
          'row',
          item.title,
          detail: DateTime.fromMillisecondsSinceEpoch(item.date * 1000)
              .toIso8601String()
              .substring(0, 10),
          url: number(item).length > 8
              ? 'https://store.steampowered.com/news/app/$app/view/'
                    '${number(item)}'
              : item.url,
        ),
    ],
  );
}

Future<OverlayPage> _protonPage(
  String url,
  int app,
  Future<String> Function(String) load,
) async {
  final Map<String, dynamic> report;
  try {
    report = _asMap(
      jsonDecode(
        await load('https://www.protondb.com/api/v1/reports/summaries/$app.json'),
      ),
    );
  } on FormatException {
    throw PlatformExceptionText('ProtonDB sent an unexpected answer.');
  }
  ProtonRating rate(String key) =>
      ProtonRating('${report[key] ?? ''}', _asInt(report['total']) ?? 0);
  final now = rate('tier');
  return OverlayPage(
    title: 'ProtonDB',
    url: url,
    author: '${now.reports} reports from players on Linux',
    blocks: [
      for (final (label, rating) in [
        ('Overall', now),
        ('Lately', rate('trendingTier')),
        ('Best', rate('bestReportedTier')),
      ])
        if (rating.known)
          OverlayBlock(
            'row',
            '$label: ${rating.label}',
            detail: rating.meaning,
          ),
      if (_nonEmpty(report['confidence']) case final sure?)
        OverlayBlock('p', 'How sure this is: $sure'),
    ],
  );
}

const _noArticle = {
  'nav', 'header', 'footer', 'aside', 'form', 'button', 'svg', 'noscript', //
  'select', 'template', 'dialog', 'iframe',
};

/// The readable part of any page.
OverlayPage? parseWebArticle(String url, String html) {
  final page = _parseHtml(html);
  final base = Uri.parse(url);
  final meta = <String, String>{};
  for (final element in page.inside.where((e) => e.tag == 'meta')) {
    final name = element.attributes['property'] ?? element.attributes['name'];
    final content = element.attributes['content'];
    if (name != null && content != null) {
      meta.putIfAbsent(name.toLowerCase(), () => htmlText(content).trim());
    }
  }
  _Element? find(bool Function(_Element) test) =>
      page.inside.where(test).firstOrNull;
  final title =
      meta['og:title'] ?? find((element) => element.tag == 'title')?.text ?? '';
  final main =
      find((element) => element.tag == 'article') ??
      find(
        (element) =>
            element.tag == 'main' || element.attributes['role'] == 'main',
      ) ??
      find((element) => element.tag == 'body') ??
      page;
  final blocks = <OverlayBlock>[];
  final text = StringBuffer();
  var link = '';
  var linked = 0;

  String address(String? value) {
    if (value == null || value.startsWith('#')) return '';
    try {
      return webPageUrl(base.resolve(htmlText(value)).toString());
    } on FormatException {
      return '';
    }
  }

  void flush(String type) {
    final words = htmlText(
      text.toString(),
    ).split('\n').map((line) => line.trim()).join('\n').trim();
    text.clear();
    final target = link;
    // Mostly a link: an entry of a list rather than a sentence.
    final row = target.isNotEmpty && linked * 10 >= words.length * 8;
    link = '';
    linked = 0;
    if (words.length < 2) return;
    blocks.add(
      row && type != 'h'
          ? OverlayBlock('row', words, url: target)
          : OverlayBlock(type, words, url: target),
    );
  }

  void walk(_Element element, String type) {
    for (final child in element.children) {
      if (blocks.length >= _overlayBlockLimit) return;
      if (child is String) {
        text.write(child.replaceAll(RegExp(r'\s+'), ' '));
        continue;
      }
      if (child is! _Element || _noArticle.contains(child.tag)) continue;
      switch (child.tag) {
        case 'br':
          text.write('\n');
        case 'img':
          final source = overlayImageUrl(address(child.attributes['src']));
          final width = int.tryParse(child.attributes['width'] ?? '') ?? 999;
          // Little ones are buttons and counters.
          if (source.isEmpty || width < 64 || source.contains('.svg')) break;
          flush(type);
          blocks.add(OverlayBlock('img', source));
        case 'a':
          final before = text.length;
          walk(child, type);
          final target = address(child.attributes['href']);
          if (target.isNotEmpty && text.length > before) {
            if (link.isEmpty) link = target;
            linked += text.length - before;
          }
        case 'h1' || 'h2' || 'h3' || 'h4':
          flush(type);
          walk(child, 'h');
          flush('h');
        case 'p' || 'li' || 'div' || 'section' || 'blockquote' || 'pre' ||
            'ul' || 'ol' || 'table' || 'tr' || 'dd' || 'dt' || 'figure' ||
            'figcaption' || 'article' || 'main':
          flush(type);
          final inner = child.tag == 'li' ? 'li' : type;
          walk(child, inner);
          flush(inner);
        default:
          walk(child, type);
      }
    }
  }

  walk(main, 'p');
  flush('p');
  final about = meta['og:description'] ?? meta['description'] ?? '';
  final words = blocks.fold(0, (sum, block) => sum + block.text.length);
  // Pages a script builds still say what they are about.
  if (words < 200 && about.isNotEmpty) {
    blocks.insert(0, OverlayBlock('p', about));
  }
  if (title.isEmpty && blocks.isEmpty) return null;
  final cover = overlayImageUrl(address(meta['og:image']));
  return OverlayPage(
    title: title.isEmpty
        ? base.host
        : title.replaceAll(RegExp(r'\s+'), ' ').trim(),
    url: url,
    author: meta['og:site_name'] ?? base.host,
    image: blocks.any((block) => block.text == cover) ? '' : cover,
    blocks: blocks,
  );
}
