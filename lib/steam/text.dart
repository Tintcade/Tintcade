part of '../steam.dart';

int? _asInt(dynamic value) {
  if (value is int) return value;
  if (value is num) return value.toInt();
  if (value is bool) return value ? 1 : 0;
  if (value is String) return int.tryParse(value.trim());
  return null;
}

dynamic _decodeJson(String body) => jsonDecode(body);

Map<String, dynamic> _asMap(dynamic value) =>
    value is Map ? Map<String, dynamic>.from(value) : <String, dynamic>{};

List<dynamic>? _asList(dynamic value) => value is List ? value : null;

String percentEncode(String value) {
  final out = StringBuffer();
  for (final byte in utf8.encode(value)) {
    final c = String.fromCharCode(byte);
    if (RegExp(r'[A-Za-z0-9\-._~]').hasMatch(c)) {
      out.write(c);
    } else {
      out.write('%${byte.toRadixString(16).toUpperCase().padLeft(2, '0')}');
    }
  }
  return out.toString();
}

String percentDecode(String value) {
  final bytes = utf8.encode(value);
  final out = <int>[];
  var i = 0;
  while (i < bytes.length) {
    final b = bytes[i];
    if (b == 0x2b) {
      out.add(0x20);
    } else if (b == 0x25 && i + 2 < bytes.length) {
      final hex = String.fromCharCodes(bytes.sublist(i + 1, i + 3));
      final parsed = int.tryParse(hex, radix: 16);
      if (parsed != null) {
        out.add(parsed);
        i += 2;
      } else {
        out.add(b);
      }
    } else {
      out.add(b);
    }
    i++;
  }
  return utf8.decode(out, allowMalformed: true);
}

(String, String)? steamCredentials(String cookie) {
  final decoded = percentDecode(cookie);
  final index = decoded.indexOf('||');
  if (index < 0) return null;
  final id = decoded.substring(0, index);
  final token = decoded.substring(index + 2).trim();
  final validId =
      id.length == 17 && RegExp(r'^\d{17}$').hasMatch(id);
  if (!validId || token.isEmpty) return null;
  return (id, token);
}

String fallbackName(String id) {
  final tail = id.length <= 4 ? id : id.substring(id.length - 4);
  return 'Steam user $tail';
}

String xmlUnescape(String value) {
  return value
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>')
      .replaceAll('&quot;', '"')
      .replaceAll('&apos;', "'")
      .replaceAll('&amp;', '&');
}

String? tagValue(String xml, String tag) {
  final open = '<$tag>';
  final close = '</$tag>';
  final start = xml.indexOf(open);
  if (start < 0) return null;
  final contentStart = start + open.length;
  final end = xml.indexOf(close, contentStart);
  if (end < 0) return null;
  var text = xml.substring(contentStart, end);
  if (text.startsWith('<![CDATA[') && text.endsWith(']]>')) {
    text = text.substring(9, text.length - 3);
  }
  return xmlUnescape(text.trim());
}

String cleanDescription(String text) {
  final stripped = StringBuffer();
  var inTag = false;
  for (final c in text.split('')) {
    if (c == '<') {
      inTag = true;
    } else if (c == '>') {
      inTag = false;
    } else if (!inTag) {
      stripped.write(c);
    }
  }
  return xmlUnescape(stripped.toString())
      .replaceAll('\u00a0', ' ')
      .split(RegExp(r'\s+'))
      .where((part) => part.isNotEmpty)
      .join(' ');
}

String coverUrl(int appid) => '$steamCdn/$appid/library_600x900.jpg';
String wideUrl(int appid) => '$steamCdn/$appid/header.jpg';
String heroUrl(int appid) => '$steamCdn/$appid/library_hero.jpg';

String steamTitleKey(String title) => title.toLowerCase()
    .replaceAll(RegExp(r'[™®©]'), '')
    .replaceAll(RegExp(r"['’]"), '')
    .replaceAll(RegExp(r'[^\p{L}\p{N}]+', unicode: true), ' ').trim();

