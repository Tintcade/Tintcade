import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../css.dart';
import '../game_action.dart' show settleSaves;
import '../game_library.dart';
import '../pages/news_strip.dart';
import '../steam.dart';
import '../tokens.dart';
import '../widgets.dart';

/// Where the saves of a Steam game are, and its news. Shows nothing for what
/// Steam does not tell.
class SteamCards extends StatefulWidget {
  const SteamCards({
    super.key,
    required this.game,
    this.loadNews = steamNews,
    this.showNews = true,
  });

  final Game game;
  final Future<List<SteamNews>> Function(Iterable<int> appids) loadNews;
  final bool showNews;

  @override
  State<SteamCards> createState() => _SteamCardsState();
}

class _SteamCardsState extends State<SteamCards> {
  SteamCloud? _cloud;
  List<SteamNews> _news = const [];

  int get _appid => widget.game.steamId!;

  @override
  void initState() {
    super.initState();
    unawaited(_loadCloud());
    if (widget.showNews) unawaited(_loadNews());
  }

  Future<void> _loadCloud() async {
    if (!widget.game.installed) return;
    final info = await steamApps.info(_appid);
    if (mounted) setState(() => _cloud = info?.cloud);
  }

  Future<void> _loadNews() async {
    final news = await widget.loadNews([_appid]);
    if (mounted) setState(() => _news = news);
  }

  Future<void> _settle() async {
    await settleSaves(context, widget.game);
    await _loadCloud();
  }

  @override
  Widget build(BuildContext context) {
    final cloud = _cloud;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (cloud != null && cloud.used)
          CssBox('cloud-card',
            margin: const EdgeInsets.only(top: 12),
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
            decoration: BoxDecoration(
              color: C.surfaceContainerHigh,
              borderRadius: BorderRadius.circular(S.l),
            ),
            child: Row(
              children: [
                SymbolIcon(
                  cloud.enabled && cloud.account ? 'cloud' : 'cloud_off',
                  size: 28,
                  color: cloud.state == SteamCloudState.conflict
                      ? C.error
                      : C.onSurfaceVariant,
                ),
                const SizedBox(width: 16),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      CssText('Steam Cloud',
                          style:
                              gs(16, weight: 600, lineHeight: 22 / 16)),
                      CssText(
                        [
                          cloud.enabled && cloud.account
                              ? cloud.state.label
                              : 'Off',
                          if (cloud.files > 0)
                            '${cloud.files} files, '
                                '${formatSizeBytes(cloud.size)}',
                        ].join(' · '),
                        style: gs(14,
                            lineHeight: 20 / 14, color: C.onSurfaceVariant),
                      ),
                    ],
                  ),
                ),
                if (cloud.state == SteamCloudState.conflict)
                  CssButton(
                    label: 'Choose',
                    kind: CssButtonKind.tonal,
                    onTap: () => unawaited(_settle()),
                  ),
              ],
            ),
          ),
        if (_news.isNotEmpty) ...[
          const SizedBox(height: 18),
          CssText('News', style: gs(18, weight: 500, lineHeight: 24 / 18)),
          for (final item in _news)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: SizedBox(
                height: 76,
                child: NewsItem(news: item, picture: item.image),
              ),
            ),
        ],
      ],
    );
  }
}
