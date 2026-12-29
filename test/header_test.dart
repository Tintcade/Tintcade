import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tintcade/app/shell.dart';
import 'package:tintcade/config.dart';
import 'package:tintcade/notifications.dart';
import 'package:tintcade/steam.dart';
import 'package:tintcade/steam_wallet.dart';

void main() {
  testWidgets('the bell stays and the balance sits under the profile',
      (tester) async {
    tester.view.physicalSize = const Size(1280, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    notifications.enabled = false;
    addTearDown(() => notifications.enabled = true);

    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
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
          wallet: SteamWalletModel(
            signedIn: () async => true,
            load: () async =>
                const SteamWallet(balance: '1234.56 USD', country: 'TR'),
          ),
        ),
      ),
    ));
    await tester.pump(const Duration(seconds: 2));

    final profile = tester.getRect(find.byIcon(Icons.person_rounded));
    final balance = tester.getRect(find.text('1234.56 USD'));
    expect(balance.top, greaterThan(profile.bottom));
    expect(balance.center.dx, closeTo(profile.center.dx, 1));

    final bell = find.byIcon(Icons.notifications_rounded);
    expect(tester.getRect(bell).right, lessThan(balance.left));
    await tester.tap(bell);
    await tester.pumpAndSettle();
    expect(find.text('Notifications are off.'), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
  });
}
