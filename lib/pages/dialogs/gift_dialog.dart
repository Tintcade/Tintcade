import 'package:material_ui/material_ui.dart';

import '../../css.dart';
import '../../notifications.dart';
import '../../platform.dart' show errorText, openExternalUrl;
import '../../steam.dart';
import '../../tokens.dart';
import '../../widgets.dart';
import 'sheet_dialog.dart';

const _months = [
  'January', 'February', 'March', 'April', 'May', 'June', 'July', //
  'August', 'September', 'October', 'November', 'December',
];

String giftDay(DateTime day) => '${day.day} ${_months[day.month - 1]}';

/// Picks a friend for a game and puts it into the Steam cart as their gift.
/// It is paid for on Steam's own page. With [item] it changes a gift that is
/// in the cart already.
class GiftDialog extends StatefulWidget {
  const GiftDialog({
    super.key,
    required this.appid,
    required this.package,
    required this.title,
    required this.country,
    this.openUrl = openExternalUrl,
    this.people = steamPeople,
    this.call = SteamService.call,
    this.item,
    this.onChanged,
  });

  final int appid;
  final int package;
  final String title;
  final String country;
  final Future<bool> Function(String url) openUrl;
  final Future<SteamPeople?> Function() people;
  final SteamServiceCall call;
  final SteamCartItem? item;
  final ValueChanged<SteamCart>? onChanged;

  @override
  State<GiftDialog> createState() => _GiftDialogState();
}

class _GiftDialogState extends State<GiftDialog> {
  late final _message =
      TextEditingController(text: widget.item?.gift?.message);
  List<GiftFriend>? _friends;
  GiftFriend? _chosen;
  bool _sending = false;

  /// The day it is sent, or null for right after paying.
  late DateTime? _sendAt = widget.item?.gift?.sendAt;
  String _error = '';

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _message.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final people = await widget.people();
      if (people == null) {
        if (mounted) setState(() => _error = 'Open Steam to pick a friend.');
        return;
      }
      final friends = await steamGiftFriends(
        widget.appid,
        people.friends,
        call: widget.call,
      );
      if (!mounted) return;
      final had = widget.item?.gift?.account;
      setState(() {
        _friends = friends;
        _chosen = friends
            .where((one) => steamAccountIdFromId64(one.id) == had)
            .firstOrNull;
      });
    } catch (error) {
      if (mounted) setState(() => _error = errorText(error));
    }
  }

  void _wait(int days) {
    final now = DateTime.now();
    // Counted in days, so that the hour stays when clocks change.
    final today = DateTime.utc(now.year, now.month, now.day);
    final at = _sendAt;
    final next = days +
        (at == null
            ? 0
            : DateTime.utc(at.year, at.month, at.day).difference(today).inDays);
    if (next > steamGiftDays) return;
    setState(() => _sendAt = next <= 0
        ? null
        : DateTime(now.year, now.month, now.day + next, 12));
  }

  Widget _day() => Wrap(
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: CssText(
              _sendAt == null
                  ? 'Sent right after you pay'
                  : 'Sent on ${giftDay(_sendAt!)} ${_sendAt!.year}',
              style: gs(15, color: C.onSurface),
            ),
          ),
          CssButton(
            label: '−1 day',
            kind: CssButtonKind.text,
            enabled: _sendAt != null,
            onTap: () => _wait(-1),
          ),
          CssButton(
            label: '+1 day',
            kind: CssButtonKind.text,
            onTap: () => _wait(1),
          ),
          CssButton(
            label: '+1 week',
            kind: CssButtonKind.text,
            onTap: () => _wait(7),
          ),
        ],
      );

  Future<void> _give(GiftFriend friend) async {
    if (_sending) return;
    setState(() {
      _sending = true;
      _error = '';
    });
    try {
      if (widget.item case final item?) {
        final cart = await changeSteamGift(
          item: item,
          friend: friend,
          country: widget.country,
          message: _message.text.trim(),
          sendAt: _sendAt,
          call: widget.call,
        );
        widget.onChanged?.call(cart);
        if (mounted) Navigator.pop(context);
        return;
      }
      await addSteamGift(
        package: widget.package,
        friend: friend,
        country: widget.country,
        message: _message.text.trim(),
        sendAt: _sendAt,
        call: widget.call,
      );
    } catch (error) {
      if (mounted) {
        setState(() {
          _sending = false;
          _error = errorText(error);
        });
      }
      return;
    }
    final opened = await widget.openUrl(steamCartUrl);
    notifications.notify(
      title: widget.title,
      body: opened
          ? 'The gift for ${friend.name} is in your Steam cart.'
          : 'The gift for ${friend.name} is in your Steam cart, '
              'but your browser did not open.',
      icon: 'redeem',
    );
    if (mounted) Navigator.pop(context);
  }

  Widget _friend(GiftFriend friend) => Padding(
        padding: const EdgeInsets.only(bottom: 4),
        child: Pressable(
          enabled: !friend.owns,
          onTap: friend.owns ? null : () => setState(() => _chosen = friend),
          focusRadius: S.m,
          semanticLabel: friend.name,
          builder: (context, state) {
            final chosen = _chosen?.id == friend.id;
            return CssBox('gift-friend',
              height: 44,
              padding: const EdgeInsets.symmetric(horizontal: 14),
              decoration: BoxDecoration(
                color: chosen
                    ? C.secondaryContainer
                    : mix(C.onSurface, state.hovered ? .08 : 0,
                        C.surfaceContainer),
                borderRadius: BorderRadius.circular(S.m),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: CssText.raw(
                      friend.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: gs(15,
                          weight: 500,
                          color: friend.owns
                              ? C.onSurfaceVariant
                              : chosen
                                  ? C.onSecondaryContainer
                                  : C.onSurface),
                    ),
                  ),
                  if (friend.owns || friend.wishes)
                    CssText(
                      friend.owns ? 'Has it already' : 'Wishes for it',
                      style: gs(14,
                          color: friend.owns ? C.onSurfaceVariant : C.primary),
                    ),
                ],
              ),
            );
          },
        ),
      );

  @override
  Widget build(BuildContext context) {
    final friends = _friends;
    final chosen = _chosen;
    return SheetDialog(
      title: 'Gift ${widget.title}',
      width: 520,
      actions: [
        CssButton(
          label: widget.item == null ? 'Add to Steam cart' : 'Save the gift',
          enabled: chosen != null && !_sending,
          onTap: chosen == null ? null : () => _give(chosen),
        ),
      ],
      children: [
        Expanded(
          child: friends == null
              ? CssText(
                  _error.isEmpty ? 'Asking Steam about your friends…' : '',
                  style: gs(15, color: C.onSurfaceVariant),
                )
              : friends.isEmpty
                  ? CssText(
                      'Steam names no friend who can get this gift.',
                      style: gs(15, color: C.onSurfaceVariant),
                    )
                  : ListView.builder(
                      itemCount: friends.length,
                      itemBuilder: (context, index) => _friend(friends[index]),
                    ),
        ),
        if (_error.isNotEmpty) ...[
          const SizedBox(height: 8),
          CssText(_error, style: gs(14, color: C.error)),
        ],
        const SizedBox(height: 12),
        CssBox('gift-note',
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          decoration: BoxDecoration(
            color: C.surfaceContainerHighest,
            borderRadius: BorderRadius.circular(S.l),
          ),
          child: TextField(
            controller: _message,
            maxLength: 160,
            style: gs(15, color: C.onSurface),
            cursorColor: C.primary,
            decoration: InputDecoration.collapsed(
              hintText: tr('Message with the gift'),
              hintStyle: gs(15, color: C.onSurfaceVariant),
            ).copyWith(counterText: ''),
          ),
        ),
        const SizedBox(height: 4),
        _day(),
        const SizedBox(height: 4),
        CssText(
          widget.item == null
              ? 'You pay on Steam’s own page, which opens in your browser.'
              : 'You pay on Steam’s own page. After that Steam alone can '
                  'change the gift.',
          style: gs(14, lineHeight: 20 / 14, color: C.onSurfaceVariant),
        ),
      ],
    );
  }
}
