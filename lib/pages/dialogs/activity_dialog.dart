import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../art_cache.dart';
import '../../css.dart';
import '../../friends.dart';
import '../../notifications.dart' show notificationAge;
import '../../profile_sidebar/parts.dart' show ProfileAvatar;
import '../../steam.dart';
import '../../tokens.dart';
import '../../widgets.dart';
import '../reader.dart';
import 'sheet_dialog.dart';
import 'steam_loader.dart';

/// What friends played, bought and unlocked lately.
class ActivityDialog extends StatelessWidget {
  const ActivityDialog({
    super.key,
    required this.model,
    this.load = steamFriendActivity,
    this.names = steamAppNames,
  });

  final FriendsModel model;
  final Future<List<FriendEvent>> Function({DateTime? before}) load;
  final Future<Map<int, String>> Function(Iterable<int> appids) names;

  @override
  Widget build(BuildContext context) => SheetDialog(
        title: 'Friend activity',
        children: [
          Expanded(
            child: ActivityList(model: model, load: load, names: names),
          ),
        ],
      );
}

class ActivityList extends StatefulWidget {
  const ActivityList({
    super.key,
    required this.model,
    this.load = steamFriendActivity,
    this.names = steamAppNames,
  });

  final FriendsModel model;
  final Future<List<FriendEvent>> Function({DateTime? before}) load;
  final Future<Map<int, String>> Function(Iterable<int> appids) names;

  @override
  State<ActivityList> createState() => _ActivityListState();
}

class _ActivityListState extends State<ActivityList> {
  final _events = <FriendEvent>[];
  final _names = <int, String>{};
  bool _more = true;
  bool _busy = false;

  Future<bool> _load() async {
    final next = await widget.load(before: _events.lastOrNull?.at);
    _names.addAll(await widget.names({
      for (final event in next)
        if (!_names.containsKey(event.appid)) event.appid,
    }));
    await widget.model.meet(next.map((event) => event.friend));
    _more = next.isNotEmpty;
    _events.addAll(next);
    return true;
  }

  Future<void> _older() async {
    if (_busy) return;
    setState(() => _busy = true);
    await steamChange('Steam', _load);
    if (mounted) setState(() => _busy = false);
  }

  Widget _event(BuildContext context, FriendEvent event) {
    final game = _names[event.appid] ?? 'a game';
    final appid = event.appid;
    return CssBox(
      'activity-event',
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Pressable(
            onTap: () => unawaited(openSteamProfile(context, event.friend)),
            focusRadius: S.full,
            semanticLabel: widget.model.nameOf(event.friend),
            builder: (context, state) => ProfileAvatar(
              url: widget.model.avatar(event.friend),
              size: 40,
              iconSize: 22,
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 6,
              children: [
                CssText(
                  '${widget.model.nameOf(event.friend)} ${event.what.words} '
                  '$game',
                  style: gs(15, lineHeight: 1.45, color: C.onSurface),
                ),
                if (event.achievements.isNotEmpty)
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      for (final item in event.achievements.take(10))
                        CssTip(
                          message: item.name,
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(S.xs),
                            child: SizedBox.square(
                              dimension: 36,
                              child: ArtImage(url: item.icon),
                            ),
                          ),
                        ),
                    ],
                  ),
                CssText(
                  notificationAge(event.at, DateTime.now()),
                  style: gs(12, lineHeight: 1.4, color: C.onSurfaceVariant),
                ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          Pressable(
            onTap: () => unawaited(openInside(
                context, 'https://store.steampowered.com/app/$appid/')),
            focusRadius: S.s,
            semanticLabel: game,
            builder: (context, state) => ClipRRect(
              borderRadius: BorderRadius.circular(S.s),
              child: SizedBox(
                width: 107,
                height: 50,
                child: ArtImage(url: wideUrl(appid)),
              ),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) => SteamLoader(
        load: _load,
        loading: SingleChildScrollView(child: Skeleton.rows(6)),
        builder: (context, _, _) => _events.isEmpty
            ? const Center(
                child: SteamHint('Your friends were quiet lately.'),
              )
            : ListView.builder(
                itemCount: _events.length + (_more ? 1 : 0),
                itemBuilder: (context, index) => index < _events.length
                    ? _event(context, _events[index])
                    : Center(
                        child: CssButton(
                          label: 'Show older',
                          kind: CssButtonKind.text,
                          enabled: !_busy,
                          onTap: () => unawaited(_older()),
                        ),
                      ),
              ),
      );
}
