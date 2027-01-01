import 'package:material_ui/material_ui.dart';

import 'pages/dialogs/picker_dialog.dart';
import 'platform.dart' show PlatformExceptionText;
import 'steam.dart';
import 'steam_deck.dart' show steamSession;
import 'tokens.dart';
import 'widgets.dart';

/// Gets Steam ready to take orders from Tintcade, signed in as [owner] when a
/// game belongs to another account. Returns false when the user said no.
Future<bool> readySteam(BuildContext context, {SteamAccount? owner}) async {
  if (owner != null) await useSteamAccount(owner);
  if (steamSession || await steamBrowserOff()) {
    if (await steamAccount() == null) {
      throw PlatformExceptionText('Log in to Steam first, from Stores.');
    }
    return true;
  }
  try {
    await (await openSteamUi()).close();
    return true;
  } on SteamRestartRequired catch (request) {
    if (!context.mounted) return false;
    final confirmed = await showDialog<bool>(
      context: context,
      barrierColor: fade(C.scrim, 0.65),
      builder: (context) => PickerDialog(
        title: 'Restart Steam?',
        description: 'Tintcade installs games through a Steam it started itself. '
            'Restarting closes Steam windows and may interrupt downloads.',
        children: [
          CssButton(
            label: 'Restart Steam',
            kind: CssButtonKind.filled,
            onTap: () => Navigator.pop(context, true),
          ),
        ],
      ),
    );
    if (confirmed != true) return false;
    await request.closeSteam();
    await (await openSteamUi()).close();
    return true;
  }
}
