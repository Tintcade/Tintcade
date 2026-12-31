import 'package:material_ui/material_ui.dart';

import '../css.dart';
import '../library_filter.dart';
import '../notifications.dart';
import '../platform.dart' show errorText;
import '../shelves.dart';
import '../storefront.dart';
import '../tokens.dart';
import '../widgets.dart';
import 'dialogs/tag_dialog.dart';

/// Lets the user say which games they look for.
class FilterEditor extends StatefulWidget {
  const FilterEditor({
    super.key,
    required this.filter,
    required this.onChange,
    this.names,
  });

  final LibraryFilter filter;
  final ValueChanged<LibraryFilter> onChange;

  /// The names of the store's tags, asked of Steam when null.
  final Future<Map<int, String>> Function()? names;

  @override
  State<FilterEditor> createState() => _FilterEditorState();
}

/// Kept while Tintcade runs, they hardly ever change.
Map<int, String> _tagNames = const {};

class _FilterEditorState extends State<FilterEditor> {
  late final _text = TextEditingController(text: widget.filter.text);

  static const _anyLanguage = 'Any language';
  static const _spelled = {
    'koreana': 'Korean',
    'schinese': 'Simplified Chinese',
    'tchinese': 'Traditional Chinese',
    'brazilian': 'Portuguese (Brazil)',
    'latam': 'Spanish (Latin America)',
  };
  static final _languages = [
    for (final name in LibraryFilter.languages)
      _spelled[name] ?? '${name[0].toUpperCase()}${name.substring(1)}',
  ];

  Iterable<int> get _tags =>
      (widget.filter.options[LibraryFilter.tags] ?? const <int>[])
          .where((tag) => !LibraryFilter.genres.containsKey(tag));

  @override
  void initState() {
    super.initState();
    if (_tags.isNotEmpty) _loadNames();
    if (_friends.isNotEmpty) shelves.learnFriends();
    shelves.addListener(_known);
  }

  @override
  void didUpdateWidget(covariant FilterEditor oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Cleared from outside.
    if (widget.filter.text != _text.text) _text.text = widget.filter.text;
  }

  @override
  void dispose() {
    shelves.removeListener(_known);
    _text.dispose();
    super.dispose();
  }

  void _known() => setState(() {});

  List<int> get _friends =>
      widget.filter.options[LibraryFilter.friends] ?? const [];

  Future<void> _addFriend() async {
    final names = await shelves.learnFriends();
    if (!mounted) return;
    if (names.isEmpty) {
      notifications.notify(
        title: 'Friends',
        body: 'Open Steam to choose one of your friends.',
        icon: 'error',
      );
      return;
    }
    final friend = await showDialog<StoreTag>(
      context: context,
      barrierColor: fade(C.scrim, 0.65),
      builder: (_) => TagDialog(
        names: names,
        title: 'Games you both have',
        hint: 'Search friends',
        mainFirst: false,
      ),
    );
    if (friend == null || _friends.contains(friend.id)) return;
    widget.onChange(widget.filter.toggle(LibraryFilter.friends, friend.id));
  }

  Future<bool> _loadNames({bool tell = false}) async {
    if (_tagNames.isNotEmpty) return true;
    try {
      _tagNames = await (widget.names ?? storefront.steamTags)();
    } catch (error) {
      if (tell) {
        notifications.notify(
          title: 'Steam',
          body: errorText(error),
          icon: 'error',
        );
      }
      return false;
    }
    if (mounted) setState(() {});
    return true;
  }

  Future<void> _addTag() async {
    if (!await _loadNames(tell: true) || !mounted) return;
    final tag = await showDialog<StoreTag>(
      context: context,
      barrierColor: fade(C.scrim, 0.65),
      builder: (_) => TagDialog(names: _tagNames),
    );
    if (tag == null || widget.filter.has(LibraryFilter.tags, tag.id)) return;
    widget.onChange(widget.filter.toggle(LibraryFilter.tags, tag.id));
  }

  Widget _row(String label, List<Widget> children) => LayoutBuilder(
        builder: (context, constraints) {
          final wide = constraints.maxWidth >= 560;
          final name = CssText(
            label,
            style: gs(13, weight: 600, color: C.onSurfaceVariant),
          );
          final chips = Wrap(
            spacing: 6,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: children,
          );
          return Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: wide
                ? Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SizedBox(
                        width: 92,
                        child: Padding(
                          padding: const EdgeInsets.only(top: 9),
                          child: name,
                        ),
                      ),
                      Expanded(child: chips),
                    ],
                  )
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [name, const SizedBox(height: 6), chips],
                  ),
          );
        },
      );

  List<Widget> _chips(int group, Map<int, String> options) => [
        for (final MapEntry(key: option, value: label) in options.entries)
          ChipButton(
            label: label,
            selected: widget.filter.has(group, option),
            onTap: () => widget.onChange(widget.filter.toggle(group, option)),
          ),
      ];

  @override
  Widget build(BuildContext context) {
    final filter = widget.filter;
    final spoken = filter.options[LibraryFilter.language]?.firstOrNull;
    final known = spoken != null && spoken >= 0 && spoken < _languages.length;
    final tags = filter.options[LibraryFilter.tags] ?? const [];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          height: 40,
          margin: const EdgeInsets.only(bottom: 14),
          padding: const EdgeInsets.symmetric(horizontal: 14),
          decoration: BoxDecoration(
            color: C.surfaceContainerHigh,
            borderRadius: BorderRadius.circular(S.full),
          ),
          child: Row(
            children: [
              SymbolIcon('search', size: 19, color: C.onSurfaceVariant),
              const SizedBox(width: 10),
              Expanded(
                child: TextField(
                  controller: _text,
                  style: gs(14, color: C.onSurface),
                  onChanged: (text) => widget.onChange(filter.named(text)),
                  decoration: InputDecoration.collapsed(
                    hintText: tr('Part of the name'),
                    hintStyle: gs(14, color: C.onSurfaceVariant),
                  ),
                ),
              ),
            ],
          ),
        ),
        _row('State', _chips(LibraryFilter.state, LibraryFilter.states)),
        _row('Players', _chips(LibraryFilter.features, LibraryFilter.players)),
        _row('Features', _chips(LibraryFilter.features, LibraryFilter.extras)),
        _row(
          'Hardware',
          _chips(LibraryFilter.features, LibraryFilter.hardware),
        ),
        _row('Genres', _chips(LibraryFilter.tags, LibraryFilter.genres)),
        _row('Tags', [
          ..._chips(LibraryFilter.tags, {
            for (final tag in _tags) tag: _tagNames[tag] ?? 'Tag $tag',
          }),
          ChipButton(label: 'Add a tag…', selected: false, onTap: _addTag),
          if (tags.length > 1)
            ChipButton(
              label: filter.any.contains(LibraryFilter.tags)
                  ? 'One genre or tag is enough'
                  : 'All genres and tags have to fit',
              selected: filter.any.contains(LibraryFilter.tags),
              onTap: () => widget.onChange(filter.accept(
                LibraryFilter.tags,
                !filter.any.contains(LibraryFilter.tags),
              )),
            ),
        ]),
        _row('Friends', [
          ..._chips(LibraryFilter.friends, {
            for (final friend in _friends)
              friend: '${shelves.friends[friend] ?? 'Friend $friend'}'
                  '${shelves.hidesGames(friend) ? ' (games are private)' : ''}',
          }),
          ChipButton(
            label: 'Also has it…',
            selected: false,
            onTap: _addFriend,
          ),
        ]),
        _row('Language', [
          ChoiceButton(
            options: [_anyLanguage, ..._languages],
            value: known ? _languages[spoken] : _anyLanguage,
            onChange: (name) => widget.onChange(filter.choose(
              LibraryFilter.language,
              name == _anyLanguage ? null : _languages.indexOf(name),
            )),
            width: 220,
          ),
        ]),
      ],
    );
  }
}
