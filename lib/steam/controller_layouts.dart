part of '../steam.dart';

class _LayoutNode {
  _LayoutNode(this.key, this.start);

  final String key;

  /// Of the value with its quotes, or of what is between the braces.
  final int start;
  int end = 0;

  /// Null for a block.
  String? value;
  final children = <_LayoutNode>[];

  _LayoutNode? child(String name) => children
      .where((node) => node.key.toLowerCase() == name)
      .firstOrNull;

  Iterable<_LayoutNode> all(String name) =>
      children.where((node) => node.key.toLowerCase() == name);

  String text(String name) => child(name)?.value ?? '';
}

/// Keys come several times in these files, and what is not understood has to
/// survive a change, so this remembers where everything is.
_LayoutNode _parseLayout(String text) {
  final root = _LayoutNode('', 0)..end = text.length;
  final open = [root];
  final token = RegExp(r'//[^\n]*|"((?:\\.|[^"\\])*)"|[{}]|[^\s{}"]+');
  String? key;
  for (final match in token.allMatches(text)) {
    final raw = match[0]!;
    if (raw.startsWith('//')) continue;
    if (raw == '{') {
      final block = _LayoutNode(key ?? '', match.end);
      open.last.children.add(block);
      open.add(block);
      key = null;
    } else if (raw == '}') {
      if (open.length > 1) open.removeLast().end = match.start;
      key = null;
    } else {
      final word = match[1] == null ? raw : _vdfText(match[1]!);
      if (key == null) {
        key = word;
      } else {
        open.last.children.add(
          _LayoutNode(key, match.start)
            ..end = match.end
            ..value = word,
        );
        key = null;
      }
    }
  }
  return root;
}

/// Something on a controller, and what it does in a layout.
class LayoutButton {
  const LayoutButton._(this.name, this.action, this._place);

  final String name;
  final String action;

  /// Where its bindings are, null when it cannot be changed here.
  final _LayoutNode? _place;

  bool get editable => _place != null;
}

/// What the controller does while a game is in one of its modes, such as
/// driving or in a menu.
typedef LayoutSet = ({String name, List<LayoutButton> buttons});

/// A controller layout as Steam saves it.
class ControllerLayout {
  ControllerLayout(this.source) {
    final found = _parseLayout(source).child('controller_mappings');
    if (found == null) throw const FormatException('Not a controller layout');
    _root = found;
  }

  final String source;
  late final _LayoutNode _root;

  /// Empty when only Steam knows the name.
  late final String title = _localized(_root.text('title'));
  late final String description = _localized(_root.text('description'));
  late final String type = _root.text('controller_type').toLowerCase();

  String _localized(String text) {
    if (!text.startsWith('#')) return text.trim();
    final english = _root.child('localization')?.child('english');
    return english?.text(text.substring(1).toLowerCase()).trim() ?? '';
  }

  late final List<LayoutSet> sets = [
    for (final preset in _root.all('preset'))
      (
        name: _setName(preset.text('name')),
        buttons: _buttons(preset),
      ),
  ];

  String _setName(String name) {
    final title = _localized(
      _root.child('actions')?.child(name.toLowerCase())?.text('title') ?? '',
    );
    return title.isEmpty ? name : title;
  }

  List<LayoutButton> _buttons(_LayoutNode preset) {
    final groups = {
      for (final group in _root.all('group')) group.text('id'): group,
    };
    final found = <int, List<LayoutButton>>{};
    for (final item in preset.child('group_source_bindings')?.children ??
        const <_LayoutNode>[]) {
      final words = (item.value ?? '').split(' ');
      final group = groups[item.key];
      // The others are only there while a button is held.
      if (group == null ||
          !words.contains('active') ||
          words.contains('modeshift')) {
        continue;
      }
      final order = _sources.indexOf(words.first);
      (found[order < 0 ? _sources.length : order] ??= [])
          .addAll(_groupButtons(words.first, group));
    }
    return [for (final source in found.keys.toList()..sort()) ...found[source]!];
  }

  Iterable<LayoutButton> _groupButtons(String source, _LayoutNode group) sync* {
    final mode = _modes[group.text('mode').toLowerCase()];
    if (mode != null) yield LayoutButton._(_sourceName(source), mode, null);
    for (final input
        in group.child('inputs')?.children ?? const <_LayoutNode>[]) {
      final name = _inputName(source, input.key.toLowerCase());
      for (final way
          in input.child('activators')?.children ?? const <_LayoutNode>[]) {
        final bindings = way.child('bindings');
        final how = _ways[way.key.toLowerCase()] ?? '';
        yield LayoutButton._(
          how.isEmpty ? name : '$name, $how',
          _actions([
            for (final binding in bindings?.children ?? const <_LayoutNode>[])
              ?binding.value,
          ]),
          bindings,
        );
      }
    }
    // As older layouts have it.
    for (final binding
        in group.child('bindings')?.children ?? const <_LayoutNode>[]) {
      if (binding.value case final value?) {
        yield LayoutButton._(
          _inputName(source, binding.key.toLowerCase()),
          _actions([value]),
          binding,
        );
      }
    }
  }

  /// The same layout with [button], one of its own, doing only [binding].
  ControllerLayout withBinding(LayoutButton button, String binding) {
    final place = button._place!;
    final text = '"${_vdfEscape(binding)}"';
    final changed = place.value != null ? text : '\n"binding"\t\t$text\n';
    return ControllerLayout(
      source.replaceRange(place.start, place.end, changed),
    );
  }

  static const _sources = [
    'button_diamond',
    'dpad',
    'left_trigger',
    'right_trigger',
    'joystick',
    'right_joystick',
    'switch',
    'left_trackpad',
    'right_trackpad',
    'center_trackpad',
    'gyro',
  ];

  static const _sourceNames = {
    'button_diamond': 'Buttons',
    'dpad': 'D-pad',
    'joystick': 'Left stick',
    'switch': 'Buttons',
    'center_trackpad': 'Touchpad',
  };

  static const _modes = {
    'joystick_move': 'Acts as a stick',
    'joystick_mouse': 'Moves the mouse',
    'joystick_camera': 'Moves the camera',
    'mouse_joystick': 'Acts as a stick, like a mouse',
    'absolute_mouse': 'Moves the mouse',
    'relative_mouse': 'Moves the mouse',
    'gyro_to_mouse': 'Moves the mouse',
    'gyro_to_joystick': 'Acts as a stick',
    'mouse_region': 'Moves the mouse in one area',
    'flickstick': 'Turns the camera',
    'trigger': null,
    'scrollwheel': 'Works like a wheel',
    'radial_menu': 'Opens a round menu',
    'touch_menu': 'Opens a menu',
  };

  static const _ways = {
    'long_press': 'held',
    'double_press': 'pressed twice',
    'start_press': 'when pressed',
    'release': 'when released',
    'soft_press': 'pressed lightly',
    'chord': 'with another button',
  };

  static String _sourceName(String source) =>
      _sourceNames[source] ?? _spoken(source.replaceAll('joystick', 'stick'));

  String _inputName(String source, String input) {
    if (type.startsWith('controller_ps')) {
      if (_playStation[input] case final name?) return name;
    }
    if (_inputs[input] case final name?) return name;
    final side = _sourceName(source);
    return switch (input) {
      'click' => source.endsWith('trigger') ? side : '$side click',
      'edge' => source.endsWith('trigger')
          ? '$side, lightly'
          : '$side, all the way',
      'touch' => '$side touch',
      'scroll_clockwise' => '$side, right',
      'scroll_counterclockwise' => '$side, left',
      _ when input.startsWith('dpad_') =>
        '$side ${_ways4[input.substring(5)] ?? _spoken(input.substring(5))}',
      _ when input.startsWith('button_') => _spoken(input.substring(7)),
      _ => '$side, ${_spoken(input).toLowerCase()}',
    };
  }

  static const _ways4 = {
    'north': 'up',
    'south': 'down',
    'east': 'right',
    'west': 'left',
  };

  static const _playStation = {
    'button_a': 'Cross',
    'button_b': 'Circle',
    'button_x': 'Square',
    'button_y': 'Triangle',
    'left_bumper': 'L1',
    'right_bumper': 'R1',
    'button_menu': 'Create or Share',
    'button_escape': 'Options',
  };

  static const _inputs = {
    'button_a': 'A',
    'button_b': 'B',
    'button_x': 'X',
    'button_y': 'Y',
    'left_bumper': 'Left bumper',
    'right_bumper': 'Right bumper',
    'button_menu': 'View or Select',
    'button_escape': 'Menu or Start',
    'button_back_left': 'Left back button',
    'button_back_right': 'Right back button',
    'button_back_left_upper': 'Upper left back button',
    'button_back_right_upper': 'Upper right back button',
    'button_capture': 'Capture',
  };
}

String _spoken(String name) {
  final words = name.replaceAll('_', ' ').trim().toLowerCase();
  return words.isEmpty ? words : words[0].toUpperCase() + words.substring(1);
}

const _gamepadButtons = {
  'a': 'A',
  'b': 'B',
  'x': 'X',
  'y': 'Y',
  'shoulder_left': 'Left bumper',
  'shoulder_right': 'Right bumper',
  'trigger_left': 'Left trigger',
  'trigger_right': 'Right trigger',
  'joystick_left': 'Left stick click',
  'joystick_right': 'Right stick click',
  'dpad_up': 'D-pad up',
  'dpad_down': 'D-pad down',
  'dpad_left': 'D-pad left',
  'dpad_right': 'D-pad right',
  'start': 'Start',
  'select': 'Select',
};

const _mouseButtons = {
  'LEFT': 'Left click',
  'RIGHT': 'Right click',
  'MIDDLE': 'Middle click',
  'BACK': 'Mouse back',
  'FORWARD': 'Mouse forward',
};

const _nothing = 'controller_action empty_binding';

String _actions(List<String> bindings) {
  final texts = [for (final binding in bindings) layoutAction(binding)];
  return texts.isEmpty ? 'Nothing' : texts.join(' and ');
}

/// What a binding does, in words: `key_press E, Use` is "Use (E key)".
String layoutAction(String binding) {
  final parts = binding.split(',');
  final words = parts.first.trim().split(RegExp(r'\s+'));
  final what = words.skip(1).join(' ');
  final text = switch (words.first.toLowerCase()) {
    'key_press' => what.length == 1 ? '$what key' : _spoken(what),
    'xinput_button' =>
      'Gamepad ${_gamepadButtons[what.toLowerCase()] ?? _spoken(what)}',
    'mouse_button' => _mouseButtons[what.toUpperCase()] ?? _spoken(what),
    'mouse_wheel' => _spoken(what),
    // The set comes before the name of the action.
    'game_action' => _spoken(words.last),
    'mode_shift' => 'Changes another control while held',
    'controller_action' when what.toLowerCase() == 'empty_binding' => 'Nothing',
    'controller_action' => _spoken(words.length > 1 ? words[1] : ''),
    _ => _spoken(parts.first),
  };
  final label = parts.length > 1 ? parts[1].trim() : '';
  return label.isEmpty || label.startsWith('#') ? text : '$label ($text)';
}

typedef LayoutBinding = ({String label, String binding});

/// What a button can be changed to here, by where it is on.
final layoutBindings = <String, List<LayoutBinding>>{
  'Gamepad': [
    for (final MapEntry(:key, :value) in _gamepadButtons.entries)
      (label: value, binding: 'xinput_button ${key.toUpperCase()}'),
  ],
  'Mouse': [
    for (final MapEntry(:key, :value) in _mouseButtons.entries)
      (label: value, binding: 'mouse_button $key'),
    (label: 'Scroll up', binding: 'mouse_wheel SCROLL_UP'),
    (label: 'Scroll down', binding: 'mouse_wheel SCROLL_DOWN'),
  ],
  'Keyboard': [
    for (final key in [
      ...'ABCDEFGHIJKLMNOPQRSTUVWXYZ1234567890'.split(''),
      for (var i = 1; i <= 12; i++) 'F$i',
      ...'SPACE RETURN ESCAPE TAB BACKSPACE LEFT_SHIFT LEFT_CONTROL LEFT_ALT '
              'RIGHT_SHIFT RIGHT_CONTROL RIGHT_ALT UP_ARROW DOWN_ARROW '
              'LEFT_ARROW RIGHT_ARROW INSERT DELETE HOME END PAGE_UP PAGE_DOWN'
          .split(' '),
    ])
      (label: _spoken(key), binding: 'key_press $key'),
  ],
  'Other': [(label: 'Nothing', binding: _nothing)],
};
