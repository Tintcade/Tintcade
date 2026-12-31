import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tintcade/config.dart';
import 'package:tintcade/pages/settings.dart';

void main() {
  testWidgets('sets up an AI', (tester) async {
    tester.view.physicalSize = const Size(1000, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    var config = Config.defaultConfig;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: StatefulBuilder(
          builder: (context, setState) => SettingsView(
            config: config,
            onChange: (value) => setState(() => config = value),
            onReloadLibrary: () {},
          ),
        ),
      ),
    ));
    await tester.tap(find.text('AI'));
    await tester.pumpAndSettle();
    expect(find.byType(TextField), findsNothing);
    await tester.tap(find.text('Off').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Gemini').last);
    await tester.pumpAndSettle();
    expect(config.assistant.service, 'gemini');
    await tester.enterText(find.byType(TextField).first, 'my key');
    await tester.pump();
    await tester.tap(find.text('Save').first);
    await tester.pumpAndSettle();
    expect(config.assistant.key, 'my key');
    expect(tester.takeException(), isNull);
  });
}
