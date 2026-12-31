import 'package:flutter/foundation.dart';

/// What still needs Tintcade while its window is closed: a game being played
/// or a download.
final backgroundWork = BackgroundWork();

/// Tintcade goes on without its window.
final windowClosed = ValueNotifier(false);

/// What plays a sound of its own, so that the music makes room for it.
final otherSound = BackgroundWork();

class BackgroundWork extends ChangeNotifier {
  final _active = <Object>{};

  bool get busy => _active.isNotEmpty;

  void set(Object work, bool active) {
    if (active ? _active.add(work) : _active.remove(work)) notifyListeners();
  }
}
