import 'package:flutter/widgets.dart';

/// Something the user went to: how to leave it again, and how to return.
class HistoryStep {
  const HistoryStep({
    required this.owner,
    required this.back,
    required this.forward,
    this.from,
    this.forgotten,
  });

  /// Who made the step.
  final Object owner;
  final VoidCallback back;
  final VoidCallback forward;

  /// Where it was made.
  final Object? from;

  /// Called once nothing leads there any more.
  final VoidCallback? forgotten;
}

/// The way through the app, for the back and forward buttons.
class AppHistory extends ChangeNotifier {
  static const _longest = 40;

  final _steps = <HistoryStep>[];
  int _at = 0;

  /// Whether the app around it has the buttons.
  bool hosted = false;

  /// Whether the last move was a way back.
  bool wentBack = false;

  /// Set while a step is undone or done again.
  bool moving = false;

  bool get canBack => _at > 0;
  bool get canForward => _at < _steps.length;
  HistoryStep? get last => canBack ? _steps[_at - 1] : null;

  void add(HistoryStep step) {
    wentBack = false;
    for (final gone in _steps.skip(_at)) {
      gone.forgotten?.call();
    }
    _steps
      ..length = _at
      ..add(step);
    if (_steps.length > _longest) _steps.removeAt(0);
    _at = _steps.length;
    notifyListeners();
  }

  void back() {
    if (!canBack) return;
    wentBack = true;
    _move(_steps[--_at].back);
  }

  void forward() {
    if (!canForward) return;
    wentBack = false;
    _move(_steps[_at++].forward);
  }

  void _move(VoidCallback move) {
    moving = true;
    move();
    notifyListeners();
    // The pages look at it when they are built.
    WidgetsBinding.instance.addPostFrameCallback((_) => moving = false);
  }

  /// Leaves out the steps of something that no longer exists.
  void leave(Object owner) {
    final before = _steps.length;
    for (var i = _steps.length - 1; i >= 0; i--) {
      if (!identical(_steps[i].owner, owner)) continue;
      _steps.removeAt(i);
      if (i < _at) _at--;
    }
    if (_steps.length != before) notifyListeners();
  }
}

final appHistory = AppHistory();
