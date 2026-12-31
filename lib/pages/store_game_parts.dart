import 'dart:async';
import 'dart:ui' show PlatformDispatcher;

import 'package:material_ui/material_ui.dart';

import '../css.dart';
import '../platform.dart' show errorText;
import '../storefront.dart';
import '../tokens.dart';
import '../widgets.dart';
import 'dialogs/reviews_dialog.dart';
import 'steam_panel.dart' show thousands;
import 'store_extras.dart';
import 'store_hover.dart';
import 'store_offer_card.dart';

/// Words that lead somewhere, such as who made a game.
class StoreLink extends StatelessWidget {
  const StoreLink(this.text, {super.key, this.onTap, this.size = 13, this.color});

  final String text;
  final VoidCallback? onTap;
  final double size;
  final Color? color;

  @override
  Widget build(BuildContext context) => Pressable(
        onTap: onTap,
        enabled: onTap != null,
        focusRadius: S.xs,
        semanticLabel: text,
        builder: (context, state) => CssText(
          text,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: gs(
            size,
            lineHeight: 1.45,
            color: onTap == null
                ? C.onSurface
                : state.hovered
                    ? C.onSurface
                    : color ?? C.primary,
          ),
        ),
      );
}

/// The picture, words and people behind a game, beside its trailers.
class GameSummary extends StatelessWidget {
  const GameSummary({
    super.key,
    required this.offer,
    required this.description,
    this.details,
    this.info,
    this.recent,
    this.onBrowse,
  });

  final StoreOffer offer;
  final String description;
  final StoreGameDetails? details;
  final SteamStoreInfo? info;
  final ({int positive, int all})? recent;
  final ValueChanged<StoreQuery>? onBrowse;

  Widget _line(String name, Widget value) => Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 104,
            child: CssText(name,
                style: gs(13, lineHeight: 1.45, color: C.onSurfaceVariant)),
          ),
          Expanded(child: value),
        ],
      );

  Widget _reviews(String name, String rating, int positive, int all) => _line(
        name,
        CssTip(
          message: '$positive% of ${thousands(all)} reviews recommend it',
          child: Text.rich(
            TextSpan(
              children: [
                TextSpan(
                  text: tr(rating),
                  style: gs(13,
                      weight: 600,
                      lineHeight: 1.45,
                      color: ratingColor(positive)),
                ),
                TextSpan(
                  text: '  (${thousands(all)})',
                  style: gs(13, lineHeight: 1.45, color: C.onSurfaceVariant),
                ),
              ],
            ),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
      );

  Widget _people(String name, List<String> people, StoreQuery Function(String) of) =>
      _line(
        name,
        Wrap(
          spacing: 8,
          children: [
            for (final one in people)
              StoreLink(
                one,
                onTap: onBrowse == null ? null : () => onBrowse!(of(one)),
              ),
          ],
        ),
      );

  @override
  Widget build(BuildContext context) {
    final details = this.details;
    final info = this.info;
    final recent = this.recent;
    final released = offer.released;
    final day = details != null && details.releaseDate.isNotEmpty
        ? details.releaseDate
        : released == null
            ? ''
            : '${storeDate(released)}, ${released.toLocal().year}';
    final makers = details != null && details.developers.isNotEmpty
        ? details.developers
        : [if (offer.seller.isNotEmpty) offer.seller];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AspectRatio(
          aspectRatio: 460 / 215,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(S.m),
            child: OfferArt(offer: offer),
          ),
        ),
        if (description.isNotEmpty) ...[
          const SizedBox(height: 12),
          CssText.raw(
            description,
            maxLines: 7,
            overflow: TextOverflow.ellipsis,
            style: gs(13, lineHeight: 1.5, color: C.onSurface),
          ),
        ],
        const SizedBox(height: 14),
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 4,
          children: [
            if (recent != null && recent.all >= 10)
              _reviews(
                'Recent reviews',
                reviewWords(recent.positive, recent.all),
                (recent.positive * 100 / recent.all).round(),
                recent.all,
              ),
            if (info != null)
              info.reviews == 0
                  ? _line('All reviews', const StoreLink('No reviews yet'))
                  : _reviews('All reviews', info.rating, info.positive,
                      info.reviews),
            if (day.isNotEmpty) _line('Release date', StoreLink(day)),
            if (makers.isNotEmpty)
              _people('Developer', makers,
                  (name) => StoreQuery(developer: name)),
            if (details != null && details.publishers.isNotEmpty)
              _people('Publisher', details.publishers,
                  (name) => StoreQuery(publisher: name)),
          ],
        ),
        if (info != null && info.tags.isNotEmpty) ...[
          const SizedBox(height: 14),
          CssText('Popular tags for this game',
              style: gs(13, lineHeight: 1.45, color: C.onSurfaceVariant)),
          const SizedBox(height: 6),
          _TagLine(info.tags, onBrowse: onBrowse),
        ],
      ],
    );
  }
}

class _TagLine extends StatefulWidget {
  const _TagLine(this.tags, {this.onBrowse});

  final List<StoreTag> tags;
  final ValueChanged<StoreQuery>? onBrowse;

  @override
  State<_TagLine> createState() => _TagLineState();
}

class _TagLineState extends State<_TagLine> {
  static const _few = 5;
  bool _all = false;

  Widget _tag(String name, VoidCallback? onTap, {String? label}) => Pressable(
        onTap: onTap,
        enabled: onTap != null,
        focusRadius: S.s,
        semanticLabel: label ?? name,
        builder: (context, state) => CssBox(
          'store-tag',
          height: 26,
          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
          decoration: BoxDecoration(
            color: fade(C.primary, state.hovered ? .3 : .16),
            borderRadius: BorderRadius.circular(S.s),
          ),
          child: CssText(
            name,
            style: gs(12, lineHeight: 20 / 12, color: C.onSurface),
          ),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final browse = widget.onBrowse;
    return Wrap(
      spacing: 4,
      runSpacing: 4,
      children: [
        for (final tag in _all ? widget.tags : widget.tags.take(_few))
          _tag(tag.name,
              browse == null ? null : () => browse(StoreQuery(tags: [tag]))),
        if (widget.tags.length > _few)
          _tag(_all ? '−' : '+', () => setState(() => _all = !_all),
              label: _all ? 'Fewer tags' : 'All tags'),
      ],
    );
  }
}

/// One way to get a game: what it is called, what it costs and the button.
class PurchaseBox extends StatelessWidget {
  const PurchaseBox({
    super.key,
    required this.title,
    required this.offer,
    required this.button,
    required this.onTap,
    this.notes = const [],
    this.enabled = true,
    this.main = false,
    this.icon,
    this.extra,
  });

  final String title;

  /// Its price is shown.
  final StoreOffer offer;
  final String button;
  final String? icon;
  final VoidCallback onTap;
  final List<Widget> notes;
  final bool enabled;
  final bool main;

  /// Beside the price.
  final Widget? extra;

  @override
  Widget build(BuildContext context) => CssBox(
        'offer',
        margin: const EdgeInsets.only(bottom: 12),
        padding: const EdgeInsets.fromLTRB(20, 14, 14, 14),
        decoration: BoxDecoration(
          color: C.surfaceContainerHigh,
          borderRadius: BorderRadius.circular(S.l),
        ),
        child: Row(
          children: [
            StoreIcon(offer.store, size: 24),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  CssText(
                    title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: gs(18,
                        weight: 500, lineHeight: 1.35, color: C.onSurface),
                  ),
                  ...notes,
                ],
              ),
            ),
            ?extra,
            const SizedBox(width: 12),
            CssBox(
              'offer-price',
              padding: const EdgeInsets.fromLTRB(14, 5, 5, 5),
              decoration: BoxDecoration(
                color: C.surface,
                borderRadius: BorderRadius.circular(S.l),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  PriceBlock(offer: offer),
                  const SizedBox(width: 14),
                  CssButton(
                    label: button,
                    icon: icon,
                    iconSize: 18,
                    enabled: enabled,
                    kind: main ? CssButtonKind.filled : CssButtonKind.tonal,
                    onTap: onTap,
                  ),
                ],
              ),
            ),
          ],
        ),
      );
}

/// What can be bought for a game.
class AddonCard extends StatefulWidget {
  const AddonCard(this.addons, {super.key, required this.onOpen});

  final List<FoundGame> addons;
  final ValueChanged<StoreOffer> onOpen;

  @override
  State<AddonCard> createState() => _AddonCardState();
}

class _AddonCardState extends State<AddonCard> {
  static const _few = 5;
  bool _all = false;

  @override
  Widget build(BuildContext context) {
    final addons = widget.addons;
    return StoreCard(
      'store-addons',
      title: 'Content for this game',
      end: addons.length <= _few
          ? null
          : CssButton(
              label: _all ? 'Show less' : 'Show all ${addons.length}',
              kind: CssButtonKind.text,
              onTap: () => setState(() => _all = !_all),
            ),
      child: Column(
        spacing: 4,
        children: [
          for (final addon in _all ? addons : addons.take(_few))
            Pressable(
              onTap: () => widget.onOpen(addon.offer),
              focusRadius: S.s,
              semanticLabel: addon.offer.title,
              builder: (context, state) => CssBox(
                'store-addon',
                height: 44,
                padding: const EdgeInsets.symmetric(horizontal: 12),
                decoration: BoxDecoration(
                  color: fade(C.onSurface, state.hovered ? .1 : .04),
                  borderRadius: BorderRadius.circular(S.s),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: CssText.raw(
                        addon.offer.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: gs(14, color: C.onSurface),
                      ),
                    ),
                    const SizedBox(width: 12),
                    PriceTag(offer: addon.offer),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}

const _featureIcons = {
  2: 'person', 1: 'group', 9: 'group', 38: 'group', 36: 'group', 49: 'group', //
  24: 'group', 37: 'group', 39: 'group', 47: 'group', 20: 'public',
  22: 'emoji_events', 23: 'cloud', 28: 'sports_esports', 18: 'sports_esports',
  29: 'widgets', 30: 'widgets', 62: 'group', 41: 'computer', 42: 'computer',
  43: 'computer', 44: 'computer', 15: 'show_chart', 25: 'show_chart',
};

/// What a game can do, in which languages, and where to read more about it.
class GameFacts extends StatefulWidget {
  const GameFacts({
    super.key,
    required this.details,
    required this.links,
    this.players = '',
    this.onBrowse,
  });

  final StoreGameDetails? details;
  final List<(String icon, String label, VoidCallback open)> links;

  /// How many play it right now, in words.
  final String players;
  final ValueChanged<StoreQuery>? onBrowse;

  @override
  State<GameFacts> createState() => _GameFactsState();
}

class _GameFactsState extends State<GameFacts> {
  static const _few = 6;
  bool _allLanguages = false;

  Widget _row(String icon, String label, VoidCallback? onTap) => Pressable(
        onTap: onTap,
        enabled: onTap != null,
        focusRadius: S.s,
        semanticLabel: label,
        builder: (context, state) => CssBox(
          'store-fact',
          margin: const EdgeInsets.only(bottom: 3),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
          decoration: BoxDecoration(
            color: fade(C.primary, state.hovered ? .2 : .09),
            borderRadius: BorderRadius.circular(S.s),
          ),
          child: Row(
            children: [
              SymbolIcon(icon, size: 18, color: C.primary),
              const SizedBox(width: 10),
              Expanded(
                child: CssText(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: gs(13, lineHeight: 1.4, color: C.onSurface),
                ),
              ),
            ],
          ),
        ),
      );

  VoidCallback? _browse(StoreTag feature) {
    final browse = widget.onBrowse;
    if (browse == null) return null;
    if (StoreQuery.playerModes.containsKey(feature.id)) {
      return () => browse(StoreQuery(players: {feature.id}));
    }
    return StoreQuery.gameFeatures.containsKey(feature.id)
        ? () => browse(StoreQuery(features: {feature.id}))
        : null;
  }

  Widget _languages(List<(String, bool)> all) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final (name, spoken) in _allLanguages ? all : all.take(_few))
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 2),
              child: Row(
                children: [
                  Expanded(
                    child: CssText(name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: gs(13, lineHeight: 1.4, color: C.onSurface)),
                  ),
                  CssText(spoken ? 'Voice and text' : 'Text',
                      style: gs(13,
                          lineHeight: 1.4, color: C.onSurfaceVariant)),
                ],
              ),
            ),
          if (all.length > _few)
            Align(
              alignment: Alignment.centerLeft,
              child: Padding(
                padding: const EdgeInsets.only(top: 4),
                child: StoreLink(
                  _allLanguages
                      ? 'Show less'
                      : 'See all ${all.length} languages',
                  onTap: () =>
                      setState(() => _allLanguages = !_allLanguages),
                ),
              ),
            ),
        ],
      );

  @override
  Widget build(BuildContext context) {
    final details = widget.details;
    final features = details?.features ?? const <StoreTag>[];
    final languages = details?.languages ?? const <(String, bool)>[];
    final score = details?.metacritic;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (features.isNotEmpty || widget.players.isNotEmpty)
          StoreCard(
            'store-facts',
            title: 'Features',
            child: Column(
              children: [
                if (widget.players.isNotEmpty)
                  _row('show_chart', widget.players, null),
                for (final feature in features)
                  _row(
                    _featureIcons[feature.id] ?? 'check',
                    feature.id == 22 && details!.achievements > 0
                        ? '${details.achievements} Steam Achievements'
                        : feature.name,
                    _browse(feature),
                  ),
              ],
            ),
          ),
        if (score != null)
          StoreCard(
            'store-score',
            title: 'Metacritic',
            end: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
              decoration: BoxDecoration(
                color: score >= 75
                    ? const Color(0xFF3F7D20)
                    : score >= 50
                        ? const Color(0xFF9A7B16)
                        : const Color(0xFF9B2C22),
                borderRadius: BorderRadius.circular(S.s),
              ),
              child: CssText('$score',
                  style: gs(18, weight: 700, color: Colors.white)),
            ),
            child: const SizedBox.shrink(),
          ),
        if (languages.isNotEmpty)
          StoreCard(
            'store-languages',
            title: 'Languages',
            child: _languages(languages),
          ),
        if (!css.hidden('community-card'))
          StoreCard(
            'community-card',
            title: 'Community and links',
            child: Column(
              children: [
                for (final (icon, label, open) in widget.links)
                  _row(icon, label, open),
              ],
            ),
          ),
      ],
    );
  }
}

/// What players say about a game, on its page.
class ReviewSection extends StatefulWidget {
  const ReviewSection({
    super.key,
    required this.appid,
    required this.store,
    required this.first,
    required this.onAll,
    this.info,
    this.onWrite,
  });

  final int appid;
  final Storefront store;

  /// The most helpful ones.
  final List<StoreReview> first;
  final SteamStoreInfo? info;
  final VoidCallback onAll;

  /// Null when the user does not have the game.
  final VoidCallback? onWrite;

  static List<String> get languages =>
      reviewLanguages(PlatformDispatcher.instance.locale.languageCode);

  @override
  State<ReviewSection> createState() => _ReviewSectionState();
}

class _ReviewSectionState extends State<ReviewSection> {
  static const _most = 6;

  late List<StoreReview>? _reviews = widget.first;
  bool? _positive;
  bool _newest = false;
  int _request = 0;
  String _error = '';

  Future<void> _ask({bool? positive, required bool newest}) async {
    final request = ++_request;
    setState(() {
      _positive = positive;
      _newest = newest;
      _error = '';
      _reviews = null;
    });
    try {
      final reviews = await widget.store.steamReviews(
        widget.appid,
        ReviewSection.languages,
        positive: positive,
        newest: newest,
      );
      if (!mounted || request != _request) return;
      setState(() => _reviews = reviews);
    } catch (error) {
      if (!mounted || request != _request) return;
      setState(() => _error = errorText(error));
    }
  }

  @override
  Widget build(BuildContext context) {
    final info = widget.info;
    final reviews = _reviews;
    return StoreCard(
      'store-reviews',
      title: 'Customer reviews',
      end: Row(
        spacing: 8,
        children: [
          if (widget.onWrite case final onWrite?)
            CssButton(
              label: 'Write a review',
              icon: 'rate_review',
              iconSize: 18,
              kind: CssButtonKind.tonal,
              onTap: onWrite,
            ),
          CssButton(
            label: 'All reviews',
            kind: CssButtonKind.text,
            onTap: widget.onAll,
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (info != null && info.reviews > 0) ...[
            CssText(
              info.rating,
              style: gs(17, weight: 600, color: ratingColor(info.positive)),
            ),
            CssText(
              '${info.positive}% of ${thousands(info.reviews)} reviews '
              'recommend it',
              style: gs(13, lineHeight: 1.5, color: C.onSurfaceVariant),
            ),
            const SizedBox(height: 12),
          ],
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final (label, positive) in const [
                ('All', null),
                ('Positive', true),
                ('Negative', false),
              ])
                ChipButton(
                  label: label,
                  selected: positive == _positive,
                  onTap: () =>
                      unawaited(_ask(positive: positive, newest: _newest)),
                ),
              const SizedBox(width: 12),
              for (final (label, newest) in const [
                ('Most helpful', false),
                ('Newest', true),
              ])
                ChipButton(
                  label: label,
                  selected: newest == _newest,
                  onTap: () =>
                      unawaited(_ask(positive: _positive, newest: newest)),
                ),
            ],
          ),
          const SizedBox(height: 14),
          if (_error.isNotEmpty)
            CssText(_error, style: gs(14, color: C.error))
          else if (reviews == null)
            CssText('Loading reviews…',
                style: gs(14, color: C.onSurfaceVariant))
          else if (reviews.isEmpty)
            CssText('There are none in your language or English.',
                style: gs(14, color: C.onSurfaceVariant))
          else
            for (final review in reviews.take(_most))
              ReviewCard(review, appid: widget.appid),
        ],
      ),
    );
  }
}
