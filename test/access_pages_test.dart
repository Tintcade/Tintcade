import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tintcade/big_picture/scale.dart';
import 'package:tintcade/config.dart';
import 'package:tintcade/css.dart';
import 'package:tintcade/pages/settings.dart';
import 'package:tintcade/theme/access.dart';
import 'package:tintcade/tokens.dart';
import 'package:tintcade/widgets.dart';

/// The settings, which are where all of this is set.
class _Settings extends StatefulWidget {
  const _Settings(this.changes);

  final List<Config> changes;

  @override
  State<_Settings> createState() => _SettingsState();
}

class _SettingsState extends State<_Settings> {
  Config _config = Config.defaultConfig;

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
        child: SettingsView(
          config: _config,
          onChange: (next) {
            widget.changes.add(next);
            setState(() => _config = next);
          },
          onReloadLibrary: () {},
        ),
      );
}

void main() {
  late List<Config> changes;

  Future<void> show(WidgetTester tester, {double scale = 1, double text = 1}) async {
    tester.view
      ..physicalSize = const Size(1280, 800)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    access.value = (scale: 1, bigScale: scale, still: true);
    bigPicture.value = scale != 1;
    textScale = text;
    css.refresh();
    addTearDown(() {
      access.value = (scale: 1, bigScale: 1, still: false);
      bigPicture.value = false;
      textScale = 1;
      css.refresh();
    });
    changes = [];
    await tester.pumpWidget(MaterialApp(
      builder: (_, child) => ScreenScale(child: child!),
      home: Scaffold(body: _Settings(changes)),
    ));
    await tester.pump(const Duration(seconds: 1));
  }

  Future<void> open(WidgetTester tester, String tab) async {
    await tester.ensureVisible(find.text(tab).first);
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.text(tab).first);
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));
  }

  for (final (scale, text) in [(1.0, 1.0), (1.5, 1.0), (1.0, 1.3)]) {
    testWidgets('fits at $scale with text at $text', (tester) async {
      await show(tester, scale: scale, text: text);
      for (final tab in [
        'Accessibility',
        'Notifications',
        'Controllers',
        'Downloads',
        'Appearance',
      ]) {
        await open(tester, tab);
        expect(tester.takeException(), isNull, reason: tab);
      }
    });
  }

  testWidgets('a long menu stays on the screen', (tester) async {
    await show(tester, scale: 1.5);
    var value = 'Option 90';
    await tester.pumpWidget(MaterialApp(
      builder: (_, child) => ScreenScale(child: child!),
      home: Scaffold(
        body: StatefulBuilder(
          builder: (context, setState) => Align(
            alignment: Alignment.bottomCenter,
            child: Choice(
              label: 'Region',
              options: [for (var i = 0; i < 160; i++) 'Option $i'],
              value: value,
              onChange: (next) => setState(() => value = next),
            ),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('Option 90'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    final button = tester.getRect(find.text('Option 90').first);
    final other = tester.getRect(find.text('Option 91'));
    expect(other.top, greaterThan(0));
    expect(other.bottom, lessThan(button.top));
    expect((other.center.dx - button.center.dx).abs(), lessThan(300));
    await tester.tap(find.text('Option 91'));
    await tester.pump(const Duration(seconds: 1));
    expect(value, 'Option 91');
  });

  testWidgets('kinds of notifications', (tester) async {
    await show(tester);
    await open(tester, 'Notifications');
    final name = noticeKinds['chat']!.$1;
    await tester.ensureVisible(find.text(name));
    await tester.tap(find.text(name));
    await tester.pump(const Duration(seconds: 1));
    expect(changes.last.mutedNotices, ['chat']);
    await tester.tap(find.text(name));
    await tester.pump(const Duration(seconds: 1));
    expect(changes.last.mutedNotices, isEmpty);
  });

  testWidgets('contrast and motion', (tester) async {
    await show(tester);
    await open(tester, 'Accessibility');
    await tester.tap(find.text('High contrast'));
    await tester.pump(const Duration(seconds: 1));
    await tester.tap(find.text('Reduce motion'));
    await tester.pump(const Duration(seconds: 1));
    expect(changes.last.appearance.highContrast, isTrue);
    expect(changes.last.appearance.reduceMotion, isTrue);
    expect(find.byType(Choice), findsNWidgets(3));
  });
}
