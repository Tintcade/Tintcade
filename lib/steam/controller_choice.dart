part of '../steam.dart';

/// Where a game's controller layout comes from.
enum LayoutKind { automatic, own, template, workshop }

/// The [id] is a file name for a template, and the number of the published file
/// for one of the workshop, which official layouts are too.
typedef LayoutChoice = ({LayoutKind kind, String id});

typedef LayoutOffer = ({
  LayoutChoice choice,
  String title,
  String text,

  /// How many use it, 0 when unknown.
  int users,

  /// Where its content is, empty when Steam keeps that to itself.
  String url,
});

const automaticLayout = (kind: LayoutKind.automatic, id: '');

/// Steam's names for controllers, and people's.
const steamControllers = {
  'controller_xbox360': 'Xbox 360',
  'controller_xboxone': 'Xbox One and Series',
  'controller_ps4': 'PlayStation 4',
  'controller_ps5': 'PlayStation 5',
  'controller_ps5_edge': 'DualSense Edge',
  'controller_ps3': 'PlayStation 3',
  'controller_switch_pro': 'Switch Pro',
  'controller_switch_joycon_left': 'Joy-Con, left',
  'controller_switch_joycon_right': 'Joy-Con, right',
  'controller_neptune': 'Steam Deck',
  'controller_steamcontroller_gordon': 'Steam Controller',
  'controller_generic': 'Another gamepad',
  'controller_mobile_touch': 'Steam Link on a phone',
};

/// Controller layouts of games, in the files where Steam keeps them. A running
/// Steam only offers a window to change them, and reads the files when a
/// controller connects, so it is closed for a change and started again.
class ControllerLayouts {
  const ControllerLayouts(
    this.root,
    this.account, {
    this.call = SteamService.call,
    this.fetch = _fetchLayout,
    this.whileClosed,
  });

  /// Null while nobody is signed in to Steam.
  static Future<ControllerLayouts?> open() async {
    final root = await _currentSteamRoot();
    final account = root == null ? null : activeSteamLocalAccount(root).accountId;
    return account == null ? null : ControllerLayouts(root!, account);
  }

  final String root;

  /// The number of its folder.
  final String account;
  final SteamServiceCall call;
  final Future<String> Function(Uri url) fetch;

  /// Runs a change while Steam cannot write the same files.
  final Future<void> Function(Future<void> Function() change)? whileClosed;

  static const _workshopApp = 241100;
  static const pageSize = 20;

  /// Published files of this kind are controller layouts.
  static const _layoutFiles = 15;

  String get _folder =>
      '$root/steamapps/common/Steam Controller Configs/$account/config';

  File _choices(String type) => File('$_folder/configset_$type.vdf');
  File _own(int appid, String type) => File('$_folder/$appid/$type.vdf');

  /// The controllers used so far, the last one first.
  Future<List<String>> controllers() async {
    final found = <(DateTime, String)>[];
    try {
      await for (final file in Directory(_folder).list()) {
        final name = file.uri.pathSegments.last;
        final type = RegExp(r'^configset_(controller_\w+)\.vdf$')
            .firstMatch(name)
            ?.group(1);
        if (type == null || !steamControllers.containsKey(type)) continue;
        found.add(((await file.stat()).modified, type));
      }
    } on FileSystemException {
      // No controller yet.
    }
    if (found.isEmpty) {
      return steamControllers.keys
          .where((type) => type != 'controller_mobile_touch')
          .toList();
    }
    found.sort((a, b) => b.$1.compareTo(a.$1));
    return [for (final (_, type) in found) type];
  }

  /// Steam keeps a choice for one kind of controller, or for a single one when
  /// several of a kind are connected. The latter names the maker's number.
  Future<List<File>> _single(String type) async {
    final makers = {
      'controller_xbox': '45e',
      'controller_ps': '54c',
      'controller_switch': '57e',
      'controller_neptune': '28de',
      'controller_steamcontroller': '28de',
      'controller_mobile': 'MT',
    };
    final maker = makers.entries
        .where((entry) => type.startsWith(entry.key))
        .firstOrNull
        ?.value;
    final files = <File>[];
    try {
      await for (final file in Directory(_folder).list()) {
        final of = RegExp(r'^configset_([0-9a-fA-F]+|MT)-.*\.vdf$')
            .firstMatch(file.uri.pathSegments.last)
            ?.group(1);
        if (file is! File || of == null) continue;
        if (maker == null ? !makers.containsValue(of) : of == maker) {
          files.add(file);
        }
      }
    } on FileSystemException {
      // None.
    }
    return files;
  }

  static List<String> _path(int appid) => ['controller_config', '$appid'];

  Future<LayoutChoice?> _choiceIn(File file, int appid) async {
    final String text;
    try {
      text = await file.readAsString();
    } on FileSystemException {
      return null;
    }
    String? value(String key) =>
        _nonEmpty(readVdfValueText(text, [..._path(appid), key]));
    if (value('workshop') case final id? when id != '0') {
      return (kind: LayoutKind.workshop, id: id);
    }
    if (value('template') case final name?) {
      return (kind: LayoutKind.template, id: name);
    }
    if (value('autosave') == '1') return (kind: LayoutKind.own, id: '');
    return null;
  }

  Future<LayoutChoice> current(int appid, String type) async {
    for (final file in [...await _single(type), _choices(type)]) {
      if (await _choiceIn(file, appid) case final choice?) return choice;
    }
    return automaticLayout;
  }

  /// The one made by changing buttons, in Steam or here.
  Future<LayoutOffer?> own(int appid, String type) async {
    if (!await _own(appid, type).exists()) return null;
    return (
      choice: (kind: LayoutKind.own, id: ''),
      title: 'Your own layout',
      text: 'Made by changing buttons.',
      users: 0,
      url: '',
    );
  }

  Directory get _templates => Directory('$root/controller_base/templates');

  /// Steam's own layouts for any game. Some come twice under two file names,
  /// which only [all] keeps.
  Future<List<LayoutOffer>> templates(String type, {bool all = false}) async {
    final offers = <LayoutOffer>[];
    final seen = <String>{};
    try {
      await for (final file in _templates.list()) {
        final name = file.uri.pathSegments.last;
        if (file is! File || !name.endsWith('.vdf')) continue;
        if (type == 'controller_steamcontroller_gordon'
            ? name.startsWith('controller_')
            : !name.startsWith('${type}_')) {
          continue;
        }
        try {
          final layout = ControllerLayout(await file.readAsString());
          final source = layout.source;
          final buttons = source.substring(max(0, source.indexOf('"group"')));
          if (!seen.add('${layout.title}\n$buttons') && !all) continue;
          offers.add((
            choice: (kind: LayoutKind.template, id: name),
            title: layout.title.isEmpty ? 'Template' : layout.title,
            text: layout.description,
            users: 0,
            url: '',
          ));
        } on FormatException {
          // Not one.
        }
      }
    } on FileSystemException {
      // This Steam has none.
    }
    return offers..sort((a, b) => a.title.compareTo(b.title));
  }

  /// Whose layouts also work on a controller.
  static List<String> _like(String type) => switch (type) {
        'controller_xbox360' ||
        'controller_xboxone' =>
          const ['controller_xbox360', 'controller_xboxone'],
        'controller_ps4' ||
        'controller_ps5' ||
        'controller_ps5_edge' =>
          const ['controller_ps4', 'controller_ps5', 'controller_ps5_edge'],
        _ => [type],
      };

  LayoutOffer? _offer(ProtoFields file, String fallback) {
    if (file.number(1) != 1 || file.number(2) == 0) return null;
    final title = file.text(16).trim();
    final text = file.text(18).trim();
    return (
      choice: (kind: LayoutKind.workshop, id: '${file.number(2)}'),
      // Those with a # are names only Steam knows.
      title: title.isEmpty || title.startsWith('#') ? fallback : title,
      text: text.startsWith('#') ? '' : text,
      users: file.number(39),
      url: file.text(10),
    );
  }

  /// What the makers of the game suggest.
  Future<List<LayoutOffer>> official(int appid, String type) async {
    final files = await Isolate.run(() => _officialLayouts(root, appid));
    final like = _like(type);
    final ids = [
      for (final other in like)
        for (final MapEntry(:key, :value) in files.entries)
          if (value == other) key,
    ];
    return ids.isEmpty ? const [] : _details(ids, 'Official layout');
  }

  Future<List<LayoutOffer>> _details(List<String> ids, String fallback) async {
    final reply = await call('PublishedFile.GetDetails', {
      1: [for (final id in ids) SteamId(id)],
      8: true,
      15: true,
    });
    return [for (final file in reply.messages(1)) ?_offer(file, fallback)];
  }

  /// The layout of [choice], when it is not in one of the lists.
  Future<LayoutOffer?> find(int appid, String type, LayoutChoice choice) async =>
      switch (choice.kind) {
        LayoutKind.automatic => null,
        LayoutKind.own => await own(appid, type),
        LayoutKind.template => (await templates(type, all: true))
            .where((offer) => offer.choice == choice)
            .firstOrNull,
        LayoutKind.workshop =>
          (await _details([choice.id], 'Community layout')).firstOrNull,
      };

  /// What players made for the game, the most used first.
  Future<({int total, List<LayoutOffer> offers})> community(
    int appid,
    String type, {
    String search = '',
    int page = 1,
  }) async {
    final reply = await call('PublishedFile.QueryFiles', {
      // By how well it fits the text, or by how many use it.
      1: search.isEmpty ? 9 : 12,
      2: page,
      3: pageSize,
      5: _workshopApp,
      6: _like(type),
      8: false,
      if (search.isNotEmpty) 11: search,
      12: _layoutFiles,
      22: true,
      34: {1: 'app', 2: '$appid'},
      37: true,
      38: true,
    });
    return (
      total: reply.number(1),
      offers: [
        for (final file in reply.messages(2)) ?_offer(file, 'Layout'),
      ],
    );
  }

  /// Null when only Steam can show it.
  Future<ControllerLayout?> read(
    int appid,
    String type,
    LayoutOffer offer,
  ) async {
    final id = offer.choice.id;
    try {
      final text = switch (offer.choice.kind) {
        LayoutKind.automatic => null,
        LayoutKind.own => await _own(appid, type).readAsString(),
        LayoutKind.template =>
          await File('${_templates.path}/$id').readAsString(),
        LayoutKind.workshop => await _downloaded(id) ??
            (offer.url.isEmpty ? null : await fetch(Uri.parse(offer.url))),
      };
      final layout = text == null ? null : ControllerLayout(text);
      // Some for the first Steam Controller are written differently.
      return layout == null || layout.sets.isEmpty ? null : layout;
    } on FormatException {
      return null;
    } on FileSystemException {
      return null;
    }
  }

  /// Those that were in use are still where Steam put them.
  Future<String?> _downloaded(String id) async {
    try {
      final folder =
          Directory('$root/steamapps/workshop/content/$_workshopApp/$id');
      await for (final file in folder.list()) {
        if (file is File) return await file.readAsString();
      }
    } on FileSystemException {
      // Not one of them.
    }
    return null;
  }

  Future<void> use(int appid, String type, LayoutChoice choice) =>
      _closed(() => _choose(appid, type, choice));

  /// Makes [layout] the user's own for this game, and uses it.
  Future<void> save(int appid, String type, ControllerLayout layout) =>
      _closed(() async {
        final file = _own(appid, type);
        await _keep(file);
        await file.parent.create(recursive: true);
        await _writeSteamText(file, layout.source);
        await _choose(appid, type, (kind: LayoutKind.own, id: ''));
      });

  Future<void> _closed(Future<void> Function() change) async {
    if (whileClosed case final run?) return run(change);
    if (!_steamProcessRunning()) return change();
    if (_steamGameProcessRunning()) {
      throw PlatformExceptionText(
        'Close the game that is running first. Steam has to start again for this.',
      );
    }
    await _withSteamClosed(root, change);
  }

  Future<void> _choose(int appid, String type, LayoutChoice choice) async {
    // One for a single controller would win over this.
    for (final file in await _single(type)) {
      final text = await file.readAsString();
      final next = removeVdfBlockText(text, _path(appid));
      if (next == text) continue;
      await _keep(file);
      await _writeSteamText(file, next);
    }
    final file = _choices(type);
    final exists = await file.exists();
    if (!exists && choice.kind == LayoutKind.automatic) return;
    final text =
        exists ? await file.readAsString() : '"controller_config"\n{\n}\n';
    var next = removeVdfBlockText(text, _path(appid));
    final (key, value) = switch (choice.kind) {
      LayoutKind.automatic => ('', ''),
      LayoutKind.own => ('autosave', '1'),
      LayoutKind.template => ('template', choice.id),
      LayoutKind.workshop => ('workshop', choice.id),
    };
    if (key.isNotEmpty) {
      next = setVdfValueText(next, [..._path(appid), key], value);
    }
    if (next == text) return;
    await _keep(file);
    await file.parent.create(recursive: true);
    await _writeSteamText(file, next);
  }

  static const _kept = 5;

  /// Copies [file] before it changes, as the user may have made it by hand.
  Future<void> _keep(File file) async {
    if (!await file.exists()) return;
    final name = file.path
        .substring(_folder.length + 1)
        .replaceAll('/', '_');
    final folder = Directory('${configDir().path}/controller-layouts/$account');
    await folder.create(recursive: true);
    await file.copy(
      '${folder.path}/$name.${DateTime.now().millisecondsSinceEpoch}',
    );
    final old = [
      await for (final other in folder.list())
        if (other is File && other.uri.pathSegments.last.startsWith('$name.'))
          other,
    ]..sort((a, b) => b.path.compareTo(a.path));
    for (final file in old.skip(_kept)) {
      await file.delete();
    }
  }
}

/// The published files a game's makers named, with the controller of each.
Map<String, String> _officialLayouts(String root, int appid) {
  final found = <String, String>{};
  for (final file in _appInfoFiles(root)) {
    try {
      found.addAll(
        parseOfficialLayouts(file.readAsBytesSync(), appid),
      );
    } catch (_) {}
  }
  return found;
}

/// Reads them from one of the files [parseSteamAppInfo] reads.
Map<String, String> parseOfficialLayouts(Uint8List bytes, int appid) {
  final found = <String, String>{};
  _eachSteamApp(bytes, (_, app) {
    final layouts =
        _asMap(_asMap(app['config'])['steamcontrollerconfigdetails']);
    for (final MapEntry(:key, :value) in layouts.entries) {
      final layout = _asMap(value);
      final branches = '${layout['enabled_branches'] ?? 'default'}'.split(',');
      if (int.tryParse(key) == null || !branches.contains('default')) continue;
      found[key] = '${layout['controller_type']}'.toLowerCase();
    }
  }, wanted: (id) => id == appid);
  return found;
}

Future<String> _fetchLayout(Uri url) async {
  if (url.scheme != 'https' || !url.host.endsWith('.steamusercontent.com')) {
    throw const FormatException('Not from Steam');
  }
  final reply = await webGet(url, most: 2 * 1024 * 1024);
  if (reply.status != 200) throw const FormatException('Not there');
  return reply.text;
}

/// Steam's own window for a game's layout, for what Tintcade cannot change.
Future<void> openSteamLayouts(int appid) async {
  if (await steamBrowserOff()) throw PlatformExceptionText(_browserOffMessage);
  await steamClient._openIn(null, 'steam://controllerconfig/$appid', appid);
}
