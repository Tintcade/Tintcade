import 'package:flutter/gestures.dart' show kBackMouseButton;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tintcade/app/shell.dart';
import 'package:tintcade/app_history.dart';
import 'package:tintcade/config.dart';
import 'package:tintcade/friends.dart';
import 'package:tintcade/pages/dialogs/sheet_dialog.dart';
import 'package:tintcade/pages/player_stats.dart';
import 'package:tintcade/pages/reader.dart';
import 'package:tintcade/platform.dart' show PlatformExceptionText;
import 'package:tintcade/steam.dart';
import 'package:tintcade/steam_wallet.dart';
import 'package:tintcade/widgets.dart';

/// The shell with only the page in the place of its own ones.
class _App extends StatefulWidget {
  const _App();

  @override
  State<_App> createState() => _AppState();
}

class _AppState extends State<_App> {
  InsideEntry? _inside;

  void _show(InsideEntry? entry) => setState(() => _inside = entry);

  @override
  void initState() {
    super.initState();
    insidePages.host = (entry) {
      final from = _inside;
      appHistory.add(HistoryStep(
        owner: this,
        back: () => _show(from),
        forward: () => _show(entry),
      ));
      _show(entry);
      return true;
    };
  }

  @override
  void dispose() {
    insidePages.host = null;
    appHistory.leave(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        body: Shell(
          config: Config.defaultConfig.copyWith(soundNotifications: false),
          games: const [],
          activeIndex: 0,
          previousPage: null,
          detailId: null,
          detailOrigin: null,
          detailTrigger: null,
          onOpenGame: (_, _) {},
          onBack: () {},
          onChange: (_) {},
          onNavigate: (_) {},
          onSelectDock: (_) {},
          updateGames: (_) {},
          loaded: true,
          loadError: '',
          libraryVersion: 0,
          onReloadLibrary: () {},
          inside: _inside,
          wallet: SteamWalletModel(signedIn: () async => false),
          friends: FriendsModel(),
        ),
      );
}

void main() {
  test('steps are undone and done again in order', () {
    TestWidgetsFlutterBinding.ensureInitialized();
    final history = AppHistory();
    final did = <String>[];
    HistoryStep step(String name, Object owner) => HistoryStep(
          owner: owner,
          back: () => did.add('-$name'),
          forward: () => did.add('+$name'),
          forgotten: () => did.add('x$name'),
        );
    history
      ..add(step('a', 1))
      ..add(step('b', 2))
      ..back()
      ..back()
      ..back()
      ..forward();
    expect(did, ['-b', '-a', '+a']);
    expect((history.canBack, history.canForward), (true, true));
    did.clear();
    history.add(step('c', 1));
    expect(did, ['xb']);
    expect(history.canForward, isFalse);
    history.leave(1);
    expect(history.canBack, isFalse);
  });

  testWidgets('a profile is a page of the app, with a way back and forward',
      (tester) async {
    tester.view.physicalSize = const Size(1280, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final usual = readerLinks.profile;
    addTearDown(() => readerLinks.profile = usual);
    readerLinks.profile = (id) async =>
        {'name': id.endsWith('1') ? 'Ines' : 'Wren', 'private': 'Hidden.'};
    await tester.pumpWidget(const MaterialApp(home: _App()));
    await tester.pump(const Duration(seconds: 1));
    BuildContext context() => tester.element(find.byType(Shell));

    // Also from a dialog, which does not stay in front of it.
    showDialog<void>(
      context: context(),
      builder: (context) => TextButton(
        onPressed: () => openSteamProfile(context, '76561198000000001'),
        child: const Text('Someone'),
      ),
    );
    await tester.pump(const Duration(seconds: 1));
    await tester.tap(find.text('Someone'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Someone'), findsNothing);
    expect(find.byType(Dialog), findsNothing);
    expect(find.text('Ines'), findsWidgets);
    expect(tester.takeException(), isNull);

    openSteamProfile(context(), '76561198000000002');
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Wren'), findsWidgets);
    expect(find.text('Ines'), findsNothing);

    await tester.tapAt(const Offset(640, 400), buttons: kBackMouseButton);
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Ines'), findsWidgets);
    expect(find.text('Wren'), findsNothing);

    await tester.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Wren'), findsWidgets);

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    await tester.tap(find.byWidgetPredicate(
      (widget) => widget is Pressable && widget.semanticLabel == 'Go back',
    ));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(EntryView), findsNothing);
    expect(appHistory.canBack, isFalse);
    expect(appHistory.canForward, isTrue);

    // A sheet is a page there too, and has nothing to close.
    openSheet(
      context(),
      'Sheet',
      (_) => const SheetDialog(title: 'Points', children: [Text('4,175')]),
    );
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('4,175'), findsOneWidget);
    expect(find.text('Close'), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 20));
  });

  testWidgets('player data is only read once it is asked for', (tester) async {
    final asked = <PlayerSource>[];
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(
          child: PlayerStatsCard(
            id: '76561198000000001',
            load: (id, source) async {
              asked.add(source);
              return switch (source) {
                PlayerSource.steam =>
                  const PlayerStats([('VAC bans', 'None')]),
                PlayerSource.faceit => const PlayerStats([('Elo', '2,104')]),
                PlayerSource.leetify => throw PlatformExceptionText('No.'),
                _ => const PlayerStats([]),
              };
            },
          ),
        ),
      ),
    ));
    expect(asked, isEmpty);
    await tester.tap(find.text('See data'));
    await tester.pumpAndSettle();
    expect(asked, PlayerSource.values);
    expect(find.text('None'), findsOneWidget);
    expect(find.text('2,104'), findsOneWidget);
    expect(find.text('Scope.gg'), findsNothing);
    expect(find.text('Did not answer: Leetify.'), findsOneWidget);
    await tester.tap(find.text('Hide data'));
    await tester.pumpAndSettle();
    expect(find.text('2,104'), findsNothing);
  });

  test('labels and values are read from a stats page', () {
    final faceit = playerStatsFrom(PlayerSource.faceit, '''
<input aria-label="csgo"/><div><p class="text-xs uppercase">Elo</p>
<p class="text-white">900</p></div>
<input aria-label="cs2"/>
<div><p class="text-xs uppercase">Elo</p><p class="text-white">2,104
 <img src="x" alt="Faceit level 10"/></p></div>
<div><p class="text-xs uppercase">HS %</p><p class="text-white">48%</p></div>
<div><p class="text-xs uppercase">Unknown</p><p>1</p></div>''');
    expect(faceit.values, [
      ('Level', '10'),
      ('Elo', '2,104'),
      ('Headshots', '48%'),
    ]);
    final scope = playerStatsFrom(PlayerSource.scope, '''
<div><dt class="scope-stat__label"><span data-tip="x">Aim</span></dt>
<dd><span>35</span><span>/100</span><span class="scope-delta up">1</span></dd>
</div>''');
    expect(scope.values, [('Aim', '35/100')]);
    final tracked = playerStatsFrom(PlayerSource.tracker, '''
<div><p class="cstracker-label">Trust</p><p>81.3<span>%</span></p>
<div><p>Based on 16 matches</p></div></div>
<table><tr><td data-cell="map"><span>Mirage</span></td>
<td data-cell="score"><b>13:9</b></td><td data-cell="kda">20/11/4</td>
<td data-cell="adr">91.0</td><td data-cell="rating">1.30</td>
<td data-cell="when">Dec 1</td></tr></table>''');
    expect(tracked.values, [('Trust', '81.3%')]);
    expect(tracked.matches.single.map, 'Mirage');
    expect(tracked.matches.single.result, 1);
    expect(playerStatsFrom(PlayerSource.leetify, '').isEmpty, isTrue);
  });

  test("Steam's own account data is read", () {
    final stats = steamAccountStats(
      '<profile><steamID64>76561198000000001</steamID64>'
      '<vacBanned>1</vacBanned><tradeBanState>None</tradeBanState>'
      '<memberSince>May 1, 2010</memberSince></profile>',
    );
    expect(stats.values, [
      ('Member since', 'May 1, 2010'),
      ('VAC bans', 'Banned'),
      ('Trade ban', 'None'),
      ('SteamID64', '76561198000000001'),
    ]);
    expect(steamAccountStats('<html></html>').isEmpty, isTrue);
  });
}
