import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../css.dart';
import '../easings.dart';
import '../steam_deck.dart' show handheld;
import '../tokens.dart';
import '../widgets.dart';
import '../widgets/drop_panel.dart';
import 'hints.dart';
import 'pad.dart';
import 'pad_keys.dart';
import 'trackpads.dart';

class BigKey extends StatelessWidget {
  const BigKey(
    this.label,
    this.onTap, {
    super.key,
    this.node,
    this.icon,
    this.says,
    this.raw = false,
    this.lit = false,
    this.autofocus = false,
  });

  final String label;
  final VoidCallback onTap;
  final FocusNode? node;
  final String? icon;
  final String? says;
  final bool raw;
  final bool lit;
  final bool autofocus;

  @override
  Widget build(BuildContext context) {
    final style = gs(20,
        weight: 600,
        lineHeight: 1.2,
        color: lit ? C.onPrimaryContainer : C.onSurface);
    return MetaData(
      metaData: this,
      child: Pressable(
        onTap: onTap,
        focusNode: node,
        autofocus: autofocus,
        focusRadius: S.s,
        semanticLabel: says ?? label,
        builder: (context, state) => CssBox(
          'big-key',
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: lit
                ? C.primaryContainer
                : state.pressed || state.focused
                    ? C.secondaryContainer
                    : C.surfaceContainerHighest,
            borderRadius: BorderRadius.circular(S.s),
          ),
          child: icon != null
              ? SymbolIcon(icon!, size: 22, color: C.onSurface)
              : raw
                  ? CssText.raw(label, style: style)
                  : CssText(label, style: style),
        ),
      ),
    );
  }
}

class TypedText {
  const TypedText({
    required this.read,
    required this.write,
    this.hint,
    this.secret = false,
    this.lines = false,
  });

  final TextEditingValue Function() read;
  final ValueChanged<TextEditingValue> write;
  final String? hint;
  final bool secret;
  final bool lines;
}

bool _shown = false;

bool typeInto(BuildContext? focused) {
  final field = focused?.findAncestorStateOfType<EditableTextState>();
  if (field == null || field.widget.readOnly) return false;
  unawaited(_typeIntoField(field));
  return true;
}

bool get typesOnScreen => pads.kind != PadKind.keyboard || handheld;

class TapToType extends StatefulWidget {
  const TapToType({super.key, required this.child});

  final Widget child;

  @override
  State<TapToType> createState() => _TapToTypeState();
}

class _TapToTypeState extends State<TapToType> {
  PointerDownEvent? _down;

  @override
  void initState() {
    super.initState();
    GestureBinding.instance.pointerRouter.addGlobalRoute(_onPointer);
  }

  @override
  void dispose() {
    GestureBinding.instance.pointerRouter.removeGlobalRoute(_onPointer);
    super.dispose();
  }

  void _onPointer(PointerEvent event) {
    if (event is PointerDownEvent) {
      _down = event.buttons == kPrimaryButton && !_shown ? event : null;
      return;
    }
    final down = _down;
    if (event is! PointerUpEvent || down == null) return;
    _down = null;
    if (event.pointer != down.pointer ||
        !typesOnScreen ||
        (event.position - down.position).distance > kTouchSlop ||
        event.timeStamp - down.timeStamp > kLongPressTimeout) {
      return;
    }
    WidgetsBinding.instance
      ..addPostFrameCallback((_) {
        if (mounted) _typeAt(event.position);
      })
      ..ensureVisualUpdate();
  }

  void _typeAt(Offset at) {
    final focused = FocusManager.instance.primaryFocus?.context;
    if (focused?.findAncestorStateOfType<EditableTextState>()
        case final field?) {
      Element? area;
      field.context.visitAncestorElements((element) {
        if (element.widget is FieldArea ||
            element.widget is TextField && area == null) {
          area = element;
        }
        return element.widget is! FieldArea;
      });
      final box = (area ?? field.context).findRenderObject();
      if (box is! RenderBox || !box.attached) return;
      if ((Offset.zero & box.size).contains(box.globalToLocal(at))) {
        typeInto(focused);
      }
    }
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

bool steerPopup(BuildContext page, PadKey key) {
  final focused = FocusManager.instance.primaryFocus?.context;
  if (focused?.findAncestorStateOfType<TouchKeyboardState>()
      case final keyboard?) {
    keyboard.onPad(key);
    return true;
  }
  if (key == PadKey.accept && typeInto(focused)) return true;
  if (focused?.findAncestorStateOfType<SelectMenuState>() case final menu?) {
    key == PadKey.back ? menu.dismiss() : steer(key);
    return true;
  }
  if (focused?.findAncestorStateOfType<DropPanelState>() case final panel?
      when panel.hasFocus && key == PadKey.back) {
    panel.dismiss();
    return true;
  }
  if (ModalRoute.of(page)?.isCurrent ?? true) return false;
  if (PadKeys.press(focused, key)) return true;
  if (key == PadKey.back) {
    unawaited(Navigator.of(page, rootNavigator: true).maybePop());
  } else {
    steer(key);
  }
  return true;
}

Future<void> _typeIntoField(EditableTextState field) async {
  final done = await showTouchKeyboard(
    field.context,
    TypedText(
      read: () => field.textEditingValue,
      write: (value) {
        if (field.mounted) {
          field.userUpdateTextEditingValue(
              value, SelectionChangedCause.keyboard);
        }
      },
      hint: field.context
          .findAncestorWidgetOfExactType<TextField>()
          ?.decoration
          ?.hintText,
      secret: field.widget.obscureText,
      lines: field.widget.maxLines != 1,
    ),
  );
  if (!done || !field.mounted) return;
  final text = field.textEditingValue.text;
  field.widget.onEditingComplete?.call();
  field.widget.onSubmitted?.call(text);
}

Future<bool> showTouchKeyboard(
  BuildContext context,
  TypedText text, {
  bool dim = true,
}) async {
  if (_shown) return false;
  _shown = true;
  final themes = InheritedTheme.capture(
    from: context,
    to: Navigator.of(context, rootNavigator: true).context,
  );
  try {
    return await showGeneralDialog<bool>(
          context: context,
          barrierDismissible: true,
          barrierLabel:
              MaterialLocalizations.of(context).modalBarrierDismissLabel,
          barrierColor: dim ? fade(C.scrim, .5) : Colors.transparent,
          transitionDuration: MediaQuery.disableAnimationsOf(context)
              ? Duration.zero
              : const Duration(milliseconds: 260),
          pageBuilder: (_, _, _) => themes.wrap(TouchKeyboard(text)),
          transitionBuilder: (_, animation, _, child) => SlideTransition(
            position: animation.drive(
              Tween(begin: const Offset(0, .65), end: Offset.zero)
                  .chain(CurveTween(curve: easeOutCubic)),
            ),
            child: child,
          ),
        ) ??
        false;
  } finally {
    _shown = false;
  }
}

class TouchKeyboard extends StatefulWidget {
  const TouchKeyboard(this.text, {super.key});

  final TypedText text;

  @override
  State<TouchKeyboard> createState() => TouchKeyboardState();
}

class TouchKeyboardState extends State<TouchKeyboard>
    with TickerProviderStateMixin {
  static const _letters = ['1234567890', 'qwertyuiop', 'asdfghjkl', 'zxcvbnm'];
  static const _symbols = ['1234567890', '@#\$%&*-+=', '/\\|_~^"\'`', '()[]{}<>'];
  static const _ends = [('.', ':'), (',', ';'), ('!', '?')];

  bool _shift = false;
  bool _symbol = false;
  late int _caret = _text.length;

  final _plate = GlobalKey();
  List<ThumbSpot> _spots = const [];

  @override
  void initState() {
    super.initState();
    pads.feel(_onThumbs);
  }

  @override
  void dispose() {
    pads.feel(null);
    for (final spot in _spots) {
      spot.dispose();
    }
    super.dispose();
  }

  void _onThumbs(List<ThumbReading> thumbs) {
    if (!mounted) return;
    if (_spots.isEmpty) {
      setState(() => _spots = [for (final _ in thumbs) ThumbSpot(this)]);
    }
    final still = MediaQuery.disableAnimationsOf(context);
    for (final (side, thumb) in thumbs.indexed) {
      _spots[side].follow(thumb, still: still);
      _aim(side);
    }
  }

  RenderMetaData? _keyAt(RenderBox plate, Offset at) {
    final hit = BoxHitTestResult();
    plate.hitTest(hit, position: at);
    for (final entry in hit.path) {
      if (entry.target case final RenderMetaData key
          when key.metaData is BigKey) {
        return key;
      }
    }
    return null;
  }

  void _aim(int side) {
    final plate = _plate.currentContext?.findRenderObject();
    if (plate is! RenderBox || !plate.hasSize) return;
    final spot = _spots[side];
    final at = thumbOn(plate.size, side, spot.thumb);
    spot.at.value = at;
    final before = spot.key;
    final key = _keyAt(plate, at);
    if (key != null) {
      spot.key = key;
    } else if (before == null || !before.attached) {
      spot.key = [
        for (final near in const [
          Offset(0, 9),
          Offset(0, -9),
          Offset(9, 0),
          Offset(-9, 0),
        ])
          ?_keyAt(plate, at + near),
      ].firstOrNull;
    }
    if (spot.key != before && before != null && spot.thumb.touched) {
      pads.tick(side);
    }
  }

  void _tapUnder(int side) {
    final spot = _spots.elementAtOrNull(side);
    if (spot == null || !(ModalRoute.of(context)?.isCurrent ?? true)) return;
    if (spot.key?.metaData case final BigKey key) {
      pads.tick(side, strong: true);
      if (!MediaQuery.disableAnimationsOf(context)) spot.beat.forward(from: 0);
      key.onTap();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        for (var side = 0; side < _spots.length; side++) {
          _aim(side);
        }
      });
    }
  }

  bool _touched(int side) =>
      _spots.elementAtOrNull(side)?.thumb.touched ?? false;

  String get _text => widget.text.read().text;
  bool get _lines => widget.text.lines;
  String get typed => '$_caret $_text';

  void _set(String text, int caret) {
    final value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: caret),
    );
    if (value != widget.text.read()) widget.text.write(value);
    setState(() {
      _caret = _text == text
          ? caret
          : math.min(math.max(0, widget.text.read().selection.end),
              _text.length);
    });
  }

  void _insert(String more) {
    final at = math.min(_caret, _text.length);
    _set(_text.replaceRange(at, at, more), at + more.length);
    if (_shift) setState(() => _shift = false);
  }

  int get _before {
    final before = _text.substring(0, math.min(_caret, _text.length));
    return before.characters.skipLast(1).string.length;
  }

  void _delete() {
    if (_caret > 0) _set(_text.replaceRange(_before, _caret, ''), _before);
  }

  void _left() => setState(() => _caret = _before);

  void _right() {
    final after = _text.substring(_caret).characters;
    setState(() => _caret += after.take(1).string.length);
  }

  void _shiftKey() => setState(() => _shift = !_shift);
  void _symbolKey() => setState(() => _symbol = !_symbol);

  Future<void> _paste() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final text = data?.text;
    if (!mounted || text == null) return;
    _insert(_lines ? text : text.replaceAll(RegExp(r'[\r\n]+'), ' ').trim());
  }

  void _close(bool done) => Navigator.of(context).pop(done);

  void onPad(PadKey key) {
    switch (key) {
      case PadKey.back:
        _close(false);
      case PadKey.menu:
        _close(true);
      case PadKey.west:
        _delete();
      case PadKey.north:
        _insert(' ');
      case PadKey.l1:
        _left();
      case PadKey.r1:
        _right();
      case PadKey.leftPad:
        _tapUnder(0);
      case PadKey.rightPad:
        _tapUnder(1);
      case PadKey.l2 when _touched(0):
        _tapUnder(0);
      case PadKey.r2 when _touched(1):
        _tapUnder(1);
      case PadKey.l2:
        _shiftKey();
      case PadKey.r2:
        _symbolKey();
      default:
        steer(key);
    }
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    if (event.logicalKey == LogicalKeyboardKey.backspace) {
      _delete();
      return KeyEventResult.handled;
    }
    final letter = event.character;
    final keys = HardwareKeyboard.instance;
    if (letter == null ||
        letter.isEmpty ||
        letter.codeUnitAt(0) < 32 ||
        letter.codeUnitAt(0) == 127 ||
        keys.isControlPressed ||
        keys.isMetaPressed) {
      return KeyEventResult.ignored;
    }
    _insert(letter);
    return KeyEventResult.handled;
  }

  Widget _shownText() {
    final secret = widget.text.secret;
    final at = math.min(_caret, _text.length);
    String show(Characters part) => secret
        ? '•' * part.length
        : part.string.replaceAll('\n', ' ');
    final before = show(_text.substring(0, at).characters.takeLast(56));
    final after = show(_text.substring(at).characters.take(24));
    final hint = widget.text.hint;
    final style = gs(22, lineHeight: 1.2, color: C.onSurface);
    return CssBox(
      'big-search',
      height: 56,
      padding: const EdgeInsets.symmetric(horizontal: 20),
      alignment: Alignment.centerLeft,
      decoration: BoxDecoration(
        color: C.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(S.m),
      ),
      child: Text.rich(
        TextSpan(children: [
          TextSpan(text: before),
          WidgetSpan(
            alignment: PlaceholderAlignment.middle,
            child: Container(width: 2, height: 26, color: C.primary),
          ),
          if (_text.isEmpty && hint != null)
            TextSpan(text: hint, style: TextStyle(color: C.onSurfaceVariant))
          else
            TextSpan(text: after),
        ]),
        maxLines: 1,
        softWrap: false,
        overflow: TextOverflow.clip,
        style: style,
      ),
    );
  }

  Widget _row(List<Widget> keys) => Padding(
        padding: const EdgeInsets.only(top: 8),
        child: SizedBox(height: 48, child: Row(spacing: 8, children: keys)),
      );

  Widget _wide(int flex, Widget key) => Expanded(flex: flex, child: key);

  List<Widget> _keys(String row) => [
        for (final letter in row.split(''))
          _wide(
            2,
            BigKey(
              _shift ? letter.toUpperCase() : letter,
              () => _insert(_shift ? letter.toUpperCase() : letter),
              key: ValueKey(letter),
              raw: true,
              autofocus: letter == 'g',
            ),
          ),
      ];

  Widget _shielded(Widget child) => Stack(
        fit: StackFit.expand,
        children: [
          child,
          AnimatedBuilder(
            animation:
                Listenable.merge([for (final spot in _spots) spot.near]),
            builder: (_, _) => _spots.any((spot) => spot.near.value > 0)
                ? const MouseRegion(cursor: SystemMouseCursors.none)
                : const SizedBox.shrink(),
          ),
        ],
      );

  @override
  Widget build(BuildContext context) {
    final rows = _symbol ? _symbols : _letters;
    return Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onKeyEvent: _onKey,
      child: _shielded(Align(
        alignment: Alignment.bottomCenter,
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: CssBox(
            'big-keyboard',
            width: 920,
            padding: const EdgeInsets.fromLTRB(20, 20, 20, 4),
            decoration: BoxDecoration(
              color: C.surfaceContainer,
              borderRadius:
                  BorderRadius.vertical(top: Radius.circular(S.l)),
            ),
            child: Material(
              type: MaterialType.transparency,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _shownText(),
                  const SizedBox(height: 6),
                  CustomPaint(
                    foregroundPainter: _spots.isEmpty
                        ? null
                        : ThumbPainter(_spots, _plate),
                    child: RepaintBoundary(
                      child: Column(
                        key: _plate,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          _row(_keys(rows[0])),
                          _row(_keys(rows[1])),
                          _row([
                            ..._keys(rows[2]),
                            if (_lines)
                              _wide(2, BigKey('Enter', () => _insert('\n'))),
                          ]),
                          _row([
                            _wide(3, BigKey('Shift', _shiftKey, lit: _shift)),
                            ..._keys(rows[3]),
                            _wide(
                                3,
                                BigKey('', _delete,
                                    icon: 'arrow_back', says: 'Delete')),
                          ]),
                          _row([
                            _wide(
                              3,
                              BigKey(_symbol ? 'abc' : '#+=', _symbolKey,
                                  raw: true, says: 'Symbols'),
                            ),
                            for (final (plain, shifted) in _ends)
                              _wide(
                                2,
                                BigKey(
                                  _shift ? shifted : plain,
                                  () => _insert(_shift ? shifted : plain),
                                  raw: true,
                                ),
                              ),
                            _wide(6, BigKey('Space', () => _insert(' '))),
                            _wide(
                                2,
                                BigKey('', _left,
                                    icon: 'chevron_left', says: 'Move left')),
                            _wide(
                                2,
                                BigKey('', _right,
                                    icon: 'chevron_right', says: 'Move right')),
                            _wide(
                                3, BigKey('Paste', () => unawaited(_paste()))),
                            _wide(3, BigKey('Done', () => _close(true))),
                          ]),
                        ],
                      ),
                    ),
                  ),
                  HintBar(const [
                    (PadKey.l2, 'Shift'),
                    (PadKey.west, 'Delete'),
                    (PadKey.north, 'Space'),
                    (PadKey.menu, 'Done'),
                    (PadKey.back, 'Close'),
                  ], onKey: onPad),
                ],
              ),
            ),
          ),
        ),
      )),
    );
  }
}
