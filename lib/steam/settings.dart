part of '../steam.dart';

class _VdfToken {
  const _VdfToken(this.value, this.start, this.end);

  final String value;
  final int start;
  final int end;
}

List<_VdfToken> _vdfTokens(String line) {
  final out = <_VdfToken>[];
  var i = 0;
  while (i < line.length) {
    final c = line[i];
    if (c == ' ' || c == '\t' || c == '\r') {
      i += 1;
      continue;
    }
    if (c == '/' && i + 1 < line.length && line[i + 1] == '/') break;
    if (c == '{' || c == '}') {
      out.add(_VdfToken(c, i, i + 1));
      i += 1;
      continue;
    }
    if (c == '"') {
      final start = i;
      i += 1;
      final buffer = StringBuffer();
      while (i < line.length) {
        final ch = line[i];
        if (ch == '\\' && i + 1 < line.length) {
          final next = line[i + 1];
          if (next == '"' || next == '\\') {
            buffer.write(next);
            i += 2;
            continue;
          }
          if (next == 'n') {
            buffer.write('\n');
            i += 2;
            continue;
          }
          if (next == 't') {
            buffer.write('\t');
            i += 2;
            continue;
          }
          buffer.write(ch);
          i += 1;
          continue;
        }
        if (ch == '"') {
          i += 1;
          break;
        }
        buffer.write(ch);
        i += 1;
      }
      out.add(_VdfToken(buffer.toString(), start, i));
      continue;
    }
    final start = i;
    while (i < line.length && !' \t\r{}"'.contains(line[i])) {
      if (line[i] == '/' && i + 1 < line.length && line[i + 1] == '/') break;
      i += 1;
    }
    out.add(_VdfToken(line.substring(start, i), start, i));
  }
  return out;
}

class _VdfBlock {
  _VdfBlock({
    required this.path,
    required this.keyLine,
    required this.openLine,
    required this.indent,
  });

  final List<String> path;
  final int keyLine;
  final int openLine;
  int closeLine = -1;
  final String indent;
}

class _VdfKeyValue {
  const _VdfKeyValue({
    required this.path,
    required this.line,
    required this.keyToken,
    required this.valueToken,
    required this.value,
  });

  final List<String> path;
  final int line;
  final _VdfToken keyToken;
  final _VdfToken valueToken;
  final String value;
}

String _vdfPathKey(List<String> path) => path.join('\u0000');

class _VdfDoc {
  _VdfDoc(this.lines) {
    final stack = <String>[];
    String? pendingKey;
    var pendingIndent = '';
    var pendingLine = -1;
    for (var index = 0; index < lines.length; index++) {
      final raw = lines[index];
      final tokens = _vdfTokens(raw);
      if (tokens.isEmpty) continue;
      if (tokens.length == 1 && tokens[0].value == '}') {
        if (stack.isNotEmpty) {
          final block = blocks[_vdfPathKey(stack)];
          if (block != null) block.closeLine = index;
          stack.removeLast();
        }
        pendingKey = null;
        continue;
      }
      if (tokens.length == 1 && tokens[0].value == '{') {
        if (pendingKey != null) {
          final path = [...stack, pendingKey];
          final block = _VdfBlock(
            path: path,
            keyLine: pendingLine,
            openLine: index,
            indent: pendingIndent,
          );
          blocks[_vdfPathKey(path)] = block;
          blockList.add(block);
          stack.add(pendingKey);
          pendingKey = null;
        }
        continue;
      }
      if (tokens[0].value == '{' || tokens[0].value == '}') continue;
      if (tokens.length >= 2 && tokens[1].value == '{') {
        final path = [...stack, tokens[0].value];
        final block = _VdfBlock(
          path: path,
          keyLine: index,
          openLine: index,
          indent: _leadingWhitespace(raw),
        );
        blocks[_vdfPathKey(path)] = block;
        blockList.add(block);
        stack.add(tokens[0].value);
        pendingKey = null;
        continue;
      }
      if (tokens.length == 1) {
        pendingKey = tokens[0].value;
        pendingIndent = _leadingWhitespace(raw);
        pendingLine = index;
        continue;
      }
      final fullPath = [...stack, tokens[0].value];
      values[_vdfPathKey(fullPath)] = _VdfKeyValue(
        path: fullPath,
        line: index,
        keyToken: tokens[0],
        valueToken: tokens[1],
        value: tokens[1].value,
      );
      pendingKey = null;
    }
  }

  final List<String> lines;
  final blocks = <String, _VdfBlock>{};
  final blockList = <_VdfBlock>[];
  final values = <String, _VdfKeyValue>{};

  String? value(List<String> path) => values[_vdfPathKey(path)]?.value;
}

String _leadingWhitespace(String line) {
  final match = RegExp(r'^\s*').firstMatch(line);
  return match?.group(0) ?? '';
}

String _vdfEscape(String value) => value
    .replaceAll('\\', '\\\\')
    .replaceAll('"', '\\"')
    .replaceAll('\r', '')
    .replaceAll('\n', '\\n')
    .replaceAll('\t', '\\t');

String? readVdfValueText(String text, List<String> path) {
  return _VdfDoc(text.split('\n')).value(path);
}

String removeVdfValueText(String text, List<String> path) {
  final lines = text.split('\n');
  final doc = _VdfDoc(lines);
  final existing = doc.values[_vdfPathKey(path)];
  if (existing == null) return text;
  lines.removeAt(existing.line);
  return lines.join('\n');
}

String _vdfChildIndent(_VdfDoc doc, _VdfBlock block) {
  if (block.closeLine > block.openLine) {
    for (var i = block.openLine + 1; i < block.closeLine; i++) {
      final line = doc.lines[i];
      if (line.trim().isEmpty) continue;
      final indent = _leadingWhitespace(line);
      if (indent.length > block.indent.length) return indent;
    }
  }
  return '${block.indent}\t';
}

String setVdfValueText(String text, List<String> path, String value) {
  final crlf = text.contains('\r\n');
  final suffix = crlf ? '\r' : '';
  final lines = text.split('\n');
  final doc = _VdfDoc(lines);
  final key = _vdfPathKey(path);
  final existing = doc.values[key];
  if (existing != null) {
    final raw = lines[existing.line];
    final quoted = '"${_vdfEscape(value)}"';
    lines[existing.line] = raw.substring(0, existing.valueToken.start) +
        quoted +
        raw.substring(existing.valueToken.end);
    return lines.join('\n');
  }
  if (path.isEmpty) return text;
  final keyName = path.last;
  final blockPath = path.sublist(0, path.length - 1);
  var foundLength = 0;
  _VdfBlock? parent;
  for (var length = blockPath.length; length >= 1; length--) {
    final candidate = doc.blocks[_vdfPathKey(blockPath.sublist(0, length))];
    if (candidate != null && candidate.closeLine >= 0) {
      parent = candidate;
      foundLength = length;
      break;
    }
  }
  final missing = blockPath.sublist(foundLength);
  final baseIndent = parent == null ? '' : _vdfChildIndent(doc, parent);
  final inserted = <String>[];
  final indents = <String>[];
  var indent = baseIndent;
  for (final name in missing) {
    inserted.add('$indent"${_vdfEscape(name)}"$suffix');
    inserted.add('$indent{$suffix');
    indents.add(indent);
    indent = '$indent\t';
  }
  inserted.add(
    '$indent"${_vdfEscape(keyName)}"\t\t"${_vdfEscape(value)}"$suffix',
  );
  for (final closing in indents.reversed) {
    inserted.add('$closing}$suffix');
  }
  if (parent != null) {
    lines.insertAll(parent.closeLine, inserted);
  } else {
    if (lines.isNotEmpty && lines.last.trim().isEmpty) {
      lines.insertAll(lines.length - 1, inserted);
    } else {
      lines.addAll(inserted);
    }
  }
  return lines.join('\n');
}

String removeVdfBlockText(String text, List<String> path) {
  final lines = text.split('\n');
  final doc = _VdfDoc(lines);
  final block = doc.blocks[_vdfPathKey(path)];
  if (block == null || block.closeLine < 0) return text;
  lines.removeRange(block.keyLine, block.closeLine + 1);
  return lines.join('\n');
}

bool _vdfHasBlock(String text, List<String> path) {
  final doc = _VdfDoc(text.split('\n'));
  return doc.blocks.containsKey(_vdfPathKey(path));
}

class SteamProtonTool {
  const SteamProtonTool({required this.name, required this.displayName});

  final String name;
  final String displayName;
}

String _baseName(String path) => path.split(Platform.pathSeparator).last;

List<SteamProtonTool> scanSteamProtonTools(String root) {
  final tools = <String, SteamProtonTool>{};
  void add(String name, String displayName) {
    final cleanName = name.trim();
    final cleanDisplay = displayName.trim();
    if (cleanName.isEmpty || tools.containsKey(cleanName)) return;
    tools[cleanName] = SteamProtonTool(
      name: cleanName,
      displayName: cleanDisplay.isEmpty ? cleanName : cleanDisplay,
    );
  }

  final custom = Directory('$root/compatibilitytools.d');
  if (custom.existsSync()) {
    List<FileSystemEntity> entries;
    try {
      entries = custom.listSync(followLinks: true);
    } catch (_) {
      entries = const [];
    }
    for (final entry in entries) {
      if (entry is! Directory) continue;
      final manifest = File('${entry.path}/compatibilitytool.vdf');
      if (!manifest.existsSync()) continue;
      try {
        final doc = _VdfDoc(manifest.readAsStringSync().split('\n'));
        String? name;
        for (final block in doc.blockList) {
          if (block.path.length == 3 &&
              block.path[0] == 'compatibilitytools' &&
              block.path[1] == 'compat_tools') {
            name = block.path[2];
            break;
          }
        }
        name ??= _baseName(entry.path);
        final display = doc.value([
              'compatibilitytools',
              'compat_tools',
              name,
              'display_name',
            ]) ??
            name;
        add(name, display);
      } catch (_) {}
    }
  }

  final common = Directory('$root/steamapps/common');
  if (common.existsSync()) {
    List<FileSystemEntity> entries;
    try {
      entries = common.listSync(followLinks: true);
    } catch (_) {
      entries = const [];
    }
    for (final entry in entries) {
      if (entry is! Directory) continue;
      final base = _baseName(entry.path);
      final lower = base.toLowerCase();
      if (!lower.startsWith('proton')) continue;
      if (!File('${entry.path}/proton').existsSync()) continue;
      if (lower.contains('experimental')) {
        add('proton_experimental', 'Proton Experimental');
        continue;
      }
      final match = RegExp(r'proton\s+(\d+)').firstMatch(lower);
      if (match != null) {
        add('proton_${match.group(1)}', base);
      }
    }
  }

  final list = tools.values.toList();
  list.sort(
    (a, b) => a.displayName.toLowerCase().compareTo(b.displayName.toLowerCase()),
  );
  return list;
}

class SteamGameLaunchSettings {
  const SteamGameLaunchSettings({
    this.proton,
    this.launchOptions = '',
  });

  final String? proton;
  final String launchOptions;
}

File? findSteamLocalConfig(String root) {
  final userdata = Directory('$root/userdata');
  if (!userdata.existsSync()) return null;
  File? best;
  DateTime? bestTime;
  List<FileSystemEntity> entries;
  try {
    entries = userdata.listSync(followLinks: false);
  } catch (_) {
    return null;
  }
  for (final entry in entries) {
    if (entry is! Directory) continue;
    if (int.tryParse(_baseName(entry.path)) == null) continue;
    final file = File('${entry.path}/config/localconfig.vdf');
    if (!file.existsSync()) continue;
    try {
      final modified = file.statSync().modified;
      if (bestTime == null || modified.isAfter(bestTime)) {
        best = file;
        bestTime = modified;
      }
    } catch (_) {}
  }
  return best;
}

List<String> _localConfigAppsPath(int appid) => [
      'UserLocalConfigStore',
      'Software',
      'Valve',
      'Steam',
      'apps',
      '$appid',
    ];

List<String> _compatMappingPath(int appid) => [
      'InstallConfigStore',
      'Software',
      'Valve',
      'Steam',
      'CompatToolMapping',
      '$appid',
    ];

Future<String> selectedSteamRoot() async {
  final config = await loadConfig();
  if (config.startup.steamSource == steamSourceExisting) {
    final root = findExistingSteamRoot();
    if (root == null) {
      throw PlatformExceptionText('Installed Steam was not found.');
    }
    return root;
  }
  final root = steamClient.home.path;
  if (!await File('$root/steam.sh').exists()) {
    throw PlatformExceptionText(
      'Tintcade Steam is not ready. Start a Steam game once.',
    );
  }
  return root;
}

Future<SteamGameLaunchSettings> readSteamGameLaunchSettings(
  int appid, {
  String? root,
}) async {
  final base = root ?? await selectedSteamRoot();
  String? proton;
  final configFile = File('$base/config/config.vdf');
  if (await configFile.exists()) {
    try {
      final text = await configFile.readAsString();
      final value = readVdfValueText(
        text,
        [..._compatMappingPath(appid), 'name'],
      );
      if (value != null && value.trim().isNotEmpty) proton = value.trim();
    } catch (_) {}
  }
  var launchOptions = '';
  final local = findSteamLocalConfig(base);
  if (local != null) {
    try {
      final text = await local.readAsString();
      launchOptions = readVdfValueText(
            text,
            [..._localConfigAppsPath(appid), 'LaunchOptions'],
          ) ??
          '';
    } catch (_) {}
  }
  return SteamGameLaunchSettings(
    proton: proton,
    launchOptions: launchOptions,
  );
}

Future<void> setSteamOverlayEnabled(
  int appid,
  bool enabled, {
  String? root,
}) async {
  final base = root ?? await selectedSteamRoot();
  final local = findSteamLocalConfig(base);
  if (local == null) return;
  final text = await local.readAsString();
  final path = [
    'UserLocalConfigStore',
    'apps',
    '$appid',
    'OverlayAppEnable',
  ];
  final wanted = enabled ? '1' : '0';
  if (readVdfValueText(text, path) == wanted) return;
  final next = setVdfValueText(text, path, wanted);
  if (next != text) await _writeSteamText(local, next);
}

Future<void> _writeSteamText(File file, String content) async {
  final temp = File('${file.path}.tintcade.tmp');
  await temp.writeAsString(content, flush: true);
  await temp.rename(file.path);
}

const _steamToastValues = {
  'DisableAllToasts': '1',
  'DisableToastsInGame': '1',
  'PlaySoundOnToast': '0',
};

List<String> _steamToastPath(String key) => [
      'UserRoamingConfigStore',
      key,
    ];

List<File> _steamSharedConfigFiles(String root) {
  final out = <File>[];
  final userdata = Directory('$root/userdata');
  if (!userdata.existsSync()) return out;
  try {
    for (final entry in userdata.listSync(followLinks: false)) {
      if (entry is! Directory) continue;
      if (int.tryParse(_baseName(entry.path)) == null) continue;
      final file = File('${entry.path}/7/remote/sharedconfig.vdf');
      if (file.existsSync()) out.add(file);
    }
  } catch (_) {}
  return out;
}

Future<void> disableSteamToastsTemporarily(String root, File backupFile) async {
  final files = _steamSharedConfigFiles(root);
  if (files.isEmpty) return;
  final backup = <String, Map<String, String?>>{};
  for (final file in files) {
    try {
      final text = await file.readAsString();
      backup[file.path] = {
        for (final key in _steamToastValues.keys)
          key: readVdfValueText(text, _steamToastPath(key)),
      };
      var next = text;
      for (final entry in _steamToastValues.entries) {
        next = setVdfValueText(next, _steamToastPath(entry.key), entry.value);
      }
      if (next != text) await _writeSteamText(file, next);
    } catch (_) {}
  }
  if (backup.isEmpty) return;
  try {
    await backupFile.parent.create(recursive: true);
    await _writeSteamText(
      backupFile,
      const JsonEncoder.withIndent('  ').convert({'toasts': backup}),
    );
  } catch (_) {}
}

Future<void> restoreSteamToastsTemporarily(File backupFile) async {
  if (!await backupFile.exists()) return;
  Map<String, dynamic>? backup;
  try {
    final raw = jsonDecode(await backupFile.readAsString());
    if (raw is Map && raw['toasts'] is Map) {
      backup = Map<String, dynamic>.from(raw['toasts'] as Map);
    }
  } catch (_) {}
  if (backup != null) {
    for (final entry in backup.entries) {
      final file = File(entry.key);
      if (!await file.exists()) continue;
      final original = entry.value is Map
          ? Map<String, dynamic>.from(entry.value as Map)
          : const <String, dynamic>{};
      try {
        var text = await file.readAsString();
        for (final key in _steamToastValues.keys) {
          final path = _steamToastPath(key);
          final value = original[key];
          if (value is String) {
            text = setVdfValueText(text, path, value);
          } else {
            text = removeVdfValueText(text, path);
          }
        }
        await _writeSteamText(file, text);
      } catch (_) {}
    }
  }
  try {
    await backupFile.delete();
  } catch (_) {}
}

const _steamWebHelperValues = {
  'LibraryLowPerfMode': '1',
  'LibraryLowBandwidthMode': '1',
  'LibraryDisableCommunityContent': '1',
};

Map<String, List<String>> _steamWebHelperPaths() => {
  'LibraryLowPerfMode': ['UserLocalConfigStore', 'LibraryLowPerfMode'],
  'LibraryLowBandwidthMode': ['UserLocalConfigStore', 'LibraryLowBandwidthMode'],
  'LibraryDisableCommunityContent': [
    'UserLocalConfigStore',
    'LibraryDisableCommunityContent',
  ],
};

Future<void> disableSteamWebHelperSettingsTemporarily(
  String root,
  File backupFile,
) async {
  final file = findSteamLocalConfig(root);
  if (file == null) return;
  try {
    final text = await file.readAsString();
    final paths = _steamWebHelperPaths();
    final backup = <String, String?>{};
    for (final entry in paths.entries) {
      backup[entry.key] = readVdfValueText(text, entry.value);
    }
    await backupFile.parent.create(recursive: true);
    await _writeSteamText(
      backupFile,
      jsonEncode({'file': file.path, 'values': backup}),
    );
    var next = text;
    for (final entry in paths.entries) {
      next = setVdfValueText(
        next,
        entry.value,
        _steamWebHelperValues[entry.key] ?? '1',
      );
    }
    if (next != text) await _writeSteamText(file, next);
  } catch (_) {}
}

Future<void> restoreSteamWebHelperSettingsTemporarily(File backupFile) async {
  if (!await backupFile.exists()) return;
  try {
    final raw = jsonDecode(await backupFile.readAsString());
    final path = raw is Map && raw['file'] is String ? raw['file'] as String : null;
    final values = raw is Map && raw['values'] is Map
        ? Map<String, dynamic>.from(raw['values'] as Map)
        : null;
    if (path != null && values != null) {
      final file = File(path);
      if (await file.exists()) {
        var text = await file.readAsString();
        final paths = _steamWebHelperPaths();
        for (final entry in paths.entries) {
          final value = values[entry.key];
          if (value is String) {
            text = setVdfValueText(text, entry.value, value);
          } else {
            text = removeVdfValueText(text, entry.value);
          }
        }
        await _writeSteamText(file, text);
      }
    }
  } catch (_) {}
  try {
    await backupFile.delete();
  } catch (_) {}
}

Future<void> saveSteamGameLaunchSettings(
  int appid, {
  required String? proton,
  required String launchOptions,
  String? root,
  bool checkRunning = true,
}) async {
  final base = root ?? await selectedSteamRoot();
  if (checkRunning && _steamProcessRunning()) {
    throw PlatformExceptionText(
      'Close Steam first to change Proton or launch options.',
    );
  }
  final options = launchOptions.trim();
  final local = findSteamLocalConfig(base);
  if (local == null) {
    throw PlatformExceptionText('Start Steam once, then try again.');
  }
  final localText = await local.readAsString();
  final optionsPath = [..._localConfigAppsPath(appid), 'LaunchOptions'];
  final currentOptions = readVdfValueText(localText, optionsPath);
  if (options.isNotEmpty || currentOptions != null) {
    final nextLocal = setVdfValueText(localText, optionsPath, options);
    if (nextLocal != localText) await _writeSteamText(local, nextLocal);
  }
  final configFile = File('$base/config/config.vdf');
  if (proton == null || proton.trim().isEmpty) {
    if (await configFile.exists()) {
      final text = await configFile.readAsString();
      final next = removeVdfBlockText(text, _compatMappingPath(appid));
      if (next != text) await _writeSteamText(configFile, next);
    }
    return;
  }
  if (!await configFile.exists()) {
    throw PlatformExceptionText('Start Steam once, then try again.');
  }
  final text = await configFile.readAsString();
  final blockPath = _compatMappingPath(appid);
  final namePath = [...blockPath, 'name'];
  var next = text;
  if (_vdfHasBlock(text, blockPath)) {
    next = setVdfValueText(text, namePath, proton.trim());
  } else {
    next = setVdfValueText(next, namePath, proton.trim());
    next = setVdfValueText(next, [...blockPath, 'config'], '');
    next = setVdfValueText(next, [...blockPath, 'priority'], '250');
  }
  if (next != text) await _writeSteamText(configFile, next);
}
