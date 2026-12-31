import 'package:material_ui/material_ui.dart';

import 'app/app_screen.dart';
import 'big_picture/scale.dart';
import 'css.dart';
import 'theme/look.dart';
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
  Widget build(BuildContext context) =>
      ListenableBuilder(listenable: css, builder: (context, _) => _app());

  Widget _app() {
    return MaterialApp(
      title: 'Tintcade',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        brightness: C.light ? Brightness.light : Brightness.dark,
        useMaterial3: true,
        fontFamily: fontFamily,
        scaffoldBackgroundColor: C.surface,
        splashFactory: NoSplash.splashFactory,
        highlightColor: Colors.transparent,
        hoverColor: Colors.transparent,
        colorScheme: ColorScheme.dark(
          brightness: C.light ? Brightness.light : Brightness.dark,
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
          child: LookFade(child: ScreenScale(child: Material(
            color: C.surface,
            child: css.active
                ? CssBox(
                    'window',
                    decoration: BoxDecoration(color: C.surface),
                    child: child,
                  )
                : child ?? const SizedBox.shrink(),
          ))),
        );
      },
      home: const AppScreen(),
    );
  }
}
