part of '../steam.dart';

typedef SteamNews = ({int appid, String title, String url, int date, String image});

/// How long news are shown before Steam is asked again.
const _newsAge = Duration(hours: 3);

File _newsFile() => File('${configDir().path}/steam-news.json');

Map<String, dynamic>? _news;

/// The latest announcements of [appids], the newest first, from Steam's public
/// news. Games without any, or that could not be asked about, are left out.
Future<List<SteamNews>> steamNews(
  Iterable<int> appids, {
  int each = 3,
  Future<String> Function(String url) get = _httpGet,
}) async {
  final known = _news ??= await () async {
    try {
      return _asMap(jsonDecode(await _newsFile().readAsString()));
    } catch (_) {
      return <String, dynamic>{};
    }
  }();
  final now = _unixNow();
  bool old(int appid) =>
      now - (_asInt(_asMap(known['$appid'])['at']) ?? 0) >= _newsAge.inSeconds;
  final wanted = appids.toSet();
  final missing = wanted.where(old).toList();
  if (missing.isNotEmpty) {
    await Future.wait([
      for (final appid in missing)
        () async {
          try {
            known['$appid'] = {
              'at': now,
              'items': [
                for (final item in parseSteamNews(await get(
                  'https://api.steampowered.com/ISteamNews/GetNewsForApp/v2/'
                  '?appid=$appid&count=5&maxlength=0'
                  '&feeds=steam_community_announcements',
                )))
                  {
                    'title': item.title,
                    'url': item.url,
                    'date': item.date,
                    'image': item.page.blocks
                            .where((block) => block.type == 'img')
                            .firstOrNull
                            ?.text ??
                        '',
                  },
              ],
            };
          } catch (_) {
            // Asked again next time.
          }
        }(),
    ]);
    known.removeWhere(
      (_, value) => now - (_asInt(_asMap(value)['at']) ?? 0) > 7 * 86400,
    );
    try {
      await inTurn(
        _newsFile().path,
        () => replaceFile(_newsFile(), jsonEncode(known)),
      );
    } on FileSystemException {
      // Only a cache.
    }
  }
  return [
    for (final appid in wanted)
      for (final item
          in (_asList(_asMap(known['$appid'])['items']) ?? const []).take(each))
        (
          appid: appid,
          title: '${_asMap(item)['title']}',
          url: '${_asMap(item)['url']}',
          date: _asInt(_asMap(item)['date']) ?? 0,
          image: '${_asMap(item)['image'] ?? ''}',
        ),
  ]..sort((a, b) => b.date.compareTo(a.date));
}
