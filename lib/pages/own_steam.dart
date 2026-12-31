import 'package:material_ui/material_ui.dart';

import '../notifications.dart';
import '../steam.dart';
import 'reader.dart';

/// Opens a sheet that is about the account Steam is signed in to.
Future<void> showOwnSteam(
  BuildContext context,
  String name,
  Widget Function(String user) sheet,
) async {
  final user = (await steamAccount())?.id;
  if (user == null) {
    notifications.notify(
      title: 'Steam',
      body: 'Log in to Steam first.',
      icon: 'error',
    );
    return;
  }
  if (!context.mounted) return;
  await openSheet(context, name, (context) => sheet(user));
}
