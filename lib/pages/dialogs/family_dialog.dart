import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../css.dart';
import '../../friends.dart';
import '../../notifications.dart' show notificationAge;
import '../../platform.dart' show openExternalUrl;
import '../../profile_sidebar/parts.dart' show ProfileAvatar;
import '../../steam.dart';
import '../../tokens.dart';
import '../../widgets.dart';
import '../reader.dart';
import 'sheet_dialog.dart';
import 'steam_loader.dart';

/// The user's Steam family: who is in it, what children ask for and how long
/// they may play.
class FamilyDialog extends StatelessWidget {
  const FamilyDialog({
    super.key,
    required this.model,
    this.load = steamFamily,
    this.limit = steamChildLimit,
    this.setLimit = setSteamChildLimit,
    this.answer = answerFamilyRequest,
    this.openUrl = openExternalUrl,
  });

  final FriendsModel model;
  final Future<SteamFamily?> Function(String user) load;
  final Future<int?> Function(String child) limit;
  final Future<void> Function(String child, int? minutes) setLimit;
  final Future<void> Function(
    SteamFamily family,
    FamilyRequest request,
    bool yes,
  ) answer;
  final Future<bool> Function(String url) openUrl;

  static const _page =
      'https://store.steampowered.com/account/familymanagement';

  static const _limits = {
    'No limit': null,
    '30 minutes': 30,
    '1 hour': 60,
    '1.5 hours': 90,
    '2 hours': 120,
    '3 hours': 180,
    '4 hours': 240,
    '6 hours': 360,
  };

  Widget _heading(String text) => Padding(
        padding: const EdgeInsets.only(top: 14, bottom: 8),
        child: CssText(text,
            style: gs(16, weight: 500, color: C.onSurfaceVariant)),
      );

  Widget _request(
    BuildContext context,
    SteamFamily family,
    FamilyRequest request,
    VoidCallback again,
  ) {
    final name = model.nameOf(request.from);
    Future<void> give(bool yes) async {
      final done = await steamChange(
          'Steam family', () => answer(family, request, yes));
      if (done) again();
    }

    return CssBox(
      'family-request',
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.fromLTRB(16, 10, 10, 10),
      decoration: BoxDecoration(
        color: C.secondaryContainer,
        borderRadius: BorderRadius.circular(S.m),
      ),
      child: Row(
        spacing: 8,
        children: [
          Expanded(
            child: CssText(
              '$name ${switch (request.ask) {
                FamilyAsk.game when request.packages.length > 1 =>
                  'asks for some games',
                FamilyAsk.game => 'asks for a game',
                FamilyAsk.playtime => 'asks for more playtime today',
                FamilyAsk.feature => 'asks to use a part of Steam',
              }} · ${notificationAge(request.at, DateTime.now())}',
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: gs(14, lineHeight: 1.4, color: C.onSecondaryContainer),
            ),
          ),
          CssButton(
            label: 'Decline',
            kind: CssButtonKind.text,
            onTap: () => unawaited(give(false)),
          ),
          if (request.ask == FamilyAsk.game)
            CssButton(
              label: 'Pay on Steam',
              icon: 'open_in_new',
              iconSize: 18,
              onTap: () => unawaited(openUrl(_page)),
            )
          else
            CssButton(
              label: request.ask == FamilyAsk.playtime
                  ? 'One more hour'
                  : 'Allow',
              onTap: () => unawaited(give(true)),
            ),
        ],
      ),
    );
  }

  Widget _member(BuildContext context, SteamFamily family, FamilyMember one) =>
      CssBox(
        'family-member',
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Row(
          children: [
            Pressable(
              onTap: () => unawaited(openSteamProfile(context, one.id)),
              focusRadius: S.full,
              semanticLabel: model.nameOf(one.id),
              builder: (context, state) => ProfileAvatar(
                url: model.avatar(one.id),
                size: 44,
                iconSize: 24,
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  CssText.raw(
                    model.nameOf(one.id),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: gs(15,
                        weight: 600, lineHeight: 1.4, color: C.onSurface),
                  ),
                  CssText(
                    [
                      one.child ? 'Child' : 'Adult',
                      if (one.secondsPlayed >= 60)
                        'played ${one.secondsPlayed ~/ 3600} h '
                            '${one.secondsPlayed % 3600 ~/ 60} min lately',
                    ].join(' · '),
                    style: gs(13, lineHeight: 1.4, color: C.onSurfaceVariant),
                  ),
                ],
              ),
            ),
            if (family.adult && one.child)
              _LimitButton(
                child: one.id,
                load: limit,
                set: setLimit,
              ),
          ],
        ),
      );

  @override
  Widget build(BuildContext context) => SheetDialog(
        title: 'Steam family',
        children: [
          Expanded(
            child: SteamLoader(
              load: () async {
                final family = await load(model.user);
                await model.meet([
                  for (final member in family?.members ?? const <FamilyMember>[])
                    member.id,
                ]);
                return family;
              },
              builder: (context, family, again) => family == null
                  ? const Center(
                      child: SteamHint('You are not in a Steam family.'),
                    )
                  : ListView(
                      children: [
                        if (family.name.isNotEmpty)
                          CssText.raw(
                            family.name,
                            style: gs(18, weight: 600, color: C.onSurface),
                          ),
                        if (family.requests.isNotEmpty) ...[
                          _heading('Requests'),
                          for (final request in family.requests)
                            _request(context, family, request, again),
                        ],
                        _heading('Members'),
                        for (final member in family.members)
                          _member(context, family, member),
                        if (family.freeSpots > 0)
                          Padding(
                            padding: const EdgeInsets.only(top: 10),
                            child: CssText(
                              '${family.freeSpots} free '
                              '${family.freeSpots == 1 ? 'spot' : 'spots'}',
                              style: gs(13, color: C.onSurfaceVariant),
                            ),
                          ),
                      ],
                    ),
            ),
          ),
        ],
      );
}

/// How long a child may play each day.
class _LimitButton extends StatefulWidget {
  const _LimitButton({
    required this.child,
    required this.load,
    required this.set,
  });

  final String child;
  final Future<int?> Function(String child) load;
  final Future<void> Function(String child, int? minutes) set;

  @override
  State<_LimitButton> createState() => _LimitButtonState();
}

class _LimitButtonState extends State<_LimitButton> {
  int? _minutes;
  bool _known = false;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    try {
      final minutes = await widget.load(widget.child);
      if (!mounted) return;
      setState(() {
        _minutes = minutes;
        _known = true;
      });
    } catch (_) {
      // Never offers to change what is not known.
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!_known) return const SizedBox.shrink();
    const limits = FamilyDialog._limits;
    final now = limits.entries
            .where((entry) => entry.value == _minutes)
            .firstOrNull
            ?.key ??
        '$_minutes minutes';
    return ChoiceButton(
      options: [
        if (!limits.containsKey(now)) now,
        ...limits.keys,
      ],
      value: now,
      onChange: (label) {
        if (label == now) return;
        final before = _minutes;
        final minutes = limits[label];
        setState(() => _minutes = minutes);
        unawaited(steamChange(
          'Steam family',
          () => widget.set(widget.child, minutes),
        ).then((done) {
          if (!done && mounted) setState(() => _minutes = before);
        }));
      },
    );
  }
}
