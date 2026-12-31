import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import '../platform.dart' show PlatformExceptionText;

/// Nobody needs more of a plugin, and a broken archive cannot fill the disk.
const pluginBytes = 64 * 1024 * 1024;
const pluginFiles = 2000;

typedef _Entry = ({String name, Uint8List bytes, bool runs});

Never _refuse(String why) => throw PlatformExceptionText(why);

/// A path that stays inside the folder it is put in. Null for the folder
/// itself.
String? safeEntryName(String name) {
  if (name.startsWith('/') || name.contains('\\') || name.contains('\x00')) {
    _refuse('The archive has a file outside of its folder.');
  }
  final parts = [
    for (final part in name.split('/'))
      if (part.isNotEmpty && part != '.') part,
  ];
  if (parts.contains('..')) {
    _refuse('The archive has a file outside of its folder.');
  }
  if (parts.length > 12 || name.length > 400) {
    _refuse('The archive has a name that is too long.');
  }
  return parts.isEmpty ? null : parts.join('/');
}

/// Unpacks a .zip, .tar or .tar.gz with nothing but plain files in it.
Future<void> unpackPlugin(File archive, Directory into) async {
  if (await archive.length() > pluginBytes) _refuse('The archive is too large.');
  final bytes = await archive.readAsBytes();
  final List<_Entry> entries;
  try {
    entries = bytes.length > 4 && bytes[0] == 0x50 && bytes[1] == 0x4b
        ? _zip(bytes)
        : _tar(
            bytes.length > 2 && bytes[0] == 0x1f && bytes[1] == 0x8b
                ? _inflate(gzip.decoder, bytes, pluginBytes + 1024 * 1024)
                : bytes,
          );
  } on RangeError {
    _refuse('The archive is damaged.');
  } on FormatException {
    _refuse('The archive is damaged.');
  }
  await into.create(recursive: true);
  for (final entry in entries) {
    final file = File('${into.path}/${entry.name}');
    await file.parent.create(recursive: true);
    // Two files with one name are not something an honest archive has.
    await file.create(exclusive: true);
    await file.writeAsBytes(entry.bytes);
    if (entry.runs) await Process.run('chmod', ['u+x', file.path]);
  }
}

class _Limited implements Sink<List<int>> {
  _Limited(this.most);

  final int most;
  final bytes = BytesBuilder(copy: false);

  @override
  void add(List<int> data) {
    if (bytes.length + data.length > most) {
      _refuse('The archive holds too much.');
    }
    bytes.add(data);
  }

  @override
  void close() {}
}

Uint8List _inflate(
  Converter<List<int>, List<int>> decoder,
  Uint8List packed,
  int most,
) {
  final out = _Limited(most);
  final sink = decoder.startChunkedConversion(out);
  const step = 64 * 1024;
  for (var at = 0; at < packed.length; at += step) {
    sink.add(Uint8List.sublistView(
      packed,
      at,
      at + step > packed.length ? packed.length : at + step,
    ));
  }
  sink.close();
  return out.bytes.takeBytes();
}

List<_Entry> _zip(Uint8List bytes) {
  final data = ByteData.sublistView(bytes);
  var end = bytes.length - 22;
  final first = end - 65535 < 0 ? 0 : end - 65535;
  while (end >= first && data.getUint32(end, Endian.little) != 0x06054b50) {
    end--;
  }
  if (end < first) _refuse('The archive is damaged.');
  final count = data.getUint16(end + 10, Endian.little);
  if (count > pluginFiles) _refuse('The archive has too many files.');
  var at = data.getUint32(end + 16, Endian.little);
  var left = pluginBytes;
  final entries = <_Entry>[];
  for (var i = 0; i < count; i++) {
    if (data.getUint32(at, Endian.little) != 0x02014b50) {
      _refuse('The archive is damaged.');
    }
    int short(int offset) => data.getUint16(at + offset, Endian.little);
    int long(int offset) => data.getUint32(at + offset, Endian.little);
    final flags = short(8), method = short(10);
    final packed = long(20), size = long(24);
    final nameLength = short(28);
    final mode = long(38) >> 16;
    final header = long(42);
    final raw = utf8.decode(
      Uint8List.sublistView(bytes, at + 46, at + 46 + nameLength),
      allowMalformed: true,
    );
    at += 46 + nameLength + short(30) + short(32);
    if (flags & 1 != 0) _refuse('The archive is locked with a password.');
    final kind = mode & 0xf000;
    if (kind != 0 && kind != 0x8000 && kind != 0x4000) {
      _refuse('The archive has links in it.');
    }
    final name = safeEntryName(raw);
    if (name == null || raw.endsWith('/') || kind == 0x4000) continue;
    if (size > left) _refuse('The archive holds too much.');
    final begin = header +
        30 +
        data.getUint16(header + 26, Endian.little) +
        data.getUint16(header + 28, Endian.little);
    final content = Uint8List.sublistView(bytes, begin, begin + packed);
    final unpacked = switch (method) {
      0 => content,
      8 => _inflate(ZLibDecoder(raw: true), content, left),
      _ => _refuse('The archive is packed in a way Tintcade cannot read.'),
    };
    left -= unpacked.length;
    if (left < 0) _refuse('The archive holds too much.');
    entries.add((name: name, bytes: unpacked, runs: mode & 0x40 != 0));
  }
  return entries;
}

List<_Entry> _tar(Uint8List bytes) {
  String text(int from, int length) {
    final part = Uint8List.sublistView(bytes, from, from + length);
    final end = part.indexOf(0);
    return utf8.decode(
      end < 0 ? part : Uint8List.sublistView(part, 0, end),
      allowMalformed: true,
    );
  }

  int number(int from, int length) {
    final digits = text(from, length).trim();
    if (digits.isEmpty) return 0;
    return int.tryParse(digits, radix: 8) ??
        (throw const FormatException('not a tar archive'));
  }

  final entries = <_Entry>[];
  var longName = '';
  var at = 0;
  while (at + 512 <= bytes.length && bytes[at] != 0) {
    if (text(at + 257, 5) != 'ustar') {
      _refuse('Pick a .zip or .tar.gz archive.');
    }
    final mode = number(at + 100, 8), size = number(at + 124, 12);
    if (size < 0) _refuse('The archive is damaged.');
    final kind = String.fromCharCode(bytes[at + 156]);
    final prefix = text(at + 345, 155);
    var raw = text(at, 100);
    // GNU's tar uses the place of the prefix for something else.
    if (prefix.isNotEmpty && bytes[at + 262] == 0) raw = '$prefix/$raw';
    final begin = at + 512;
    final content = Uint8List.sublistView(bytes, begin, begin + size);
    at = begin + (size + 511) ~/ 512 * 512;
    switch (kind) {
      case 'L':
        longName = text(begin, size);
        continue;
      case 'x':
        for (final line in utf8.decode(content, allowMalformed: true)
            .split('\n')) {
          final path = RegExp(r'^\d+ path=(.*)$').firstMatch(line);
          if (path != null) longName = path[1]!;
        }
        continue;
      case 'g':
        continue;
      case '0' || '\x00' || '5':
        break;
      default:
        _refuse('The archive has links in it.');
    }
    if (longName.isNotEmpty) raw = longName;
    longName = '';
    final name = safeEntryName(raw);
    if (name == null || kind == '5' || raw.endsWith('/')) continue;
    entries.add((name: name, bytes: content, runs: mode & 0x40 != 0));
    if (entries.length > pluginFiles) {
      _refuse('The archive has too many files.');
    }
  }
  return entries;
}
