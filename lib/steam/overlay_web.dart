part of '../steam.dart';

/// One piece of a page Tintcade draws itself: a heading (`h`), a paragraph
/// (`p`), a list entry (`li`), an image (`img`), a name (`by`), an entry that
/// opens another page (`row`) or a picture among others (`tile`).
class OverlayBlock {
  const OverlayBlock(
    this.type,
    this.text, {
    this.detail = '',
    this.image = '',
    this.url = '',
  });

  final String type;
  final String text;

  /// Below the text of a row.
  final String detail;
  final String image;
  final String url;

  Map<String, dynamic> toJson() => {
    'type': type,
    'text': text,
    if (detail.isNotEmpty) 'detail': detail,
    if (image.isNotEmpty) 'image': image,
    if (url.isNotEmpty) 'url': url,
  };
}

class OverlayPage {
  const OverlayPage({
    required this.title,
    required this.url,
    this.author = '',
    this.image = '',
    this.blocks = const [],
  });

  final String title;
  final String url;
  final String author;
  final String image;
  final List<OverlayBlock> blocks;

  Map<String, dynamic> toJson() => {
    'title': title,
    'url': url,
    'author': author,
    'image': image,
    'blocks': [for (final block in blocks) block.toJson()],
  };
}

const _overlayBlockLimit = 600;

const _htmlEntities = {
  'amp': '&',
  'lt': '<',
  'gt': '>',
  'quot': '"',
  'apos': "'",
  'nbsp': ' ',
  'hellip': '…',
  'ndash': '–',
  'mdash': '—',
  'bull': '•',
  'middot': '·',
  'copy': '©',
  'reg': '®',
  'trade': '™',
  'laquo': '«',
  'raquo': '»',
  'ldquo': '“',
  'rdquo': '”',
  'lsquo': '‘',
  'rsquo': '’',
};

String htmlText(String value) => value.replaceAllMapped(
  RegExp(r'&(#x[0-9a-fA-F]+|#\d+|[a-zA-Z]+);'),
  (match) {
    final name = match[1]!;
    if (!name.startsWith('#')) return _htmlEntities[name] ?? match[0]!;
    final code = name.startsWith('#x')
        ? int.tryParse(name.substring(2), radix: 16)
        : int.tryParse(name.substring(1));
    final valid =
        code != null &&
        code > 0 &&
        code <= 0x10ffff &&
        (code < 0xd800 || code > 0xdfff);
    return valid ? String.fromCharCode(code) : '';
  },
);

String _inlineText(String html) =>
    htmlText(html.replaceAll(RegExp(r'<[^>]*>'), ' '))
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();

/// Steam scales its own uploads on request, so nothing bigger than the panel
/// is downloaded.
String overlayImageUrl(String url, {int width = 1024}) {
  final uri = Uri.tryParse(htmlText(url));
  if (uri == null || uri.scheme != 'https' || uri.host.isEmpty) return '';
  if (uri.host != 'images.steamusercontent.com') return uri.toString();
  return Uri(
    scheme: 'https',
    host: uri.host,
    path: uri.path,
    query: 'imw=$width&ima=fit&impolicy=Letterbox&letterbox=false',
  ).toString();
}

/// Splits the HTML of a guide, post or news item into blocks.
List<OverlayBlock> parseOverlayBlocks(String html) {
  final blocks = <OverlayBlock>[];
  final open = <({String tag, String type})>[];
  final text = StringBuffer();
  var skip = '';

  String current() {
    for (final entry in open.reversed) {
      if (entry.type.isNotEmpty) return entry.type;
    }
    return 'p';
  }

  void flush() {
    final lines = htmlText(text.toString())
        .split('\n')
        .map((line) => line.replaceAll(RegExp(r'\s+'), ' ').trim())
        .toList();
    text.clear();
    final paragraph = <String>[];
    void end() {
      if (paragraph.isEmpty) return;
      blocks.add(OverlayBlock(current(), paragraph.join('\n')));
      paragraph.clear();
    }

    for (final line in lines) {
      line.isEmpty ? end() : paragraph.add(line);
    }
    end();
  }

  for (final match in RegExp(
    r'<!--.*?-->|<(/?)([a-zA-Z][a-zA-Z0-9]*)([^>]*)>|[^<]+|<',
    dotAll: true,
  ).allMatches(html)) {
    if (blocks.length >= _overlayBlockLimit) break;
    final tag = match[2]?.toLowerCase();
    if (tag == null) {
      if (skip.isEmpty && !match[0]!.startsWith('<!--')) {
        text.write(match[0]!.replaceAll(RegExp(r'\s+'), ' '));
      }
      continue;
    }
    final closing = match[1] == '/';
    if (skip.isNotEmpty) {
      if (closing && tag == skip) skip = '';
      continue;
    }
    final attributes = match[3]!;
    switch (tag) {
      case 'script' || 'style':
        if (!closing) skip = tag;
      case 'br':
        text.write('\n');
      case 'td' || 'th':
        if (closing) text.write('   ');
      case 'tr' || 'ul' || 'ol' || 'hr':
        flush();
      case 'img':
        if (RegExp('class="[^"]*emoticon').hasMatch(attributes)) break;
        final source = RegExp(r'src="([^"]+)"').firstMatch(attributes)?[1];
        final url = source == null ? '' : overlayImageUrl(source);
        if (url.isEmpty) break;
        flush();
        blocks.add(OverlayBlock('img', url));
      case 'div' || 'p' || 'li' || 'blockquote' || 'pre' ||
          'h1' || 'h2' || 'h3' || 'h4':
        flush();
        if (closing) {
          final index = open.lastIndexWhere((entry) => entry.tag == tag);
          if (index >= 0) open.removeRange(index, open.length);
          break;
        }
        final heading =
            RegExp(r'^h\d$').hasMatch(tag) ||
            RegExp(r'class="[^"]*bb_h\d').hasMatch(attributes);
        open.add((tag: tag, type: heading ? 'h' : (tag == 'li' ? 'li' : '')));
    }
  }
  flush();
  return blocks;
}

/// Turns the markup of Steam announcements into the HTML of its web pages.
String steamBbCodeToHtml(String text) {
  const images = 'https://clan.fastly.steamstatic.com/images';
  return text
      .replaceAll('{STEAM_CLAN_IMAGE}', images)
      .replaceAll('{STEAM_CLAN_LOC_IMAGE}', images)
      .replaceAll(r'\[', '&#91;')
      .replaceAllMapped(
        RegExp(r'\[img\s+src="([^"]+)"[^\]]*\](?:\[/img\])?'),
        (match) => '<img src="${match[1]}">',
      )
      .replaceAllMapped(
        RegExp(r'\[img\](.*?)\[/img\]', dotAll: true),
        (match) => '<img src="${match[1]!.trim()}">',
      )
      .replaceAll(
        RegExp(r'\[previewyoutube[^\]]*\].*?\[/previewyoutube\]', dotAll: true),
        '',
      )
      .replaceAll('[*]', '<li>')
      .replaceAll('[/*]', '</li>')
      .replaceAllMapped(
        RegExp(r'\[(/?)(h[1-6]|p|tr|td|th)\b[^\]]*\]'),
        (match) => '<${match[1]}${match[2]}>',
      )
      .replaceAllMapped(
        RegExp(r'\[(/?)(?:list|olist|table|quote|code)\b[^\]]*\]'),
        (match) => '<${match[1]}ul>',
      )
      .replaceAll(
        RegExp(
          r'\[/?(?:b|i|u|s|strike|spoiler|noparse|url|c|dynamiclink|carousel|'
          r'expand|video|color|size|hr)\b[^\]]*\]',
        ),
        '',
      )
      .replaceAll('\n', '<br>');
}

/// The content of the element starting at [start], nested ones included.
String _elementContent(String html, int start, {String tag = 'div'}) {
  final begin = html.indexOf('>', start);
  if (begin < 0) return '';
  var depth = 1;
  for (final match in RegExp('<(/?)$tag\\b').allMatches(html, begin)) {
    depth += match[1] == '/' ? -1 : 1;
    if (depth == 0) return html.substring(begin + 1, match.start);
  }
  return html.substring(begin + 1);
}

String _elementWith(String html, String attribute, {int from = 0}) {
  final index = html.indexOf(attribute, from);
  return index < 0 ? '' : _elementContent(html, index);
}

typedef OverlayGuide = ({
  String id,
  String title,
  String author,
  String text,
  String image,
});

List<OverlayGuide> parseSteamGuideList(String html) {
  final guides = <OverlayGuide>[];
  final starts = RegExp(
    r'<a class="workshopItemCollection [^>]*data-publishedfileid="(\d+)"',
  ).allMatches(html).toList();
  for (var i = 0; i < starts.length; i++) {
    final end = i + 1 < starts.length ? starts[i + 1].start : html.length;
    final item = html.substring(starts[i].start, end);
    final title = _inlineText(_elementWith(item, 'class="workshopItemTitle"'));
    if (title.isEmpty) continue;
    final image = RegExp(
      r'class="workshopItemPreviewImage[^"]*" src="([^"]+)"',
    ).firstMatch(item)?[1];
    guides.add((
      id: starts[i][1]!,
      title: title,
      author: _inlineText(
        RegExp(
              r'class="workshopItemAuthorName[^"]*">(.*?)</span>',
              dotAll: true,
            ).firstMatch(item)?[1] ??
            '',
      ),
      text: _inlineText(_elementWith(item, 'class="workshopItemShortDesc"')),
      image: image == null ? '' : overlayImageUrl(image, width: 128),
    ));
  }
  return guides;
}

String steamGuideUrl(String id) =>
    'https://steamcommunity.com/sharedfiles/filedetails/?id=$id';

OverlayPage? parseSteamGuide(String id, String html) {
  final title = _inlineText(_elementWith(html, 'class="workshopItemTitle"'));
  final sections = html.indexOf('class="guide subSections"');
  if (title.isEmpty || sections < 0) return null;
  final image = RegExp(
    r'<img[^>]*src="([^"]+)"',
  ).firstMatch(_elementWith(html, 'class="guidePreviewImage"'))?[1];
  final blocks = <OverlayBlock>[
    ...parseOverlayBlocks(_elementWith(html, 'class="guideTopDescription"')),
  ];
  for (final section in RegExp(
    r'class="subSection ',
  ).allMatches(html, sections)) {
    if (blocks.length >= _overlayBlockLimit) break;
    final heading = _inlineText(
      _elementWith(html, 'class="subSectionTitle"', from: section.start),
    );
    if (heading.isNotEmpty) blocks.add(OverlayBlock('h', heading));
    blocks.addAll(
      parseOverlayBlocks(
        _elementWith(html, 'class="subSectionDesc"', from: section.start),
      ),
    );
  }
  return OverlayPage(
    title: title,
    url: steamGuideUrl(id),
    author: _inlineText(_elementWith(html, 'class="guideAuthors"')),
    image: image == null ? '' : overlayImageUrl(image, width: 1160),
    blocks: blocks,
  );
}

typedef OverlayTopic = ({
  String url,
  String title,
  String author,
  int replies,
  bool pinned,
});

List<OverlayTopic> parseSteamTopics(String html) {
  final topics = <OverlayTopic>[];
  for (final part in html.split('class="forum_topic ').skip(1)) {
    final url = RegExp(
      r'class="forum_topic_overlay" href="(https://steamcommunity\.com/[^"]+)"',
    ).firstMatch(part)?[1];
    final name = _inlineText(
      _elementWith(part, 'class="forum_topic_name ').replaceAll(
        RegExp(r'<span class="forum_topic_label[^>]*>.*?</span>', dotAll: true),
        '',
      ),
    );
    if (url == null || name.isEmpty) continue;
    final replies = _inlineText(
      _elementWith(part, 'class="forum_topic_reply_count"'),
    ).replaceAll(RegExp(r'\D'), '');
    topics.add((
      url: htmlText(url),
      title: name,
      author: _inlineText(_elementWith(part, 'class="forum_topic_op"')),
      replies: int.tryParse(replies) ?? 0,
      pinned: part.substring(0, part.indexOf('"')).contains('sticky'),
    ));
  }
  return topics;
}

OverlayPage? parseSteamTopic(String url, String html) {
  final title = _inlineText(_elementWith(html, 'id="forum_op_topic_'));
  if (title.isEmpty) return null;
  final author = RegExp(
    r'<a class="[^"]*forum_op_author[^"]*"[^>]*>(.*?)</a>',
    dotAll: true,
  ).firstMatch(html)?[1];
  final blocks = parseOverlayBlocks(
    _elementWith(html, 'id="forum_op_content_'),
  );
  var by = 0;
  for (final comment in RegExp(
    r'id="comment_content_\d+"',
  ).allMatches(html)) {
    if (blocks.length >= _overlayBlockLimit) break;
    final names = RegExp(
      r'commentthread_author_link[^>]*>\s*<bdi>(.*?)</bdi>',
      dotAll: true,
    ).allMatches(html.substring(by, comment.start));
    by = comment.start;
    if (names.isNotEmpty) {
      blocks.add(OverlayBlock('by', _inlineText(names.last[1]!)));
    }
    blocks.addAll(parseOverlayBlocks(_elementContent(html, comment.start)));
  }
  return OverlayPage(
    title: title,
    url: url,
    author: author == null ? '' : 'By ${_inlineText(author)}',
    blocks: blocks,
  );
}

typedef OverlayNews = ({String title, String url, int date, OverlayPage page});

List<OverlayNews> parseSteamNews(String body) {
  final items = _asList(_asMap(_asMap(jsonDecode(body))['appnews'])['newsitems']);
  final news = <OverlayNews>[];
  for (final value in items ?? const []) {
    final item = _asMap(value);
    final title = _nonEmpty(item['title']);
    final url = Uri.tryParse(_nonEmpty(item['url']) ?? '');
    if (title == null || url == null || !url.scheme.startsWith('http')) {
      continue;
    }
    final contents = _nonEmpty(item['contents']) ?? '';
    final link = url.replace(scheme: 'https').toString();
    news.add((
      title: title,
      url: link,
      date: _asInt(item['date']) ?? 0,
      page: OverlayPage(
        title: title,
        url: link,
        author: _nonEmpty(item['feedlabel']) ?? '',
        blocks: parseOverlayBlocks(steamBbCodeToHtml(contents)),
      ),
    ));
  }
  return news;
}

typedef OverlayWorkshopItem = ({String id, String title, bool subscribed});

/// The items on a game's Workshop page. Empty for games without a Workshop.
List<OverlayWorkshopItem> parseSteamWorkshop(String html) => [
  for (final match in RegExp(
    r'filedetails/\?id=(\d+)"[^>]*>\s*<img src="[^"]*" alt="([^"]+)"',
  ).allMatches(html))
    (id: match[1]!, title: _inlineText(match[2]!), subscribed: false),
];

List<OverlayWorkshopItem> parsePublishedFiles(String body) {
  final response = _asMap(_asMap(jsonDecode(body))['response']);
  return [
    for (final value in _asList(response['publishedfiledetails']) ?? const [])
      if (_nonEmpty(_asMap(value)['title']) case final title?)
        (
          id: '${_asMap(value)['publishedfileid']}',
          title: title,
          subscribed: true,
        ),
  ];
}

typedef OverlayPresence = ({String state, String game});

/// What Steam's public profile card says about someone. Null when it says
/// nothing, which is not the same as offline.
OverlayPresence? parseSteamPresence(String html) {
  final state = RegExp(
    r'<span class="persona ([a-z-]+)',
  ).firstMatch(html)?[1];
  if (state == null) return null;
  if (state != 'in-game') {
    return (state: state == 'online' ? 'online' : 'offline', game: '');
  }
  final game = RegExp(
    r'class="miniprofile_game_name">(.*?)</span>',
    dotAll: true,
  ).firstMatch(html)?[1];
  return (state: 'ingame', game: game == null ? '' : _inlineText(game));
}
