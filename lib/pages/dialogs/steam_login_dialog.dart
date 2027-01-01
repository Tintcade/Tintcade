import 'package:material_ui/material_ui.dart';

import '../../couch_mode/scale.dart';
import '../../css.dart';
import '../../tokens.dart';

Future<bool> askSteamLogin(BuildContext context) async =>
    await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        elevation: 0,
        shadowColor: Colors.transparent,
        surfaceTintColor: Colors.transparent,
        backgroundColor: C.surfaceContainerHigh,
        title: const CssText('Log in to Steam once'),
        content: CssText(
          couchMode.value
              ? 'Steam opens and shows a QR code. Scan it with the Steam app on '
                  'your phone. Steam closes its window again once you are '
                  'logged in.'
              : 'Steam opens so you can log in there. Tintcade then reads your '
                  'games from it and never asks for your password.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const CssText('Later'),
          ),
          FilledButton(
            autofocus: true,
            onPressed: () => Navigator.pop(context, true),
            child: const CssText('Open Steam'),
          ),
        ],
      ),
    ) ??
    false;
