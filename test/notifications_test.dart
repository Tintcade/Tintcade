import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tintcade/notifications.dart';

void main() {
  setUp(() {
    notifications.enabled = true;
    notifications.clear();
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
}
