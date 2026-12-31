import 'dart:async';

import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../config.dart';
import '../css.dart';
import '../l10n/l10n.dart';
import '../notifications/center.dart';
import '../tokens.dart';
import 'look.dart';

/// How large things are, and whether they move.
typedef Access = ({double scale, double bigScale, bool still});

final access = ValueNotifier<Access>((scale: 1, bigScale: 1, still: false));

const _window = MethodChannel('tintcade/big_picture');

/// Puts the settings to use that count for the whole app. Called with them
/// whenever they are read or may have changed.
void followConfig(Config? config) {
  if (config == null) return;
  look.follow(config.appearance);
  notifications.muted = config.mutedNotices.toSet();
  final appearance = config.appearance;
  final next = (
    scale: appearance.scale / 100,
    bigScale: appearance.bigScale / 100,
    still: appearance.reduceMotion,
  );
  final text = appearance.textSize / 100;
  if (next == access.value && text == textScale && words.isFor(config.language)) {
    return;
  }
  // Not while widgets are built, which is when this is asked for.
  SchedulerBinding.instance
    ..addPostFrameCallback((_) {
      if (next.scale != access.value.scale) {
        unawaited(_resize(next.scale));
      }
      access.value = next;
      if (text != textScale) {
        textScale = text;
        css.refresh();
      }
      unawaited(_speak(config.language));
    })
    ..ensureVisualUpdate();
}

/// A window that grows with what is in it has as much room as before.
Future<void> _resize(double scale) async {
  try {
    await _window.invokeMethod<void>('scale', scale);
  } on MissingPluginException {
    // Tests have no runner.
  }
}

Future<void> _speak(String language) async {
  if (await words.use(language)) css.refresh();
}
