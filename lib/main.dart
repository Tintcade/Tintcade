import 'package:material_ui/material_ui.dart';

import 'app.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  // Pictures on screen are not counted, and others are quickly read again.
  PaintingBinding.instance.imageCache.maximumSizeBytes = 24 * 1024 * 1024;
  runApp(const TintcadeApp());
}
