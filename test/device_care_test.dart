import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tintcade/config.dart';
import 'package:tintcade/device_care.dart';
import 'package:tintcade/download_queue.dart';
import 'package:tintcade/game_library.dart';
import 'package:tintcade/notifications.dart';
import 'package:tintcade/steam_deck.dart';
import 'package:tintcade/store_install.dart';

class _Transfer extends StoreInstall {
  _Transfer(Game game) : super(game, Directory.systemTemp);

  final _end = Completer<Game?>();

  @override
  Future<Game?> run(void Function() onProgress) => _end.future;

  @override
  Future<void> stop({required bool pause}) async => _end.complete(null);

  @override
  Future<void> leave() async {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final told = <String>[];
  late DownloadQueue queue;
  late DeviceCare care;
  var playing = false;
  var cards = 0;

  Future<void> settle() => Future<void>.delayed(
        const Duration(milliseconds: 50),
      );

  void show({int? battery, List<String> inserted = const []}) =>
      device.value = (
        battery: battery,
        charging: false,
        wifi: null,
        docked: false,
        cards: inserted,
      );

  setUp(() {
    told.clear();
    playing = false;
    cards = 0;
    onSteamDeck = true;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('tintcade/couch_mode'),
            (call) async {
      told.add('${call.method} ${call.arguments}');
      return null;
    });
    queue = DownloadQueue(
      onInstalled: (_) {},
      prepare: (game, _, _) async => _Transfer(game),
    );
    care = DeviceCare(
      queue,
      config: () => Config.defaultConfig,
      onCards: () => cards++,
      look: ({required saving}) {},
      playing: () => playing,
    );
  });

  tearDown(() {
    care.dispose();
    queue.dispose();
    onSteamDeck = false;
    saveBattery.value = false;
    show();
  });

  test('a download waits for a game on battery', () async {
    queue.install(
      Game(
        id: 1,
        name: 'Anchor Bay',
        store: 'Steam',
        steamAppId: 1,
        installed: false,
        favorite: false,
        art: GameArt(),
        description: '',
        genres: [],
      ),
      'Steam',
    );
    await settle();
    expect(queue.active!.state, DownloadState.running);
    expect(told, ['keepAwake true']);

    playing = true;
    saveBattery.value = true;
    await settle();
    expect(queue.active!.state, DownloadState.paused);
    expect(told.last, 'keepAwake false');

    saveBattery.value = false;
    await settle();
    expect(queue.active!.state, DownloadState.running);
    queue.toggle();
    await settle();
    playing = false;
    saveBattery.value = true;
    await settle();
    expect(queue.active!.state, DownloadState.paused);
  });

  test('a card that comes and goes is told', () {
    show(inserted: ['/run/media/card']);
    show();
    expect(cards, 2);
    expect(notifications.items.map((item) => item.title), contains('SD card'));
  });
}
