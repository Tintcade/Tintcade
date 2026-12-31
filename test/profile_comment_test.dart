import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tintcade/pages/reader.dart';
import 'package:tintcade/pages/steam_profile.dart';
import 'package:tintcade/profile_sidebar/parts.dart';
import 'package:tintcade/platform.dart' show PlatformExceptionText;

void main() {
  Future<void> show(WidgetTester tester, Map<String, dynamic> profile) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: SteamProfileView(
          id: '76561198000000011',
          profile: {'name': 'Ines', ...profile},
          controller: ScrollController(),
        ),
      ),
    ));
    await tester.pump();
  }

  testWidgets('a comment can be written, and is kept when it fails',
      (tester) async {
    final usual = readerLinks.comment;
    addTearDown(() => readerLinks.comment = usual);
    final sent = <String>[];
    readerLinks.comment = (id, text, {known}) async {
      sent.add('$id $text');
      if (sent.length == 1) {
        throw PlatformExceptionText('Steam did not take the comment.');
      }
      return [
        {'name': 'You', 'id': '', 'image': '', 'text': text, 'pictures': const []},
      ];
    };
    await show(tester, {'canComment': true, 'commentHint': ''});
    await tester.enterText(find.byType(TextField), 'hello');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(find.text('Steam did not take the comment.'), findsOneWidget);
    expect(find.text('hello'), findsOneWidget);
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(sent, List.filled(2, '76561198000000011 hello'));
    expect(find.text('Steam did not take the comment.'), findsNothing);
    expect(find.text('You'), findsOneWidget);
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller!.text,
      isEmpty,
    );
  });

  testWidgets('deleting a comment is asked about once more', (tester) async {
    final usual = readerLinks.deleteComment;
    addTearDown(() => readerLinks.deleteComment = usual);
    final deleted = <String>[];
    readerLinks.deleteComment = (id, gid, {known}) async {
      deleted.add(gid);
      return const [];
    };
    await show(tester, {
      'canComment': false,
      'comments': [
        for (final (gid, name) in [('1', 'Wren'), ('2', 'Quill')])
          {
            'gid': gid,
            'canDelete': gid == '1',
            'name': name,
            'id': '',
            'image': '',
            'text': 'hi',
            'pictures': const [],
          },
      ],
    });
    final button = find.byWidgetPredicate(
      (widget) => widget is ProfileIconButton && widget.label == 'Delete comment',
    );
    expect(button, findsOneWidget);
    await tester.tap(button);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Keep'));
    await tester.pumpAndSettle();
    expect(deleted, isEmpty);
    await tester.tap(button);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete'));
    await tester.pumpAndSettle();
    expect(deleted, ['1']);
    expect(find.text('Wren'), findsNothing);
  });

  testWidgets('without the right to comment there is no field', (tester) async {
    await show(tester, {
      'canComment': false,
      'commentHint': 'You cannot comment on this profile.',
      'comments': [
        {'name': 'Wren', 'id': '', 'image': '', 'text': 'hi', 'pictures': const []},
      ],
    });
    expect(find.byType(TextField), findsNothing);
    expect(find.text('You cannot comment on this profile.'), findsOneWidget);
    expect(find.text('Wren'), findsOneWidget);
  });
}
