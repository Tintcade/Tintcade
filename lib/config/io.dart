part of '../config.dart';

Future<Config> loadConfig() async {
  final path = configFile();
  String text;
  try {
    text = await path.readAsString();
  } on FileSystemException catch (e) {
    if (e.osError?.errorCode == 2 || !await path.exists()) {
      return Config.defaultConfig;
    }
    return Config.defaultConfig;
  }
  try {
    return normalizeConfig(jsonDecode(text));
  } catch (_) {
    try {
      final backup = File(path.path.replaceFirst(
        RegExp(r'\.json$'),
        '.invalid.json',
      ));
      await path.copy(backup.path);
    } catch (_) {}
    return Config.defaultConfig;
  }
}

Future<Config> saveConfig(Config config) async {
  final normalized = normalizeConfig(config.toJson());
  final path = configFile();
  await path.parent.create(recursive: true);
  final json = const JsonEncoder.withIndent('  ').convert(normalized.toJson());
  final temp = File(path.path.replaceFirst(RegExp(r'\.json$'), '.json.tmp'));
  await temp.writeAsString('$json\n');
  await temp.rename(path.path);
  return normalized;
}
