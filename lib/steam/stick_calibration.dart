part of '../steam.dart';

/// How far the sticks of a controller have to move before they count, as Steam
/// keeps it for that one controller. Null is Steam's own choice.
typedef DeadZones = ({int? left, int? right});

/// The largest a stick can say. Steam lets one choose from [leastDeadZone] to
/// [mostDeadZone] of it.
const stickRange = 32767;
const leastDeadZone = 2000;
const mostDeadZone = 18000;

/// The dead zones in the files Steam has for each controller it saw. They are
/// not in the way of games that read a controller without Steam.
class StickCalibration {
  StickCalibration(this.root, this.account, {this.whileClosed});

  static Future<StickCalibration?> open() async {
    final root = await _currentSteamRoot();
    final account =
        root == null ? null : activeSteamLocalAccount(root).accountId;
    return account == null ? null : StickCalibration(root!, account);
  }

  final String root;
  final String account;

  /// Runs a change while Steam cannot write the same files.
  final Future<void> Function(Future<void> Function() change)? whileClosed;

  static const _block = 'ControllerPersonalization';
  static const _left = [_block, 'stick_left_deadzone'];
  static const _right = [_block, 'stick_right_deadzone'];

  /// Steam names them by the maker's numbers, and has one for each controller
  /// of the same kind.
  Future<List<File>> _files(int vendor, int product) async {
    final name =
        'preferences_${vendor.toRadixString(16)}-${product.toRadixString(16)}-';
    final folder = Directory(
      '$root/steamapps/common/Steam Controller Configs/$account/config',
    );
    try {
      return [
        await for (final entry in folder.list())
          if (entry is File &&
              entry.uri.pathSegments.last.startsWith(name) &&
              entry.path.endsWith('.vdf'))
            entry,
      ];
    } on FileSystemException {
      return const [];
    }
  }

  /// Null when Steam never saw such a controller.
  Future<DeadZones?> read(int vendor, int product) async {
    final file = (await _files(vendor, product)).firstOrNull;
    if (file == null) return null;
    final text = await file.readAsString();
    int? zone(List<String> path) {
      final value = int.tryParse(readVdfValueText(text, path) ?? '');
      return value == null || value < 0 ? null : value;
    }

    return (left: zone(_left), right: zone(_right));
  }

  /// Steam reads them when it starts, so it starts again for this.
  Future<void> write(int vendor, int product, DeadZones zones) async {
    final files = await _files(vendor, product);
    if (files.isEmpty) {
      throw PlatformExceptionText(
        'Steam does not know this controller yet. Connect it while Steam runs.',
      );
    }
    String value(int? zone) =>
        '${zone?.clamp(leastDeadZone, mostDeadZone) ?? -1}';
    await _closed(() async {
      for (final file in files) {
        final text = await file.readAsString();
        if (!_vdfHasBlock(text, const [_block])) continue;
        await _writeSteamText(
          file,
          setVdfValueText(
            setVdfValueText(text, _left, value(zones.left)),
            _right,
            value(zones.right),
          ),
        );
      }
    });
  }

  Future<void> _closed(Future<void> Function() change) async {
    if (whileClosed case final run?) return run(change);
    if (!_steamProcessRunning()) return change();
    if (_steamGameProcessRunning()) {
      throw PlatformExceptionText(
        'Close the game that is running first. Steam has to start again for this.',
      );
    }
    await _withSteamClosed(root, change);
  }
}
