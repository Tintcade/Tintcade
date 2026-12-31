part of '../steam.dart';

// The Steam family the user is in, and what adults decide for its children.

const _child = 2;

typedef FamilyMember = ({String id, bool child, int secondsPlayed});

/// A child asks for a game, for time or for a feature.
typedef FamilyRequest = ({
  FamilyAsk ask,
  String id,
  String from,
  DateTime at,
  List<int> packages,
  int features,
});

enum FamilyAsk { game, playtime, feature }

class SteamFamily {
  const SteamFamily({
    required this.id,
    required this.name,
    required this.adult,
    required this.members,
    required this.freeSpots,
    this.requests = const [],
  });

  final String id;
  final String name;

  /// Whether the user decides for the children.
  final bool adult;
  final List<FamilyMember> members;
  final int freeSpots;
  final List<FamilyRequest> requests;
}

/// Null when the user is in none.
Future<SteamFamily?> steamFamily(
  String user, {
  SteamServiceCall call = SteamService.call,
}) async {
  final answer = await call('FamilyGroups.GetFamilyGroupForUser', {
    1: int.parse(user),
    2: true,
  });
  final id = answer.number(1);
  final group = answer.messages(8).firstOrNull;
  if (id == 0 || group == null) return null;
  final adult = answer.number(6) != _child;

  // The family is worth showing without these.
  Future<ProtoFields> extra(String method, Map<int, Object> fields) async {
    try {
      return await call(method, fields);
    } on SteamServiceError {
      return const {};
    }
  }

  final (played, games, wishes) = await (
    extra('FamilyGroups.GetPlaytimeSummary', {1: SteamId('$id')}),
    adult
        ? extra('FamilyGroups.GetPurchaseRequests', {1: id})
        : Future.value(const <int, List<Object>>{}),
    adult
        ? extra('Parental.GetRequests', {2: SteamId('$id')})
        : Future.value(const <int, List<Object>>{}),
  ).wait;
  final seconds = <int, int>{};
  for (final entry in played.messages(1)) {
    seconds[entry.number(1)] =
        (seconds[entry.number(1)] ?? 0) + entry.number(5);
  }
  DateTime time(int value) => DateTime.fromMillisecondsSinceEpoch(value * 1000);
  return SteamFamily(
    id: '$id',
    name: group.text(1),
    adult: adult,
    freeSpots: group.number(4),
    members: [
      for (final member in group.messages(2))
        (
          id: '${member.number(1)}',
          child: member.number(2) == _child,
          secondsPlayed: seconds[member.number(1)] ?? 0,
        ),
    ],
    requests: [
      for (final request in games.messages(1))
        if (request.number(4) == 0 && request.number(7) == 0)
          (
            ask: FamilyAsk.game,
            id: '${request.number(8)}',
            from: '${request.number(1)}',
            at: time(request.number(3)),
            packages: request.numbers(9).toList(),
            features: 0,
          ),
      for (final request in wishes.messages(2))
        if (request.number(9) == 0)
          (
            ask: FamilyAsk.playtime,
            id: '${request.number(1)}',
            from: '${request.number(3)}',
            at: time(request.number(6)),
            packages: const [],
            features: 0,
          ),
      for (final request in wishes.messages(1))
        if (request.number(8) == 0)
          (
            ask: FamilyAsk.feature,
            id: '${request.number(1)}',
            from: '${request.number(3)}',
            at: time(request.number(5)),
            packages: const [],
            features: request.number(4),
          ),
    ],
  );
}

/// Every half hour of a day.
const _allDay = 0xffffffffffff;

/// Answers what a child asked for. More time is an hour until midnight; a game
/// can only be turned down here, since saying yes means paying for it.
Future<void> answerFamilyRequest(
  SteamFamily family,
  FamilyRequest request,
  bool yes, {
  SteamServiceCall call = SteamService.call,
  DateTime? now,
}) async {
  switch (request.ask) {
    case FamilyAsk.game:
      if (yes) throw ArgumentError.value(yes);
      const decline = 1;
      await call('FamilyGroups.RespondToRequestedPurchase', {
        1: int.parse(family.id),
        3: decline,
        4: int.parse(request.id),
      });
    case FamilyAsk.playtime:
      final today = now ?? DateTime.now();
      final midnight = DateTime(today.year, today.month, today.day + 1);
      final limit = await steamChildLimit(request.from, call: call);
      await call('Parental.ApprovePlaytime', {
        1: yes,
        2: SteamId(request.id),
        if (yes)
          3: {
            1: {1: _allDay, 2: math.min((limit ?? 0) + 60, 24 * 60)},
            2: midnight.millisecondsSinceEpoch ~/ 1000,
          },
        10: SteamId(request.from),
      });
    case FamilyAsk.feature:
      await call('Parental.ApproveFeatureAccess', {
        1: yes,
        2: SteamId(request.id),
        3: request.features,
        10: SteamId(request.from),
      });
  }
}

Future<Uint8List> _childSettings(String child, SteamServiceCall call) async {
  final answer = await call('Parental.GetParentalSettings', {
    10: SteamId(child),
  });
  final settings = answer[1]?.last;
  if (settings is! Uint8List) {
    throw PlatformExceptionText('Steam did not send the settings of the child.');
  }
  return settings;
}

const _playtimeField = 15;

/// The minutes [child] may play a day, or null when there is no limit.
Future<int?> steamChildLimit(
  String child, {
  SteamServiceCall call = SteamService.call,
}) async {
  final settings = protoDecode(await _childSettings(child, call));
  final rules = settings.messages(_playtimeField).firstOrNull;
  if (rules == null || rules.number(2) == 0) return null;
  final day = DateTime.now().weekday % 7;
  final days = rules.messages(_playtimeField).toList();
  return days.length == 7 ? days[day].number(2) : null;
}

/// Lets [child] play [minutes] on every day, or as long as they want when it is
/// null. The hours they may play at and everything else stay as they are.
Future<void> setSteamChildLimit(
  String child,
  int? minutes, {
  SteamServiceCall call = SteamService.call,
}) async {
  final settings = await _childSettings(child, call);
  final rules = protoDecode(settings).messages(_playtimeField).firstOrNull;
  final days = rules?.messages(_playtimeField).toList() ?? const [];
  await call('Parental.SetParentalSettings', {
    2: Uint8List.fromList([
      ...protoWithout(settings, _playtimeField),
      ...protoEncode({
        _playtimeField: {
          2: minutes != null,
          _playtimeField: [
            for (var day = 0; day < 7; day++)
              <int, Object>{
                1: days.length == 7 ? days[day].number(1) : _allDay,
                2: minutes ??
                    (days.length == 7 ? days[day].number(2) : 24 * 60),
              },
          ],
        },
      }),
    ]),
    10: SteamId(child),
  });
}
