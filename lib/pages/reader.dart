import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../couch_mode/pad.dart';
import '../couch_mode/pad_keys.dart';
import '../couch_mode/scale.dart';
import '../css.dart';
import '../art_cache.dart';
import '../friends.dart';
import '../game_library.dart' show Game;
import '../open_files.dart';
import '../platform.dart' show errorText;
import '../profile_sidebar/parts.dart' show ProfileIconButton;
import '../smooth_scroll.dart';
import '../steam.dart';
import '../tokens.dart';
import '../widgets.dart';
import 'community_card.dart' show MarketPriceText;
import 'inside_game.dart' show storeLinkApp;
import 'steam_profile.dart';
import 'store_bundle.dart' show storeLinkBundle;

/// What the pages that open over the app need from the rest of it.
class ReaderLinks {
  FriendsModel? friends;
  void Function(String friend)? onChat;
  String country = '';

  /// Leads to the store's front page.
  VoidCallback? onStore;

  /// A game of the store in the app's own look, for links to it.
  Widget Function(int appid)? storeGame;

  Future<SteamWebPage> Function(String url, {String country}) page =
      fetchWebPage;
  Future<Map<String, dynamic>> Function(String id) profile = loadSteamProfile;
  Future<List<Map<String, dynamic>>> Function(
    String id,
    String text, {
    Map<String, dynamic>? known,
  }) comment = sendSteamComment;
  Future<List<Map<String, dynamic>>> Function(
    String id,
    String gid, {
    Map<String, dynamic>? known,
  }) deleteComment = deleteSteamComment;
  Future<bool> Function(String url) openBrowser = showInBrowser;

  /// Shows a bundle or a package of the store.
  Widget Function(int id, bool package)? storeBundle;

  /// Asks where a game goes and downloads it.
  void Function(Game game)? install;

  /// Shows what the games take on the disks.
  VoidCallback? storage;
}

final readerLinks = ReaderLinks();

/// Shows a web page inside Tintcade.
Future<void> openInside(BuildContext context, String url) {
  final appid = storeLinkApp(url);
  final game = readerLinks.storeGame;
  final bundle = storeLinkBundle(url);
  final sold = readerLinks.storeBundle;
  return _open(
    context,
    insidePages.host == null
        ? InsideEntry(url: url)
        : appid != null && game != null
        ? InsideEntry(url: url, sheet: (_) => game(appid))
        : bundle != null && sold != null
        ? InsideEntry(url: url, sheet: (_) => sold(bundle.id, bundle.package))
        : InsideEntry(url: url),
  );
}

/// Shows everything on someone's Steam profile.
Future<void> openSteamProfile(BuildContext context, String id) =>
    _open(context, InsideEntry(url: steamProfileUrl(id), profileId: id));

/// Shows a sheet as a page of the app, and over it where there are no pages.
Future<void> openSheet(
  BuildContext context,
  String name,
  WidgetBuilder sheet,
) async {
  if (insidePages.show(context, InsideEntry(name: name, sheet: sheet))) return;
  await showDialog<void>(
    context: context,
    barrierColor: fade(C.scrim, .65),
    builder: sheet,
  );
}

Future<void> _open(BuildContext context, InsideEntry entry) async {
  final reader = context.findAncestorStateOfType<_ReaderState>();
  if (reader != null) return reader._go(entry);
  if (insidePages.show(context, entry)) return;
  await showDialog<void>(
    context: context,
    builder: (context) => _Reader(first: entry),
  );
}

/// The place the app has for pages that belong to none of its own.
class InsidePages {
  /// Whether the app took the page.
  bool Function(InsideEntry entry)? host;

  /// Called when a page is about to be shown.
  VoidCallback? onShow;

  bool show(BuildContext context, InsideEntry entry) {
    final navigator = Navigator.of(context, rootNavigator: true);
    if (!(host?.call(entry) ?? false)) return false;
    // Whatever led there is not in the way of it.
    navigator.popUntil((route) => route.isFirst);
    onShow?.call();
    return true;
  }
}

final insidePages = InsidePages();

/// Something that is shown as a page: a website, a profile or a sheet.
class InsideEntry extends ChangeNotifier {
  InsideEntry({
    this.url = '',
    this.profileId = '',
    this.name = '',
    this.sheet,
  });

  /// More of them would only take memory; they are read again when needed.
  static const _mostLoaded = 5;
  static final _loaded = <InsideEntry>[];

  final String url;
  final String name;
  final WidgetBuilder? sheet;
  String profileId;
  OverlayPage? page;
  Map<String, dynamic>? profile;
  String error = '';
  bool _loading = false;

  /// Where it was read to, for the way back.
  double offset = 0;

  String get title => profile?['name'] as String? ?? page?.title ?? name;

  Future<void> load() async {
    if (sheet != null || page != null || profile != null || _loading) return;
    _loading = true;
    try {
      if (profileId.isEmpty) {
        final read = await readerLinks.page(url, country: readerLinks.country);
        page = read.page;
        profileId = read.profile;
      }
      if (profileId.isNotEmpty) {
        profile = await readerLinks.profile(profileId);
      }
      _loaded.add(this);
      if (_loaded.length > _mostLoaded) _loaded.removeAt(0)._release();
    } catch (failure) {
      error = errorText(failure);
    }
    _loading = false;
    notifyListeners();
  }

  void _release() {
    if (hasListeners) return;
    page = null;
    profile = null;
  }

  void again() {
    error = '';
    notifyListeners();
    unawaited(load());
  }

  /// Reads a profile again, as something on it was changed.
  static void changed(String profile) {
    for (final entry in _loaded.toList()) {
      if (entry.profileId != profile) continue;
      _loaded.remove(entry);
      entry
        ..page = null
        ..profile = null;
      if (entry.hasListeners) entry.again();
    }
  }
}

/// Tells what is in it that it is a page of the app, not a dialog.
class InsideScope extends InheritedWidget {
  const InsideScope({super.key, required super.child});

  /// The room the dock takes.
  static double bottomOf(BuildContext context) => has(context) ? 88 : 0;

  static bool has(BuildContext context) =>
      context.getInheritedWidgetOfExactType<InsideScope>() != null;

  @override
  bool updateShouldNotify(InsideScope oldWidget) => false;
}

/// The content of an entry.
class EntryView extends StatefulWidget {
  const EntryView({super.key, required this.entry});

  final InsideEntry entry;

  @override
  State<EntryView> createState() => _EntryViewState();
}

class _EntryViewState extends State<EntryView> {
  late final _scroll = SmoothScrollController(
    initialScrollOffset: widget.entry.offset,
  );
  late final AppLifecycleListener _lifecycle;

  /// Nothing moves while another window has the user's attention.
  bool _watched = true;

  InsideEntry get _entry => widget.entry;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(
      onStateChange: (state) {
        final watched = state == AppLifecycleState.resumed;
        if (watched != _watched) setState(() => _watched = watched);
      },
    );
    _entry.addListener(_changed);
    _scroll.addListener(_moved);
    unawaited(_entry.load());
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  void _moved() {
    if (_scroll.hasClients) _entry.offset = _scroll.offset;
  }

  @override
  void dispose() {
    _entry.removeListener(_changed);
    _lifecycle.dispose();
    _scroll.dispose();
    super.dispose();
  }

  Widget _failed() => Center(
    child: Column(
      mainAxisSize: MainAxisSize.min,
      spacing: 16,
      children: [
        CssText(
          _entry.error,
          textAlign: TextAlign.center,
          style: gs(16, color: C.onSurfaceVariant),
        ),
        Row(
          mainAxisSize: MainAxisSize.min,
          spacing: 8,
          children: [
            CssButton(
              label: 'Try again',
              kind: CssButtonKind.tonal,
              onTap: _entry.again,
            ),
            CssButton(
              label: 'Open in browser',
              kind: CssButtonKind.text,
              onTap: () => unawaited(readerLinks.openBrowser(_entry.url)),
            ),
          ],
        ),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    final entry = _entry;
    final Widget body;
    if (entry.sheet case final sheet?) {
      body = Builder(builder: sheet);
    } else if (entry.error.isNotEmpty) {
      body = _failed();
    } else if (entry.profile case final profile?) {
      body = SteamProfileView(
        key: ObjectKey(profile),
        id: entry.profileId,
        profile: profile,
        controller: _scroll,
      );
    } else if (entry.page case final page?) {
      body = BlockPage(page: page, controller: _scroll);
    } else {
      body = Padding(
        padding: const EdgeInsets.fromLTRB(28, 24, 28, 0),
        child: Align(
          alignment: Alignment.topCenter,
          child: SingleChildScrollView(
            physics: const NeverScrollableScrollPhysics(),
            child: Skeleton(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: 20,
                children: [
                  if (entry.profileId.isNotEmpty)
                    const Row(
                      spacing: 28,
                      children: [
                        Bone(width: 128, height: 128),
                        Bone(width: 260, height: 30),
                      ],
                    )
                  else
                    const Bone(height: 180),
                  for (var i = 0; i < 4; i++) Bone(height: i.isEven ? 90 : 60),
                ],
              ),
            ),
          ),
        ),
      );
    }
    return TickerMode(enabled: _watched, child: body);
  }
}

class _Reader extends StatefulWidget {
  const _Reader({required this.first});

  final InsideEntry first;

  @override
  State<_Reader> createState() => _ReaderState();
}

/// The same pages where the app has no place for them, as in couch mode.
class _ReaderState extends State<_Reader> {
  static const _deepest = 30;

  late final _entries = [widget.first];

  InsideEntry get _entry => _entries.last;

  GlobalObjectKey<_EntryViewState> get _view => GlobalObjectKey(_entry);

  bool _pad(PadKey key) {
    if (key != PadKey.back) {
      final view = _view.currentState;
      return view != null && steerPage(view._scroll, key);
    }
    _back();
    return true;
  }

  void _go(InsideEntry entry) => setState(() {
    _entries.add(entry);
    if (_entries.length > _deepest) _entries.removeAt(0);
  });

  void _back() {
    if (_entries.length > 1) {
      setState(_entries.removeLast);
    } else {
      Navigator.of(context).pop();
    }
  }

  @override
  Widget build(BuildContext context) => PadKeys(
    onKey: _pad,
    child: Focus(
      autofocus: true,
      onKeyEvent: (node, event) {
        if (event is! KeyDownEvent) return KeyEventResult.ignored;
        final back =
            event.logicalKey == LogicalKeyboardKey.goBack ||
            event.logicalKey == LogicalKeyboardKey.arrowLeft &&
                HardwareKeyboard.instance.isAltPressed;
        if (!back) return KeyEventResult.ignored;
        _back();
        return KeyEventResult.handled;
      },
      child: PopDialog(
        backgroundColor: C.surfaceContainer,
        elevation: 0,
        shadowColor: Colors.transparent,
        surfaceTintColor: Colors.transparent,
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(S.xl)),
        insetPadding: const EdgeInsets.all(24),
        child: SizedBox(
          width: 1000,
          height: 660,
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
                child: Row(
                  children: [
                    if (_entries.length > 1)
                      ProfileIconButton(
                        icon: 'arrow_back',
                        label: 'Back',
                        onTap: _back,
                      ),
                    const SizedBox(width: 8),
                    Expanded(child: EntryTitle(entry: _entry)),
                    ProfileIconButton(
                      icon: 'close',
                      label: 'Close',
                      onTap: () => Navigator.of(context).pop(),
                    ),
                  ],
                ),
              ),
              Expanded(child: EntryView(key: _view, entry: _entry)),
            ],
          ),
        ),
      ),
    ),
  );
}

/// The name of a page, and the way to its website.
class EntryTitle extends StatelessWidget {
  const EntryTitle({super.key, required this.entry});

  final InsideEntry entry;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      Expanded(
        child: ListenableBuilder(
          listenable: entry,
          builder: (context, _) => CssText.raw(
            entry.title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: gs(18, weight: 600, color: C.onSurface),
          ),
        ),
      ),
      if (entry.url.isNotEmpty && !couchMode.value) BrowserLink(url: entry.url),
    ],
  );
}

class BrowserLink extends StatelessWidget {
  const BrowserLink({super.key, required this.url});

  final String url;

  @override
  Widget build(BuildContext context) => ProfileIconButton(
    icon: 'open_in_new',
    label: 'Open in browser',
    onTap: () => unawaited(readerLinks.openBrowser(url)),
  );
}

/// A picture as wide as its place, or as wide as it is when that is less.
class WholePicture extends StatefulWidget {
  const WholePicture({super.key, required this.url, this.maxHeight = 560});

  final String url;
  final double maxHeight;

  @override
  State<WholePicture> createState() => _WholePictureState();
}

class _WholePictureState extends State<WholePicture> {
  late double? _width = ArtCache.sizeOf(widget.url)?.width.toDouble();
  late double? _height = ArtCache.sizeOf(widget.url)?.height.toDouble();
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    if (_width == null) unawaited(_measure());
  }

  Future<void> _measure() async {
    final size = await ArtCache.measure(widget.url);
    if (!mounted) return;
    setState(() {
      _width = size?.width.toDouble();
      _height = size?.height.toDouble();
      _failed = _width == null || _height == null;
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_failed) return const SizedBox.shrink();
    final width = _width;
    final height = _height;
    if (width == null || height == null) return const SizedBox(height: 220);
    return Align(
      alignment: Alignment.centerLeft,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: width,
          maxHeight: widget.maxHeight,
        ),
        child: AspectRatio(
          aspectRatio: width / height,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(S.m),
            child: ArtImage(url: widget.url, fit: BoxFit.contain),
          ),
        ),
      ),
    );
  }
}

/// An entry that opens another page.
class PageRow extends StatelessWidget {
  const PageRow({super.key, required this.block});

  final OverlayBlock block;

  @override
  Widget build(BuildContext context) {
    final open = block.url.isEmpty
        ? null
        : () => unawaited(openInside(context, block.url));
    return Pressable(
      onTap: open,
      enabled: open != null,
      cursor: open == null ? MouseCursor.defer : SystemMouseCursors.click,
      focusRadius: S.m,
      semanticLabel: block.text,
      builder: (context, state) => CssBox(
        'page-row',
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(
          color: open == null
              ? Colors.transparent
              : fade(C.onSurface, state.hovered || state.pressed ? .08 : .03),
          borderRadius: BorderRadius.circular(S.m),
        ),
        child: Row(
          children: [
            if (block.image.isNotEmpty) ...[
              SizedBox(
                width: 72,
                height: 44,
                child: ArtImage(url: block.image, fit: BoxFit.contain),
              ),
              const SizedBox(width: 14),
            ],
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  CssText.raw(
                    block.text,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: gs(15, weight: 600, color: C.onSurface),
                  ),
                  if (block.detail.isNotEmpty)
                    CssText.raw(
                      block.detail,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: gs(13, color: C.onSurfaceVariant),
                    ),
                ],
              ),
            ),
            if (open != null)
              SymbolIcon('chevron_right', size: 20, color: C.onSurfaceVariant),
          ],
        ),
      ),
    );
  }
}

class _Tile extends StatelessWidget {
  const _Tile(this.block);

  final OverlayBlock block;

  @override
  Widget build(BuildContext context) {
    final open = block.url.isEmpty
        ? null
        : () => unawaited(openInside(context, block.url));
    return CssTip(
      message: [
        block.text,
        block.detail,
      ].where((line) => line.isNotEmpty).join('\n'),
      child: Pressable(
        onTap: open,
        enabled: open != null,
        cursor: open == null ? MouseCursor.defer : SystemMouseCursors.click,
        focusRadius: S.m,
        semanticLabel: block.text,
        builder: (context, state) => Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            AspectRatio(
              aspectRatio: 16 / 10,
              child: CssBox(
                'tile',
                clipBehavior: Clip.antiAlias,
                decoration: BoxDecoration(
                  color: fade(C.onSurface, state.hovered ? .1 : .05),
                  borderRadius: BorderRadius.circular(S.m),
                ),
                child: ArtImage(
                  url: block.image,
                  fit: open == null || marketItem(block.url) != null
                      ? BoxFit.contain
                      : BoxFit.cover,
                ),
              ),
            ),
            if (block.text.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: CssText.raw(
                  block.text,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: gs(13, color: C.onSurfaceVariant),
                ),
              ),
            if (marketItem(block.url) != null)
              MarketPriceText(key: ValueKey(block.url), url: block.url),
          ],
        ),
      ),
    );
  }
}

/// A page made of blocks. Only what is in view is built.
class BlockPage extends StatelessWidget {
  const BlockPage({super.key, required this.page, required this.controller});

  final OverlayPage page;
  final ScrollController controller;

  static const _columns = 4;

  /// Pictures that follow each other share a line.
  static List<List<OverlayBlock>> lines(List<OverlayBlock> blocks) {
    final lines = <List<OverlayBlock>>[];
    for (final block in blocks) {
      final last = lines.lastOrNull;
      if (block.type == 'tile' &&
          last != null &&
          last.first.type == 'tile' &&
          last.length < _columns) {
        last.add(block);
      } else {
        lines.add([block]);
      }
    }
    return lines;
  }

  Widget _block(BuildContext context, OverlayBlock block) {
    final text = switch (block.type) {
      'h' => gs(19, weight: 700, color: C.onSurface),
      'by' => gs(14, weight: 700, color: C.primary),
      _ => gs(15, lineHeight: 1.5, color: C.onSurfaceVariant),
    };
    return switch (block.type) {
      'img' => WholePicture(url: block.text),
      'icon' => Align(
        alignment: Alignment.centerLeft,
        child: SizedBox.square(
          dimension: 96,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(S.m),
            child: ArtImage(url: block.image),
          ),
        ),
      ),
      'row' => PageRow(block: block),
      'li' => Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          CssText('•  ', style: text),
          Expanded(child: LinkText.raw(block.text, style: text)),
        ],
      ),
      'h' || 'by' => Padding(
        padding: const EdgeInsets.only(top: 10),
        child: CssText.raw(block.text, style: text),
      ),
      _ => LinkText.raw(block.text, style: text),
    };
  }

  @override
  Widget build(BuildContext context) {
    final all = lines(page.blocks);
    final list = ListView.builder(
      controller: controller,
      padding: EdgeInsets.fromLTRB(
        28,
        4,
        28,
        28 + InsideScope.bottomOf(context),
      ),
      itemCount: all.length + 1,
      itemBuilder: (context, index) {
        if (index == 0) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (page.image.isNotEmpty) ...[
                WholePicture(url: page.image, maxHeight: 260),
                const SizedBox(height: 14),
              ],
              CssText.raw(
                page.title,
                style: gs(28, weight: 700, color: C.onSurface),
              ),
              if (page.author.isNotEmpty)
                CssText.raw(
                  page.author,
                  style: gs(14, color: C.onSurfaceVariant),
                ),
              const SizedBox(height: 14),
            ],
          );
        }
        final line = all[index - 1];
        return Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: line.first.type != 'tile'
              ? _block(context, line.first)
              : Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 12,
                  children: [
                    for (var i = 0; i < _columns; i++)
                      Expanded(
                        child: i < line.length
                            ? _Tile(line[i])
                            : const SizedBox.shrink(),
                      ),
                  ],
                ),
        );
      },
    );
    return couchMode.value ? list : SelectionArea(child: list);
  }
}
