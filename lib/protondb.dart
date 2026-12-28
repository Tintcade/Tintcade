import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'paths.dart';

/// How well a Steam game runs on Linux, according to reports on ProtonDB.
class ProtonRating {
  const ProtonRating(this.tier, this.reports);

  final String tier;
  final int reports;

  static const _labels = {
    'platinum': 'Platinum',
    'gold': 'Gold',
    'silver': 'Silver',
    'bronze': 'Bronze',
    'borked': 'Borked',
  };

  static const _meanings = {
    'platinum': 'Runs perfectly',
    'gold': 'Runs well after tweaks',
    'silver': 'Runs with minor issues',
    'bronze': 'Runs, but often crashes',
    'borked': 'Does not run',
  };

  /// ProtonDB has no verdict for games with too few reports.
  bool get known => _labels.containsKey(tier);
  String get label => _labels[tier] ?? '';
  String get meaning => _meanings[tier] ?? '';

  static ProtonRating? fromJson(dynamic raw) {
    if (raw is! Map || raw['tier'] is! String) return null;
    final total = raw['total'];
    return ProtonRating(raw['tier'] as String, total is num ? total.toInt() : 0);
  }
}

String protonDbUrl(int appid) => 'https://www.protondb.com/app/$appid';

class ProtonDb {
  ProtonDb({
    File? cacheFile,
    Future<({int status, String body})> Function(int appid)? fetch,
    this.maxAge = const Duration(days: 7),
  })  : _file = cacheFile ?? File('${configDir().path}/protondb.json'),
        _fetch = fetch ?? _download;

  final File _file;
  final Future<({int status, String body})> Function(int appid) _fetch;
  final Duration maxAge;

  static const _parallel = 2;
  final Map<int, ({ProtonRating rating, int time})> _known = {};
  final Map<int, Future<ProtonRating?>> _pending = {};
  final List<Completer<void>> _waiting = [];
  late final Future<void> _loaded = _load();
  int _active = 0;
  Timer? _saving;

  ProtonRating? peek(int appid) => _known[appid]?.rating;

  /// Null when ProtonDB cannot be reached; tried again the next time.
  Future<ProtonRating?> rating(int appid) =>
      _pending[appid] ??= _rating(appid).whenComplete(() {
        _pending.remove(appid);
      });

  Future<ProtonRating?> _rating(int appid) async {
    await _loaded;
    final cached = _known[appid];
    final now = DateTime.now().millisecondsSinceEpoch;
    if (cached != null && now - cached.time < maxAge.inMilliseconds) {
      return cached.rating;
    }
    while (_active >= _parallel) {
      final turn = Completer<void>();
      _waiting.add(turn);
      await turn.future;
    }
    _active++;
    try {
      final response = await _fetch(appid);
      final rating = switch (response.status) {
        200 => ProtonRating.fromJson(jsonDecode(response.body)),
        404 => const ProtonRating('', 0),
        _ => null,
      };
      if (rating == null) return cached?.rating;
      _known[appid] = (rating: rating, time: now);
      _saving ??= Timer(const Duration(seconds: 2), _save);
      return rating;
    } catch (_) {
      return cached?.rating;
    } finally {
      _active--;
      if (_waiting.isNotEmpty) _waiting.removeAt(0).complete();
    }
  }

  Future<void> _load() async {
    try {
      final raw = jsonDecode(await _file.readAsString());
      if (raw is! Map) return;
      for (final entry in raw.entries) {
        final appid = int.tryParse('${entry.key}');
        final rating = ProtonRating.fromJson(entry.value);
        final time = entry.value is Map ? entry.value['time'] : null;
        if (appid != null && rating != null && time is int) {
          _known[appid] = (rating: rating, time: time);
        }
      }
    } catch (_) {}
  }

  Future<void> _save() async {
    _saving = null;
    try {
      await _file.parent.create(recursive: true);
      final temp = File('${_file.path}.tmp');
      await temp.writeAsString(jsonEncode({
        for (final entry in _known.entries)
          '${entry.key}': {
            'tier': entry.value.rating.tier,
            'total': entry.value.rating.reports,
            'time': entry.value.time,
          },
      }));
      await temp.rename(_file.path);
    } catch (_) {}
  }

  static Future<({int status, String body})> _download(int appid) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 10);
    try {
      final request = await client.getUrl(Uri.parse(
        'https://www.protondb.com/api/v1/reports/summaries/$appid.json',
      ));
      request.headers.set('User-Agent', 'Tintcade/0.1');
      final response = await request.close().timeout(const Duration(seconds: 15));
      final body = await response.transform(utf8.decoder).join();
      return (status: response.statusCode, body: body);
    } finally {
      client.close(force: true);
    }
  }
}

final protonDb = ProtonDb();
