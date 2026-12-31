import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../css.dart';
import '../../notifications.dart';
import '../../platform.dart' show errorText;
import '../../steam.dart';
import '../../tokens.dart';
import '../../widgets.dart';
import '../reader.dart';
import 'friend_lists_dialog.dart' show sureTo;

/// Finds someone by name, friend code or address. Their profile has the button
/// that sends the request.
class AddFriendDialog extends StatefulWidget {
  const AddFriendDialog({
    super.key,
    this.ownId = '',
    this.invites = const SteamQuickInvites(),
    this.profiles = steamPublicProfiles,
  });

  final String ownId;
  final SteamQuickInvites invites;
  final Future<Map<String, ({String name, String avatar})>> Function(
    Iterable<String> ids,
  ) profiles;

  @override
  State<AddFriendDialog> createState() => _AddFriendDialogState();
}

class _AddFriendDialogState extends State<AddFriendDialog> {
  final _text = TextEditingController();
  bool _copied = false;

  /// The links that work. Null until Steam told.
  List<SteamQuickInvite>? _links;
  String _copiedLink = '';
  String _error = '';
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    if (widget.ownId.isNotEmpty) unawaited(_loadLinks());
  }

  Future<void> _loadLinks() async {
    try {
      final links = await widget.invites.list();
      if (mounted) setState(() => _links = links);
    } catch (_) {
      // Steam is closed. Everything else works without it.
    }
  }

  Future<void> _change(Future<void> Function() change) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = '';
    });
    try {
      await change();
    } catch (error) {
      _error = errorText(error);
    }
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _create() => _change(() async {
        final link = await widget.invites.create();
        _links = [link, ...?_links];
        await _copyLink(link);
      });

  Future<void> _revoke(SteamQuickInvite link) => _change(() async {
        await widget.invites.revoke(link);
        _links = [
          for (final other in _links ?? const <SteamQuickInvite>[])
            if (other.token != link.token) other,
        ];
      });

  Future<void> _copyLink(SteamQuickInvite link) async {
    await Clipboard.setData(ClipboardData(
      text: steamQuickInviteUrl(widget.ownId, link.token),
    ));
    if (mounted) setState(() => _copiedLink = link.token);
  }

  /// Someone gave the user their link.
  Future<void> _accept(({String user, String token}) invite) =>
      _change(() async {
        if (invite.user == widget.ownId) throw 'This is your own link.';
        if (!await widget.invites.works(invite)) {
          throw 'This link no longer works. Ask for a new one.';
        }
        String? name;
        try {
          name = (await widget.profiles([invite.user]))[invite.user]?.name;
        } catch (_) {
          // It works without the name.
        }
        if (!mounted) return;
        final who = name == null || name.isEmpty ? 'this person' : name;
        if (!await sureTo(
          context,
          'Add $who as a friend?',
          'You are friends on Steam at once.',
          'Add',
        )) {
          return;
        }
        await widget.invites.accept(invite);
        notifications.notify(
          title: 'You have a new friend',
          body: name == null || name.isEmpty ? '' : '$name is now on your list.',
          icon: 'person_add',
        );
        if (mounted) Navigator.of(context).pop();
      });

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _find() {
    if (parseSteamQuickInvite(_text.text) case final invite?) {
      unawaited(_accept(invite));
      return;
    }
    final address = steamPersonAddress(_text.text);
    if (address.isEmpty) return;
    unawaited(openInside(context, address));
  }

  Future<void> _copy(String code) async {
    await Clipboard.setData(ClipboardData(text: code));
    if (mounted) setState(() => _copied = true);
  }

  @override
  Widget build(BuildContext context) {
    final code = steamAccountIdFromId64(widget.ownId) ?? '';
    return PopDialog(
      backgroundColor: C.surfaceContainer,
      elevation: 0,
      shadowColor: Colors.transparent,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(S.xl)),
      insetPadding: const EdgeInsets.all(24),
      child: SizedBox(
        width: 480,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 20, 24, 18),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 14,
            children: [
              CssText('Add a friend',
                  style: gs(24, weight: 700, color: C.onSurface)),
              CallbackShortcuts(
                bindings: {
                  const SingleActivator(LogicalKeyboardKey.enter): _find,
                },
                child: SearchField(
                  controller: _text,
                  hintText: tr('Name, friend code, profile address or invite link'),
                  autofocus: true,
                  onChanged: (_) => setState(() {}),
                ),
              ),
              if (code.isNotEmpty)
                Row(
                  children: [
                    Expanded(
                      child: CssText('Your friend code: $code',
                          style: gs(14, color: C.onSurfaceVariant)),
                    ),
                    CssButton(
                      label: _copied ? 'Copied' : 'Copy',
                      kind: CssButtonKind.text,
                      height: 36,
                      onTap: () => unawaited(_copy(code)),
                    ),
                  ],
                ),
              if (_links case final links?) ...[
                Row(
                  children: [
                    Expanded(
                      child: CssText(
                        'Whoever opens an invite link becomes your friend at '
                        'once.',
                        style: gs(14,
                            lineHeight: 20 / 14, color: C.onSurfaceVariant),
                      ),
                    ),
                    CssButton(
                      label: 'Create a link',
                      kind: CssButtonKind.text,
                      height: 36,
                      enabled: !_busy,
                      onTap: () => unawaited(_create()),
                    ),
                  ],
                ),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 180),
                  child: ListView(
                    shrinkWrap: true,
                    children: [
                      for (final link in links)
                        CssBox(
                          'invite-link',
                          child: Row(
                            children: [
                              Expanded(
                                child: CssText(
                                  steamQuickInviteUrl(widget.ownId, link.token),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: gs(13, color: C.onSurface),
                                ),
                              ),
                              CssButton(
                                label: _copiedLink == link.token
                                    ? 'Copied'
                                    : 'Copy',
                                kind: CssButtonKind.text,
                                height: 36,
                                horizontalPadding: 8,
                                onTap: () => unawaited(_copyLink(link)),
                              ),
                              CssButton(
                                label: 'Revoke',
                                kind: CssButtonKind.text,
                                height: 36,
                                horizontalPadding: 8,
                                enabled: !_busy,
                                onTap: () => unawaited(_revoke(link)),
                              ),
                            ],
                          ),
                        ),
                    ],
                  ),
                ),
              ],
              if (_error.isNotEmpty)
                CssText(_error, style: gs(14, color: C.error)),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                spacing: 8,
                children: [
                  CssButton(
                    label: 'Close',
                    kind: CssButtonKind.text,
                    onTap: () => Navigator.of(context).pop(),
                  ),
                  CssButton(
                    label: 'Find',
                    enabled: _text.text.trim().isNotEmpty,
                    onTap: _find,
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
