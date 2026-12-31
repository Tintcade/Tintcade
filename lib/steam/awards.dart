part of '../steam.dart';

// Voting in the Steam Awards, and asking to join a playtest.

typedef AwardVote = ({
  int id,
  String title,
  String about,
  List<int> games,

  /// What the user voted for, or 0.
  int picked,
});

typedef SteamAwards = ({int sale, DateTime ends, List<AwardVote> votes});

final _awardsSale = RegExp(r'unSaleAppID\\*"?:\s*(\d+)');

/// The awards that can be voted for now, or null outside of the voting.
Future<SteamAwards?> steamAwards({
  SteamServiceCall call = SteamService.call,
  Future<String> Function()? page,
  DateTime? now,
}) async {
  final time = now ?? DateTime.now();
  // Voting is only open during the winter sale.
  if (time.month != 12 && time.month != 1) return null;
  final year = time.month == 1 ? time.year - 1 : time.year;
  final html = await (page?.call() ??
      _httpGet('https://store.steampowered.com/steamawards/$year'));
  final sale = int.tryParse(_awardsSale.firstMatch(html)?[1] ?? '');
  if (sale == null) return null;
  final (all, mine) = await (
    call('StoreSales.GetVoteDefinitions', {1: 'english', 2: sale}),
    call('StoreSales.GetUserVotes', {1: sale}),
  ).wait;
  final picked = {
    for (final vote in mine.messages(1)) vote.number(1): vote.number(2),
  };
  final seconds = time.millisecondsSinceEpoch ~/ 1000;
  final open = [
    for (final vote in all.messages(1))
      if (vote.number(2) != 0 &&
          vote.number(3) <= seconds &&
          vote.number(4) > seconds)
        vote,
  ];
  if (open.isEmpty) return null;
  return (
    sale: sale,
    ends: DateTime.fromMillisecondsSinceEpoch(
      open.map((vote) => vote.number(4)).reduce(math.min) * 1000,
    ),
    votes: [
      for (final vote in open)
        (
          id: vote.number(1),
          title: vote.messages(9).firstOrNull?.text(1) ?? vote.text(8),
          about: vote.messages(9).firstOrNull?.text(4) ?? '',
          games: [
            for (final app in vote.messages(5))
              if (app.number(1) > 0) app.number(1),
          ],
          picked: picked[vote.number(1)] ?? 0,
        ),
    ],
  );
}

Future<void> voteForAward(
  int sale,
  int vote,
  int appid, {
  SteamServiceCall call = SteamService.call,
}) async {
  await call('StoreSales.SetVote', {1: vote, 2: appid, 3: sale});
}

/// Whether the user takes part in the playtest of [game], or asked to.
Future<bool> steamPlaytestAsked(
  int game,
  int playtest, {
  SteamServiceCall call = SteamService.call,
}) async {
  final answers = await Future.wait([
    for (final appid in [playtest, game])
      call('Playtest.GetUserStatus', {1: appid}),
  ]);
  return answers.any(
    (answer) => answer.messages(1).any((item) => item.number(2) != 0),
  );
}

/// Asks for a place in the [playtest] of [game]. Steam does not say which of
/// the two it wants to hear, and refuses the other.
Future<void> askForPlaytest(
  int game,
  int playtest, {
  SteamServiceCall call = SteamService.call,
}) async {
  try {
    await call('Playtest.RequestInvite', {1: playtest});
  } on SteamServiceError catch (error) {
    const tooOften = 84;
    if (error.result == tooOften) rethrow;
    await call('Playtest.RequestInvite', {1: game});
  }
}
