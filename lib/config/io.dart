part of '../config.dart';

StartupConfig? _chosen;

Config _forThisDevice(Config config) {
  if (!steamIsTheSystem) return config;
  _chosen = config.startup;
  return config.copyWith(
    startup: config.startup.copyWith(
      steamSource: 'existing',
      steamPromptDone: true,
      steamWebHelperOff: ownSession && config.startup.steamWebHelperOff,
    ),
  );
}

Config _asChosen(Config config) {
  if (!steamIsTheSystem) return config;
  final chosen = _chosen ?? Config.defaultConfig.startup;
  return config.copyWith(
    startup: config.startup.copyWith(
      steamSource: chosen.steamSource,
      steamPromptDone: chosen.steamPromptDone,
      steamWebHelperOff: ownSession
          ? config.startup.steamWebHelperOff
          : chosen.steamWebHelperOff,
    ),
  );
}

Future<Config> loadConfig() async => _forThisDevice(await _readConfig());

Future<Config> _readConfig() async {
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
  final normalized = normalizeConfig(_asChosen(config).toJson());
  final path = configFile();
  final json = const JsonEncoder.withIndent('  ').convert(normalized.toJson());
  await inTurn(path.path, () => replaceFile(path, '$json\n'));
  return _forThisDevice(normalized);
}
