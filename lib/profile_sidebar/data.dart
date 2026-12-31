import 'dart:io';

import '../config.dart';
import '../epic.dart';
import '../game_library.dart';
import '../steam.dart';

class ProfileSidebarData {
  const ProfileSidebarData({
    this.steam,
    this.epic,
    this.social,
    this.requests = const [],
    this.friends = const [],
  });

  final SteamAccount? steam;
  final EpicAccount? epic;
  final SteamLocalSocial? social;

  SteamAccount? get displaySteam {
    final account = steam;
    if (account != null) return account;
    final user = social?.user;
    if (user == null || user.id.isEmpty) return null;
    return SteamAccount(id: user.id, name: user.name, avatar: user.avatar);
  }

  String get displayName {
    final account = displaySteam;
    if (account != null && account.name.isNotEmpty) return account.name;
    final epicName = epic?.name;
    if (epicName != null && epicName.isNotEmpty) return epicName;
    return 'Player';
  }

  String get avatarUrl {
    final steamAvatar = steam?.avatar ?? '';
    if (steamAvatar.isNotEmpty) return steamAvatar;
    return social?.user.avatar ?? '';
  }

  bool get online => displaySteam != null || epic != null;

  final List<ProfilePerson> requests;

  /// Those who are online, players first.
  final List<ProfilePerson> friends;
}

typedef ProfilePerson = ({String id, String name, String avatar, String status});

Future<ProfileSidebarData> loadProfileSidebarData(Config config) async {
  SteamAccount? steam;
  EpicAccount? epic;
  SteamLocalSocial? social;
  try {
    steam = await steamAccount();
  } catch (_) {}
  try {
    epic = await epicAccount();
  } catch (_) {}
  try {
    final String? root;
    if (config.startup.steamSource == steamSourceExisting) {
      root = findExistingSteamRoot();
    } else {
      final home = steamClient.home.path;
      root = File('$home/steam.sh').existsSync() ? home : null;
    }
    if (root != null && Directory(root).existsSync()) {
      social = await steamLocalSocialIn(root);
    }
  } catch (_) {}
  return ProfileSidebarData(steam: steam, epic: epic, social: social);
}

/// Adds what the running Steam knows, which takes a moment longer.
Future<ProfileSidebarData> withSteamPeople(
  ProfileSidebarData data,
  Config config,
) async {
  final people =
      config.stores.contains('Steam') ? await steamPeople() : null;
  if (people == null) return data;
  final games = await steamAppNames({
    for (final friend in people.friends) ?friend.app,
  });
  final online = people.friends
      .where((friend) => friend.playing || friend.status != 'Offline')
      .toList();
  final shown = [
    ...online.where((friend) => friend.playing),
    ...online.where((friend) => !friend.playing),
  ].take(6);
  final avatars = {
    for (final person in people.requests.followedBy(shown))
      if (data.social?.find(person.id)?.avatar case final url?
          when url.isNotEmpty)
        person.id: url,
  };
  avatars.addAll(await steamAvatars([
    for (final person in people.requests.followedBy(shown))
      if (!avatars.containsKey(person.id)) person.id,
  ]));
  ProfilePerson row(SteamPerson person, String status) => (
        id: person.id,
        name: person.nickname.isEmpty ? person.name : person.nickname,
        avatar: avatars[person.id] ?? '',
        status: status,
      );
  return ProfileSidebarData(
    steam: data.steam,
    epic: data.epic,
    social: data.social,
    requests: [
      for (final person in people.requests)
        row(person, 'Wants to be your friend'),
    ],
    friends: [
      for (final person in shown) row(person, steamPersonStatus(person, games)),
    ],
  );
}

int playtimeMinutes(String? text) {
  if (text == null || text.isEmpty) return 0;
  final hours = RegExp(r'(\d+)\s*h').firstMatch(text);
  final minutes = RegExp(r'(\d+)\s*m').firstMatch(text);
  return (int.tryParse(hours?.group(1) ?? '') ?? 0) * 60 +
      (int.tryParse(minutes?.group(1) ?? '') ?? 0);
}

String playedLabel(List<Game> games) {
  var total = 0;
  for (final game in games) {
    total += playtimeMinutes(game.playtime);
  }
  if (total <= 0) return '0 h';
  if (total < 60) return '$total m';
  return '${total ~/ 60} h';
}

int unlockedAchievementCount(List<Game> games) {
  var total = 0;
  for (final game in games) {
    var best = 0;
    var found = false;
    for (final set in game.achievementSets.values) {
      final unlocked = set.unlockedCount;
      if (unlocked == null) continue;
      found = true;
      if (unlocked > best) best = unlocked;
    }
    if (!found) {
      final counts = game.achievements;
      if (counts != null && counts.isNotEmpty) {
        best = counts.first;
      }
    }
    total += best;
  }
  return total;
}
