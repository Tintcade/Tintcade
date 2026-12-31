import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../art_cache.dart';
import '../css.dart';
import '../game_library.dart' show formatSizeBytes;
import '../pages/dialogs/friend_lists_dialog.dart' show sureTo;
import '../pages/dialogs/sheet_dialog.dart';
import '../pages/reader.dart';
import '../pages/steam_panel.dart' show thousands;
import '../platform.dart' show errorText;
import '../steam.dart';
import '../tokens.dart';
import '../widgets.dart';

class WorkshopDialog extends StatefulWidget {
  const WorkshopDialog({
    super.key,
    required this.appid,
    required this.title,
    this.workshop = const SteamWorkshop(),
    this.account = steamAccount,
  });

  final int appid;
  final String title;
  final SteamWorkshop workshop;
  final Future<SteamAccount?> Function() account;

  @override
  State<WorkshopDialog> createState() => _WorkshopDialogState();
}

class _WorkshopDialogState extends State<WorkshopDialog> {
  final _search = TextEditingController();
  Timer? _typing;
  WorkshopSort _sort = WorkshopSort.trend;
  List<WorkshopItem>? _items;
  final _changing = <String>{};
  int _total = 0;

  /// The collection whose items are shown.
  WorkshopItem? _collection;
  int _page = 1;
  int _asked = 0;
  String _error = '';

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void dispose() {
    _typing?.cancel();
    _search.dispose();
    super.dispose();
  }

  Future<void> _load({bool more = false}) async {
    final asked = ++_asked;
    if (!more) {
      _page = 1;
      setState(() => _items = null);
    }
    _error = '';
    try {
      final user = (await widget.account())?.id;
      if (user == null) throw 'Log in to Steam first.';
      final page = more ? _page + 1 : 1;
      final collection = _collection;
      final found = collection == null
          ? await widget.workshop.items(
              widget.appid,
              user: user,
              sort: _sort,
              search: _search.text.trim(),
              page: page,
            )
          : (
              total: collection.parts ?? 0,
              items: await widget.workshop
                  .parts(widget.appid, collection, page: page),
            );
      if (!mounted || asked != _asked) return;
      setState(() {
        _page = page;
        _total = found.total;
        _items = [if (more) ...?_items, ...found.items];
      });
    } catch (error) {
      if (!mounted || asked != _asked) return;
      setState(() {
        _error = errorText(error);
        _items ??= const [];
      });
    }
  }

  /// Runs [change] and shows [item] as [after] once Steam did it.
  Future<void> _change(
    WorkshopItem item,
    WorkshopItem after,
    Future<void> Function() change,
  ) async {
    if (!_changing.add(item.id)) return;
    setState(() => _error = '');
    try {
      await change();
      if (!mounted) return;
      _items = [
        for (final other in _items ?? const <WorkshopItem>[])
          other.id == item.id ? after : other,
      ];
      if (_collection?.id == item.id) _collection = after;
    } catch (error) {
      _error = errorText(error);
    }
    _changing.remove(item.id);
    if (mounted) setState(() {});
  }

  Future<void> _subscribe(WorkshopItem item) => _change(
        item,
        item.but(subscribed: !item.subscribed),
        () => widget.workshop
            .subscribe(widget.appid, item.id, !item.subscribed),
      );

  Future<void> _favor(WorkshopItem item) => _change(
        item,
        item.but(favorite: !item.favorite),
        () => widget.workshop.favor(widget.appid, item.id, !item.favorite),
      );

  Future<void> _vote(WorkshopItem item, bool up) => _change(
        item,
        item.but(vote: up),
        () => widget.workshop.vote(item.id, up),
      );

  void _open(WorkshopItem? collection) {
    _collection = collection;
    unawaited(_load());
  }

  /// Subscribes to all of the collection that is open.
  Future<void> _subscribeAll(WorkshopItem collection) async {
    final count = collection.parts ?? 0;
    if (!await sureTo(
      context,
      'Subscribe to all of ${collection.title}?',
      count == 1
          ? 'Steam downloads the 1 item in it.'
          : 'Steam downloads the $count items in it.',
      'Subscribe to all',
    )) {
      return;
    }
    if (!mounted) return;
    await _change(
      collection,
      collection,
      () => widget.workshop.subscribeAll(widget.appid, collection.id),
    );
    if (mounted && _error.isEmpty) unawaited(_load());
  }

  Widget _icon(String icon, String label, bool on, VoidCallback? onTap) =>
      CssTip(
        message: label,
        child: Pressable(
          onTap: onTap,
          focusRadius: S.s,
          semanticLabel: label,
          builder: (context, state) => CssBox(
            'workshop-button',
            checked: on,
            width: 34,
            height: 34,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: fade(C.onSurface, state.hovered ? .1 : 0),
              borderRadius: BorderRadius.circular(S.s),
            ),
            child: SymbolIcon(
              icon,
              size: 18,
              color: on ? C.primary : C.onSurfaceVariant,
            ),
          ),
        ),
      );

  Widget _row(WorkshopItem item) => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: SettingRow(
          padding: const EdgeInsets.all(10),
          onTap: item.parts != null && _collection == null
              ? () => _open(item)
              : () => unawaited(openInside(
                    context,
                    'https://steamcommunity.com/sharedfiles/filedetails/'
                    '?id=${item.id}',
                  )),
          child: Row(
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(S.s),
                child: SizedBox(
                  width: 96,
                  height: 64,
                  child: ArtImage(url: item.image, fit: BoxFit.cover),
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    CssText.raw(
                      item.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: gs(15, weight: 600, lineHeight: 20 / 15),
                    ),
                    if (item.text.isNotEmpty)
                      CssText.raw(
                        item.text,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: gs(13,
                            lineHeight: 18 / 13, color: C.onSurfaceVariant),
                      ),
                    CssText(
                      [
                        if (item.parts case final parts?)
                          parts == 1 ? '1 item' : '$parts items'
                        else
                          '${thousands(item.subscribers)} subscribers',
                        if (item.likes > 0) '${thousands(item.likes)} likes',
                        if (item.size > 0) formatSizeBytes(item.size),
                      ].join(' · '),
                      style: gs(12, color: C.onSurfaceVariant),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              _icon(
                'thumb_up',
                'I like it',
                item.vote == true,
                item.vote == true || _changing.contains(item.id)
                    ? null
                    : () => unawaited(_vote(item, true)),
              ),
              _icon(
                'thumb_down',
                'I do not like it',
                item.vote == false,
                item.vote == false || _changing.contains(item.id)
                    ? null
                    : () => unawaited(_vote(item, false)),
              ),
              _icon(
                'favorite',
                item.favorite ? 'Remove from favourites' : 'Add to favourites',
                item.favorite,
                _changing.contains(item.id)
                    ? null
                    : () => unawaited(_favor(item)),
              ),
              const SizedBox(width: 8),
              if (item.parts != null)
                CssButton(
                  label: 'Open',
                  kind: CssButtonKind.tonal,
                  onTap: () => _open(item),
                )
              else
                CssButton(
                  label: item.subscribed ? 'Unsubscribe' : 'Subscribe',
                  kind: item.subscribed
                      ? CssButtonKind.text
                      : CssButtonKind.tonal,
                  enabled: !_changing.contains(item.id),
                  onTap: () => unawaited(_subscribe(item)),
                ),
            ],
          ),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final items = _items;
    final more = items != null &&
        items.isNotEmpty &&
        _page * SteamWorkshop.pageSize < _total;
    return SheetDialog(
      title: 'Workshop · ${widget.title}',
      width: 760,
      children: [
        if (_collection case final collection?)
          Row(
            spacing: 8,
            children: [
              CssButton(
                label: 'Back',
                icon: 'arrow_back',
                iconSize: 20,
                kind: CssButtonKind.text,
                onTap: () => _open(null),
              ),
              Expanded(
                child: CssText.raw(
                  collection.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: gs(18, weight: 600, color: C.onSurface),
                ),
              ),
              CssButton(
                label: 'Subscribe to all',
                enabled: !_changing.contains(collection.id),
                onTap: () => unawaited(_subscribeAll(collection)),
              ),
            ],
          )
        else ...[
        SearchField(
          controller: _search,
          hintText: tr('Search the Workshop'),
          onChanged: (_) {
            _typing?.cancel();
            _typing = Timer(
              const Duration(milliseconds: 500),
              () => unawaited(_load()),
            );
          },
        ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 8,
          children: [
            for (final sort in WorkshopSort.values)
              ChipButton(
                label: sort.label,
                selected: _sort == sort,
                onTap: () {
                  _sort = sort;
                  unawaited(_load());
                },
              ),
          ],
        ),
        ],
        const SizedBox(height: 12),
        Expanded(
          child: items == null
              ? SingleChildScrollView(child: Skeleton.rows(6, picture: 72))
              : items.isEmpty
              ? Center(
                  child: CssText(
                    _error.isEmpty ? 'Nothing here.' : '',
                    style: gs(14, color: C.onSurfaceVariant),
                  ),
                )
              : ListView.builder(
                  itemCount: items.length + (more ? 1 : 0),
                  itemBuilder: (context, index) => index < items.length
                      ? _row(items[index])
                      : Center(
                          child: CssButton(
                            label: 'Show more',
                            kind: CssButtonKind.text,
                            onTap: () => unawaited(_load(more: true)),
                          ),
                        ),
                ),
        ),
        if (_error.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: CssText(_error, style: gs(14, color: C.error)),
          ),
      ],
    );
  }
}
