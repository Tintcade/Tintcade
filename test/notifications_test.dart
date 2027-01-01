import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tintcade/notifications.dart';

void main() {
  setUp(() {
    notifications.enabled = true;
    notifications.clear();
  });

  testWidgets('pinned progress survives toast expiry and clear all', (
    tester,
  ) async {
    addTearDown(() => notifications.pinProgress(null));
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: Stack(
            children: [
              Positioned(top: 24, right: 76, child: NotificationBell()),
              Positioned(
                top: 100,
                right: 76,
                child: NotificationToasts(
                  enabled: true,
                  soundEnabled: false,
                  volume: 0,
                ),
              ),
            ],
          ),
        ),
      ),
    );
    notifications.pinProgress('Updating Steam…', 0.25);
    await tester.pump();
    await tester.pump(const Duration(seconds: 6));
    expect(find.text('25%'), findsOneWidget);
    expect(notifications.unread, 0);
    notifications.notify(title: 'Game added', icon: 'download');
    await tester.pump();
    await tester.tap(find.byIcon(Icons.notifications_rounded));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.text('Clear all'));
    notifications.pinProgress('Updating Steam…', 0.75);
    await tester.pump();
    expect(find.text('75%'), findsNWidgets(2));
    expect(notifications.unread, 0);
    notifications.pinProgress(null);
    await tester.pump();
    expect(find.text('Updating Steam…'), findsNothing);
    expect(find.text('No notifications yet.'), findsOneWidget);
  });

  testWidgets('shows badge, toast, panel, and clears', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Stack(
            children: [
              const Positioned(
                right: 24,
                top: 24,
                child: NotificationBell(),
              ),
              Positioned(
                right: 24,
                top: 88,
                child: NotificationToasts(
                  enabled: true,
                  soundEnabled: false,
                  volume: 0.5,
                ),
              ),
            ],
          ),
        ),
      ),
    );
    notifications.notify(
      title: 'Game added',
      body: 'Portal is in your library.',
      icon: 'add',
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('Game added'), findsOneWidget);
    expect(find.text('1'), findsOneWidget);

    await tester.tap(find.byIcon(Icons.notifications_rounded));
    await tester.pumpAndSettle();

    expect(find.text('Notifications'), findsOneWidget);
    expect(find.text('Portal is in your library.'), findsWidgets);
    expect(notifications.unread, 0);

    await tester.tap(find.text('Clear all'));
    await tester.pumpAndSettle();
    expect(find.text('No notifications yet.'), findsOneWidget);
  });

  test('notification age and disabled state', () {
    final now = DateTime(2026, 12, 27, 12);
    expect(notificationAge(now, now), 'Just now');
    expect(
      notificationAge(now.subtract(const Duration(minutes: 5)), now),
      '5 min ago',
    );
    expect(
      notificationAge(now.subtract(const Duration(hours: 3)), now),
      '3 h ago',
    );
    notifications.enabled = false;
    notifications.notify(title: 'Hidden');
    expect(notifications.items, isEmpty);
  });

  testWidgets('a sound that cannot be played is left out', (tester) async {
    final messenger = tester.binding.defaultBinaryMessenger;
    const codec = StandardMethodCodec();
    var failed = 0;
    messenger.setMockMethodCallHandler(
        const MethodChannel('xyz.luan/audioplayers.global'), (_) async => null);
    messenger.setMockMethodCallHandler(
        const MethodChannel('xyz.luan/audioplayers'), (call) async {
      if (call.method == 'create') {
        final id = (call.arguments as Map)['playerId'];
        messenger.setMockMethodCallHandler(
            MethodChannel('xyz.luan/audioplayers/events/$id'), (call) async {
          if (call.method == 'listen') {
            Future<void>.delayed(const Duration(milliseconds: 50), () {
              failed++;
              messenger.handlePlatformMessage(
                  'xyz.luan/audioplayers/events/$id',
                  codec.encodeErrorEnvelope(
                      code: 'LinuxAudioError', message: 'missing a plug-in'),
                  (_) {});
            });
          }
          return null;
        });
      }
      return null;
    });
    await tester.pumpWidget(const MaterialApp(
        home: NotificationToasts(enabled: true, soundEnabled: true, volume: 1)));
    notifications.notify(title: 'Game added', icon: 'download');
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(failed, 1);
    expect(find.text('Game added'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 40));
  });
}
