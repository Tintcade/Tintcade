part of '../steam.dart';

// The Steam that runs on the user's other computers.

typedef OtherComputer = ({String id, String name, String system});

typedef RemoteDownload = ({
  int appid,
  String name,
  double progress,
  bool paused,
  int secondsLeft,
});

typedef RemoteGames = ({
  List<RemoteDownload> downloads,
  Set<int> installed,
  int free,
});

/// The computers where the user is signed in to Steam, without this one.
Future<List<OtherComputer>> otherSteamComputers({
  SteamServiceCall call = SteamService.call,
  String? here,
}) async {
  final own = here ?? Platform.localHostname;
  final answer = await call('ClientComm.GetAllClientLogonInfo', const {});
  return [
    for (final session in answer.messages(1))
      if (session.text(4) case final name when name.isNotEmpty && name != own)
        (id: '${session.number(1)}', name: name, system: session.text(3)),
  ];
}

Future<RemoteGames> remoteSteamGames(
  String computer, {
  SteamServiceCall call = SteamService.call,
}) async {
  final answer = await call('ClientComm.GetClientAppList', {
    1: 'games',
    2: 'changing,installed',
    3: int.parse(computer),
    5: 'english',
  });
  double part(int done, int all) => all <= 0 ? 0 : (done / all).clamp(0, 1);
  return (
    free: answer.number(1),
    installed: {
      for (final app in answer.messages(2))
        if (app.number(20) != 0) app.number(1),
    },
    downloads: [
      for (final app in answer.messages(2))
        if (app.number(22) != 0 && app.number(12) < app.number(13))
          (
            appid: app.number(1),
            name: app.text(2),
            progress: part(app.number(12), app.number(13)),
            paused: app.number(21) != 0,
            secondsLeft: app.number(29),
          ),
    ],
  );
}

Future<void> installOnComputer(
  String computer,
  int appid, {
  SteamServiceCall call = SteamService.call,
}) async {
  await call('ClientComm.InstallClientApp', {
    1: appid,
    2: int.parse(computer),
  });
}

Future<void> setComputerDownloads(
  String computer,
  bool on, {
  SteamServiceCall call = SteamService.call,
}) async {
  await call('ClientComm.EnableOrDisableDownloads', {
    1: int.parse(computer),
    2: on,
  });
}
