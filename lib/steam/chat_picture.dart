part of '../steam.dart';

/// Steam's own chat takes no bigger ones either.
const _maxPicture = 30 * 1024 * 1024;

/// Steam keeps the user's artwork here. It belongs to no game.
const _pictureApp = 767;

/// What kind of picture [bytes] are, by how they begin.
String? steamPictureType(List<int> bytes) {
  bool at(int start, List<int> wanted) =>
      bytes.length >= start + wanted.length &&
      wanted.indexed.every((entry) => bytes[start + entry.$1] == entry.$2);
  if (at(0, [0x89, 0x50, 0x4e, 0x47])) return 'png';
  if (at(0, [0xff, 0xd8, 0xff])) return 'jpeg';
  if (at(0, [0x47, 0x49, 0x46, 0x38])) return 'gif';
  if (at(0, [0x52, 0x49, 0x46, 0x46]) && at(8, [0x57, 0x45, 0x42, 0x50])) {
    return 'webp';
  }
  return null;
}

typedef SendPicturePart = Future<int> Function(
  Uri url,
  Map<String, String> headers,
  Uint8List bytes,
);

Future<int> _putPicture(
  Uri url,
  Map<String, String> headers,
  Uint8List bytes,
) async {
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 15);
  try {
    final request = await client.putUrl(url);
    request.followRedirects = false;
    headers.forEach(request.headers.set);
    request.contentLength = bytes.length;
    request.add(bytes);
    final reply = await request.close().timeout(const Duration(minutes: 3));
    await reply.drain<void>();
    return reply.statusCode;
  } finally {
    client.close(force: true);
  }
}

/// Gives a picture to Steam, as the user the running Steam is signed in as, and
/// returns its address. Whoever has the address can see it, as with every
/// picture in Steam's chat.
Future<String> uploadSteamPicture(
  Uint8List bytes, {
  SteamServiceCall call = SteamService.call,
  SendPicturePart put = _putPicture,
}) async {
  final type = steamPictureType(bytes);
  if (type == null) {
    throw PlatformExceptionText('Choose a PNG, JPEG, GIF or WebP picture.');
  }
  if (bytes.length > _maxPicture) {
    throw PlatformExceptionText('Steam takes pictures up to 30 MB.');
  }
  final hash = sha1.convert(bytes).toString();
  final begun = await call('Cloud.BeginUGCUpload', {
    1: _pictureApp,
    2: bytes.length,
    // The name of the user's file is nobody's business.
    3: '${hash.substring(0, 16)}.${type == 'jpeg' ? 'jpg' : type}',
    4: hash,
    5: 'image/$type',
    6: true,
    7: _unixNow(),
  });
  final id = begun.number(2);
  final host = begun.text(4);
  final path = begun.text(5);
  if (id == 0 || !RegExp(r'^[A-Za-z0-9.-]+$').hasMatch(host)) {
    throw PlatformExceptionText('Steam did not take the picture.');
  }
  var sent = false;
  try {
    final status = await put(
      Uri.parse('https://$host${path.startsWith('/') ? '' : '/'}$path'),
      {
        for (final header in begun.messages(7))
          if (!const {'host', 'content-length'}
              .contains(header.text(1).toLowerCase()))
            header.text(1): header.text(2),
      },
      bytes,
    );
    sent = status >= 200 && status < 300;
    if (!sent) logOverlay('chat picture: status $status');
  } on IOException catch (error) {
    logOverlay('chat picture: ${error.runtimeType}');
  } on TimeoutException {
    // Told to Steam below.
  }
  final kept = await call('Cloud.CommitUGCUpload', {
    1: sent,
    2: _pictureApp,
    3: SteamId('$id'),
  });
  if (!sent || kept.number(1) == 0) {
    throw PlatformExceptionText('The picture did not reach Steam.');
  }
  final details = await call('Cloud.GetFileDetails', {1: id, 2: _pictureApp});
  final url =
      (details.messages(1).firstOrNull?.text(6) ?? '')
          .replaceFirst('http://', 'https://');
  if (steamChatPictures(url).isEmpty) {
    throw PlatformExceptionText('Steam did not say where the picture is.');
  }
  return url;
}
