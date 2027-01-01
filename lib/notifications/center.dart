import 'package:material_ui/material_ui.dart';

import '../updates/app_log.dart';

typedef NoticeTarget = ({String page, String id});

class AppNotification {
  const AppNotification({
    required this.id,
    required this.title,
    required this.body,
    required this.icon,
    required this.at,
    this.target,
  });

  final int id;
  final String title;
  final String body;
  final String icon;
  final DateTime at;
  final NoticeTarget? target;
}

/// The kind of a notification, by its picture. The others always show.
const _kinds = {
  'sports_esports': 'games',
  'play_arrow': 'games',
  'extension': 'games',
  'download': 'downloads',
  'person_add': 'friends',
  'group': 'friends',
  'chat': 'chat',
  'forum': 'chat',
  'favorite': 'offers',
  'sell': 'offers',
  'swap_horiz': 'trades',
  'redeem': 'trades',
  'inventory_2': 'trades',
};

class NotificationCenter extends ChangeNotifier {
  NotificationCenter({this.maxItems = 40});

  final int maxItems;
  bool enabled = true;

  /// The kinds that are not shown, out of `noticeKinds`.
  Set<String> muted = const {};
  final List<AppNotification> _items = [];
  int _nextId = 1;
  int _unread = 0;
  ({String message, double? progress})? _pinned;
  AppNotification? showing;

  ({String message, double? progress})? get pinned => _pinned;

  void pinProgress(String? message, [double? progress]) {
    final next = message == null ? null : (message: message, progress: progress);
    if (next == _pinned) return;
    _pinned = next;
    notifyListeners();
  }

  List<AppNotification> get items => List.unmodifiable(_items);
  int get unread => _unread;
  int get latestId => _nextId - 1;

  void notify({
    required String title,
    String body = '',
    String icon = 'notifications',
    String? kind,
    NoticeTarget? target,
  }) {
    if (icon == 'error') appLog.add('$title: $body');
    if (!enabled || muted.contains(kind ?? _kinds[icon])) return;
    final item = AppNotification(
      id: _nextId++,
      title: title,
      body: body,
      icon: icon,
      at: DateTime.now(),
      target: target,
    );
    _items.insert(0, item);
    if (_items.length > maxItems) {
      _items.removeRange(maxItems, _items.length);
    }
    _unread += 1;
    notifyListeners();
  }

  void markAllRead() {
    if (_unread == 0) return;
    _unread = 0;
    notifyListeners();
  }

  void remove(int id) {
    final at = _items.indexWhere((item) => item.id == id);
    if (at < 0) return;
    _items.removeAt(at);
    if (at < _unread) _unread--;
    notifyListeners();
  }

  void clear() {
    if (_items.isEmpty && _unread == 0) return;
    _items.clear();
    _unread = 0;
    notifyListeners();
  }
}

final notifications = NotificationCenter();

String notificationAge(DateTime at, DateTime now) {
  final diff = now.difference(at);
  if (diff.inSeconds < 45) return 'Just now';
  if (diff.inMinutes < 60) return '${diff.inMinutes} min ago';
  if (diff.inHours < 24) return '${diff.inHours} h ago';
  return '${diff.inDays} d ago';
}
