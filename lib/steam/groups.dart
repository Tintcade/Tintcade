part of '../steam.dart';

/// One of a group's conversations.
typedef SteamRoom = ({String group, String id, String name, int last, bool unread});

typedef SteamGroup = ({
  String id,
  String name,
  int members,
  List<SteamRoom> rooms,
});

/// A message in a group and who wrote it.
typedef SteamGroupLine = ({String from, SteamChatLine line});

/// Group chats of the user, through the running Steam.
class SteamGroups {
  const SteamGroups([this._call = SteamService.call]);

  final SteamServiceCall _call;

  /// What a room is called where friends go by their Steam id.
  static String key(SteamRoom room) => 'room:${room.group}:${room.id}';
  static bool isRoom(String key) => key.startsWith('room:');

  static (int, int) _ids(String key) {
    final parts = key.split(':');
    return (int.parse(parts[1]), int.parse(parts[2]));
  }

  /// [clans] are the names of Steam groups, whose chats have none of their own.
  Future<List<SteamGroup>> list(Map<String, String> clans) async {
    final reply = await _call('ChatRoom.GetMyChatRoomGroups', const {});
    final groups = <SteamGroup>[];
    for (final pair in reply.messages(1)) {
      final own = pair.messages(1).firstOrNull;
      final about = pair.messages(2).firstOrNull;
      if (about == null || about.number(1) == 0) continue;
      final read = {
        for (final room in own?.messages(3) ?? const <ProtoFields>[])
          room.number(1): room.number(3),
      };
      final id = '${about.number(1)}';
      final clan = about.number(7);
      final name = _nonEmpty(about.text(2)) ??
          clans['$clan'] ??
          'Group chat';
      groups.add((
        id: id,
        name: name,
        members: about.number(3),
        rooms: [
          for (final room in about.messages(6).toList()
            ..sort((a, b) => a.number(6).compareTo(b.number(6))))
            (
              group: id,
              id: '${room.number(1)}',
              name: _nonEmpty(room.text(2)) ?? name,
              last: room.number(5),
              unread: room.number(5) > (read[room.number(1)] ?? 0),
            ),
        ],
      ));
    }
    return groups
      ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
  }

  /// Oldest first. Joining, leaving and the like are left out.
  Future<List<SteamGroupLine>> history(String key, String user) async {
    final (group, room) = _ids(key);
    final reply = await _call(
      'ChatRoom.GetMessageHistory',
      {1: group, 2: room, 7: 50},
    );
    final messages = reply.messages(1).toList()
      ..sort((a, b) {
        final time = a.number(2).compareTo(b.number(2));
        return time != 0 ? time : a.number(4).compareTo(b.number(4));
      });
    return [
      for (final message in messages)
        if (message.number(6) == 0 && message.text(3).isNotEmpty)
          if ('${_steamId64Base + message.number(1)}' case final from)
            (
              from: from,
              line: (
                text: message.text(3),
                mine: from == user,
                time: message.number(2),
              ),
            ),
    ];
  }

  Future<void> send(String key, String text) async {
    final (group, room) = _ids(key);
    await _call('ChatRoom.SendChatMessage', {
      1: group,
      2: room,
      3: _escapedChat(text),
      4: 1,
    });
  }

  Future<void> read(String key, int time) async {
    final (group, room) = _ids(key);
    await _call('ChatRoom.AckChatMessage', {1: group, 2: room, 3: time});
  }

  Future<void> leave(String group) async {
    await _call('ChatRoom.LeaveChatRoomGroup', {1: int.parse(group)});
  }

  /// Makes a group chat and invites [friends]. Returns the key of its first
  /// room.
  Future<String> create(String name, Iterable<String> friends) async {
    final reply = await _call('ChatRoom.CreateChatRoomGroup', {
      3: name,
      4: [for (final friend in friends) SteamId(friend)],
    });
    final state = reply.messages(2).firstOrNull;
    return 'room:${reply.number(1)}:${state?.number(4) ?? 0}';
  }

  Future<void> rename(String group, String name) async {
    await _call('ChatRoom.RenameChatRoomGroup', {1: int.parse(group), 2: name});
  }

  Future<void> invite(String group, String friend) async {
    await _call('ChatRoom.InviteFriendToChatRoomGroup', {
      1: int.parse(group),
      2: SteamId(friend),
      4: true,
    });
  }

  /// Everyone who is in the group.
  Future<Set<String>> members(String group) async => {
        for (final state in (await _call(
          'ChatRoom.GetChatRoomGroupState',
          {1: int.parse(group)},
        ))
            .messages(1))
          for (final member in state.messages(2))
            '${_steamId64Base + member.number(1)}',
      };

  Future<void> addRoom(String group, String name) async {
    await _call('ChatRoom.CreateChatRoom', {1: int.parse(group), 2: name});
  }

  Future<void> renameRoom(SteamRoom room, String name) async {
    await _call('ChatRoom.RenameChatRoom', {
      1: int.parse(room.group),
      2: int.parse(room.id),
      3: name,
    });
  }

  Future<void> deleteRoom(SteamRoom room) async {
    await _call('ChatRoom.DeleteChatRoom', {
      1: int.parse(room.group),
      2: int.parse(room.id),
    });
  }
}
