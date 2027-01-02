import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../background.dart';
import '../game_action.dart';
import '../l10n/l10n.dart' show words;
import '../steam_deck.dart' show ownSession;

const _channel = MethodChannel('tintcade/couch_mode');

Future<void> _tell(String what, Object on) async {
  try {
    await _channel.invokeMethod<void>(what, on);
  } on MissingPluginException {
    // Tests have no runner.
  }
}

Future<void> setFullscreen(bool on) => _tell('fullscreen', on);

final sessionFront = ValueNotifier(true);

Future<void> showGame() => _tell('front', false);

Future<void> showTintcade() => _tell('front', true);

Future<void> toggleQuickSettings() => _tell('quick-settings', words.overlay);

Future<void> keepAwake(bool on) => _tell('keepAwake', on);

Future<void> restScreen(bool on) => _tell('restScreen', on);

Future<void> setScreen(String name) => _tell('screen', name);

Future<void> rumble({
  required double strong,
  required double weak,
  required int milliseconds,
}) =>
    _tell('rumble', [strong, weak, milliseconds]);

Future<List<({String name, String model})>> screenNames() async {
  try {
    final screens = await _channel.invokeListMethod<Map>('screens');
    return [
      for (final screen in screens ?? const <Map>[])
        if (screen['name'] case final String name when name.isNotEmpty)
          (name: name, model: screen['model'] as String? ?? ''),
    ];
  } on MissingPluginException {
    return [];
  }
}

enum PadKind { keyboard, xbox, playstation, nintendo }

/// What can be pressed on a controller, by its place. [accept] and [back] are
/// where the maker of the controller wants them.
enum PadKey {
  up,
  down,
  left,
  right,
  accept,
  back,
  west,
  north,
  l1,
  r1,
  l2,
  r2,
  menu,
  view,
  leftPad,
  rightPad,
}

typedef ThumbReading = ({bool touched, bool pressed, double x, double y});

/// Everything a controller says at one moment. [axes] and [buttons] have the
/// numbers of Linux; sticks and triggers go from -1 to 1.
typedef PadReading = ({
  String id,
  String name,
  PadKind kind,
  int vendor,
  int product,
  Map<int, double> axes,
  Set<int> buttons,
});

/// The controllers. They are only read while someone listens with [listen],
/// Tintcade has the focus and no game runs.
class Pads extends ChangeNotifier {
  /// What was used last.
  PadKind get kind => _kind;
  PadKind _kind = PadKind.keyboard;

  /// The name of the controller that was used last.
  String get name => _name;
  String _name = '';

  final _keys = <void Function(PadKey key)>[];
  void Function(PadKey key)? get _onKey => _keys.lastOrNull;
  void Function(PadReading reading)? _onReading;
  void Function(List<ThumbReading> thumbs)? _onThumbs;
  bool _touching = false;
  bool vibrates = true;
  VoidCallback? onSteamButton;
  VoidCallback? onQuickButton;
  AppLifecycleListener? _lifecycle;
  bool _reading = false;
  bool _listening = false;

  void listen(void Function(PadKey key) onKey) {
    _keys
      ..remove(onKey)
      ..add(onKey);
    _channel.setMethodCallHandler(_call);
    _lifecycle ??= AppLifecycleListener(onStateChange: (_) => _look());
    if (!_listening) {
      _listening = true;
      gameSessions.addListener(_look);
      windowClosed.addListener(_look);
    }
    _look();
  }

  /// Tells everything the controllers say, until it is called with null. They
  /// steer nothing meanwhile.
  void watch(void Function(PadReading reading)? onReading) {
    final before = _onReading != null;
    _onReading = onReading;
    if (onReading != null && !before) {
      _channel.setMethodCallHandler(_call);
      _lifecycle ??= AppLifecycleListener(onStateChange: (_) => _look());
      gameSessions.addListener(_look);
      windowClosed.addListener(_look);
    } else if (onReading == null && before) {
      gameSessions.removeListener(_look);
      windowClosed.removeListener(_look);
      if (_onKey == null) {
        _lifecycle?.dispose();
        _lifecycle = null;
      }
    }
    _look();
    if (_reading) unawaited(_tell('watch-pads', onReading != null));
  }

  void feel(void Function(List<ThumbReading> thumbs)? onThumbs) {
    _onThumbs = onThumbs;
    if (onThumbs == null && _touching) {
      _touching = false;
      FocusManager.instance.highlightStrategy =
          FocusHighlightStrategy.alwaysTraditional;
    }
    unawaited(_tell('trackpads', onThumbs != null));
  }

  void tick(int side, {bool strong = false}) {
    if (vibrates) unawaited(_tell('tick', [side, strong]));
  }

  /// [onKey] is the one that was given, so that nobody stops another one.
  void ignore(void Function(PadKey key) onKey) {
    if (!_keys.remove(onKey) || _keys.isNotEmpty) return;
    FocusManager.instance.highlightStrategy = FocusHighlightStrategy.automatic;
    _listening = false;
    if (_onReading == null) {
      _lifecycle?.dispose();
      _lifecycle = null;
    }
    gameSessions.removeListener(_look);
    windowClosed.removeListener(_look);
    _look();
  }

  void _look() {
    final state = WidgetsBinding.instance.lifecycleState;
    final read = (_onKey != null || _onReading != null) &&
        (ownSession ? sessionFront.value : !anyGameActive) &&
        !windowClosed.value &&
        (state == null || state == AppLifecycleState.resumed);
    if (read == _reading) return;
    _reading = read;
    unawaited(_tell('pads', read));
    if (_onReading != null) unawaited(_tell('watch-pads', read));
  }

  Future<void> _call(MethodCall call) async {
    if (call.method == 'front') {
      sessionFront.value = call.arguments == true;
      return _look();
    }
    if (call.method == 'steam-button') return onSteamButton?.call();
    if (call.method == 'quick-button') return onQuickButton?.call();
    if (!_reading) return;
    if (call.method == 'pad-state') {
      return _onReading?.call(_readingOf(call.arguments as Map));
    }
    if (call.method == 'trackpads') {
      return _feel(call.arguments as List<Object?>);
    }
    if (call.method != 'pad') return;
    final about = call.arguments as Map<Object?, Object?>;
    _use(
      PadKind.values.asNameMap()[about['kind']] ?? PadKind.xbox,
      '${about['name'] ?? ''}',
    );
    // "connected" is no key.
    if (PadKey.values.asNameMap()[about['key']] case final key?
        when _onReading == null) {
      if (!_touching ||
          !const [PadKey.leftPad, PadKey.rightPad, PadKey.l2, PadKey.r2]
              .contains(key)) {
        FocusManager.instance.highlightStrategy =
            FocusHighlightStrategy.alwaysTraditional;
      }
      _onKey?.call(key);
    }
  }

  void _feel(List<Object?> about) {
    final onThumbs = _onThumbs;
    if (onThumbs == null) return;
    final thumbs = [
      for (final one in about.cast<List<Object?>>())
        (
          touched: one[0]! as bool,
          pressed: one[1]! as bool,
          x: (one[2]! as num).toDouble(),
          y: (one[3]! as num).toDouble(),
        ),
    ];
    _touching = thumbs.any((thumb) => thumb.touched);
    if (_touching) {
      FocusManager.instance.highlightStrategy =
          FocusHighlightStrategy.alwaysTouch;
    }
    onThumbs(thumbs);
  }

  static PadReading _readingOf(Map<Object?, Object?> about) => (
        id: '${about['id']}',
        name: '${about['name']}',
        kind: PadKind.values.asNameMap()[about['kind']] ?? PadKind.xbox,
        vendor: about['vendor'] as int? ?? 0,
        product: about['product'] as int? ?? 0,
        axes: {
          for (final MapEntry(:key, :value)
              in (about['axes'] as Map<Object?, Object?>).entries)
            key! as int: (value! as num).toDouble(),
        },
        buttons: {
          for (final button in about['buttons'] as List<Object?>) button! as int,
        },
      );

  void _use(PadKind kind, String name) {
    if (kind == _kind && name == _name) return;
    _kind = kind;
    _name = name;
    notifyListeners();
  }

  /// A key of the keyboard was pressed.
  void typed() => _use(PadKind.keyboard, _name);
}

final pads = Pads();

const _directions = {
  PadKey.up: TraversalDirection.up,
  PadKey.down: TraversalDirection.down,
  PadKey.left: TraversalDirection.left,
  PadKey.right: TraversalDirection.right,
};

/// Does what the same key of the keyboard would do where the focus is. False
/// when it has no such key.
bool steer(PadKey key) {
  final focus = FocusManager.instance.primaryFocus;
  final context = focus?.context;
  if (focus == null || context == null) return false;
  if ((_directions.containsKey(key) || key == PadKey.accept) &&
      focus is! FocusScopeNode &&
      focus.traversalDescendants.isNotEmpty &&
      Actions.maybeFind<ActivateIntent>(context) == null) {
    focus.nextFocus();
    return true;
  }
  if (_directions[key] case final direction?) {
    Actions.maybeInvoke(
      context,
      DirectionalFocusIntent(direction, ignoreTextFields: false),
    );
    return true;
  }
  if (key != PadKey.accept) return false;
  // Nothing is chosen yet, as in a dialog that just opened.
  if (focus is FocusScopeNode) {
    focus.nextFocus();
  } else {
    Actions.maybeInvoke(context, const ActivateIntent());
  }
  return true;
}
