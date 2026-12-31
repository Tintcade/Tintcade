import 'dart:async';
import 'dart:math' show Random, max, min;

import 'package:flutter/gestures.dart'
    show
        GestureBinding,
        PointerScrollEvent,
        PointerSignalEvent,
        kPrimaryButton;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../collection_actions.dart';
import '../css.dart';
import '../easings.dart';
import '../game_library.dart';
import '../library_filter.dart';
import '../shelves.dart';
import '../steam.dart' show SteamFacts;
import '../tokens.dart';
import '../widgets.dart';
import 'filter_editor.dart';
import 'library_collections.dart';
import 'library_sidebar.dart';
import 'library_tile.dart';
import 'news_strip.dart';

const allFilter = 'All';
const updatesFilter = 'Updates';
const hiddenFilter = 'Hidden';

/// Before the name of a collection, so it is never taken for another filter.
const collectionFilter = 'collection:';

/// How many covers are beside each other.
const _columns = {'Small': 7, 'Medium': 5, 'Large': 3};
const _sizeIcons = {
  'Small': 'apps',
  'Medium': 'grid_view',
  'Large': 'crop_portrait',
};

const librarySorts = [
  'Name (A–Z)',
  'Name (Z–A)',
  'Recently played',
  'Playtime',
  'Size on disk',
  _releaseSort,
  _reviewSort,
  _metacriticSort,
  _friendsSort,
  _addedSort,
  _achievedSort,
];

const _releaseSort = 'Release date';
const _reviewSort = 'Steam reviews';
const _metacriticSort = 'Metacritic score';
const _friendsSort = 'Friends playing';
const _addedSort = 'Date added';
const _achievedSort = 'Achievements';

class LibraryView extends StatefulWidget {
  const LibraryView({
    super.key,
    required this.games,
    required this.loaded,
    required this.filter,
    required this.setFilter,
    required this.onOpen,
    required this.scrollController,
    this.showProton = false,
    this.allAccounts,
    this.onAllAccounts,
    this.news = false,
    this.onUpdateAll,
    this._sort = '',
    this.covers = 'Medium',
    this.onLook,
    this.onMenu,
    this.opened = const [],
    this.onAdd,
    this.onMore,
    this.followed = const [],
    this.onPlay,
    this.wanted = const LibraryFilter(),
    this.onWanted,
    this.onFavorite,
    this.onManyMenu,
    this.friendsIn,
    this.closed = const [],
    this.narrow = false,
  });

  /// The sections beside the covers that are folded up.
  final List<String> closed;

  /// Whether only icons are beside the covers.
  final bool narrow;

  /// Shows only those that fit, of the chosen category.
  final LibraryFilter wanted;
  final ValueChanged<LibraryFilter>? onWanted;

  final void Function(List<Game> games, bool on)? onFavorite;

  /// Shows what can be done with several games, at that place.
  final void Function(List<Game> games, Offset at)? onManyMenu;

  /// How many friends play a game right now.
  final int Function(Game game)? friendsIn;

  /// Plays or installs a game.
  final ValueChanged<Game>? onPlay;

  /// Lets the user add a game of their own; null while that is not possible.
  final ValueChanged<Offset>? onAdd;

  /// Shows what else there is of the user's games, at that place.
  final ValueChanged<Offset>? onMore;

  /// Games the user follows on Steam or here.
  final List<int> followed;

  /// The filters whose games are listed beside the covers.
  final List<String> opened;

  final String _sort;
  String get sort => librarySorts.contains(_sort) ? _sort : librarySorts.first;
  final String covers;

  /// The user wants another order, size or list.
  final void Function({
    String? sort,
    String? covers,
    List<String>? opened,
    List<String>? closed,
    bool? narrow,
  })? onLook;

  /// Shows what can be done with a game, at that place. It can be selected
  /// where there is an [onSelect].
  final void Function(Game game, Offset at, VoidCallback? onSelect)? onMenu;

  /// Whether to show what is new in the games played last.
  final bool news;

  /// Gets every update there is.
  final VoidCallback? onUpdateAll;

  /// Whether games of the other Steam accounts are shown; null hides the chip.
  final bool? allAccounts;
  final ValueChanged<bool>? onAllAccounts;
  final List<Game> games;
  final bool loaded;
  final String filter;
  final ValueChanged<String> setFilter;
  final void Function(int id, String trigger) onOpen;
  final ScrollController scrollController;
  final bool showProton;

  @override
  State<LibraryView> createState() => _LibraryViewState();
}

class _LibraryViewState extends State<LibraryView>
    with SingleTickerProviderStateMixin {
  /// Brings in the covers, one after the other.
  late final _enter = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 860),
  );

  String get _sort => widget.sort;

  /// Whether the user sees all collections instead of games.
  bool get _overview => widget.filter == collectionsHeading;

  bool _filtering = false;

  /// The ids of those the user is about to do something with.
  final _selected = <int>{};
  int? _lastSelected;

  List<Game> get _selection => [
        for (final game in _shown)
          if (_selected.contains(game.id)) game,
      ];

  void _select(Game game, {bool until = false}) => setState(() {
        final shown = _shown;
        final to = shown.indexOf(game);
        final from = shown.indexWhere((other) => other.id == _lastSelected);
        if (until && from >= 0) {
          _selected.addAll([
            for (final game in shown.sublist(min(from, to), max(from, to) + 1))
              game.id,
          ]);
        } else if (!_selected.remove(game.id)) {
          _selected.add(game.id);
        }
        _lastSelected = game.id;
      });

  void _deselect() {
    if (_selected.isEmpty) return;
    setState(_selected.clear);
  }

  void _tapped(Game game) {
    final keys = HardwareKeyboard.instance;
    if (keys.isShiftPressed && _lastSelected != null) {
      _select(game, until: true);
    } else if (keys.isControlPressed ||
        keys.isShiftPressed ||
        _selected.isNotEmpty) {
      _select(game);
    } else {
      widget.onOpen(game.id, 'library-${game.id}');
    }
  }

  void _menuOf(Game game, Offset at) {
    if (_selected.contains(game.id) && _selected.length > 1) {
      widget.onManyMenu?.call(_selection, at);
    } else {
      widget.onMenu?.call(game, at, () => _select(game));
    }
  }

  bool _key(KeyEvent event) {
    if (event is! KeyDownEvent ||
        ModalRoute.of(context)?.isCurrent == false) {
      return false;
    }
    if (event.logicalKey == LogicalKeyboardKey.keyB &&
        HardwareKeyboard.instance.isControlPressed &&
        _roomy) {
      widget.onLook?.call(narrow: !widget.narrow);
      return true;
    }
    if (_selected.isEmpty) return false;
    if (event.logicalKey == LogicalKeyboardKey.escape) {
      _deselect();
      return true;
    }
    if (event.logicalKey == LogicalKeyboardKey.keyA &&
        HardwareKeyboard.instance.isControlPressed &&
        FocusManager.instance.primaryFocus?.context
                ?.findAncestorWidgetOfExactType<EditableText>() ==
            null) {
      setState(() => _selected.addAll([for (final game in _shown) game.id]));
      return true;
    }
    return false;
  }

  /// Whether there is space for names beside the covers.
  bool get _roomy => MediaQuery.sizeOf(context).width >= 840;

  DateTime _resized = DateTime(0);

  /// Ctrl and the wheel make the covers larger or smaller.
  void _wheel(PointerSignalEvent event) {
    if (event is! PointerScrollEvent ||
        event.scrollDelta.dy == 0 ||
        !HardwareKeyboard.instance.isControlPressed) {
      return;
    }
    GestureBinding.instance.pointerSignalResolver.register(event, (_) {
      // A touchpad sends many of them.
      final now = DateTime.now();
      if (now.difference(_resized) < const Duration(milliseconds: 220)) return;
      final sizes = _columns.keys.toList();
      final next =
          sizes.indexOf(widget.covers) + (event.scrollDelta.dy < 0 ? 1 : -1);
      if (next < 0 || next >= sizes.length) return;
      _resized = now;
      widget.onLook?.call(covers: sizes[next]);
    });
  }

  /// What Steam knows of the games is only read when something needs it.
  void _learn() {
    if (!widget.loaded) return;
    if (shelves.fills ||
        _filtering ||
        !widget.wanted.isEmpty ||
        const {_releaseSort, _reviewSort, _metacriticSort}.contains(_sort)) {
      unawaited(shelves.learn(widget.games));
    }
    unawaited(shelves.learnOwned(widget.wanted));
    if (_sort == _addedSort) unawaited(shelves.learnAdded());
    if (_sort == _achievedSort) {
      unawaited(shelves.learnAchieved(widget.games));
    }
  }

  SteamFacts? _facts(Game game) => shelves.facts[game.steamId];

  Future<void> _new([List<Game> games = const []]) async {
    final name = await newCollection(context, games: games);
    if (name == null || !mounted) return;
    _deselect();
    if (games.isEmpty) widget.setFilter('$collectionFilter$name');
  }

  Future<void> _saveWanted() async {
    final name = await newCollection(context, filter: widget.wanted);
    if (name == null || !mounted) return;
    widget.onWanted?.call(const LibraryFilter());
    setState(() => _filtering = false);
    widget.setFilter('$collectionFilter$name');
  }

  Future<void> _rename(String name) async {
    final to = await renameCollection(context, name);
    if (to == null || !mounted) return;
    final before = '$collectionFilter$name';
    final now = '$collectionFilter$to';
    if (widget.opened.contains(before)) {
      widget.onLook?.call(opened: [
        for (final filter in widget.opened) filter == before ? now : filter,
      ]);
    }
    if (widget.filter == before) widget.setFilter(now);
  }

  void _collectionMenu(LibraryCategory category, Offset at) {
    // The favorites are always there.
    if (!category.filter.startsWith(collectionFilter)) return;
    final name = category.label;
    final filled = shelves.isFilled(name);
    unawaited(showPopMenu(context, at, [
      ('widgets', 'Open', () => widget.setFilter(category.filter)),
      ('edit', 'Rename', () => unawaited(_rename(name))),
      if (!filled || shelves.filterOf(name) != null)
        (
          'bolt',
          filled ? 'Change its rule' : 'Fill it by a rule',
          () => unawaited(editRule(context, name)),
        ),
      if (filled)
        (
          'lock',
          'Stop filling it',
          () => unawaited(changeShelves(
                () => shelves.fill(name, null, games: widget.games),
              )),
        ),
      ('delete', 'Delete', () => unawaited(deleteCollection(context, name))),
    ]));
  }

  void _dropped(LibraryCategory category, List<Game> games) {
    _deselect();
    if (category.filter.startsWith(collectionFilter)) {
      unawaited(
        changeShelves(() => shelves.putAll(category.label, games, true)),
      );
    } else {
      widget.onFavorite?.call(games, true);
    }
  }

  /// What was kept may be gone by now, such as a collection.
  LibraryCategory get _chosen {
    final all = [for (final (_, categories) in _sections) ...categories];
    return all.firstWhere(
      (category) => category.filter == widget.filter,
      orElse: () => all.first,
    );
  }

  void _openRandom() {
    final game = _shown[Random().nextInt(_shown.length)];
    widget.onOpen(game.id, 'library-${game.id}');
  }

  @override
  void initState() {
    super.initState();
    shelves.addListener(_shelved);
    _calm = CoverFlight.returning;
    if (widget.loaded) _enter.forward();
    HardwareKeyboard.instance.addHandler(_key);
    _learn();
  }

  @override
  void didUpdateWidget(covariant LibraryView oldWidget) {
    super.didUpdateWidget(oldWidget);
    _learn();
    if (oldWidget.filter != widget.filter) _selected.clear();
    final other = oldWidget.filter != widget.filter ||
        oldWidget.sort != widget.sort ||
        oldWidget.covers != widget.covers;
    if (!other && oldWidget.loaded == widget.loaded) return;
    _calm = false;
    _enter.forward(from: 0);
    if (!other) return;
    final scroll = widget.scrollController;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && scroll.hasClients) scroll.jumpTo(0);
    });
  }

  /// Whether they only appear, because one of them flies back to its place.
  bool _calm = false;

  /// Those further down come together with the last that are in view.
  Widget _arriving(int index, Widget child) => AnimatedBuilder(
        animation: _enter,
        builder: (context, child) {
          final from = _calm ? 0.0 : min(index, 20) * .025;
          final value = MediaQuery.disableAnimationsOf(context)
              ? 1.0
              : Interval(from, from + .5, curve: easeOutQuint)
                  .transform(_enter.value);
          return Opacity(
            opacity: value,
            child: Transform.translate(
              offset: Offset(0, _calm ? 0 : 26 * (1 - value)),
              child: Transform.scale(
                scale: _calm ? 1 : .94 + .06 * value,
                child: child,
              ),
            ),
          );
        },
        child: child,
      );

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_key);
    shelves.removeListener(_shelved);
    _enter.dispose();
    super.dispose();
  }

  void _shelved() {
    _learn();
    setState(() {});
  }

  (List<Game>, int)? _sectionsFor;
  List<(String, List<LibraryCategory>)> _lastSections = const [];

  /// Sorted into categories once, and not again for every rebuild.
  List<(String, List<LibraryCategory>)> get _sections {
    if (_sectionsFor case (final games, final shelved)
        when identical(games, widget.games) && shelved == shelves.version) {
      return _lastSections;
    }
    _sectionsFor = (widget.games, shelves.version);
    final names = {
      for (final game in widget.games) game: game.name.toLowerCase(),
    };
    final games = [...widget.games]
      ..sort((a, b) => names[a]!.compareTo(names[b]!));
    final hidden = {
      for (final game in games)
        if (shelves.isHidden(game)) game,
    };
    LibraryCategory category(
      String filter,
      String icon,
      bool Function(Game game) has, {
      String? label,
      bool also = false,
      bool lists = false,
    }) =>
        (
          filter: filter,
          label: label ?? filter,
          icon: icon,
          lists: lists,
          games: [
            for (final game in games)
              if ((also || !hidden.contains(game)) && has(game)) game,
          ],
        );
    List<LibraryCategory> filled(List<LibraryCategory> categories) => [
          for (final category in categories)
            if (category.games.isNotEmpty) category,
        ];
    final stores = filled([
      category('Steam', 'Steam', (game) => game.stores.contains('Steam')),
      category('Epic Games', 'Epic', (game) => game.stores.contains('Epic')),
      category('Local', 'storage', (game) => game.stores.contains('Local')),
      // Those that plugins added.
      for (final store in {for (final game in widget.games) game.store}
          .difference(const {'Steam', 'Epic', 'Local'}))
        category(store, 'extension', (game) => game.store == store),
    ]);
    final collections = [
      category('Favorites', 'favorite', shelves.isFavorite, lists: true),
      for (final name in shelves.names)
        category(
          '$collectionFilter$name',
          'folder_open',
          (game) => shelves.contains(name, game),
          label: name,
          lists: true,
        ),
    ];
    return _lastSections = [
      (
        '',
        [
          category(allFilter, 'widgets', (_) => true, label: 'All games'),
          category('Installed', 'check_circle', (game) => game.installed),
          category('Uninstalled', 'download', (game) => !game.installed,
              label: 'Not installed'),
          ...filled([
            category(
              'Not played',
              'schedule',
              // Nobody knows it of the others.
              (game) =>
                  game.store == 'Steam' &&
                  game.lastPlayedAt == 0 &&
                  (game.playtime ?? '').isEmpty,
            ),
            category(
              updatesFilter,
              'refresh',
              (game) => game.installed && game.outdated,
              // Hidden or not, an update is one.
              also: true,
            ),
            category('Family', 'group', (game) => game.family),
            category(hiddenFilter, 'visibility_off', hidden.contains,
                also: true),
          ]),
        ],
      ),
      if (stores.length > 1) ('Stores', stores),
      (collectionsHeading, collections),
    ];
  }

  (List<Game>, String, LibraryFilter, Object)? _shownFor;
  List<Game> _lastShown = const [];

  /// The games of the chosen category that are wanted, in the chosen order.
  List<Game> get _shown {
    final all = _chosen.games;
    final now = (all, _sort, widget.wanted, shelves.facts);
    if (_shownFor case (final last, final sort, final wanted, final facts)
        when identical(last, all) &&
            sort == _sort &&
            identical(wanted, widget.wanted) &&
            identical(facts, shelves.facts) &&
            // Friends come and go.
            sort != _friendsSort) {
      return _lastShown;
    }
    _shownFor = now;
    final games = widget.wanted.isEmpty
        ? all
        : [
            for (final game in all)
              if (shelves.fits(widget.wanted, game)) game,
          ];
    final num Function(Game game)? value = switch (_sort) {
      'Playtime' => _playtimeMinutes,
      'Size on disk' => _sizeBytes,
      'Recently played' => (game) => game.lastPlayedAt,
      _releaseSort => (game) => _facts(game)?.releasedAt ?? 0,
      _reviewSort => (game) => _facts(game)?.review ?? 0,
      _metacriticSort => (game) => _facts(game)?.metacritic ?? 0,
      _friendsSort => (game) => widget.friendsIn?.call(game) ?? 0,
      _addedSort => (game) => _addedAt(game) ?? 0,
      // Those without achievements come last.
      _achievedSort => (game) => switch (_achieved(game)) {
          (final done, final all) => done / all,
          null => -1,
        },
      _ => null,
    };
    if (value == null) {
      // They already are in the order of their names.
      return _lastShown =
          _sort == 'Name (Z–A)' ? games.reversed.toList() : games;
    }
    final values = {for (final game in games) game: value(game)};
    final places = {for (final (place, game) in games.indexed) game: place};
    return _lastShown = [...games]..sort((a, b) {
        final result = values[b]!.compareTo(values[a]!);
        return result != 0 ? result : places[a]!.compareTo(places[b]!);
      });
  }

  /// Only the user's own were added by them.
  int? _addedAt(Game game) => game.store == 'Steam' && game.steamOwner == null
      ? shelves.added[game.steamId]
      : null;

  (int, int)? _achieved(Game game) =>
      game.store == 'Steam' && game.steamOwner == null
          ? shelves.achieved[game.steamId]
          : null;

  int _playtimeMinutes(Game game) {
    final text = game.playtime ?? '';
    final hours = RegExp(r'(\d+)\s*h').firstMatch(text);
    final minutes = RegExp(r'(\d+)\s*m').firstMatch(text);
    return (int.tryParse(hours?.group(1) ?? '') ?? 0) * 60 +
        (int.tryParse(minutes?.group(1) ?? '') ?? 0);
  }

  double _sizeBytes(Game game) {
    final match = RegExp(r'([\d.]+)\s*(KB|MB|GB|TB)', caseSensitive: false)
        .firstMatch(game.size ?? '');
    if (match == null) return 0;
    final value = double.tryParse(match.group(1)!) ?? 0;
    const factors = {
      'KB': 1024.0,
      'MB': 1024.0 * 1024,
      'GB': 1024.0 * 1024 * 1024,
      'TB': 1024.0 * 1024 * 1024 * 1024,
    };
    return value * (factors[match.group(2)!.toUpperCase()] ?? 1);
  }

  static const _months = [
    'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', //
    'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
  ];

  static String _day(int seconds) {
    final day = DateTime.fromMillisecondsSinceEpoch(seconds * 1000);
    return '${day.day} ${_months[day.month - 1]} ${day.year}';
  }

  /// What matters about a game in the order the user chose.
  String _about(Game game) {
    if (game.installed && game.outdated) return 'Update available';
    final wanted = switch (_sort) {
      'Size on disk' => game.size,
      'Recently played' => game.lastPlayed,
      _releaseSort => switch (_facts(game)?.releasedAt ?? 0) {
          0 => null,
          final at => _day(at),
        },
      _reviewSort => switch (_facts(game)?.review ?? 0) {
          0 => null,
          final percent => '$percent% positive reviews',
        },
      _metacriticSort => switch (_facts(game)?.metacritic ?? 0) {
          0 => null,
          final score => 'Metacritic $score',
        },
      _friendsSort => switch (widget.friendsIn?.call(game) ?? 0) {
          0 => null,
          1 => '1 friend playing',
          final count => '$count friends playing',
        },
      _addedSort => switch (_addedAt(game)) {
          null => null,
          final at => 'Added ${_day(at)}',
        },
      _achievedSort => switch (_achieved(game)) {
          null => null,
          (final done, final all) when done == all => 'All $all achievements',
          (final done, final all) => '$done of $all achievements',
        },
      _ => null,
    };
    if (wanted != null && wanted.isNotEmpty) return wanted;
    if (game.playtime case final time? when time.isNotEmpty) return time;
    if (!game.installed) return 'Not installed';
    if (game.lastPlayed case final last? when last.isNotEmpty) return last;
    return 'Not played yet';
  }

  Widget _title(LibraryCategory category, int count) {
    final title = _overview
        ? collectionsHeading
        : category.filter == allFilter
            ? 'Library'
            : category.label;
    return AnimatedSwitcher(
      duration: MediaQuery.disableAnimationsOf(context)
          ? Duration.zero
          : const Duration(milliseconds: 380),
      reverseDuration: const Duration(milliseconds: 90),
      switchInCurve: easeOutQuint,
      transitionBuilder: (child, animation) => FadeTransition(
        opacity: animation,
        child: SlideTransition(
          position: Tween(begin: const Offset(0, .35), end: Offset.zero)
              .animate(animation),
          child: child,
        ),
      ),
      layoutBuilder: (current, previous) => Stack(
        alignment: Alignment.centerLeft,
        children: [...previous, ?current],
      ),
      child: Row(
        key: ValueKey(title),
        crossAxisAlignment: CrossAxisAlignment.baseline,
        textBaseline: TextBaseline.alphabetic,
        children: [
          Flexible(
            child: CssText(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: gs(32,
                  weight: 500,
                  lineHeight: 1.2,
                  letterSpacingEm: -0.035,
                  color: C.onSurface),
            ),
          ),
          const SizedBox(width: 12),
          if (widget.loaded && count > 0 && !_overview)
            CssText(
              count == 1 ? '1 game' : '$count games',
              style: gs(15, color: C.onSurfaceVariant),
            ),
        ],
      ),
    );
  }

  Widget _iconTool(
    String icon,
    String label,
    VoidCallback? onTap, {
    bool on = false,
    double turns = 0,
  }) =>
      CssTip(
        message: label,
        child: Pressable(
          onTap: onTap,
          semanticLabel: label,
          builder: (context, state) => CssBox(
            'library-tool',
            checked: on,
            duration: const Duration(milliseconds: 160),
            curve: M.emphasized,
            width: 40,
            height: 40,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: on ? C.secondaryContainer : fade(C.secondaryContainer, 0),
              borderRadius: BorderRadius.circular(S.full),
            ),
            child: AnimatedRotation(
              turns: state.hovered ? turns : 0,
              duration: MediaQuery.disableAnimationsOf(context)
                  ? Duration.zero
                  : const Duration(milliseconds: 420),
              curve: easeOutBack,
              child: SymbolIcon(
                icon,
                color: on
                    ? C.onSecondaryContainer
                    : state.hovered
                        ? C.primary
                        : C.onSurfaceVariant,
              ),
            ),
          ),
        ),
      );

  /// Shows something right below the button of [context].
  static void _under(BuildContext context, void Function(Offset at) show) {
    final box = context.findRenderObject()! as RenderBox;
    show(box.localToGlobal(Offset(0, box.size.height + 4)));
  }

  /// Takes the place of the tools while games are selected.
  Widget _selectionBar(List<Game> shown) {
    const at = _under;

    return Row(
      children: [
        _iconTool('close', 'Clear selection', _deselect),
        const SizedBox(width: 8),
        Expanded(
          child: CssText(
            '${_selection.length} selected',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: gs(22, weight: 500, color: C.onSurface),
          ),
        ),
        _iconTool(
          'select_all',
          'Select all',
          () => setState(
            () => _selected.addAll([for (final game in shown) game.id]),
          ),
        ),
        const SizedBox(width: 8),
        Builder(
          builder: (context) => CssButton(
            label: 'Add to…',
            icon: 'add',
            onTap: () => at(
              context,
              (at) => unawaited(showAddMenu(this.context, at, _selection)),
            ),
          ),
        ),
        const SizedBox(width: 8),
        Builder(
          builder: (context) => _iconTool(
            'more_horiz',
            'More',
            () => at(
              context,
              (at) => widget.onManyMenu?.call(_selection, at),
            ),
          ),
        ),
      ],
    );
  }

  Widget _filterPanel() => Container(
        margin: const EdgeInsets.only(top: 12),
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * .42,
        ),
        decoration: BoxDecoration(
          color: C.surfaceContainer,
          borderRadius: BorderRadius.circular(S.xl),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
                child: FilterEditor(
                  filter: widget.wanted,
                  onChange: (filter) => widget.onWanted?.call(filter),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  CssButton(
                    label: 'Clear',
                    kind: CssButtonKind.text,
                    enabled: !widget.wanted.isEmpty,
                    onTap: () =>
                        widget.onWanted?.call(const LibraryFilter()),
                  ),
                  const SizedBox(width: 8),
                  CssButton(
                    label: 'Save as collection',
                    icon: 'bolt',
                    kind: CssButtonKind.tonal,
                    enabled: !widget.wanted.isEmpty,
                    onTap: () => unawaited(_saveWanted()),
                  ),
                ],
              ),
            ),
          ],
        ),
      );

  /// Stays in place while the covers scroll below it.
  Widget _toolbar(LibraryCategory category, List<Game> shown) => LayoutBuilder(
        builder: (context, constraints) {
          if (_selected.isNotEmpty) return _selectionBar(shown);
          if (_overview) {
            return Row(
              children: [
                Expanded(child: _title(category, 0)),
                CssButton(
                  label: 'New collection',
                  icon: 'add',
                  kind: CssButtonKind.tonal,
                  onTap: () => unawaited(_new()),
                ),
              ],
            );
          }
          final tools = Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              ChoiceButton(
                options: librarySorts,
                value: _sort,
                onChange: (value) => widget.onLook?.call(sort: value),
                width: 176,
              ),
              const SizedBox(width: 8),
              _SizePicker(
                size: widget.covers,
                onChange: (size) => widget.onLook?.call(covers: size),
              ),
              const SizedBox(width: 8),
              if (widget.onWanted != null) ...[
                _iconTool(
                  'filter_alt',
                  widget.wanted.isEmpty
                      ? 'Filter'
                      : 'Filter (${widget.wanted.count})',
                  () {
                    setState(() => _filtering = !_filtering);
                    _learn();
                  },
                  on: _filtering || !widget.wanted.isEmpty,
                ),
                const SizedBox(width: 4),
              ],
              _iconTool(
                'casino',
                'Random game',
                shown.isEmpty ? null : _openRandom,
                turns: .25,
              ),
              const SizedBox(width: 8),
              if (widget.onMore case final more?) ...[
                Builder(
                  builder: (context) => _iconTool(
                    'photo_library',
                    'Screenshots and soundtracks',
                    () => _under(context, more),
                  ),
                ),
                const SizedBox(width: 8),
              ],
              Builder(
                builder: (context) => CssButton(
                  label: 'Add game',
                  icon: 'add',
                  kind: CssButtonKind.tonal,
                  enabled: widget.onAdd != null,
                  onTap: () => _under(context, widget.onAdd!),
                ),
              ),
            ],
          );
          final title = _title(category, shown.length);
          if (constraints.maxWidth >= 780) {
            return Row(
              children: [
                Expanded(child: title),
                const SizedBox(width: 16),
                tools,
              ],
            );
          }
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              title,
              const SizedBox(height: 10),
              Align(
                alignment: Alignment.centerLeft,
                child: FittedBox(fit: BoxFit.scaleDown, child: tools),
              ),
            ],
          );
        },
      );

  @override
  Widget build(BuildContext context) {
    final shown = _shown;
    final category = _chosen;
    final chosen = _overview ? collectionsHeading : category.filter;
    final collections = _overview ? _sections.last.$2 : null;
    final viewportWidth = MediaQuery.sizeOf(context).width;
    final labelSize = clampNum(0.022 * viewportWidth, 22, 34);
    final sidebarWidth = clampNum(0.17 * viewportWidth, 190, 264);
    final narrow = widget.narrow || !_roomy;
    final left = css.hidden('library-sidebar') ? L.margin : 24.0;
    // One store says nothing about a game.
    final showStores = widget.games
            .expand((game) => game.stores)
            .where((store) => store != 'Local')
            .toSet()
            .length >
        1;

    final covers = CustomScrollView(
      controller: widget.scrollController,
      slivers: [
        SliverPadding(
          padding: EdgeInsets.fromLTRB(left, 10, L.margin, 0),
          sliver: SliverList.list(
            children: [
              if (chosen == updatesFilter && shown.isNotEmpty) ...[
                Align(
                  alignment: Alignment.centerLeft,
                  child: CssButton(
                    label: 'Update all',
                    icon: 'download',
                    onTap: widget.onUpdateAll,
                  ),
                ),
                const SizedBox(height: 20),
              ],
              // They arrive later, and push the covers down gently.
              AnimatedSize(
                duration: MediaQuery.disableAnimationsOf(context)
                    ? Duration.zero
                    : const Duration(milliseconds: 380),
                curve: easeOutCubic,
                alignment: Alignment.topLeft,
                child: widget.news && widget.loaded && chosen == allFilter
                    ? NewsStrip(
                        games: widget.games,
                        followed: widget.followed,
                        open: widget.opened.contains(newsHeading),
                        onOpen: (open) => widget.onLook?.call(opened: [
                          for (final other in widget.opened)
                            if (other != newsHeading) other,
                          if (open) newsHeading,
                        ]),
                      )
                    : const SizedBox(width: double.infinity),
              ),
              if (!widget.loaded)
                CssText(
                  'Loading games…',
                  style: gs(15, lineHeight: 22 / 15, color: C.onSurfaceVariant),
                )
              else if (shown.isEmpty && collections == null)
                RiseIn(
                  key: ValueKey(chosen),
                  child: Padding(
                    padding: const EdgeInsets.only(top: 90),
                    child: Column(
                      children: [
                        SymbolIcon(
                          category.icon == 'Steam' || category.icon == 'Epic'
                              ? 'storefront'
                              : category.icon,
                          size: 44,
                          color: C.outline,
                        ),
                        const SizedBox(height: 14),
                        CssText(
                          widget.games.isEmpty
                              ? 'Your library is empty. Connect Steam or enable Epic library sync in Stores, or add a game.'
                              : widget.wanted.isEmpty
                                  ? 'No games here yet.'
                                  : 'No games fit the filter.',
                          textAlign: TextAlign.center,
                          style: gs(15,
                              lineHeight: 22 / 15, color: C.onSurfaceVariant),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ),
        if (collections != null)
          SliverPadding(
            padding: EdgeInsets.fromLTRB(left, 0, L.margin, 32),
            sliver: SliverGrid(
              gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                maxCrossAxisExtent: 330,
                mainAxisExtent: CollectionCard.height,
                crossAxisSpacing: 16,
                mainAxisSpacing: 16,
              ),
              delegate: SliverChildBuilderDelegate(
                (context, index) => _arriving(
                  index,
                  CollectionCard(
                    category: collections[index],
                    onTap: () => widget.setFilter(collections[index].filter),
                    onMenu: (at) => _collectionMenu(collections[index], at),
                  ),
                ),
                childCount: collections.length,
              ),
            ),
          )
        else if (widget.loaded && shown.isNotEmpty)
          SliverPadding(
            padding: EdgeInsets.fromLTRB(left, 0, L.margin, 32),
            sliver: SliverLayoutBuilder(
              builder: (context, constraints) {
                const spacing = 18.0;
                // Fewer in a small window.
                final columns = min(
                  _columns[widget.covers] ?? 5,
                  max(2, (constraints.crossAxisExtent + spacing) ~/ 112),
                );
                final itemWidth =
                    (constraints.crossAxisExtent - spacing * (columns - 1)) /
                        columns;
                return SliverGrid(
                  gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: columns,
                    crossAxisSpacing: spacing,
                    mainAxisSpacing: 18,
                    mainAxisExtent: itemWidth * 4 / 3 + LibraryTile.extra,
                  ),
                  delegate: SliverChildBuilderDelegate(
                    (context, index) {
                      final game = shown[index];
                      return RepaintBoundary(
                        child: _arriving(
                          index,
                          Draggable<List<Game>>(
                            key: ValueKey(game.id),
                            data: _selected.contains(game.id)
                                ? _selection
                                : [game],
                            // Up and down still scrolls on a touchscreen.
                            affinity: Axis.horizontal,
                            allowedButtonsFilter: (buttons) =>
                                buttons == kPrimaryButton,
                            dragAnchorStrategy: pointerDragAnchorStrategy,
                            maxSimultaneousDrags: 1,
                            feedback: DraggedGames(
                              _selected.contains(game.id)
                                  ? _selection
                                  : [game],
                            ),
                            child: Listener(
                              onPointerSignal: _wheel,
                              child: LibraryTile(
                                game: game,
                                about: _about(game),
                                labelSize: labelSize,
                                showProton: widget.showProton,
                                showStores: showStores,
                                selected: _selected.contains(game.id),
                                onTap: () => _tapped(game),
                                onPlay: _selected.isEmpty ? widget.onPlay : null,
                                onMenu: _menuOf,
                              ),
                            ),
                          ),
                        ),
                      );
                    },
                    childCount: shown.length,
                  ),
                );
              },
            ),
          ),
      ],
    );
    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        CssPart(
          'library-sidebar',
          child: Padding(
            padding: const EdgeInsets.fromLTRB(L.margin, 16, 0, 8),
            child: AnimatedContainer(
              duration: MediaQuery.disableAnimationsOf(context)
                  ? Duration.zero
                  : const Duration(milliseconds: 380),
              curve: easeOutCubic,
              width: narrow ? LibrarySidebar.narrowWidth : sidebarWidth,
              child: LibrarySidebar(
                width: sidebarWidth,
                narrow: narrow,
                onNarrow: _roomy && widget.onLook != null
                    ? (narrow) => widget.onLook!(narrow: narrow)
                    : null,
                closed: widget.closed,
                onClosed: (closed) => widget.onLook?.call(closed: closed),
                sections: _sections,
                chosen: chosen,
                onChoose: widget.setFilter,
                opened: widget.opened,
                onOpened: (opened) => widget.onLook?.call(opened: opened),
                onGame: (game) =>
                    widget.onOpen(game.id, 'library-${game.id}'),
                onMenu: (game, at) => widget.onMenu?.call(game, at, null),
                allAccounts: widget.allAccounts,
                onAllAccounts: widget.onAllAccounts,
                onDrop: _dropped,
                onCategoryMenu: _collectionMenu,
                onNew: (games) => unawaited(_new(games)),
              ),
            ),
          ),
        ),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: EdgeInsets.fromLTRB(left, 16, L.margin, 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _toolbar(category, shown),
                    AnimatedSize(
                      duration: MediaQuery.disableAnimationsOf(context)
                          ? Duration.zero
                          : const Duration(milliseconds: 360),
                      curve: easeOutCubic,
                      alignment: Alignment.topCenter,
                      child: _filtering && !_overview && _selected.isEmpty
                          ? _filterPanel()
                          : const SizedBox(width: double.infinity),
                    ),
                  ],
                ),
              ),
              // A line, once something is hidden above it.
              Padding(
                padding: EdgeInsets.fromLTRB(left, 0, L.margin, 0),
                child: ListenableBuilder(
                  listenable: widget.scrollController,
                  builder: (context, _) => AnimatedOpacity(
                    opacity: _down(widget.scrollController) > 4 ? 1 : 0,
                    duration: const Duration(milliseconds: 200),
                    child: Container(height: 1, color: C.outlineVariant),
                  ),
                ),
              ),
              Expanded(
                child: Stack(
                  children: [
                    Scrollbar(
                      controller: widget.scrollController,
                      thumbVisibility: false,
                      radius: Radius.circular(S.xs * .75),
                      thickness: 5,
                      child: covers,
                    ),
                    Positioned(
                      right: L.margin,
                      bottom: 12,
                      child: _BackToTop(widget.scrollController),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// How far the user is down. The page of a game has the same controller for a
/// moment while one takes the place of the other.
double _down(ScrollController scroll) {
  final last = scroll.positions.lastOrNull;
  return last != null && last.hasPixels ? last.pixels : 0;
}

/// Shows up once the user is far down.
class _BackToTop extends StatelessWidget {
  const _BackToTop(this.scroll);

  final ScrollController scroll;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: scroll,
        builder: (context, child) {
          final far = _down(scroll) > 900;
          return IgnorePointer(
            ignoring: !far,
            child: Springy(scale: far ? 1 : 0, child: child!),
          );
        },
        child: CssTip(
          message: 'Back to the top',
          child: Pressable(
            onTap: () => MediaQuery.disableAnimationsOf(context)
                ? scroll.jumpTo(0)
                : unawaited(scroll.animateTo(
                    0,
                    duration: const Duration(milliseconds: 520),
                    curve: easeOutQuint,
                  )),
            focusable: false,
            semanticLabel: 'Back to the top',
            builder: (context, state) => CssBox(
              'library-top',
              width: 42,
              height: 42,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: state.hovered ? C.primary : C.secondaryContainer,
                borderRadius: BorderRadius.circular(S.full),
              ),
              child: SymbolIcon(
                'keyboard_arrow_up',
                color: state.hovered ? C.onPrimary : C.onSecondaryContainer,
              ),
            ),
          ),
        ),
      );
}

/// How large the covers are, with a highlight that moves to the choice.
class _SizePicker extends StatelessWidget {
  const _SizePicker({required this.size, required this.onChange});

  final String size;
  final ValueChanged<String> onChange;

  @override
  Widget build(BuildContext context) {
    final sizes = _columns.keys.toList();
    return CssBox(
      'size-picker',
      width: 40.0 * sizes.length,
      height: 40,
      decoration: BoxDecoration(
        color: C.surfaceContainer,
        borderRadius: BorderRadius.circular(S.full),
      ),
      child: Stack(
        children: [
          AnimatedAlign(
            alignment: Alignment(
              2 * max(0, sizes.indexOf(size)) / (sizes.length - 1) - 1,
              0,
            ),
            duration: MediaQuery.disableAnimationsOf(context)
                ? Duration.zero
                : const Duration(milliseconds: 420),
            curve: easeOutQuint,
            child: Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                color: C.secondaryContainer,
                borderRadius: BorderRadius.circular(S.full),
              ),
            ),
          ),
          Row(
            children: [
              for (final name in sizes)
                CssTip(
                  message: '$name covers',
                  child: Pressable(
                    onTap: () => onChange(name),
                    focusOutlineOffset: 0,
                    semanticLabel: '$name covers',
                    builder: (context, state) => SizedBox.square(
                      dimension: 40,
                      child: Springy(
                        scale: state.pressed
                            ? .85
                            : state.hovered
                                ? 1.12
                                : 1,
                        child: SymbolIcon(
                          _sizeIcons[name]!,
                          size: 20,
                          color: name == size
                              ? C.onSecondaryContainer
                              : C.onSurfaceVariant,
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}
