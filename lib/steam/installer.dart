import 'dart:async';
import 'dart:ffi';
import 'dart:io';

import 'package:crypto/crypto.dart';

class AureliaRelease {
  const AureliaRelease({
    required this.asset,
    required this.sha256,
    this.size,
  });

  final String asset;
  final String sha256;
  final int? size;

  String get url =>
      'https://github.com/Drackrath/Aurelia/releases/download/v0.7.1/$asset';
}

AureliaRelease aureliaRelease() {
  return switch (Abi.current()) {
    Abi.linuxArm64 => const AureliaRelease(
        asset: 'aurelia_linux_arm64',
        sha256:
            '8356ae936a8b40d30909cab850a7b5194d9853dbed1aaae786f4c7f13cb6b5eb',
      ),
    _ => const AureliaRelease(
        asset: 'aurelia_linux_x86_64',
        sha256:
            '0cce5223a95d369c704ecfde297c8812b73ea8d280fdab811c8aff69ee29d714',
      ),
  };
}

Future<void> installAurelia(
  Directory home,
  HttpClient client,
  void Function(double) onProgress, {
  AureliaRelease? release,
  bool Function()? cancelled,
}) async {
  final target = File('${home.path}/aurelia');
  if (await target.exists()) return;
  await home.create(recursive: true);
  final info = release ?? aureliaRelease();
  final staging = await home.createTemp('download-');
  try {
    final binary = File('${staging.path}/aurelia');
    const timeout = Duration(seconds: 30);
    final request = await client.getUrl(Uri.parse(info.url)).timeout(timeout);
    final response = await request.close().timeout(timeout);
    if (response.statusCode != HttpStatus.ok) {
      throw Exception(
        'Aurelia download failed (HTTP ${response.statusCode}).',
      );
    }
    final total = info.size ?? response.contentLength;
    var received = 0;
    final sink = binary.openWrite();
    try {
      await sink.addStream(
        response.timeout(timeout).map((chunk) {
          if (cancelled?.call() ?? false) {
            throw Exception('Aurelia download cancelled.');
          }
          received += chunk.length;
          if (info.size != null && received > info.size!) {
            throw Exception('Unexpected Aurelia download size.');
          }
          if (total > 0) {
            onProgress((received / total).clamp(0.0, 1.0));
          }
          return chunk;
        }),
      );
    } finally {
      await sink.close();
    }
    final digest = await sha256.bind(binary.openRead()).first;
    if (digest.toString() != info.sha256 ||
        (info.size != null && received != info.size)) {
      throw Exception('The Aurelia download failed verification.');
    }
    final result = await Process.run('chmod', ['755', binary.path]);
    if (result.exitCode != 0) {
      throw Exception('Could not make Aurelia executable.');
    }
    await binary.rename(target.path);
    onProgress(1);
  } finally {
    await staging.delete(recursive: true);
  }
}
