part of '../steam.dart';

const steamInstallerUrl =
    'https://media.steampowered.com/client/installer/steam.deb';
const _steamBootstrapName = 'bootstraplinux_ubuntu12_32.tar.xz';

Future<void> installOwnSteam(
  Directory home,
  HttpClient client,
  void Function(double) onProgress, {
  bool Function()? cancelled,
}) async {
  await home.parent.create(recursive: true);
  final staging = await home.parent.createTemp('steam-download-');
  try {
    final deb = File('${staging.path}/steam.deb');
    const timeout = Duration(seconds: 30);
    final request =
        await client.getUrl(Uri.parse(steamInstallerUrl)).timeout(timeout);
    final response = await request.close().timeout(timeout);
    if (response.statusCode != HttpStatus.ok) {
      throw Exception('Steam download failed (HTTP ${response.statusCode}).');
    }
    final total = response.contentLength;
    var received = 0;
    final sink = deb.openWrite();
    try {
      await sink.addStream(
        response.timeout(timeout).map((chunk) {
          if (cancelled?.call() ?? false) {
            throw Exception('Steam download cancelled.');
          }
          received += chunk.length;
          if (total > 0) onProgress((received / total * 0.9).clamp(0.0, 0.9));
          return chunk;
        }),
      );
    } finally {
      await sink.close();
    }
    if (!await deb.exists() || await deb.length() < 1000000) {
      throw Exception('The Steam download was incomplete.');
    }
    onProgress(0.9);
    await extractSteamPackage(deb, home);
    onProgress(1);
  } finally {
    try {
      await staging.delete(recursive: true);
    } catch (_) {}
  }
}

Future<void> extractSteamPackage(File deb, Directory home) async {
  final staging = await home.parent.createTemp('steam-extract-');
  try {
    final ar = await Process.run(
      'ar',
      ['x', deb.path],
      workingDirectory: staging.path,
    );
    if (ar.exitCode != 0) {
      throw Exception('Could not open the Steam package. Install ar and tar.');
    }
    File? dataArchive;
    for (final entity in staging.listSync()) {
      if (entity is File &&
          entity.path.split(Platform.pathSeparator).last.startsWith('data.tar')) {
        dataArchive = entity;
        break;
      }
    }
    if (dataArchive == null) {
      throw Exception('The Steam package has no data archive.');
    }
    final listing = await Process.run('tar', ['-tf', dataArchive.path]);
    if (listing.exitCode != 0) {
      throw Exception('Could not read the Steam package.');
    }
    String? member;
    for (final line in (listing.stdout as String).split('\n')) {
      final name = line.trim();
      if (name.endsWith(_steamBootstrapName)) {
        member = name;
        break;
      }
    }
    if (member == null) {
      throw Exception('The Steam package has no bootstrap files.');
    }
    final extract = await Process.run(
      'tar',
      ['-xf', dataArchive.path, '-C', staging.path, member],
    );
    if (extract.exitCode != 0) {
      throw Exception('Could not unpack the Steam package.');
    }
    final bootstrap = File('${staging.path}/$member');
    if (!await bootstrap.exists()) {
      throw Exception('The Steam bootstrap file is missing.');
    }
    final extracted = Directory('${staging.path}/bootstrap');
    await extracted.create();
    final unpack = await Process.run(
      'tar',
      ['-xJf', bootstrap.path, '-C', extracted.path],
    );
    if (unpack.exitCode != 0) {
      throw Exception('Could not unpack the Steam files.');
    }
    final script = File('${extracted.path}/steam.sh');
    if (!await script.exists()) {
      throw Exception('The Steam launcher is missing.');
    }
    await Process.run('chmod', ['755', script.path]);
    if (await home.exists()) await home.delete(recursive: true);
    await extracted.rename(home.path);
  } finally {
    try {
      await staging.delete(recursive: true);
    } catch (_) {}
  }
}
