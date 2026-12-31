import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';

import '../css.dart' show css;
import '../files.dart';
import '../paths.dart';
import '../platform.dart' show PlatformExceptionText, errorText;
import 'archive.dart';
import 'process.dart';

/// The version of the talk between Tintcade and its plugins.
const pluginApi = 1;

/// What a plugin can be, and how the user is told about it.
const pluginKinds = {
  'library': 'Adds games to your library, and starts, installs and removes them',
  'card': 'Shows a card on game pages, and learns which game you look at',
  'command': 'Adds commands to the quick search',
  'style': 'Changes how Tintcade looks',
};

typedef PluginCommandInfo = ({String id, String title, String detail});

class PluginManifest {
  const PluginManifest({
    required this.id,
    required this.name,
    required this.version,
    required this.provides,
    this.about = '',
    this.author = '',
    this.uses = const [],
    this.store = '',
    this.run = '',
    this.style = '',
    this.commands = const [],
    this.source = '',
  });

  factory PluginManifest.parse(String text) {
    final Object? raw;
    try {
      raw = jsonDecode(text);
    } on FormatException {
      throw PlatformExceptionText('Its manifest.json is not valid JSON.');
    }
    if (raw is! Map) throw PlatformExceptionText('Its manifest.json is empty.');
    String word(String key, [int most = 60]) {
      final value = raw is Map ? raw[key] : null;
      if (value is! String) return '';
      final clean = value.replaceAll(RegExp(r'[\x00-\x1f\x7f]'), ' ').trim();
      return clean.length > most ? clean.substring(0, most) : clean;
    }

    String path(String key) {
      final value = word(key, 200);
      if (value.isEmpty) return '';
      return safeEntryName(value) ??
          (throw PlatformExceptionText('Its "$key" is not a file.'));
    }

    List<String> words(String key) => [
          if (raw is Map && raw[key] is List)
            for (final item in raw[key] as List)
              if (item is String) item,
        ];

    final id = word('id', 80);
    if (!_ids.hasMatch(id)) {
      throw PlatformExceptionText(
        'Its id may only have small letters, digits, dots and dashes.',
      );
    }
    if (raw['api'] != pluginApi) {
      throw PlatformExceptionText('It is made for another version of Tintcade.');
    }
    final name = word('name');
    if (name.isEmpty) throw PlatformExceptionText('It has no name.');
    final provides = [
      for (final kind in words('provides').toSet())
        if (pluginKinds.containsKey(kind)) kind,
    ];
    if (provides.isEmpty) throw PlatformExceptionText('It does nothing.');
    final store = word('store', 24);
    final shown = store.isEmpty ? name : store;
    if (provides.contains('library') &&
        const {'steam', 'epic', 'epic games', 'local', 'all', 'favorites'}
            .contains(shown.toLowerCase())) {
      throw PlatformExceptionText('"$shown" is the name of another store.');
    }
    final run = path('run'), style = path('style');
    if (run.isEmpty && provides.any((kind) => kind != 'style')) {
      throw PlatformExceptionText('It does not say what to run.');
    }
    if (provides.contains('style') && !style.endsWith('.css')) {
      throw PlatformExceptionText('It does not say where its style is.');
    }
    return PluginManifest(
      source: text,
      id: id,
      name: name,
      version: word('version', 30),
      about: word('description', 300),
      author: word('author'),
      provides: provides,
      uses: [
        for (final use in words('uses').take(8))
          if (use.trim().isNotEmpty)
            use.trim().length > 80 ? use.trim().substring(0, 80) : use.trim(),
      ],
      store: shown,
      run: run,
      style: style,
      commands: [
        if (provides.contains('command') && raw['commands'] is List)
          for (final item in (raw['commands'] as List).take(30))
            if (item
                case {'id': final String id, 'title': final String title}
                when id.isNotEmpty && title.trim().isNotEmpty)
              (
                id: id,
                title: title.trim(),
                detail: item['detail'] is String ? item['detail'] as String : '',
              ),
      ],
    );
  }

  static final _ids = RegExp(r'^[a-z0-9][a-z0-9._-]{1,63}$');

  final String id;
  final String name;
  final String version;
  final String about;
  final String author;
  final List<String> provides;

  /// What it says it uses besides, in its own words. Nothing holds it to them.
  final List<String> uses;

  /// What its games are listed under.
  final String store;
  final String run;
  final String style;
  final List<PluginCommandInfo> commands;

  /// The text it was read from.
  final String source;
}

enum PluginState { off, on, changed, broken }

class Plugin {
  Plugin(this.folder, this.manifest, {this.error = ''});

  final Directory folder;

  /// Null when it could not be read.
  final PluginManifest? manifest;
  PluginState state = PluginState.off;

  /// Why it cannot be used, or what went wrong last.
  String error;

  PluginProcess? _process;

  /// How often it failed one after the other.
  int _failures = 0;

  String get id => folder.uri.pathSegments.lastWhere((part) => part.isNotEmpty);
  String get name => manifest?.name ?? id;
  bool get on => state == PluginState.on;
  /// Ends what it is doing.
  void stop() => _process?.kill();

  bool provides(String kind) =>
      on && (manifest?.provides.contains(kind) ?? false);
}

/// Everything a plugin's folder has in it, as one number. A plugin the user
/// allowed is only run while this stays the same.
Future<String> pluginFingerprint(Directory folder) async {
  final files = <String, File>{};
  var bytes = 0;
  await for (final entry in folder.list(recursive: true, followLinks: false)) {
    if (entry is Link) {
      throw PlatformExceptionText('It has a link to another place in it.');
    }
    if (entry is! File) continue;
    if ((await entry.stat()).type != FileSystemEntityType.file) {
      throw PlatformExceptionText('It has something else than files in it.');
    }
    files[entry.path.substring(folder.path.length)] = entry;
    bytes += await entry.length();
    if (files.length > pluginFiles || bytes > pluginBytes) {
      throw PlatformExceptionText('It is too large.');
    }
  }
  final all = StringBuffer();
  for (final path in files.keys.toList()..sort()) {
    final file = files[path]!;
    final hash = await sha256.bind(file.openRead()).first;
    final runs = (await file.stat()).mode & 0x40 != 0;
    all.write('${jsonEncode(path)} $runs $hash\n');
  }
  return '${sha256.convert(utf8.encode('$all'))}';
}

/// Keeps the plugins in the user's folder. None of them runs, or takes any
/// memory, before the user turned it on and something needs it.
class PluginHost extends ChangeNotifier {
  PluginHost({this.idle = const Duration(seconds: 6)});

  final Duration idle;
  List<Plugin> _all = const [];
  Map<String, String> _allowed = {};
  Future<void>? _loading;

  List<Plugin> get all => _all;
  Iterable<Plugin> which(String kind) =>
      _all.where((plugin) => plugin.provides(kind));

  static Directory dataDir() {
    if (configDirForTests case final dir?) return Directory('${dir.path}/data');
    final env = Platform.environment;
    final data = env['XDG_DATA_HOME'] ?? '${env['HOME'] ?? '.'}/.local/share';
    return Directory('$data/tintcade');
  }

  static Directory folder() => Directory('${dataDir().path}/plugins');
  static File _choices() => File('${configDir().path}/plugins.json');

  /// Looks at the folder, once unless [again].
  Future<void> load({bool again = false}) =>
      again || _loading == null ? _loading = _load() : _loading!;

  Future<void> _load() async {
    _allowed = await _readChoices();
    final found = <Plugin>[];
    try {
      final root = folder();
      if (await root.exists()) {
        await for (final entry in root.list(followLinks: false)) {
          // Those with a dot are being installed.
          if (entry is Directory &&
              !entry.uri.pathSegments
                  .lastWhere((part) => part.isNotEmpty)
                  .startsWith('.')) {
            found.add(await _read(entry));
          }
        }
      }
    } on FileSystemException {
      // Without the folder there are none.
    }
    final before = {for (final plugin in _all) plugin.id: plugin};
    for (final plugin in found) {
      if (plugin.manifest == null) {
        plugin.state = PluginState.broken;
      } else if (_allowed.containsKey(plugin.id)) {
        plugin.state = PluginState.on;
        await _check(plugin);
      }
      final old = before[plugin.id];
      if (old != null && plugin.on) {
        plugin
          .._process = old._process
          ..error = plugin.error.isEmpty ? old.error : plugin.error;
        old._process = null;
      }
    }
    for (final old in _all) {
      old._process?.kill();
    }
    found.sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    _all = found;
    await _applyStyles();
    notifyListeners();
  }

  static Future<PluginManifest> _manifest(Directory folder) async {
    final file = File('${folder.path}/manifest.json');
    // Reading a pipe would wait forever.
    if (await FileSystemEntity.type(file.path, followLinks: false) !=
        FileSystemEntityType.file) {
      throw PlatformExceptionText('It has no manifest.json.');
    }
    if (await file.length() > 256 * 1024) {
      throw PlatformExceptionText('Its manifest.json is too large.');
    }
    return PluginManifest.parse(await file.readAsString());
  }

  static Future<Plugin> _read(Directory folder) async {
    try {
      final manifest = await _manifest(folder);
      final plugin = Plugin(folder, manifest);
      if (plugin.id != manifest.id) {
        throw PlatformExceptionText('Its folder has to be called ${manifest.id}.');
      }
      return plugin;
    } on FileSystemException {
      return Plugin(folder, null, error: 'It has no manifest.json.');
    } catch (error) {
      return Plugin(folder, null, error: errorText(error));
    }
  }

  static Future<Map<String, String>> _readChoices() async {
    try {
      final raw = jsonDecode(await _choices().readAsString());
      return {
        if (raw is Map && raw['allowed'] is Map)
          for (final MapEntry(:key, :value) in (raw['allowed'] as Map).entries)
            if (key is String && value is String) key: value,
      };
    } catch (_) {
      return {};
    }
  }

  Future<void> _saveChoices() => inTurn(
        _choices().path,
        () => replaceFile(_choices(), '${jsonEncode({'allowed': _allowed})}\n'),
      );

  /// Whether it still is what the user allowed.
  Future<bool> _check(Plugin plugin) async {
    try {
      if (await pluginFingerprint(plugin.folder) == _allowed[plugin.id]) {
        return true;
      }
      plugin
        ..state = PluginState.changed
        ..error = 'It changed since you turned it on.';
    } catch (error) {
      plugin
        ..state = PluginState.changed
        ..error = errorText(error);
    }
    return false;
  }

  /// The same plugin, as it is known since the folder was looked at last.
  Plugin _current(Plugin plugin) =>
      _all.where((other) => other.id == plugin.id).firstOrNull ?? plugin;

  /// Turns it on, the way it is right now. Only after the user saw what it
  /// asks for.
  Future<void> allow(Plugin plugin) async {
    final manifest = plugin.manifest;
    if (manifest == null) throw PlatformExceptionText(plugin.error);
    final print = await pluginFingerprint(plugin.folder);
    if ((await _manifest(plugin.folder)).source != manifest.source) {
      await load(again: true);
      throw PlatformExceptionText('It changed just now. Look at it again.');
    }
    _allowed[plugin.id] = print;
    await _saveChoices();
    _current(plugin)
      ..state = PluginState.on
      ..error = ''
      .._failures = 0;
    await _applyStyles();
    notifyListeners();
  }

  Future<void> turnOff(Plugin plugin) async {
    plugin = _current(plugin);
    plugin._process?.kill();
    plugin
      .._process = null
      ..state = plugin.manifest == null ? PluginState.broken : PluginState.off
      ..error = plugin.manifest == null ? plugin.error : '';
    _allowed.remove(plugin.id);
    await _saveChoices();
    await _applyStyles();
    notifyListeners();
  }

  /// Deletes the plugin with what it kept for itself.
  Future<void> remove(Plugin plugin) async {
    await turnOff(plugin);
    for (final folder in [
      plugin.folder,
      if (plugin.manifest != null) _own(plugin.id),
    ]) {
      if (await folder.exists()) await folder.delete(recursive: true);
    }
    await load(again: true);
  }

  static Directory _own(String id) =>
      Directory('${dataDir().path}/plugin-data/$id');

  /// Copies a plugin from a folder or an archive. It is off until the user
  /// turns it on, unless it is just what was allowed before.
  Future<Plugin> install(String path) async {
    final root = folder();
    await root.create(recursive: true);
    final fresh = await root.createTemp('.new-');
    try {
      if (await FileSystemEntity.isDirectory(path)) {
        await _copy(Directory(path), fresh);
      } else {
        await unpackPlugin(File(path), fresh);
      }
      var from = fresh;
      if (!await File('${from.path}/manifest.json').exists()) {
        // Archives often have one folder with everything in it.
        final inside = await from.list(followLinks: false).toList();
        if (inside case [final Directory only]) from = only;
      }
      final known = await _manifest(from);
      for (final file in [known.run, known.style]) {
        if (file.isNotEmpty && !await File('${from.path}/$file').exists()) {
          throw PlatformExceptionText('It does not have the file $file.');
        }
      }
      if (known.run.isNotEmpty) {
        await Process.run('chmod', ['u+x', '${from.path}/${known.run}']);
      }
      final target = Directory('${root.path}/${known.id}');
      _all.where((plugin) => plugin.id == known.id).firstOrNull?._process
          ?.kill();
      if (await target.exists()) {
        final old = await target.rename('${fresh.path}-old');
        try {
          await from.rename(target.path);
        } catch (_) {
          await old.rename(target.path);
          rethrow;
        }
        await old.delete(recursive: true);
      } else {
        await from.rename(target.path);
      }
      await load(again: true);
      return _all.firstWhere((plugin) => plugin.id == known.id);
    } on FileSystemException catch (error) {
      throw PlatformExceptionText('Could not install it: ${error.message}');
    } finally {
      if (await fresh.exists()) await fresh.delete(recursive: true);
    }
  }

  static Future<void> _copy(Directory from, Directory to) async {
    if (!await File('${from.path}/manifest.json').exists()) {
      throw PlatformExceptionText('There is no manifest.json in this folder.');
    }
    var files = 0, bytes = 0;
    await for (final entry in from.list(recursive: true, followLinks: false)) {
      final path = entry.path.substring(from.path.length + 1);
      if (path == '.git' || path.startsWith('.git/')) continue;
      if (entry is Link) {
        throw PlatformExceptionText('The folder has links in it.');
      }
      if (entry is! File) continue;
      if ((await entry.stat()).type != FileSystemEntityType.file) {
        throw PlatformExceptionText('It has something else than files in it.');
      }
      bytes += await entry.length();
      if (++files > pluginFiles || bytes > pluginBytes) {
        throw PlatformExceptionText('The folder is too large.');
      }
      final copy = File('${to.path}/$path');
      await copy.parent.create(recursive: true);
      await entry.copy(copy.path);
    }
  }

  /// The styles of all that are on, which the user's own go over.
  Future<void> _applyStyles() async {
    final text = StringBuffer();
    for (final plugin in which('style')) {
      try {
        final file = File('${plugin.folder.path}/${plugin.manifest!.style}');
        if (await file.length() > 512 * 1024) {
          plugin.error = 'Its style is too large.';
          continue;
        }
        text.writeln(await file.readAsString());
      } on FileSystemException {
        plugin.error = 'Its style could not be read.';
      }
    }
    css.setPacks('$text'.trim());
  }

  /// Asks a plugin that is on. [asked] when the user waits for it; otherwise
  /// one that keeps failing is left alone.
  Future<Object?> call(
    Plugin plugin,
    String method,
    Map<String, Object?> params, {
    Duration limit = const Duration(seconds: 10),
    bool asked = false,
    void Function(double? fraction, String text)? onProgress,
  }) async {
    plugin = _current(plugin);
    if (!plugin.on || !_all.contains(plugin)) {
      throw PlatformExceptionText('${plugin.name} is turned off.');
    }
    if (!asked && plugin._failures >= 3) {
      throw PlatformExceptionText(plugin.error);
    }
    try {
      var process = plugin._process;
      if (process == null || !process.running) {
        if (!await _check(plugin)) {
          notifyListeners();
          throw PlatformExceptionText('${plugin.name}: ${plugin.error}');
        }
        // Someone else may have been faster.
        process = plugin._process;
        if (process == null || !process.running) {
          final own = _own(plugin.id);
          await own.create(recursive: true);
          process = plugin._process ??= PluginProcess(
            name: plugin.name,
            program: '${plugin.folder.path}/${plugin.manifest!.run}',
            folder: plugin.folder.path,
            environment: {'TINTCADE_PLUGIN_DATA': own.path},
            idle: idle,
          );
        }
      }
      final result = await process.call(
        method,
        params,
        limit: limit,
        onProgress: onProgress,
      );
      plugin._failures = 0;
      if (plugin.error.isNotEmpty) {
        plugin.error = '';
        notifyListeners();
      }
      return result;
    } catch (error) {
      plugin._failures++;
      final text = errorText(error);
      if (plugin.on && plugin.error != text) {
        plugin.error = text;
        notifyListeners();
      }
      rethrow;
    }
  }

  /// Ends all of them, as when Tintcade closes.
  void stop() {
    for (final plugin in _all) {
      plugin._process?.kill();
    }
  }
}

/// Changed by tests.
PluginHost plugins = PluginHost();
