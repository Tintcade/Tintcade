import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'pad.dart';
import 'scale.dart';

class PadKeys extends StatelessWidget {
  const PadKeys({super.key, required this.onKey, required this.child});

  final bool Function(PadKey key) onKey;
  final Widget child;

  static bool press(BuildContext? focused, PadKey key) =>
      focused?.findAncestorWidgetOfExactType<PadKeys>()?.onKey(key) ?? false;

  static final _keyboard = {
    LogicalKeyboardKey.arrowUp: PadKey.up,
    LogicalKeyboardKey.arrowDown: PadKey.down,
    LogicalKeyboardKey.f7: PadKey.l2,
    LogicalKeyboardKey.f8: PadKey.r2,
  };

  @override
  Widget build(BuildContext context) => Focus(
        canRequestFocus: false,
        skipTraversal: true,
        includeSemantics: false,
        onKeyEvent: (_, event) {
          final key = _keyboard[event.logicalKey];
          return couchMode.value &&
                  key != null &&
                  event is! KeyUpEvent &&
                  onKey(key)
              ? KeyEventResult.handled
              : KeyEventResult.ignored;
        },
        child: child,
      );
}

bool steerPage(ScrollController controller, PadKey key) {
  if (!controller.hasClients) return false;
  final position = controller.position;
  final way = switch (key) {
    PadKey.up || PadKey.l2 => -1,
    PadKey.down || PadKey.r2 => 1,
    _ => 0,
  };
  final box = position.context.notificationContext?.findRenderObject();
  if (way == 0 || box is! RenderBox || !box.attached) return false;

  bool scroll(double part) {
    final to = (position.pixels + way * position.viewportDimension * part)
        .clamp(position.minScrollExtent, position.maxScrollExtent);
    if ((to - position.pixels).abs() < 1) return false;
    unawaited(position.animateTo(
      to,
      duration: const Duration(milliseconds: 180),
      curve: Curves.easeOut,
    ));
    return true;
  }

  if (key == PadKey.l2 || key == PadKey.r2) {
    scroll(.8);
    return true;
  }

  final view = box.localToGlobal(Offset.zero) & box.size;
  final now = FocusManager.instance.primaryFocus;
  final scope = now is FocusScopeNode ? now : now?.nearestScope;
  if (now == null || scope == null) return false;

  bool listed(FocusNode node) =>
      node.context != null &&
      identical(
        Scrollable.maybeOf(node.context!, axis: Axis.vertical)?.position,
        position,
      );
  final nodes = [
    for (final node in scope.traversalDescendants)
      if (node.context != null && node.traversalDescendants.isEmpty) node,
  ];
  final chosen = nodes.contains(now) ? now : null;
  final inside = chosen != null && listed(chosen);
  final seen = inside && chosen.rect.overlaps(view);

  if (chosen != null && !inside) {
    final above = chosen.rect.center.dy < view.top;
    final edge = above
        ? position.pixels <= position.minScrollExtent
        : position.pixels >= position.maxScrollExtent;
    if (edge) {
      if (above == (way < 0)) return false;
      final between = nodes.any((node) =>
          !listed(node) &&
          (above
              ? node.rect.top >= chosen.rect.bottom &&
                  node.rect.bottom <= view.top + 1
              : node.rect.bottom <= chosen.rect.top &&
                  node.rect.top >= view.bottom - 1));
      if (between) return false;
    }
  }

  final next = [
    for (final node in nodes)
      if (!identical(node, chosen) &&
          listed(node) &&
          node.rect.center.dy > view.top &&
          node.rect.center.dy < view.bottom &&
          (!seen ||
              (way > 0
                  ? node.rect.top >= chosen.rect.bottom - 1
                  : node.rect.bottom <= chosen.rect.top + 1)))
        node,
  ];
  if (next.isEmpty) return scroll(.4);
  double far(FocusNode node) =>
      (way > 0 ? node.rect.top : -node.rect.bottom) * 1000 +
      (seen ? (node.rect.center.dx - chosen.rect.center.dx).abs() : 0);
  final best = next.reduce((a, b) => far(b) < far(a) ? b : a);
  best.requestFocus();
  unawaited(Scrollable.ensureVisible(
    best.context!,
    alignmentPolicy: way > 0
        ? ScrollPositionAlignmentPolicy.keepVisibleAtEnd
        : ScrollPositionAlignmentPolicy.keepVisibleAtStart,
    duration: const Duration(milliseconds: 180),
    curve: Curves.easeOut,
  ));
  return true;
}
