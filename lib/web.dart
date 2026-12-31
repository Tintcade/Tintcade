import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

HttpClient? _client;

/// One for all requests: connecting to a server anew takes longer than most
/// answers do.
HttpClient _web() => _client ??= HttpClient()
  ..connectionTimeout = const Duration(seconds: 12)
  ..idleTimeout = const Duration(seconds: 15)
  ..maxConnectionsPerHost = 8
  ..userAgent = 'Tintcade/0.1';

typedef WebReply = ({int status, Uint8List bytes});

extension WebReplyText on WebReply {
  String get text => utf8.decode(bytes, allowMalformed: true);
}

/// The answer to a GET, or to a POST with [json]. Every step has [timeout], so
/// that a lost connection does not keep anyone waiting. Longer answers than
/// [most] bytes are refused.
Future<WebReply> webGet(
  Uri url, {
  Duration timeout = const Duration(seconds: 15),
  Map<String, String>? headers,
  Object? json,
  int? most,
}) async {
  final client = _web();
  final request =
      await (json == null ? client.getUrl(url) : client.postUrl(url))
          .timeout(timeout);
  final HttpClientResponse response;
  try {
    headers?.forEach(request.headers.set);
    if (json != null) {
      request.headers.contentType = ContentType.json;
      request.write(jsonEncode(json));
    }
    response = await request.close().timeout(timeout);
  } catch (_) {
    request.abort();
    rethrow;
  }
  final builder = BytesBuilder(copy: false);
  // Leaving the loop early also closes the connection.
  await for (final chunk in response.timeout(timeout)) {
    builder.add(chunk);
    if (most != null && builder.length > most) {
      throw const HttpException('The answer is too large.');
    }
  }
  return (status: response.statusCode, bytes: builder.takeBytes());
}
