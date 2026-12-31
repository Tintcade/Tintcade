import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../css.dart';
import '../../friends.dart';
import '../../profile_sidebar/parts.dart' show ProfileIconButton;
import '../../steam.dart';
import '../../tokens.dart';
import '../../widgets.dart';
import 'picker_dialog.dart';

/// Asks what something is called. Null when it stays as it is.
Future<String?> askName(
  BuildContext context, {
  required String title,
  String name = '',
  String hint = 'Name',
  String action = 'Save',
  bool empty = false,
}) async {
  final given = await showDialog<String>(
    context: context,
    builder: (context) => _NameDialog(title, name, hint, action, empty),
  );
  return given == name ? null : given;
}

class _NameDialog extends StatefulWidget {
  const _NameDialog(this.title, this.name, this.hint, this.action, this.empty);

  final String title;
  final String name;
  final String hint;
  final String action;
  final bool empty;

  @override
  State<_NameDialog> createState() => _NameDialogState();
}

class _NameDialogState extends State<_NameDialog> {
  late final _text = TextEditingController(text: widget.name);

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _done() {
    final text = _text.text.trim();
    if (text.isNotEmpty || widget.empty) Navigator.pop(context, text);
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: CssText(widget.title),
        content: TextField(
          controller: _text,
          autofocus: true,
          maxLength: 32,
          style: gs(15, color: C.onSurface),
          decoration: InputDecoration(hintText: tr(widget.hint)),
          onSubmitted: (_) => _done(),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const CssText('Cancel'),
          ),
          TextButton(onPressed: _done, child: CssText(widget.action)),
        ],
      );
}

/// The categories of Steam's friends list someone is in.
class FriendCategoriesDialog extends StatelessWidget {
  const FriendCategoriesDialog({
    super.key,
    required this.model,
    required this.person,
  });

  final FriendsModel model;
  final SteamPerson person;

  Future<void> _add(BuildContext context) async {
    final name = await askName(
      context,
      title: 'New category',
      action: 'Create',
    );
    if (name != null) await model.createCategory(name, person);
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: model,
        builder: (context, _) => PickerDialog(
          title: 'Categories of ${model.nameOf(person.id)}',
          description: 'Steam shows the same ones in its friends list.',
          close: 'Done',
          children: [
            for (final group in model.categories)
              ToggleRow(
                key: ValueKey(group.id),
                label: group.name,
                checked: group.members.contains(person.id),
                onChanged: (on) =>
                    unawaited(model.setCategory(group, person, on)),
              ),
            const SizedBox(height: 8),
            Align(
              alignment: Alignment.centerLeft,
              child: CssButton(
                label: 'New category',
                icon: 'add',
                iconSize: 20,
                kind: CssButtonKind.tonal,
                onTap: () => unawaited(_add(context)),
              ),
            ),
          ],
        ),
      );
}

/// Who to have in a group chat, and what a new one is called.
class GroupChatDialog extends StatefulWidget {
  const GroupChatDialog({super.key, required this.model, this.group});

  final FriendsModel model;

  /// The one friends are invited to. Null makes a new one.
  final SteamGroup? group;

  @override
  State<GroupChatDialog> createState() => _GroupChatDialogState();
}

class _GroupChatDialogState extends State<GroupChatDialog> {
  final _name = TextEditingController();
  final _search = TextEditingController();
  final _chosen = <String>{};
  Set<String> _members = const {};

  @override
  void initState() {
    super.initState();
    if (widget.group case final group?) unawaited(_load(group));
  }

  /// Who is in it already does not have to be asked.
  Future<void> _load(SteamGroup group) async {
    try {
      final members = await widget.model.groupChats.members(group.id);
      if (mounted) setState(() => _members = members);
    } catch (_) {
      // Steam tells when someone is in it already.
    }
  }

  @override
  void dispose() {
    _name.dispose();
    _search.dispose();
    super.dispose();
  }

  bool get _ready => widget.group == null
      ? _name.text.trim().isNotEmpty
      : _chosen.isNotEmpty;

  void _done() {
    if (!_ready) return;
    Navigator.pop(context);
    final group = widget.group;
    unawaited(group == null
        ? widget.model.createGroup(_name.text.trim(), _chosen)
        : widget.model.inviteToGroup(group, _chosen));
  }

  @override
  Widget build(BuildContext context) {
    final model = widget.model;
    final group = widget.group;
    final query = _search.text.trim().toLowerCase();
    final friends = [
      for (final person in model.people?.friends ?? const <SteamPerson>[])
        if (!_members.contains(person.id) &&
            model.nameOf(person.id).toLowerCase().contains(query))
          (id: person.id, name: model.nameOf(person.id)),
    ]..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    return PickerDialog(
      title: group == null ? 'New group chat' : 'Invite to ${group.name}',
      description: 'Everyone you choose gets an invite from Steam.',
      children: [
        if (group == null) ...[
          TextField(
            controller: _name,
            autofocus: true,
            maxLength: 32,
            style: gs(15, color: C.onSurface),
            onChanged: (_) => setState(() {}),
            decoration: InputDecoration(
              hintText: tr('Name of the group'),
              counterText: '',
              hintStyle: gs(15, color: C.onSurfaceVariant),
            ),
          ),
          const SizedBox(height: 12),
        ],
        SearchField(
          controller: _search,
          hintText: tr('Search friends'),
          onChanged: (_) => setState(() {}),
        ),
        const SizedBox(height: 8),
        SizedBox(
          height: 260,
          child: ListView.builder(
            itemCount: friends.length,
            itemBuilder: (context, index) {
              final (:id, :name) = friends[index];
              return ToggleRow(
                key: ValueKey(id),
                label: name,
                checked: _chosen.contains(id),
                onChanged: (on) => setState(
                  () => on ? _chosen.add(id) : _chosen.remove(id),
                ),
              );
            },
          ),
        ),
        const SizedBox(height: 12),
        CssButton(
          label: group == null ? 'Create' : 'Invite',
          enabled: _ready,
          onTap: _done,
        ),
      ],
    );
  }
}

/// The rooms of a group chat, for those who may change them.
class GroupRoomsDialog extends StatelessWidget {
  const GroupRoomsDialog({super.key, required this.model, required this.group});

  final FriendsModel model;
  final String group;

  Future<void> _add(BuildContext context, SteamGroup group) async {
    final name = await askName(context, title: 'New room', action: 'Create');
    if (name != null) await model.addRoom(group, name);
  }

  Future<void> _rename(BuildContext context, SteamRoom room) async {
    final name = await askName(
      context,
      title: 'Rename ${room.name}',
      name: room.name,
    );
    if (name != null) await model.renameRoom(room, name);
  }

  Future<void> _delete(BuildContext context, SteamRoom room) async {
    final sure = await sureTo(
      context,
      'Delete ${room.name}?',
      'Its messages are gone for everyone in the group.',
      'Delete',
    );
    if (sure) await model.deleteRoom(room);
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: model,
        builder: (context, _) {
          final found =
              model.groups.where((other) => other.id == group).firstOrNull;
          return PickerDialog(
            title: found == null ? 'Rooms' : 'Rooms of ${found.name}',
            description: 'Steam only lets those in charge of a group change '
                'its rooms.',
            close: 'Done',
            children: [
              for (final room in found?.rooms ?? const <SteamRoom>[])
                Padding(
                  key: ValueKey(room.id),
                  padding: const EdgeInsets.only(bottom: 4),
                  child: Row(
                    children: [
                      Expanded(
                        child: CssText.raw(
                          room.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: gs(16, color: C.onSurface),
                        ),
                      ),
                      ProfileIconButton(
                        icon: 'edit',
                        label: 'Rename ${room.name}',
                        onTap: () => unawaited(_rename(context, room)),
                      ),
                      if (found!.rooms.length > 1)
                        ProfileIconButton(
                          icon: 'delete',
                          label: 'Delete ${room.name}',
                          onTap: () => unawaited(_delete(context, room)),
                        ),
                    ],
                  ),
                ),
              const SizedBox(height: 8),
              if (found != null)
                Align(
                  alignment: Alignment.centerLeft,
                  child: CssButton(
                    label: 'New room',
                    icon: 'add',
                    iconSize: 20,
                    kind: CssButtonKind.tonal,
                    onTap: () => unawaited(_add(context, found)),
                  ),
                ),
            ],
          );
        },
      );
}

/// Asks before something that cannot be taken back.
Future<bool> sureTo(
  BuildContext context,
  String title,
  String text,
  String action,
) async =>
    await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: CssText(title),
        content: CssText(text),
        actions: [
          TextButton(
            autofocus: true,
            onPressed: () => Navigator.pop(context, false),
            child: const CssText('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: CssText(action),
          ),
        ],
      ),
    ) ??
    false;
