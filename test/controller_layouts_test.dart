import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tintcade/widgets.dart';
import 'package:tintcade/couch_mode/pad.dart';
import 'package:tintcade/game_detail/controller_dialog.dart';
import 'package:tintcade/paths.dart';
import 'package:tintcade/steam.dart';

const _layout = '''
"controller_mappings"
{
	"version"		"3"
	"title" "#Title"
	"description"		"For \\"two\\" sticks"
	"controller_type"		"controller_xbox360"
	"localization"
	{
		"english"
		{
			"title"		"Gamepad"
		}
	}
	"actions"
	{
		"Default"
		{
			"title"		"On foot"
		}
	}
	"group"
	{
		"id"		"0"
		"mode"		"four_buttons"
		"inputs"
		{
			"button_a"
			{
				"activators"
				{
					"Full_Press"
					{
						"bindings"
						{
							"binding"		"key_press E, Use"
							"binding"		"mouse_button LEFT"
						}
						"settings"
						{
							"haptic_intensity"		"1"
						}
					}
					"Long_Press"
					{
						"bindings"
						{
							"binding"		"key_press SPACE"
						}
					}
				}
			}
		}
	}
	"group"
	{
		"id"		"1"
		"mode"		"joystick_move"
		"inputs"
		{
			"click"
			{
				"activators"
				{
					"Full_Press"
					{
						"bindings"
						{
							"binding"		"xinput_button JOYSTICK_LEFT, , "
						}
					}
				}
			}
		}
	}
	"group"
	{
		"id"		"2"
		"mode"		"four_buttons"
		"bindings"
		{
			"button_b"		"xinput_button B"
		}
	}
	"preset"
	{
		"id"		"0"
		"name"		"Default"
		"group_source_bindings"
		{
			"1"		"joystick active"
			"0"		"button_diamond active"
			"2"		"button_diamond inactive"
		}
	}
}
''';

void main() {
  late Directory dir;
  late String configs;
  late ControllerLayouts layouts;
  late List<(String, Map<int, Object>)> asked;
  var closed = 0;

  File file(String name) => File('$configs/$name');
  Future<void> write(File file, String text) async {
    await file.parent.create(recursive: true);
    await file.writeAsString(text);
  }

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('tintcade-layouts');
    configDirForTests = Directory('${dir.path}/tintcade');
    configs =
        '${dir.path}/steamapps/common/Steam Controller Configs/99/config';
    asked = [];
    closed = 0;
    layouts = ControllerLayouts(
      dir.path,
      '99',
      call: (method, fields) async {
        asked.add((method, fields));
        final item = protoEncode({
          1: 1,
          2: 555,
          10: 'https://cdn.steamusercontent.com/ugc/1/2/',
          16: 'Couch layout',
          39: 1200,
        });
        return {
          if (method.endsWith('QueryFiles')) 1: [1],
          method.endsWith('QueryFiles') ? 2 : 1: [item],
        };
      },
      fetch: (_) async => _layout,
      whileClosed: (change) {
        closed++;
        return change();
      },
    );
    await write(
      file('configset_controller_xbox360.vdf'),
      '"controller_config"\n{\n\t"4000"\n\t{\n'
      '\t\t"workshop"\t\t"923095811"\n\t}\n}\n',
    );
    await write(
      File('${dir.path}/controller_base/templates/'
          'controller_xbox360_gamepad_fps.vdf'),
      '\uFEFF$_layout',
    );
  });
  tearDown(() async {
    configDirForTests = null;
    await dir.delete(recursive: true);
  });

  const type = 'controller_xbox360';

  test('says what the buttons do', () {
    final layout = ControllerLayout(_layout);
    expect(layout.title, 'Gamepad');
    expect(layout.description, 'For "two" sticks');
    final set = layout.sets.single;
    expect(set.name, 'On foot');
    expect(
      [for (final button in set.buttons) '${button.name}: ${button.action}'],
      [
        'A: Use (E key) and Left click',
        'A, held: Space',
        'Left stick: Acts as a stick',
        'Left stick click: Gamepad Left stick click',
      ],
    );
    expect(() => ControllerLayout('<html>'), throwsFormatException);
  });

  test('changes one button and nothing else', () {
    final layout = ControllerLayout(_layout);
    final changed = layout.withBinding(
      layout.sets.single.buttons.first,
      'key_press F',
    );
    expect(
      [for (final button in changed.sets.single.buttons) button.action],
      ['F key', 'Space', 'Acts as a stick', 'Gamepad Left stick click'],
    );
    expect(changed.source, contains('"haptic_intensity"\t\t"1"'));
    expect(changed.source, contains('"description"\t\t"For \\"two\\" sticks"'));
    expect(
      changed.source.replaceAll(RegExp(r'\s'), ''),
      _layout
          .replaceAll(RegExp(r'\s'), '')
          .replaceFirst('"binding""key_pressE,Use""binding""mouse_buttonLEFT"',
              '"binding""key_pressF"'),
    );
  });

  test('chooses in the files of Steam while it is closed', () async {
    final set = file('configset_controller_xbox360.vdf');
    expect(await layouts.current(4000, type),
        (kind: LayoutKind.workshop, id: '923095811'));
    expect(await layouts.current(42, type), automaticLayout);

    // The same again, as Steam has it for some controllers.
    await write(
      File('${dir.path}/controller_base/templates/'
          'controller_xbox360_gamepad_joystick.vdf'),
      _layout,
    );
    final template = (await layouts.templates(type)).single;
    expect(template.title, 'Gamepad');
    await layouts.use(42, type, template.choice);
    expect(closed, 1);
    expect(await layouts.current(42, type), template.choice);
    // The other game keeps its own.
    expect(await layouts.current(4000, type),
        (kind: LayoutKind.workshop, id: '923095811'));

    await layouts.use(42, type, automaticLayout);
    expect(await layouts.current(42, type), automaticLayout);
    expect(await set.readAsString(), isNot(contains('"42"')));
  });

  test('a choice for all of a kind replaces that of a single one', () async {
    await write(
      file('configset_45e-28e-abc.vdf'),
      '"controller_config"\n{\n\t"42"\n\t{\n\t\t"autosave"\t\t"1"\n\t}\n}\n',
    );
    await write(
      file('configset_54c-5c4-abc.vdf'),
      '"controller_config"\n{\n\t"42"\n\t{\n\t\t"autosave"\t\t"1"\n\t}\n}\n',
    );
    expect((await layouts.current(42, type)).kind, LayoutKind.own);
    const wanted = (kind: LayoutKind.workshop, id: '7');
    await layouts.use(42, type, wanted);
    expect(await layouts.current(42, type), wanted);
    // Of a PlayStation controller.
    expect(await file('configset_54c-5c4-abc.vdf').readAsString(),
        contains('"42"'));
  });

  test('an own layout is saved, and the one before is kept', () async {
    await write(file('42/$type.vdf'), 'mine');
    await layouts.save(42, type, ControllerLayout(_layout));
    expect(await file('42/$type.vdf').readAsString(), _layout);
    expect((await layouts.current(42, type)).kind, LayoutKind.own);
    final kept = await Directory('${dir.path}/tintcade/controller-layouts/99')
        .list()
        .where((file) => file.path.contains('42_$type.vdf.'))
        .toList();
    expect(await File(kept.single.path).readAsString(), 'mine');
  });

  test('finds the layouts of players for a controller', () async {
    final found = await layouts.community(42, type, search: 'couch');
    expect(found.total, 1);
    expect(found.offers.single.title, 'Couch layout');
    expect(found.offers.single.users, 1200);
    final (method, fields) = asked.single;
    expect(method, 'PublishedFile.QueryFiles');
    expect(fields[5], 241100);
    expect(fields[6], ['controller_xbox360', 'controller_xboxone']);
    expect(fields[34], {1: 'app', 2: '42'});
    final layout = await layouts.read(42, type, found.offers.single);
    expect(layout!.title, 'Gamepad');
  });

  testWidgets('a layout is looked at, changed and used', (tester) async {
    // Files are only read outside of the test's own time.
    Future<void> until(Finder finder) async {
      for (var i = 0; i < 100 && finder.evaluate().isEmpty; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump(const Duration(milliseconds: 100));
      }
      await tester.pump(const Duration(milliseconds: 500));
      expect(finder, findsOneWidget);
    }

    tester.view.physicalSize = const Size(1200, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      home: Material(
        child: ControllerDialog(
          appid: 42,
          title: 'Lantern Coast',
          open: () async => layouts,
        ),
      ),
    ));
    // The makers of this game have none.
    await until(find.text('Gamepad'));
    for (var i = 0; i < 20; i++) {
      final row = FocusManager.instance.primaryFocus?.context
          ?.findAncestorWidgetOfExactType<SettingRow>();
      if (row?.focusable ?? false) break;
      if (FocusManager.instance.primaryFocus is FocusScopeNode) {
        steer(PadKey.accept);
      } else {
        steer(PadKey.down);
        if (i.isOdd) steer(PadKey.left);
      }
      await tester.pump(const Duration(milliseconds: 300));
    }
    steer(PadKey.accept);
    await until(find.text('A, held'));
    await tester.tap(find.text('A, held'));
    await until(find.text('Right click'));
    await tester.tap(find.text('Right click'));
    await until(find.text('Save as my own'));
    expect(closed, 0);
    await tester.tap(find.text('Save as my own'));
    await until(find.text('Your own layout'));
    expect(closed, 1);
    final saved = await tester
        .runAsync(() => file('42/$type.vdf').readAsString());
    expect(saved, contains('mouse_button RIGHT'));
  });
}
