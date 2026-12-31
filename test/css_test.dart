import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tintcade/css.dart';
import 'package:tintcade/css/example.dart';
import 'package:tintcade/css/gruvbox.dart';
import 'package:tintcade/paths.dart';
import 'package:tintcade/profile_sidebar/parts.dart';
import 'package:tintcade/tokens.dart';
import 'package:tintcade/widgets.dart';

void main() {
  tearDown(() => css.apply(''));

  Map<String, String> of(String source, CssNode node) =>
      CssSheet.parse(source).of(node);

  test('the stronger rule wins, then the later one', () {
    const page = CssNode('page', id: 'friends');
    const button = CssNode('button',
        classes: {'filled'}, states: {'hover'}, parent: page);
    const source = '''
      button { color: red; opacity: .5 }
      #friends button { color: blue }
      .filled { color: green }
      .filled:hover { opacity: 1 }
      button:not(.filled) { color: black }
      page > button { padding: 4px }
      #library button { margin: 9px }
      button { color: white !important }
    ''';
    expect(of(source, button), {
      'color': 'white',
      'opacity': '1',
      'padding': '4px',
    });
    expect(of(source, const CssNode('chip')), isEmpty);
  });

  test('variables, comments and places', () {
    final sheet = CssSheet.parse('''
      /* all: { */
      :root { --primary: #ff0000; --soft: var(--primary); --gap: 8px }
      card { background: var(--soft); padding: var(--missing, 3px) }
      @media overlay {
        :root { --primary: #00ff00 }
        .panel { box-shadow: none }
        #music, .crosshair { display: none }
        @keyframes spin { from { opacity: 0 } to { opacity: 1 } }
      }
      @media app { h1 { font-size: 40px } }
    ''');
    expect(sheet.problems, isEmpty);
    expect(sheet.variables['soft'], '#ff0000');
    expect(sheet.overlayVariables['soft'], '#00ff00');
    expect(sheet.of(const CssNode('card')), {
      'background': '#ff0000',
      'padding': '3px',
    });
    expect(sheet.of(const CssNode('h1')), {'font-size': '40px'});
    expect(sheet.overlayText, contains('card { background: #00ff00;'));
    expect(sheet.overlayText, contains('.panel { box-shadow: none; }'));
    expect(sheet.overlayText, contains('@keyframes spin'));
    expect(sheet.overlayText, isNot(contains('h1')));
    expect(sheet.overlayText, isNot(contains('display')));
    expect(sheet.overlayHidden, ['#music', '.crosshair']);
  });

  test('the examples can be read', () {
    final names = CssSheet.parse(cssExample());
    expect(names.problems, isEmpty);
    expect(names.rules, isEmpty);
    final theme = CssSheet.parse(cssGruvbox);
    expect(theme.problems, isEmpty);
    expect(theme.overlayVariables['primary'], '#fabd2f');
    css.apply(cssGruvbox);
    expect(C.primary, const Color(0xFFFABD2F));
    expect((S.xs, S.l, S.full), (0, 0, 0));
    for (final name in ['dock', 'dock-item', 'avatar', 'bubble']) {
      expect(css.of(CssNode(name))['border-radius'], '0', reason: name);
    }
    // Every colour and size the theme sets exists.
    final known = {
      for (final (name, _) in colorTokens) name,
      for (final (name, _) in sizeTokens) name,
    };
    expect(theme.variables.keys.toSet().difference(known), isEmpty);
    css.apply('');
    expect(S.l, 16);
  });

  test('says what it cannot read, and where', () {
    final sheet = CssSheet.parse(
      '@import "x.css";\nbutton { color red }\n@media print { a { b: c } }\n'
      'card { color: red ',
    );
    expect(sheet.problems.map((problem) => problem.line), [1, 3, 4, 2]);
    // Nonsense never throws.
    for (final text in ['{', '}', '{}{', 'a{b', '::', 'a > {}', '"', 'var(', '@']) {
      CssSheet.parse(text);
    }
  });

  test('colours and gradients', () {
    expect(cssColor('#abc'), const Color(0xFFAABBCC));
    expect(cssColor('#11223344'), const Color(0x44112233));
    expect(cssColor('rgba(255, 0, 0, 50%)')!.a, closeTo(.5, .01));
    expect(cssColor('hsl(120 100% 50%)'), const Color(0xFF00FF00));
    expect(cssColor('nothing'), isNull);
    final gradient = cssGradient('linear-gradient(to right, red, #fff 40%, blue)');
    expect(gradient!.stops, [0, .4, 1]);
    expect(cssGradient('linear-gradient(red)'), isNull);
  });

  testWidgets('rules change widgets while they are shown', (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Builder(
        builder: (context) => Column(children: [
          CssButton(label: 'Play', onTap: () {}),
          CssText('Title', style: gs(30, color: C.onSurface)),
        ]),
      ),
    ));
    BoxDecoration box() => tester
        .widget<Container>(find
            .ancestor(of: find.text('Play'), matching: find.byType(Container))
            .last)
        .decoration! as BoxDecoration;
    final plain = C.primary;
    expect(box().color, plain);
    css.apply('''
      :root { --on-surface: #010203 }
      button.filled { background: #112233; border-radius: 3px; color: lime }
      h1 { text-transform: uppercase; font-weight: bold }
    ''');
    await tester.pumpAndSettle();
    expect(box().color, const Color(0xFF112233));
    expect(box().borderRadius, BorderRadius.circular(3));
    expect(
      tester.widget<Text>(find.text('Play')).style!.color,
      const Color(0xFF00FF00),
    );
    expect(tester.widget<Text>(find.text('TITLE')).style!.color,
        const Color(0xFF010203));
    css.apply('');
    await tester.pumpAndSettle();
    expect(box().color, plain);
    expect(find.text('Title'), findsOneWidget);
  });

  testWidgets('pictures of people take the shape of their box', (tester) async {
    await tester.pumpWidget(const MaterialApp(
      home: Center(
        child: ProfileAvatar(
          url: 'https://example.org/a.jpg',
          size: 40,
          iconSize: 20,
        ),
      ),
    ));
    BoxDecoration box() => tester
        .widget<Container>(find.byType(Container))
        .decoration! as BoxDecoration;
    expect(find.byType(ClipOval), findsNothing);
    expect(box().shape, BoxShape.circle);
    css.apply('* { border-radius: 0 }');
    await tester.pump();
    expect(box().shape, BoxShape.rectangle);
    expect(box().borderRadius, BorderRadius.zero);
  });

  testWidgets('what is taken out is never built', (tester) async {
    var built = 0;
    css.apply('#shop { display: none } card .extra { display: none }');
    await tester.pumpWidget(MaterialApp(
      home: Column(children: [
        CssPart('page', id: 'shop', child: Builder(builder: (_) {
          built++;
          return const Text('Shop');
        })),
        CssBox('card',
            child: CssBox('row', classes: const {'extra'}, child: Builder(
              builder: (_) {
                built++;
                return const Text('Extra');
              },
            ))),
      ]),
    ));
    expect(built, 0);
    css.apply('');
    await tester.pump();
    expect(built, 2);
  });

  test('saves the file, and an empty one is no file', () async {
    final dir = await Directory.systemTemp.createTemp('tintcade-css');
    configDirForTests = dir;
    addTearDown(() async {
      configDirForTests = null;
      await dir.delete(recursive: true);
    });
    TestWidgetsFlutterBinding.ensureInitialized();
    await css.save('card { color: red }');
    expect(await CssStyles.file().readAsString(), 'card { color: red }');
    css.apply('');
    await CssStyles.file().writeAsString('card { color: blue }');
    await CssStyles.file().setLastModified(DateTime(2030));
    await css.load();
    expect(css.of(const CssNode('card')), {'color': 'blue'});
    await css.save(' ');
    expect(CssStyles.file().existsSync(), isFalse);
  });
}
