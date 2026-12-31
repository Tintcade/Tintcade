import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../art_cache.dart';
import '../css.dart';
import '../easings.dart';
import '../pages/reader.dart' show WholePicture;
import '../steam.dart' show OverlayBlock;
import '../storefront.dart';
import '../tokens.dart';
import '../trailer.dart';
import '../widgets.dart';
import '../widgets/moving_picture.dart';
import '../widgets/near_view.dart';
import '../widgets/picture_viewer.dart';
import '../widgets/trailer_view.dart';

const _months = [
  'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', //
  'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
];

/// The pictures, videos and text of a game's store page. Nothing is loaded
/// before the page is scrolled close to it.
class StoreShowcase extends StatefulWidget {
  const StoreShowcase({
    super.key,
    required this.appid,
    required this.country,
    this.described = false,
    this.store,
    this.player = videoPlayer,
    this.fetch,
  });

  final int appid;
  final String country;

  /// Whether the page already says what the game is about.
  final bool described;
  final Storefront? store;
  final String? Function() player;

  /// Gets the pieces of a trailer.
  final TrailerFetch? fetch;

  @override
  State<StoreShowcase> createState() => _StoreShowcaseState();
}

class _StoreShowcaseState extends State<StoreShowcase> {
  /// How close it has to be to be loaded.
  static const _near = 300.0;

  SteamShowcase? _game;
  bool _asked = false;
  Timer? _first;
  ScrollPosition? _position;

  @override
  void initState() {
    super.initState();
    // Not while the page is still sliding in.
    _first = Timer(const Duration(milliseconds: 300), _look);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final position = Scrollable.maybeOf(context)?.position;
    if (position == _position) return;
    _position?.removeListener(_look);
    _position = position;
    if (!_asked) position?.addListener(_look);
  }

  @override
  void dispose() {
    _first?.cancel();
    _position?.removeListener(_look);
    super.dispose();
  }

  void _look() {
    if (!mounted || _first?.isActive == true) return;
    final distance = distanceFromView(context);
    if (_asked || distance == null || distance >= _near) return;
    _asked = true;
    _position?.removeListener(_look);
    unawaited(_load());
  }

  Future<void> _load() async {
    try {
      final game = await (widget.store ?? storefront)
          .steamShowcase(widget.appid, widget.country);
      if (mounted) setState(() => _game = game);
    } catch (_) {
      // The page is complete without it.
    }
  }

  Widget _facts(SteamShowcase game) {
    final released = game.released;
    return Wrap(
      spacing: 32,
      runSpacing: 10,
      children: [
        for (final (name, value) in [
          ('Developer', game.developers.join(', ')),
          ('Publisher', game.publishers.join(', ')),
          (
            'Released',
            released == null
                ? ''
                : '${released.day} ${_months[released.month - 1]} '
                    '${released.year}',
          ),
        ])
          if (value.isNotEmpty)
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                CssText(name,
                    style: gs(13,
                        lineHeight: 18 / 13, color: C.onSurfaceVariant)),
                CssText(value,
                    style: gs(15,
                        weight: 500, lineHeight: 21 / 15, color: C.onSurface)),
              ],
            ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final game = _game;
    if (game == null || game.isEmpty) return const SizedBox(width: 1);
    final pictures = game.trailers.isNotEmpty || game.screenshots.isNotEmpty;
    return RiseIn(
      child: CssBox(
        'store-showcase',
        margin: const EdgeInsets.only(top: 12),
        padding: const EdgeInsets.all(20),
        decoration: BoxDecoration(
          color: C.surfaceContainerHigh,
          borderRadius: BorderRadius.circular(S.l),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            CssText('On the store',
                style: gs(18, weight: 500, lineHeight: 24 / 18)),
            const SizedBox(height: 14),
            if (pictures) ...[
              ShowcaseStage(
                game: game,
                player: widget.player,
                fetch: widget.fetch,
              ),
              const SizedBox(height: 18),
            ],
            if (!widget.described && game.description.isNotEmpty) ...[
              CssText.raw(
                game.description,
                style: gs(15, lineHeight: 1.55, color: C.onSurfaceVariant),
              ),
              const SizedBox(height: 16),
            ],
            _facts(game),
            if (game.about.any((block) => block.type != 'img')) ...[
              const SizedBox(height: 20),
              ShowcaseText(game.about),
            ],
          ],
        ),
      ),
    );
  }
}

/// The trailers and pictures of a game: one of them large, all of them below.
class ShowcaseStage extends StatefulWidget {
  const ShowcaseStage({
    super.key,
    required this.game,
    this.player = videoPlayer,
    this.fetch,
  });

  final SteamShowcase game;
  final String? Function() player;
  final TrailerFetch? fetch;

  @override
  State<ShowcaseStage> createState() => _ShowcaseStageState();
}

class _ShowcaseStageState extends State<ShowcaseStage> {
  static const _thumbWidth = 124.0;
  static const _thumbGap = 8.0;

  bool _inView = false;
  bool _playing = false;

  /// Plays all of the chosen trailer. Null for the few silent seconds.
  TrailerPlayer? _trailer;
  bool _large = false;
  int _chosen = 0;
  ScrollPosition? _position;
  final _strip = ScrollController();
  final _stageKey = GlobalKey();
  late final bool _plays = widget.player() != null;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _look());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final position = Scrollable.maybeOf(context)?.position;
    if (position == _position) return;
    _position?.removeListener(_look);
    _position = position?..addListener(_look);
  }

  @override
  void dispose() {
    _position?.removeListener(_look);
    _strip.dispose();
    _trailer?.dispose();
    super.dispose();
  }

  /// Nothing moves while it is scrolled out of view.
  void _look() {
    if (!mounted) return;
    final distance = distanceFromView(_stageKey.currentContext ?? context);
    if (distance == null) return;
    final inView = distance <= 0;
    if (inView != _inView) setState(() => _inView = inView);
  }

  void _endTrailer() {
    _trailer
      ?..removeListener(_trailerChanged)
      ..dispose();
    _trailer = null;
  }

  void _play(StoreTrailer trailer) {
    if (trailer.stream case final stream?) {
      _trailer = TrailerPlayer(
        url: Uri.parse(stream),
        program: widget.player()!,
        fetch: widget.fetch,
      )..addListener(_trailerChanged);
    }
    setState(() => _playing = true);
  }

  void _trailerChanged() {
    // The short one may still play then.
    if (_trailer!.failed && !_large) setState(_endTrailer);
  }

  Future<void> _enlargeTrailer() async {
    setState(() => _large = true);
    await showTrailer(context, _trailer!);
    if (!mounted) return;
    setState(() => _large = false);
    _trailerChanged();
  }

  void _choose(int index) {
    final game = widget.game;
    final count = game.trailers.length + game.screenshots.length;
    _endTrailer();
    setState(() {
      _chosen = index % count;
      _playing = false;
    });
    if (!_strip.hasClients) return;
    final position = _strip.position;
    final middle = _chosen * (_thumbWidth + _thumbGap) +
        _thumbWidth / 2 -
        position.viewportDimension / 2;
    final to = middle.clamp(0.0, position.maxScrollExtent);
    if (MediaQuery.disableAnimationsOf(context)) {
      _strip.jumpTo(to);
    } else {
      unawaited(_strip.animateTo(
        to,
        duration: const Duration(milliseconds: 320),
        curve: easeOutCubic,
      ));
    }
  }

  Future<void> _enlarge() async {
    final game = widget.game;
    final last = await showPictures(
      context,
      [
        for (final small in game.screenshots)
          (small: small, large: largeScreenshot(small)),
      ],
      first: _chosen - game.trailers.length,
    );
    if (mounted && last != null) _choose(last + game.trailers.length);
  }

  Widget _stage() {
    final game = widget.game;
    final trailers = game.trailers;
    final trailer = _chosen < trailers.length ? trailers[_chosen] : null;
    final small = trailer?.still ?? game.screenshots[_chosen - trailers.length];
    final still = MediaQuery.disableAnimationsOf(context);
    final player = _trailer;
    final plays = _plays && (trailer?.stream != null || !still);
    // All of it fits beside the header and the dock.
    return Center(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * .62,
        ),
        child: AspectRatio(
          key: _stageKey,
          aspectRatio: 16 / 9,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(S.m),
            child: Stack(
              fit: StackFit.expand,
              children: [
                Pressable(
                  onTap: trailer == null
                      ? () => unawaited(_enlarge())
                      : !plays
                          ? null
                          : _playing
                              ? () => setState(() => _playing = false)
                              : () => _play(trailer),
                  enabled: trailer == null || plays,
                  semanticLabel: trailer == null
                      ? 'Show it large'
                      : _playing
                          ? 'Stop'
                          : 'Play ${trailer.name}',
                  builder: (context, state) => ColoredBox(
                    color: C.surfaceContainerHighest,
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        // It is there already, until the large one is.
                        ArtImage(url: small),
                        ArtImage(
                          url: trailer == null
                              ? largeScreenshot(small)
                              : largeStill(small),
                        ),
                        if (trailer == null)
                          const SizedBox.shrink()
                        else if (_playing && player == null && !still)
                          TickerMode(
                            enabled: _inView && TickerMode.valuesOf(context).enabled,
                            child: MovingPicture(
                              key: ValueKey(trailer.video),
                              url: trailer.video,
                              player: widget.player,
                            ),
                          )
                        else if (plays && !_playing)
                          Center(
                            child: Container(
                              width: 72,
                              height: 72,
                              decoration: BoxDecoration(
                                color: fade(C.scrim, state.hovered ? .8 : .6),
                                shape: BoxShape.circle,
                              ),
                              child: SymbolIcon(
                                'play_arrow',
                                size: 40,
                                color: Colors.white,
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
                if (player != null)
                  TickerMode(
                    enabled: _inView && TickerMode.valuesOf(context).enabled,
                    child: _large
                        ? const SizedBox.shrink()
                        : TrailerView(
                            player: player,
                            onLarge: () => unawaited(_enlargeTrailer()),
                          ),
                  ),
                for (final (at, icon, step, label) in const [
                  (Alignment.centerLeft, 'chevron_left', -1, 'Previous picture'),
                  (Alignment.centerRight, 'chevron_right', 1, 'Next picture'),
                ])
                  Align(
                    alignment: at,
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: PictureButton(
                        icon: icon,
                        label: label,
                        onTap: () => _choose(_chosen + step),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _thumbs() {
    final game = widget.game;
    final trailers = game.trailers;
    return SizedBox(
      height: _thumbWidth * 9 / 16,
      child: ListView.separated(
        controller: _strip,
        scrollDirection: Axis.horizontal,
        itemCount: trailers.length + game.screenshots.length,
        separatorBuilder: (_, _) => const SizedBox(width: _thumbGap),
        itemBuilder: (context, index) {
          final trailer = index < trailers.length;
          return Pressable(
            onTap: () => _choose(index),
            semanticLabel:
                trailer ? trailers[index].name : 'Picture ${index + 1}',
            builder: (context, state) => CssBox(
              'showcase-thumb',
              checked: index == _chosen,
              width: _thumbWidth,
              clipBehavior: Clip.antiAlias,
              decoration: BoxDecoration(
                color: C.surfaceContainerHighest,
                borderRadius: BorderRadius.circular(S.s),
              ),
              child: Stack(
                fit: StackFit.expand,
                children: [
                  ArtImage(
                    url: trailer
                        ? trailers[index].still
                        : game.screenshots[index - trailers.length],
                  ),
                  if (trailer)
                    const Center(
                      child: SymbolIcon(
                        'play_arrow',
                        size: 28,
                        color: Colors.white,
                      ),
                    ),
                  DecoratedBox(
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(S.s),
                      border: index == _chosen
                          ? Border.all(color: C.primary, width: 2)
                          : null,
                      color: index == _chosen || state.hovered
                          ? null
                          : fade(C.scrim, .35),
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 10,
        children: [_stage(), _thumbs()],
      );
}

/// What a store page says about a game, shortened until it is asked for.
class ShowcaseText extends StatefulWidget {
  const ShowcaseText(this.blocks, {super.key});

  final List<OverlayBlock> blocks;

  @override
  State<ShowcaseText> createState() => _ShowcaseTextState();
}

class _ShowcaseTextState extends State<ShowcaseText> {
  bool _open = false;

  Widget _block(OverlayBlock block) => switch (block.type) {
        'img' => WholePicture(url: block.text, maxHeight: 420),
        'h' => Padding(
            padding: const EdgeInsets.only(top: 8),
            child: CssText.raw(
              block.text,
              style: gs(17, weight: 600, color: C.onSurface),
            ),
          ),
        'li' => Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              CssText('•  ', style: _bodyStyle),
              Expanded(child: LinkText.raw(block.text, style: _bodyStyle)),
            ],
          ),
        _ => LinkText.raw(block.text, style: _bodyStyle),
      };

  TextStyle get _bodyStyle =>
      gs(15, lineHeight: 1.55, color: C.onSurfaceVariant);

  @override
  Widget build(BuildContext context) {
    final blocks = widget.blocks;
    final text = blocks.where((block) => block.type != 'img').take(3);
    final shown = _open ? blocks : text;
    final about = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 10,
      children: [
        CssText('About this game',
            style: gs(18, weight: 500, lineHeight: 24 / 18)),
        for (final block in shown) _block(block),
        if (blocks.length > text.length)
          Align(
            alignment: Alignment.centerLeft,
            child: CssButton(
              label: _open ? 'Show less' : 'Read more',
              kind: CssButtonKind.text,
              onTap: () => setState(() => _open = !_open),
            ),
          ),
      ],
    );
    if (MediaQuery.disableAnimationsOf(context)) return about;
    return AnimatedSize(
      duration: const Duration(milliseconds: 320),
      curve: easeOutCubic,
      alignment: Alignment.topCenter,
      child: about,
    );
  }
}
