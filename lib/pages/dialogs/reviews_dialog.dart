import 'dart:async';
import 'dart:ui' show PlatformDispatcher;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../css.dart';
import '../../notifications.dart';
import '../../platform.dart' show errorText, openExternalUrl;
import '../../steam.dart';
import '../../storefront.dart';
import '../../tokens.dart';
import '../../widgets.dart';
import '../steam_panel.dart' show thousands;
import '../store_offer_card.dart' show storeDate;
import 'review_award_dialog.dart';
import 'sheet_dialog.dart';

/// What players wrote about a game on Steam, and the user's own review.
class ReviewsDialog extends StatefulWidget {
  const ReviewsDialog({
    super.key,
    required this.appid,
    required this.title,
    required this.country,
    required this.store,
    this.openUrl = openExternalUrl,
    this.own = steamOwnReview,
    this.update = updateSteamReview,
    this.verdicts = steamFriendVerdicts,
    this.people = steamPeople,
    this.write = false,
  });

  /// Whether to start with the user's own.
  final bool write;

  final int appid;
  final String title;
  final String country;
  final Storefront store;
  final Future<bool> Function(String url) openUrl;
  final Future<({OwnReview? review, bool allowed})> Function(int, String) own;
  final Future<void> Function(
    OwnReview review, {
    required String text,
    required bool recommended,
    bool? public,
    bool? comments,
    bool? gotFree,
  }) update;
  final Future<({List<String> yes, List<String> no})> Function(int) verdicts;
  final Future<SteamPeople?> Function() people;

  @override
  State<ReviewsDialog> createState() => _ReviewsDialogState();
}

class _ReviewsDialogState extends State<ReviewsDialog> {
  final _text = TextEditingController();
  List<StoreReview>? _reviews;
  String _error = '';
  OwnReview? _own;
  bool _allowed = false;
  bool _writing = false;
  bool _recommended = true;
  bool _saving = false;
  bool _public = true;
  bool _comments = true;
  bool _gotFree = false;

  /// What friends think of the game.
  String _friends = '';

  @override
  void initState() {
    super.initState();
    unawaited(_load());
    unawaited(_loadOwn(first: widget.write));
    unawaited(_loadFriends());
  }

  Future<void> _loadFriends() async {
    try {
      final found = await widget.verdicts(widget.appid);
      if (found.yes.isEmpty && found.no.isEmpty) return;
      final people = await widget.people();
      final names = {
        for (final one in people?.friends ?? const <SteamPerson>[])
          steamAccountIdFromId64(one.id):
              one.nickname.isEmpty ? one.name : one.nickname,
      };
      String of(List<String> ids) => ids.map((id) => names[id]).nonNulls.join(', ');
      final yes = of(found.yes), no = of(found.no);
      if (!mounted) return;
      setState(() => _friends = [
            if (yes.isNotEmpty) 'Recommended by $yes.',
            if (no.isNotEmpty) 'Not recommended by $no.',
          ].join(' '));
    } catch (_) {
      // Steam is closed. The reviews are there without it.
    }
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final reviews = await widget.store.steamReviews(
        widget.appid,
        reviewLanguages(PlatformDispatcher.instance.locale.languageCode),
      );
      if (mounted) setState(() => _reviews = reviews);
    } catch (error) {
      if (mounted) setState(() => _error = errorText(error));
    }
  }

  Future<void> _loadOwn({bool first = false}) async {
    try {
      final own = await widget.own(widget.appid, widget.country);
      if (!mounted) return;
      setState(() {
        _own = own.review;
        _allowed = own.allowed;
      });
      if (first && own.allowed) _write();
    } catch (_) {
      // Steam is closed. Reading works without it.
    }
  }

  void _write() => setState(() {
        _writing = true;
        _text.text = _own?.text ?? '';
        _recommended = _own?.recommended ?? true;
        _public = _own?.public ?? true;
        _comments = _own?.comments ?? true;
        _gotFree = _own?.gotFree ?? false;
      });

  Future<void> _save() async {
    final text = _text.text.trim();
    if (text.isEmpty || _saving) return;
    final own = _own;
    if (own == null) {
      // Steam only takes the first version from its own page.
      await Clipboard.setData(ClipboardData(text: text));
      final opened = await widget.openUrl(steamStoreUrl(widget.appid));
      notifications.notify(
        title: widget.title,
        body: opened
            ? 'Your review is copied. Paste it on the store page.'
            : 'Your review is copied, but your browser did not open.',
        icon: 'rate_review',
      );
      return;
    }
    setState(() {
      _saving = true;
      _error = '';
    });
    try {
      await widget.update(
        own,
        text: text,
        recommended: _recommended,
        public: _public,
        comments: _comments,
        gotFree: _gotFree,
      );
      await _loadOwn();
      if (mounted) setState(() => _writing = false);
    } catch (error) {
      if (mounted) setState(() => _error = errorText(error));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Widget _editor() => Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (_own != null) ...[
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  ChipButton(
                    label: 'Recommended',
                    selected: _recommended,
                    onTap: () => setState(() => _recommended = true),
                  ),
                  ChipButton(
                    label: 'Not recommended',
                    selected: !_recommended,
                    onTap: () => setState(() => _recommended = false),
                  ),
                  const SizedBox(width: 8),
                  ChipButton(
                    label: _public ? 'Everyone sees it' : 'Only friends see it',
                    selected: _public,
                    onTap: () => setState(() => _public = !_public),
                  ),
                  ChipButton(
                    label: _comments ? 'Comments on' : 'Comments off',
                    selected: _comments,
                    onTap: () => setState(() => _comments = !_comments),
                  ),
                  ChipButton(
                    label: 'I got the game for free',
                    selected: _gotFree,
                    onTap: () => setState(() => _gotFree = !_gotFree),
                  ),
                ],
              ),
              const SizedBox(height: 12),
            ],
            Expanded(
              child: CssBox('review-editor',
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: C.surfaceContainerHighest,
                  borderRadius: BorderRadius.circular(S.l),
                ),
                child: TextField(
                  controller: _text,
                  autofocus: true,
                  expands: true,
                  maxLines: null,
                  maxLength: 8000,
                  style: gs(15, lineHeight: 22 / 15, color: C.onSurface),
                  cursorColor: C.primary,
                  decoration: InputDecoration.collapsed(
                    hintText: tr('What do you think of ${widget.title}?'),
                    hintStyle: gs(15, color: C.onSurfaceVariant),
                  ).copyWith(counterText: ''),
                ),
              ),
            ),
            if (_own == null) ...[
              const SizedBox(height: 8),
              CssText(
                'Steam takes a new review only on its own page. Your text is '
                'copied and the page opens, so you can paste and post it there.',
                style: gs(14, lineHeight: 20 / 14, color: C.onSurfaceVariant),
              ),
            ] else ...[
              const SizedBox(height: 8),
              CssText(
                'Steam deletes a review only on its own page. Here you can '
                'show it to friends only.',
                style: gs(14, lineHeight: 20 / 14, color: C.onSurfaceVariant),
              ),
            ],
          ],
        ),
      );

  @override
  Widget build(BuildContext context) {
    final reviews = _reviews;
    return SheetDialog(
      title: _writing ? 'Your review' : 'Reviews of ${widget.title}',
      actions: [
        if (_writing) ...[
          CssButton(
            label: 'Back to reviews',
            kind: CssButtonKind.text,
            onTap: () => setState(() => _writing = false),
          ),
          CssButton(
            label: _own == null ? 'Copy and open Steam' : 'Save',
            enabled: !_saving,
            onTap: _save,
          ),
        ] else if (_allowed)
          CssButton(
            label: _own == null ? 'Write a review' : 'Edit your review',
            kind: CssButtonKind.tonal,
            onTap: _write,
          ),
      ],
      children: [
        if (!_writing && _friends.isNotEmpty) ...[
          CssText(
            _friends,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: gs(14, weight: 600, color: C.onSurface),
          ),
          const SizedBox(height: 10),
        ],
        if (_writing)
          _editor()
        else
          Expanded(
            child: reviews == null
                ? CssText(
                    _error.isEmpty ? 'Loading reviews…' : '',
                    style: gs(15, color: C.onSurfaceVariant),
                  )
                : reviews.isEmpty
                    ? CssText(
                        'There are no reviews in your language or English.',
                        style: gs(15, color: C.onSurfaceVariant),
                      )
                    : ListView.builder(
                        itemCount: reviews.length,
                        itemBuilder: (context, index) =>
                            ReviewCard(
                          reviews[index],
                          appid: widget.appid,
                          openUrl: widget.openUrl,
                        ),
                      ),
          ),
        if (_error.isNotEmpty) ...[
          const SizedBox(height: 8),
          CssText(_error, style: gs(14, color: C.error)),
        ],
      ],
    );
  }
}

class ReviewCard extends StatefulWidget {
  const ReviewCard(
    this.review, {
    super.key,
    this.appid,
    this.openUrl = openExternalUrl,
  });

  final StoreReview review;

  /// The game it is about, for the way to its own page.
  final int? appid;
  final Future<bool> Function(String url) openUrl;

  @override
  State<ReviewCard> createState() => _ReviewState();
}

class _ReviewState extends State<ReviewCard> {
  bool _whole = false;

  @override
  Widget build(BuildContext context) {
    final review = widget.review;
    final color = review.recommended ? C.primary : C.error;
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Pressable(
        onTap: () => setState(() => _whole = !_whole),
        focusRadius: S.l,
        builder: (context, state) => CssBox('review',
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: C.surfaceContainerHigh,
            borderRadius: BorderRadius.circular(S.l),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  SymbolIcon(
                    review.recommended ? 'thumb_up' : 'thumb_down',
                    size: 18,
                    color: color,
                  ),
                  const SizedBox(width: 8),
                  CssText(
                    review.recommended ? 'Recommended' : 'Not recommended',
                    style: gs(14, weight: 600, color: color),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: CssText(
                      [
                        '${review.hours.toStringAsFixed(1)} hours played',
                        '${storeDate(review.written)}, '
                            '${review.written.toLocal().year}',
                        if (review.helpful > 0)
                          '${thousands(review.helpful)} found it helpful',
                      ].join(' · '),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.end,
                      style: gs(13, color: C.onSurfaceVariant),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              CssText.raw(
                review.text,
                maxLines: _whole ? null : 6,
                overflow: _whole ? null : TextOverflow.ellipsis,
                style: gs(14, lineHeight: 21 / 14, color: C.onSurface),
              ),
              if (widget.appid case final appid?
                  when review.id.isNotEmpty && review.author.isNotEmpty) ...[
                const SizedBox(height: 6),
                Wrap(
                  spacing: 4,
                  children: [
                    CssButton(
                      label: 'Give an award',
                      icon: 'emoji_events',
                      iconSize: 18,
                      height: 34,
                      horizontalPadding: 8,
                      kind: CssButtonKind.text,
                      onTap: () => unawaited(showDialog<void>(
                        context: context,
                        barrierColor: fade(C.scrim, .65),
                        builder: (context) =>
                            ReviewAwardDialog(review: review.id),
                      )),
                    ),
                    CssTip(
                      message: 'Steam only counts votes from its own page.',
                      child: CssButton(
                        label: 'Vote on Steam’s page',
                        icon: 'open_in_new',
                        iconSize: 18,
                        height: 34,
                        horizontalPadding: 8,
                        kind: CssButtonKind.text,
                        onTap: () => unawaited(widget.openUrl(
                          'https://steamcommunity.com/profiles/'
                          '${review.author}/recommended/$appid/',
                        )),
                      ),
                    ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
