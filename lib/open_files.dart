import 'notifications.dart';
import 'platform.dart';

/// [revealInFolder] for a button: says so when it does not work.
Future<void> showInFiles(String path) async {
  try {
    await revealInFolder(path);
  } catch (error) {
    notifications.notify(
      title: 'Open folder',
      body: errorText(error),
      icon: 'error',
    );
  }
}

/// [openExternalUrl] for a button: says so when it does not work.
Future<bool> showInBrowser(String url) async {
  final opened = await openExternalUrl(url);
  if (!opened) {
    notifications.notify(
      title: 'Open in the browser',
      body: 'No browser answered. Choose one in the settings of your desktop.',
      icon: 'error',
    );
  }
  return opened;
}
