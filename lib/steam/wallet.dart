part of '../steam.dart';

class SteamWallet {
  const SteamWallet({
    required this.balance,
    required this.country,
    this.seenAt,
  });

  /// Formatted with its currency, such as "12.34 EUR".
  final String balance;
  final String country;

  /// Set when this is an earlier balance and Steam could not be asked now.
  final DateTime? seenAt;
}

SteamWallet parseAureliaWallet(String body) {
  final map = _asMap(_decodeJson(body));
  final balance = _aureliaText(map['formatted']);
  if (balance == null) {
    throw PlatformExceptionText('Steam sent an unexpected wallet reply.');
  }
  return SteamWallet(
    balance: balance,
    country: _aureliaText(map['country']) ?? '',
  );
}

File _walletsFile() => File('${configDir().path}/steam-wallets.json');

Future<Map<String, dynamic>> _seenWallets() async {
  try {
    return _asMap(jsonDecode(await _walletsFile().readAsString()));
  } catch (_) {
    return {};
  }
}

/// The wallet of the account Steam is signed in to, or null when it was never
/// known. Steam's files do not hold it, so the running Steam is asked; the last
/// answer is kept for when it is closed.
Future<SteamWallet?> steamWallet() async {
  final id = (await steamAccount())?.id;
  if (id == null) return null;
  final seen = await _seenWallets();
  final last = _asMap(seen[id]);
  final now = await _serviceWallet() ??
      await _sessionWallet(id) ??
      await _askSteamWallet(id);
  if (now == null) {
    final balance = _nonEmpty(last['balance']);
    return balance == null
        ? null
        : SteamWallet(
            balance: balance,
            country: '${last['country'] ?? ''}',
            seenAt: DateTime.fromMillisecondsSinceEpoch(
              _asInt(last['seenAt']) ?? 0,
            ),
          );
  }
  final country =
      now.country.isEmpty ? '${last['country'] ?? ''}' : now.country;
  seen[id] = {
    'balance': now.balance,
    'country': country,
    'seenAt': DateTime.now().millisecondsSinceEpoch,
  };
  try {
    await _walletsFile().parent.create(recursive: true);
    await _walletsFile().writeAsString(jsonEncode(seen));
  } on FileSystemException {
    // Only means it is asked for again next time.
  }
  return SteamWallet(balance: now.balance, country: country);
}

Future<SteamWallet?> _serviceWallet() async {
  try {
    return await steamServiceWallet();
  } catch (_) {
    return null;
  }
}

Future<SteamWallet?> _askSteamWallet(String id) async {
  final ui = await _runningSteamUi();
  if (ui == null) return null;
  try {
    return parseSteamUiWallet(
      await ui.run('''
const user = window.App?.GetCurrentUser?.();
return {id: user?.strSteamID, balance: user?.strAccountBalance};
'''),
      id,
    );
  } catch (_) {
    return null;
  } finally {
    unawaited(ui.close());
  }
}

/// Null unless the answer is about [id]: Steam may be switching accounts.
SteamWallet? parseSteamUiWallet(Object? answer, String id) {
  final user = _asMap(answer);
  final balance = _nonEmpty(user['balance']);
  if (user['id'] != id || balance == null) return null;
  return SteamWallet(balance: balance, country: '');
}

Future<SteamWallet?> _sessionWallet(String id) async {
  final dir = await _savedSession(id);
  if (dir == null) return null;
  try {
    return parseAureliaWallet(await _runAurelia(['wallet'], configDir: dir));
  } catch (_) {
    return null;
  }
}
