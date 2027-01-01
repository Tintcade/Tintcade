import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tintcade/app/shell.dart';
import 'package:tintcade/autostart.dart';
import 'package:tintcade/couch_mode/home_page.dart';
import 'package:tintcade/couch_mode/screen.dart';
import 'package:tintcade/steam_deck.dart';
import 'package:tintcade/couch_mode/couch_mode.dart';
import 'package:tintcade/couch_mode/friends_page.dart';
import 'package:tintcade/couch_mode/game_options.dart';
import 'package:tintcade/couch_mode/game_page.dart';
import 'package:tintcade/couch_mode/keyboard.dart';
import 'package:tintcade/couch_mode/library_page.dart';
import 'package:tintcade/couch_mode/notices.dart';
import 'package:tintcade/couch_mode/scale.dart';
import 'package:tintcade/couch_mode/screensaver.dart';
import 'package:tintcade/couch_mode/search_page.dart';
import 'package:tintcade/couch_mode/sounds.dart';
import 'package:tintcade/couch_mode/tile.dart';
import 'package:tintcade/config.dart';
import 'package:tintcade/game_detail/settings_dialog.dart';
import 'package:tintcade/game_library.dart';
import 'package:tintcade/notifications.dart';
import 'package:tintcade/pages/downloads.dart';
import 'package:tintcade/pages/settings.dart';
import 'package:tintcade/pages/stores.dart';
import 'package:tintcade/steam_wallet.dart';
import 'package:tintcade/pages/dialogs/picker_dialog.dart';
import 'package:tintcade/pages/filter_editor.dart';
import 'package:tintcade/paths.dart';
import 'package:tintcade/shelves.dart';
import 'package:tintcade/widgets.dart';

Game _game(int id, String name, {int played = 0, bool installed = true}) =>
    Game(
      id: id,
      name: name,
      store: 'Local',
      installed: installed,
      favorite: false,
      art: GameArt(),
      description: '',
      genres: const [],
      lastPlayedAt: played,
    );

final _games = [
  _game(1, 'Anchor Bay', played: 30),
  _game(2, 'Beacon', played: 20),
  _game(3, 'Borealis'),
  _game(4, 'Cinder', installed: false),
  _game(5, 'Drift'),
];

/// What the app around it does with pages.
class _App extends StatefulWidget {
  const _App({this.sounds = false, this.notices = false, this.steam = false, this.accentSource});

  final bool sounds;
  final bool notices;
  final bool steam;
  final String? accentSource;

  @override
  State<_App> createState() => _AppState();
}

class _AppState extends State<_App> {
  String _page = 'Home';
  int? _detail;
  bool _big = true;
  late Config _config = Config.defaultConfig
      .copyWith(
        soundNotifications: widget.notices,
        steamControls: widget.steam,
        soundUiSounds: widget.sounds,
        appearance: Config.defaultConfig.appearance
            .copyWith(accentSource: widget.accentSource),
      );

  @override
  Widget build(BuildContext context) => Shell(
        config: _config,
        games: _games,
        activeIndex: const [
          'Home', 'Library', 'Stores', 'Friends', 'Downloads', 'Settings', //
        ].indexOf(_page),
        previousPage: null,
        detailId: _detail,
        detailOrigin: 'Home',
        detailTrigger: '',
        onOpenGame: (id, _) => setState(() {
          _detail = id;
          _page = 'Library';
        }),
        onBack: () => setState(() => _detail = null),
        onChange: (config) => setState(() => _config = config),
        onNavigate: (page) => setState(() => _page = page),
        onSelectDock: (page) => setState(() => _page = page),
        updateGames: (_) {},
        loaded: true,
        loadError: '',
        libraryVersion: 0,
        onReloadLibrary: () {},
        wallet: SteamWalletModel(signedIn: () async => false),
        onCouchMode: () => setState(() => _big = true),
        couchMode: _big
            ? (
                onSelect: (page) => setState(() {
                      _detail = null;
                      _page = page;
                    }),
                onExit: () => setState(() => _big = false),
                onQuit: () {},
              )
            : null,
      );
}

void main() {
  final told = <String>[];

  setUpAll(() => shelves.load(steam: false));

  setUp(() {
    FocusManager.instance.highlightStrategy =
        FocusHighlightStrategy.alwaysTraditional;
    addTearDown(() => FocusManager.instance.highlightStrategy =
        FocusHighlightStrategy.automatic);
    told.clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('tintcade/couch_mode'),
            (call) async {
      told.add('${call.method} ${call.arguments}');
      return null;
    });
  });

  Future<void> open(WidgetTester tester,
      {bool sounds = false,
      bool notices = false,
      bool steam = false,
      String? accentSource}) async {
    tester.view.physicalSize = const Size(1280, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
        MaterialApp(
      home: Material(
        child: Stack(
          children: [
            _App(
                sounds: sounds,
                notices: notices,
                steam: steam,
                accentSource: accentSource),
            if (notices)
              const Positioned(
                top: 100,
                right: 24,
                width: 340,
                child: NotificationToasts(
                    enabled: true, soundEnabled: false, volume: 0),
              ),
          ],
        ),
      ),
    ));
    await tester.pump(const Duration(seconds: 1));
  }

  Future<void> rest(WidgetTester tester) async {
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 120));
    }
  }

  Future<void> press(WidgetTester tester, String key,
      {String kind = 'xbox'}) async {
    await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
      'tintcade/couch_mode',
      const StandardMethodCodec().encodeMethodCall(
        MethodCall('pad', {'key': key, 'kind': kind, 'name': 'Pad'}),
      ),
      (data) {
        // An error would be told to the runner only.
        const StandardMethodCodec().decodeEnvelope(data!);
      },
    );
    await rest(tester);
  }

  Future<void> hit(WidgetTester tester, LogicalKeyboardKey key) async {
    await tester.sendKeyEvent(key);
    await rest(tester);
  }

  /// The game whose cover has the focus.
  String? on(WidgetTester tester) => FocusManager.instance.primaryFocus?.context
      ?.findAncestorWidgetOfExactType<BigTile>()
      ?.game
      .name;

  Future<void> close(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
  }

  testWidgets('a controller chooses a game, opens it and comes back',
      (tester) async {
    await open(tester);
    expect(told, contains('pads true'));
    expect(find.text('Continue playing'), findsOneWidget);
    expect(on(tester), 'Anchor Bay');
    await press(tester, 'right');
    expect(on(tester), 'Beacon');
    // Its name is large above the rows.
    expect(find.text('Beacon'), findsWidgets);
    await press(tester, 'accept');
    expect(find.byType(GamePage), findsOneWidget);
    expect(find.text('Play'), findsOneWidget);
    // The button that plays it has the focus.
    expect(
      find.descendant(
        of: find.byWidget(FocusManager.instance.primaryFocus!.context!.widget),
        matching: find.text('Play'),
      ),
      findsOneWidget,
    );
    await press(tester, 'back');
    expect(find.byType(GamePage), findsNothing);
    expect(on(tester), 'Beacon');
    await press(tester, 'down');
    expect(on(tester), isNotNull);
    await close(tester);
    expect(told.last, 'pads false');
  });

  testWidgets('the shoulder buttons change pages and jump to letters',
      (tester) async {
    await open(tester);
    await press(tester, 'r1');
    expect(find.text('Installed'), findsOneWidget);
    expect(on(tester), 'Anchor Bay');
    await press(tester, 'r2');
    expect(on(tester), 'Beacon');
    await press(tester, 'r2');
    expect(on(tester), 'Cinder');
    await press(tester, 'l2');
    expect(on(tester), 'Beacon');
    await press(tester, 'back');
    expect(find.text('Continue playing'), findsOneWidget);
    expect(on(tester), 'Anchor Bay');
    // A page without anything to choose leaves the focus on its tab.
    for (var i = 0; i < 5; i++) {
      await press(tester, 'r1');
    }
    expect(find.byType(DownloadsView), findsOneWidget);
    expect(
      FocusManager.instance.primaryFocus?.context
          ?.findAncestorWidgetOfExactType<Pressable>()
          ?.semanticLabel,
      'Downloads',
    );
    await press(tester, 'l1');
    expect(find.byType(DownloadsView), findsNothing);
    await close(tester);
  });

  Future<void> openSettings(WidgetTester tester,
      {String? accentSource}) async {
    await open(tester, accentSource: accentSource);
    for (var i = 0; i < 6; i++) {
      await press(tester, 'r1');
    }
    expect(find.byType(SettingsView), findsOneWidget);
  }

  const sections = [
    'Appearance', 'Accessibility', 'Library', 'Downloads', 'Sound', //
    'Notifications', 'Controllers', 'Recording', 'AI', 'Startup',
  ];

  String? section(WidgetTester tester) => tester
      .widgetList<ChipButton>(find.descendant(
          of: find.byType(SettingsView), matching: find.byType(ChipButton)))
      .where((chip) => chip.selected && sections.contains(chip.label))
      .firstOrNull
      ?.label;

  testWidgets('a controller reaches every setting', (tester) async {
    await openSettings(tester, accentSource: accentCustom);
    expect(find.text('Accent color'), findsOneWidget);
    for (final name in sections) {
      expect(section(tester), name);
      final scope = FocusManager.instance.primaryFocus!.nearestScope!;
      final view = tester.element(find.byType(SettingsView));
      Set<FocusNode> all() => scope.traversalDescendants.where((node) {
            var inside = false;
            node.context?.visitAncestorElements((element) {
              inside = element == view;
              return !inside;
            });
            return inside;
          }).toSet();
      final reached = <FocusNode>{};
      final queue = [FocusManager.instance.primaryFocus!];
      while (queue.isNotEmpty) {
        final from = queue.removeLast();
        if (!reached.add(from)) continue;
        for (final way in ['down', 'up', 'left', 'right']) {
          from.requestFocus();
          await tester.pump();
          await press(tester, way);
          final to = FocusManager.instance.primaryFocus!;
          if (all().contains(to)) queue.add(to);
        }
      }
      final missed = all().difference(reached);
      expect(missed.map((node) => '${node.context?.findRenderObject()}'),
          isEmpty,
          reason: name);
      await press(tester, 'r2');
    }
    expect(section(tester), 'Startup');
    await press(tester, 'l2');
    expect(section(tester), 'AI');
    await press(tester, 'back');
    expect(find.byType(SettingsView), findsNothing);
    await close(tester);
  });

  testWidgets('a controller picks from a list in the settings',
      (tester) async {
    await openSettings(tester);
    final choice = find.byType(Choice).first;
    Choice shown() => tester.widget<Choice>(choice);
    for (var i = 0; i < 12; i++) {
      if (FocusManager.instance.primaryFocus?.context
              ?.findAncestorWidgetOfExactType<Choice>() !=
          null) {
        break;
      }
      await press(tester, 'down');
    }
    final button = FocusManager.instance.primaryFocus;
    final before = shown().value;
    await press(tester, 'accept');
    expect(find.byType(SelectMenu), findsOneWidget);
    await press(tester, 'back');
    expect(find.byType(SelectMenu), findsNothing);
    expect(find.byType(SettingsView), findsOneWidget);
    expect(FocusManager.instance.primaryFocus, button);

    await press(tester, 'accept');
    final options = shown().options;
    await press(tester, options.last == before ? 'up' : 'down');
    await press(tester, 'accept');
    expect(find.byType(SelectMenu), findsNothing);
    expect(shown().value, isNot(before));
    expect(FocusManager.instance.primaryFocus, button);
    await close(tester);
  });

  Future<TextEditingController> openField(
    WidgetTester tester, {
    int? maxLines = 1,
    List<TextInputFormatter>? formatters,
    ValueChanged<String>? onSubmitted,
  }) async {
    final text = TextEditingController(text: 'ab');
    addTearDown(text.dispose);
    unawaited(showDialog<void>(
      context: tester.element(find.byType(CouchMode)),
      builder: (_) => Dialog(
        child: TextField(
          controller: text,
          autofocus: true,
          maxLines: maxLines,
          inputFormatters: formatters,
          onSubmitted: onSubmitted,
        ),
      ),
    ));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    await press(tester, 'accept');
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(TouchKeyboard), findsOneWidget);
    return text;
  }

  testWidgets('a controller types into a text field', (tester) async {
    await open(tester);
    final sent = <String>[];
    final text = await openField(tester, onSubmitted: sent.add);
    await press(tester, 'accept');
    expect(text.text, 'abg');
    await press(tester, 'l2');
    await press(tester, 'accept');
    await press(tester, 'accept');
    expect(text.text, 'abgGg');
    await press(tester, 'west');
    await press(tester, 'north');
    expect(text.text, 'abgG ');
    await press(tester, 'l1');
    await press(tester, 'l1');
    await press(tester, 'west');
    expect(text.text, 'abG ');
    await press(tester, 'r1');
    await press(tester, 'right');
    await press(tester, 'accept');
    expect(text.text, 'abGh ');
    await hit(tester, LogicalKeyboardKey.keyX);
    expect(text.text, 'abGhx ');
    await press(tester, 'back');
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(TouchKeyboard), findsNothing);
    expect(find.byType(TextField), findsOneWidget);
    expect(sent, isEmpty);
    await press(tester, 'accept');
    await tester.pump(const Duration(seconds: 1));
    await press(tester, 'menu');
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(TouchKeyboard), findsNothing);
    expect(sent, ['abGhx ']);
    await press(tester, 'back');
    await close(tester);
  });

  testWidgets('a field keeps its rules and its lines', (tester) async {
    await open(tester);
    final text = await openField(tester,
        maxLines: null, formatters: [LengthLimitingTextInputFormatter(4)]);
    await tester.tap(find.text('Enter').last);
    await tester.pump();
    await press(tester, 'north');
    await press(tester, 'north');
    expect(text.text, 'ab\n ');
    await press(tester, 'west');
    expect(text.text, 'ab\n');
    await press(tester, 'back');
    await press(tester, 'back');
    await close(tester);
  });

  testWidgets('a controller reaches every letter', (tester) async {
    await open(tester);
    await openField(tester);
    for (final page in ['letters', 'symbols']) {
      final all = find
          .descendant(
              of: find.byType(TouchKeyboard), matching: find.byType(BigKey))
          .evaluate()
          .length;
      final reached = <FocusNode>{};
      final queue = [FocusManager.instance.primaryFocus!];
      while (queue.isNotEmpty) {
        final from = queue.removeLast();
        if (!reached.add(from)) continue;
        for (final way in ['down', 'up', 'left', 'right']) {
          from.requestFocus();
          await tester.pump();
          await press(tester, way);
          queue.add(FocusManager.instance.primaryFocus!);
        }
      }
      expect(reached.length, all, reason: page);
      await press(tester, 'r2');
    }
    await press(tester, 'back');
    await press(tester, 'back');
    await close(tester);
  });

  testWidgets('the accounts open from the menu', (tester) async {
    await open(tester);
    await press(tester, 'menu');
    await press(tester, 'down');
    await press(tester, 'accept');
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(StoresView), findsOneWidget);
    await press(tester, 'accept');
    expect(
        FocusManager.instance.primaryFocus?.context
            ?.findAncestorWidgetOfExactType<StoresView>(),
        isNotNull);
    await press(tester, 'back');
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(StoresView), findsNothing);
    await close(tester);
  });

  bool focused(WidgetTester tester, String label) {
    final focus = FocusManager.instance.primaryFocus;
    final context = focus?.context;
    return context != null &&
        focus!.traversalDescendants.isEmpty &&
        find
            .descendant(
                of: find.byElementPredicate((element) => element == context),
                matching: find.text(label))
            .evaluate()
            .isNotEmpty;
  }

  Future<void> goTo(WidgetTester tester, String label) async {
    for (var i = 0; i < 12 && !focused(tester, label); i++) {
      await press(tester, 'down');
    }
    expect(focused(tester, label), isTrue, reason: label);
  }

  testWidgets('the options of a game open with a controller', (tester) async {
    await open(tester);
    await press(tester, 'accept');
    expect(find.byType(GamePage), findsOneWidget);
    await press(tester, 'menu');
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Controller layout'), findsNothing);
    expect(focused(tester, 'Settings'), isTrue);
    await press(tester, 'accept');
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(GameSettingsDialog), findsOneWidget);
    await press(tester, 'down');
    expect(focused(tester, 'Close'), isTrue);
    await press(tester, 'accept');
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(GameSettingsDialog), findsNothing);

    await goTo(tester, 'Options');
    expect(focused(tester, 'Options'), isTrue);
    await press(tester, 'accept');
    await tester.pump(const Duration(seconds: 1));
    await goTo(tester, 'Remove from Tintcade');
    await press(tester, 'accept');
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Remove Anchor Bay?'), findsOneWidget);
    expect(focused(tester, 'Cancel'), isTrue);
    await press(tester, 'accept');
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(GamePage), findsOneWidget);
    await close(tester);
  });

  testWidgets('a Steam game has every option', (tester) async {
    await open(tester);
    final game = Game(
      id: 90,
      name: 'Lantern',
      store: 'Steam',
      steamAppId: 42,
      installPath: '/games/Lantern',
      installed: true,
      favorite: false,
      art: GameArt(),
      description: '',
      genres: const [],
    );
    unawaited(showGameOptions(
      tester.element(find.byType(CouchMode)),
      game,
      save: (_) async {},
      onJob: (_) {},
      onRemoved: () {},
    ));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    for (final label in [
      'Settings and Proton version',
      'DLC, version and files',
      'Controller layout',
      'Uninstall',
    ]) {
      await goTo(tester, label);
    }
    await press(tester, 'back');
    await close(tester);
  });

  List<String> covers(WidgetTester tester) => [
        for (final tile in tester.widgetList<BigTile>(find.byType(BigTile)))
          tile.game.name,
      ];

  testWidgets('the library is sorted and filtered with a controller',
      (tester) async {
    await open(tester);
    await press(tester, 'view');
    expect(find.byType(PickerDialog), findsNothing);
    await press(tester, 'r1');
    await press(tester, 'view');
    await press(tester, 'accept');
    await tester.pump(const Duration(seconds: 1));
    expect(focused(tester, 'Name (A–Z)'), isTrue);
    await press(tester, 'down');
    await press(tester, 'accept');
    await tester.pump(const Duration(seconds: 1));
    expect(covers(tester),
        ['Drift', 'Cinder', 'Borealis', 'Beacon', 'Anchor Bay']);

    await press(tester, 'view');
    await goTo(tester, 'Filter');
    await press(tester, 'accept');
    await tester.pump(const Duration(seconds: 1));
    final installed = find.descendant(
      of: find.byType(FilterEditor),
      matching: find.widgetWithText(ChipButton, 'Installed'),
    );
    for (var i = 0; i < 6 && !focused(tester, 'Installed'); i++) {
      await press(tester, i < 2 ? 'down' : 'left');
    }
    expect(focused(tester, 'Installed'), isTrue);
    await press(tester, 'accept');
    expect(tester.widget<ChipButton>(installed).selected, isTrue);
    expect(find.text('4 games'), findsOneWidget);
    for (var i = 0; i < 30 && !focused(tester, 'Close'); i++) {
      await press(tester, 'down');
    }
    await press(tester, 'accept');
    await tester.pump(const Duration(seconds: 1));
    expect(covers(tester), ['Drift', 'Borealis', 'Beacon', 'Anchor Bay']);
    expect(find.text('Filter (1)'), findsOneWidget);

    await press(tester, 'view');
    await goTo(tester, 'Clear filter');
    await press(tester, 'accept');
    await tester.pump(const Duration(seconds: 1));
    expect(covers(tester), hasLength(5));
    expect(on(tester), isNotNull);
    await close(tester);
  });

  testWidgets('collections are made, filled and deleted with a controller',
      (tester) async {
    Future<void> settle() async {
      for (var i = 0; i < 10; i++) {
        await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 10)));
        await tester.pump();
      }
      await tester.pump(const Duration(seconds: 1));
    }

    await tester.runAsync(() => shelves.create('Evenings'));
    addTearDown(() async {
      for (final name in [...shelves.names]) {
        await tester.runAsync(() => shelves.delete(name));
      }
    });
    await open(tester);
    await press(tester, 'accept');
    await press(tester, 'menu');
    await goTo(tester, 'Collections');
    await press(tester, 'accept');
    await tester.pump(const Duration(seconds: 1));
    expect(focused(tester, 'Evenings'), isTrue);
    await press(tester, 'accept');
    await settle();
    expect(shelves.contains('Evenings', _games[0]), isTrue);
    expect(focused(tester, 'Evenings'), isTrue);
    await goTo(tester, 'Close');
    await press(tester, 'accept');
    await tester.pump(const Duration(seconds: 1));
    await press(tester, 'back');
    await press(tester, 'r1');

    for (var i = 0; i < 8 && !focused(tester, 'Evenings'); i++) {
      await press(tester, i == 0 ? 'up' : 'right');
    }
    expect(focused(tester, 'Evenings'), isTrue);
    await press(tester, 'accept');
    expect(covers(tester), ['Anchor Bay']);
    await press(tester, 'view');
    await goTo(tester, 'Delete');
    await press(tester, 'accept');
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Delete Evenings?'), findsOneWidget);
    expect(focused(tester, 'Cancel'), isTrue);
    await press(tester, 'right');
    expect(focused(tester, 'Delete'), isTrue);
    await press(tester, 'accept');
    await settle();
    expect(shelves.names, isEmpty);
    expect(covers(tester), hasLength(5));
    await close(tester);
  });

  testWidgets('a notice opens with one key while it shows', (tester) async {
    notifications
      ..enabled = true
      ..clear();
    addTearDown(notifications.clear);
    couchMode.value = true;
    addTearDown(() => couchMode.value = false);
    await open(tester, notices: true);
    notifications.notify(
      title: 'Borealis',
      body: 'Installed.',
      icon: 'download',
      target: (page: 'Library', id: '3'),
    );
    await rest(tester);
    expect(find.text('Open'), findsOneWidget);
    await press(tester, 'menu');
    expect(find.text('Open'), findsNothing);
    await press(tester, 'back');
    await press(tester, 'view');
    await rest(tester);
    expect(tester.widget<GamePage>(find.byType(GamePage)).game.name, 'Borealis');
    expect(notifications.items, isEmpty);

    notifications.notify(
      title: 'Friends online',
      body: 'Mira came online.',
      icon: 'group',
      target: (page: 'Friends', id: ''),
    );
    await rest(tester);
    await press(tester, 'view');
    await rest(tester);
    expect(find.byType(GamePage), findsNothing);
    expect(find.byType(FriendsPage), findsOneWidget);

    notifications.notify(
      title: 'Mira',
      body: 'hello',
      icon: 'chat',
      target: (page: 'Friends', id: '76561190000000001'),
    );
    await rest(tester);
    await press(tester, 'view');
    await rest(tester);
    expect(find.byType(ChatDialog), findsOneWidget);
    await press(tester, 'back');
    expect(find.byType(ChatDialog), findsNothing);

    notifications.notify(
      title: 'Late',
      icon: 'download',
      target: (page: 'Downloads', id: ''),
    );
    await rest(tester);
    await tester.pump(const Duration(seconds: 11));
    await rest(tester);
    expect(notifications.showing, isNull);
    await press(tester, 'view');
    expect(find.byType(DownloadsView), findsNothing);
    await close(tester);
  });

  testWidgets('old notices are read, opened and cleared', (tester) async {
    notifications
      ..enabled = true
      ..clear();
    addTearDown(notifications.clear);
    await open(tester);
    notifications
      ..notify(
        title: 'Downloaded',
        icon: 'download',
        target: (page: 'Downloads', id: ''),
      )
      ..notify(title: 'Broken', body: 'It did not work.', icon: 'error');
    await rest(tester);
    final bell = find.descendant(
        of: find.byType(NoticeBell), matching: find.text('2'));
    expect(bell, findsOneWidget);
    await press(tester, 'menu');
    await goTo(tester, 'Notifications');
    await press(tester, 'accept');
    await rest(tester);
    expect(find.byType(NoticesDialog), findsOneWidget);
    expect(notifications.unread, 0);
    expect(focused(tester, 'Broken'), isTrue);
    await press(tester, 'accept');
    expect(find.byType(NoticesDialog), findsOneWidget);
    await press(tester, 'down');
    expect(focused(tester, 'Downloaded'), isTrue);
    await press(tester, 'accept');
    await rest(tester);
    expect(find.byType(NoticesDialog), findsNothing);
    expect(find.byType(DownloadsView), findsOneWidget);
    expect(notifications.items.single.title, 'Broken');

    Focus.of(tester.element(find.descendant(
            of: find.byType(NoticeBell), matching: find.byType(SymbolIcon))))
        .requestFocus();
    await tester.pump();
    await press(tester, 'accept');
    await rest(tester);
    await goTo(tester, 'Clear all');
    await press(tester, 'accept');
    expect(find.text('No notifications yet.'), findsOneWidget);
    await press(tester, 'accept');
    await press(tester, 'back');
    expect(find.byType(NoticesDialog), findsNothing);
    await close(tester);
  });

  testWidgets('the buttons do what they do on SteamOS', (tester) async {
    await open(tester, steam: true);
    await press(tester, 'menu');
    expect(find.text('Anchor Bay'), findsWidgets);
    expect(focused(tester, 'Play'), isTrue);
    await goTo(tester, 'Hide this game');
    await press(tester, 'back');
    await press(tester, 'menu');
    await goTo(tester, 'Show game details');
    await press(tester, 'accept');
    await rest(tester);
    expect(find.byType(GamePage), findsOneWidget);
    await press(tester, 'menu');
    expect(find.text('Show game details'), findsNothing);
    await press(tester, 'back');
    await press(tester, 'view');
    await goTo(tester, 'Library');
    await press(tester, 'accept');
    await rest(tester);
    expect(find.byType(GamePage), findsNothing);
    expect(covers(tester), hasLength(5));

    expect(
      find.byWidgetPredicate((widget) =>
          widget is CustomPaint && widget.foregroundPainter is FocusRingPainter),
      findsOneWidget,
    );

    await press(tester, 'r1');
    await rest(tester);
    expect(find.byType(LibraryPage), findsNothing);
    await press(tester, 'l1');
    await rest(tester);
    expect(find.byType(LibraryPage), findsOneWidget);
    await press(tester, 'l1');
    await rest(tester);
    expect(find.byType(HomePage), findsOneWidget);
    await press(tester, 'r1');
    await rest(tester);
    expect(covers(tester), hasLength(5));
    await press(tester, 'up');
    await press(tester, 'right');
    await press(tester, 'accept');
    await rest(tester);
    expect(covers(tester), isNot(contains('Cinder')));
    await press(tester, 'left');
    await press(tester, 'accept');
    await rest(tester);
    expect(covers(tester), hasLength(5));
    await press(tester, 'down');

    await press(tester, 'north');
    expect(find.text('Sort'), findsOneWidget);
    expect(focused(tester, 'Name (A–Z)'), isTrue);
    await press(tester, 'back');
    await press(tester, 'west');
    expect(find.byType(FilterEditor), findsOneWidget);
    await press(tester, 'back');
    await press(tester, 'menu');
    expect(focused(tester, 'Play'), isTrue);
    await press(tester, 'back');
    await press(tester, 'up');
    await press(tester, 'menu');
    expect(find.text('Switch to the desktop'), findsOneWidget);
    await press(tester, 'back');
    await close(tester);
  });

  testWidgets('a controller vibrates as it moves', (tester) async {
    await open(tester);
    Iterable<String> felt() => told.where((one) => one.startsWith('rumble'));
    await hit(tester, LogicalKeyboardKey.arrowRight);
    expect(felt(), isEmpty);
    await press(tester, 'left');
    expect(felt(), ['rumble [0.0, 0.3, 25]']);
    await press(tester, 'menu');
    expect(felt().last, 'rumble [0.25, 0.45, 45]');
    await close(tester);
  });

  testWidgets('the first time asks for the screen', (tester) async {
    final real = couchScreen;
    couchScreen = CouchScreen(env: const {});
    addTearDown(() => couchScreen = real);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('tintcade/couch_mode'),
            (call) async {
      if (call.method != 'screens') return null;
      return [
        {'name': 'DP-1', 'model': 'G32QC A'},
        {'name': 'HDMI-A-1', 'model': 'LG TV'},
      ];
    });
    await open(tester);
    await rest(tester);
    expect(find.text('Choose your screen'), findsOneWidget);
    await press(tester, 'down');
    await press(tester, 'accept');
    await rest(tester);
    expect(find.text('Choose your screen'), findsNothing);
    final config =
        tester.widget<CouchMode>(find.byType(CouchMode)).config;
    expect(config.tvScreen, 'HDMI-A-1');
    expect(config.tvAsked, isTrue);
    await close(tester);
  });

  testWidgets('a finger works right after a controller', (tester) async {
    await open(tester);
    await press(tester, 'right');
    await tester.tap(find.text('Library'));
    await rest(tester);
    expect(covers(tester), hasLength(5));
    await close(tester);
  });

  testWidgets('the power menu', (tester) async {
    await open(tester);
    await press(tester, 'menu');
    await goTo(tester, 'Power');
    await press(tester, 'accept');
    await rest(tester);
    expect(focused(tester, 'Sleep'), isTrue);
    expect(find.text('Shut down'), findsOneWidget);
    expect(find.text('Turn off the screen and keep downloading'), findsNothing);
    await press(tester, 'back');
    await close(tester);
  });

  testWidgets('a Steam Deck shows its signs', (tester) async {
    onSteamDeck = true;
    device.value = (
      battery: 73,
      charging: false,
      wifi: true,
      docked: false,
      cards: ['/run/media/card'],
    );
    final there = device.value;
    deviceReader = () => there;
    addTearDown(() {
      deviceReader = readDevice;
      onSteamDeck = false;
      device.value = (
        battery: null,
        charging: false,
        wifi: null,
        docked: false,
        cards: const [],
      );
    });
    await open(tester, steam: true);
    expect(find.text('73%'), findsOneWidget);
    expect(libraryShelves, containsAll([deckShelf, 'card:/run/media/card']));
    await press(tester, 'view');
    await goTo(tester, 'Library');
    await press(tester, 'accept');
    await rest(tester);
    expect(find.text('Great on Deck'), findsOneWidget);
    await press(tester, 'up');
    for (var i = 0; i < 12 && !focused(tester, 'SD card'); i++) {
      await press(tester, 'right');
    }
    await rest(tester);
    expect(focused(tester, 'SD card'), isTrue);
    expect(find.text('SD card').hitTestable(), findsOneWidget);
    await close(tester);
  });

  testWidgets('a touch does not hide what is chosen', (tester) async {
    FocusManager.instance.highlightStrategy = FocusHighlightStrategy.automatic;
    final ring = find.byWidgetPredicate((widget) =>
        widget is CustomPaint && widget.foregroundPainter is FocusRingPainter);
    await open(tester, steam: true);
    await tester.tapAt(const Offset(5, 400));
    await rest(tester);
    expect(ring, findsNothing);
    await press(tester, 'right');
    expect(ring, findsOneWidget);
    await tester.tapAt(const Offset(5, 400));
    await press(tester, 'left');
    expect(ring, findsOneWidget);
    await close(tester);
  });

  testWidgets('the buttons of a Steam Deck open their menus', (tester) async {
    ownSession = true;
    addTearDown(() => ownSession = false);
    Future<void> button(String name) async {
      await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
        'tintcade/couch_mode',
        const StandardMethodCodec().encodeMethodCall(MethodCall(name)),
        (data) => const StandardMethodCodec().decodeEnvelope(data!),
      );
      await rest(tester);
    }

    int opened() =>
        told.where((one) => one.startsWith('quick-settings')).length;

    await open(tester, steam: true);
    await button('quick-button');
    expect(opened(), 1);
    await button('steam-button');
    expect(find.text('Quick menu'), findsOneWidget);
    await goTo(tester, 'Quick menu');
    await press(tester, 'accept');
    await rest(tester);
    expect(opened(), 2);
    await button('steam-button');
    expect(find.text('Quick menu'), findsOneWidget);
    await button('steam-button');
    expect(find.text('Quick menu'), findsNothing);
    await close(tester);
  });

  testWidgets('every move has its sound', (tester) async {
    final heard = <CouchSound>[];
    CouchSounds.heard = heard.add;
    addTearDown(() => CouchSounds.heard = null);
    List<CouchSound> since() {
      final all = [...heard];
      heard.clear();
      return all;
    }

    await open(tester, sounds: true);
    expect(since(), isEmpty);
    await press(tester, 'right');
    expect(since(), [CouchSound.move]);
    await hit(tester, LogicalKeyboardKey.arrowLeft);
    expect(since(), [CouchSound.move]);
    await hit(tester, LogicalKeyboardKey.enter);
    expect(find.byType(GamePage), findsOneWidget);
    expect(since(), [CouchSound.open]);
    await press(tester, 'north');
    expect(since(), [CouchSound.favorite]);
    await press(tester, 'back');
    expect(since(), [CouchSound.popupClose]);
    await press(tester, 'menu');
    expect(since(), [CouchSound.popupOpen]);
    await press(tester, 'down');
    expect(since(), [CouchSound.move]);
    await press(tester, 'back');
    expect(since(), [CouchSound.popupClose]);
    await press(tester, 'r1');
    expect(since(), [CouchSound.open]);
    await press(tester, 'r2');
    expect(since(), [CouchSound.jump]);
    await press(tester, 'r1');
    await press(tester, 'r1');
    since();
    await hit(tester, LogicalKeyboardKey.keyB);
    expect(since(), [CouchSound.type]);
    await press(tester, 'accept');
    expect(since(), [CouchSound.popupOpen]);
    await press(tester, 'accept');
    expect(since(), [CouchSound.type]);
    await press(tester, 'back');
    expect(since(), [CouchSound.popupClose]);
    for (var i = 0; i < 3; i++) {
      await press(tester, 'r1');
    }
    since();
    await press(tester, 'l2');
    expect(since(), isEmpty);
    for (var i = 0; i < 4; i++) {
      await press(tester, 'r2');
    }
    expect(since(), List.filled(4, CouchSound.open));
    MdSwitch? toggle() => FocusManager.instance.primaryFocus?.context
        ?.findAncestorWidgetOfExactType<MdSwitch>();
    for (var i = 0; i < 4 && toggle() == null; i++) {
      await press(tester, 'down');
    }
    expect(toggle(), isNotNull);
    final on = toggle()!.selected;
    since();
    await press(tester, 'accept');
    expect(since(), [on ? CouchSound.toggleOff : CouchSound.toggleOn]);
    await press(tester, 'accept');
    expect(since(), [on ? CouchSound.toggleOn : CouchSound.toggleOff]);
    await close(tester);
  });

  testWidgets('no sounds when they are turned off', (tester) async {
    final heard = <CouchSound>[];
    CouchSounds.heard = heard.add;
    addTearDown(() => CouchSounds.heard = null);
    await open(tester);
    await press(tester, 'right');
    await press(tester, 'accept');
    await press(tester, 'back');
    expect(heard, isEmpty);
    await close(tester);
  });

  testWidgets('searches with the letters on screen and with a keyboard',
      (tester) async {
    await open(tester);
    await press(tester, 'north');
    expect(find.byType(SearchPage), findsOneWidget);
    final offered = find.byType(BigTile).evaluate().length;
    expect(offered, greaterThan(3));
    await press(tester, 'down');
    expect(
        FocusManager.instance.primaryFocus?.context
            ?.findAncestorWidgetOfExactType<BigTile>(),
        isNotNull);
    await press(tester, 'up');
    await press(tester, 'accept');
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(TouchKeyboard), findsOneWidget);
    for (final way in ['down', 'accept']) {
      await press(tester, way);
    }
    expect(find.byType(BigTile).evaluate().length, lessThan(offered));
    await press(tester, 'west');
    expect(find.byType(BigTile), findsNWidgets(offered));
    await press(tester, 'menu');
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(TouchKeyboard), findsNothing);
    expect(
        FocusManager.instance.primaryFocus?.context
            ?.findAncestorWidgetOfExactType<BigTile>(),
        isNotNull);
    await press(tester, 'up');

    await hit(tester, LogicalKeyboardKey.keyB);
    expect(find.byType(BigTile), findsNWidgets(3));
    await hit(tester, LogicalKeyboardKey.keyO);
    expect(find.byType(BigTile), findsOneWidget);
    await hit(tester, LogicalKeyboardKey.backspace);
    await press(tester, 'down');
    expect(on(tester), 'Beacon');
    await press(tester, 'accept');
    expect(find.byType(GamePage), findsOneWidget);
    await press(tester, 'back');
    expect(find.byType(SearchPage), findsOneWidget);
    expect(on(tester), 'Beacon');
    await press(tester, 'north');
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(TouchKeyboard), findsOneWidget);
    await press(tester, 'back');
    await close(tester);
  });

  testWidgets('the keyboard does the same, and leads back to the desktop',
      (tester) async {
    await open(tester);
    await hit(tester, LogicalKeyboardKey.arrowRight);
    expect(on(tester), 'Beacon');
    expect(find.text('Enter'), findsOneWidget);
    await press(tester, 'left', kind: 'nintendo');
    expect(find.text('Enter'), findsNothing);
    await hit(tester, LogicalKeyboardKey.escape);
    expect(find.text('Switch to the desktop'), findsOneWidget);
    await press(tester, 'back');
    expect(find.text('Switch to the desktop'), findsNothing);
    await press(tester, 'menu');
    await press(tester, 'accept');
    expect(find.byType(CouchMode), findsNothing);
    expect(told.last, 'pads false');
    expect(find.bySemanticsLabel('Couch mode'), findsOneWidget);
    await close(tester);
  });

  testWidgets('leaves the controllers alone while another window is used',
      (tester) async {
    await open(tester);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tester.pump();
    expect(told.last, 'pads false');
    // What was still on its way is not used.
    await press(tester, 'right');
    expect(on(tester), 'Anchor Bay');
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    expect(told.last, 'pads true');
    await close(tester);
  });

  testWidgets('draws larger on a large screen, but only there', (tester) async {
    tester.view.physicalSize = const Size(2560, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    addTearDown(() => couchMode.value = false);
    late MediaQueryData media;
    await tester.pumpWidget(MaterialApp(
      home: ScreenScale(
        child: Builder(builder: (context) {
          media = MediaQuery.of(context);
          return const SizedBox.expand(child: Text('Here'));
        }),
      ),
    ));
    expect(media.size, const Size(2560, 1600));
    couchMode.value = true;
    await tester.pump();
    expect(media.size, const Size(1280, 800));
    expect(media.devicePixelRatio, 2);
  });

  test('starts with the computer only while it is wanted', () async {
    final file = autostartFile();
    expect(file.path, startsWith(configDirForTests!.path));
    addTearDown(() => file.parent.deleteSync(recursive: true));
    await setAutostart(false);
    expect(file.existsSync(), isFalse);
    await setAutostart(true, program: '/opt/my games/100%/tint"cade');
    expect(
      file.readAsLinesSync(),
      contains(r'Exec="/opt/my games/100%%/tint\\"cade"'),
    );
    // The desktop's own changes stay when only the place is another one.
    file.writeAsStringSync('${file.readAsStringSync()}Hidden=true\n');
    await setAutostart(true, program: '/usr/bin/tintcade');
    expect(file.readAsLinesSync(),
        containsAll(['Exec="/usr/bin/tintcade"', 'Hidden=true']));
    expect(
      Directory(file.parent.path).listSync(),
      hasLength(1),
    );
    await setAutostart(false);
    expect(file.existsSync(), isFalse);
  });

  testWidgets('the screensaver waits, and the first key only ends it',
      (tester) async {
    await open(tester);
    await tester.pump(const Duration(minutes: 9));
    expect(find.byType(BigScreensaver), findsNothing);
    await tester.pump(const Duration(minutes: 2));
    expect(find.byType(BigScreensaver), findsOneWidget);
    await press(tester, 'right');
    expect(find.byType(BigScreensaver), findsNothing);
    expect(on(tester), 'Anchor Bay');
    await press(tester, 'right');
    expect(on(tester), 'Beacon');
    await close(tester);
  });
}
