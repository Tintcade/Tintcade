import 'package:material_ui/material_ui.dart';

import 'app/app_screen.dart';
import 'tokens.dart';

export 'app/brand.dart';
export 'app/brand_intro.dart';
export 'app/loading_screen.dart';
export 'app/mark_view.dart';
export 'app/shell.dart';
export 'app/sound_button.dart';
export 'app/welcome_intro.dart';

class TintcadeApp extends StatelessWidget {
  const TintcadeApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Tintcade',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        brightness: Brightness.dark,
        useMaterial3: true,
        fontFamily: 'Google Sans',
        scaffoldBackgroundColor: C.surface,
        splashFactory: NoSplash.splashFactory,
        highlightColor: Colors.transparent,
        hoverColor: Colors.transparent,
        colorScheme: const ColorScheme.dark(
          primary: C.primary,
          onPrimary: C.onPrimary,
          primaryContainer: C.primaryContainer,
          onPrimaryContainer: C.onPrimaryContainer,
          secondary: C.secondary,
          onSecondary: C.onSecondary,
          secondaryContainer: C.secondaryContainer,
          onSecondaryContainer: C.onSecondaryContainer,
          tertiary: C.tertiary,
          onTertiary: C.onTertiary,
          tertiaryContainer: C.tertiaryContainer,
          onTertiaryContainer: C.onTertiaryContainer,
          error: C.error,
          onError: C.onError,
          surface: C.surface,
          onSurface: C.onSurface,
          onSurfaceVariant: C.onSurfaceVariant,
          outline: C.outline,
          outlineVariant: C.outlineVariant,
        ),
        textSelectionTheme: TextSelectionThemeData(
          cursorColor: C.primary,
          selectionColor: C.primary.withValues(alpha: 0.35),
          selectionHandleColor: C.primary,
        ),
      ),
      builder: (context, child) {
        return MediaQuery(
          data: MediaQuery.of(context).copyWith(
            textScaler: TextScaler.noScaling,
          ),
          child: Material(
            color: C.surface,
            child: child ?? const SizedBox.shrink(),
          ),
        );
      },
      home: const AppScreen(),
    );
  }
}
