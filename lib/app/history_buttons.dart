import 'package:material_ui/material_ui.dart';

import '../app_history.dart';
import '../css.dart';
import '../tokens.dart';
import '../widgets.dart';

/// Back and forward, like in a browser.
class HistoryButtons extends StatelessWidget {
  const HistoryButtons({super.key});

  Widget _button(BuildContext context, {required bool back}) {
    final on = back ? appHistory.canBack : appHistory.canForward;
    return CssTip(
      message: back ? 'Back (Alt+←)' : 'Forward (Alt+→)',
      excludeFromSemantics: true,
      child: Pressable(
        onTap: back ? appHistory.back : appHistory.forward,
        enabled: on,
        cursor: on ? SystemMouseCursors.click : MouseCursor.defer,
        focusRadius: S.full,
        semanticLabel: back ? 'Go back' : 'Go forward',
        builder: (context, state) => CssBox(
          'history-button',
          duration: const Duration(milliseconds: 160),
          curve: M.emphasized,
          width: 36,
          height: 36,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: fade(
              C.onSurface,
              !on
                  ? 0
                  : state.pressed
                      ? .12
                      : state.hovered
                          ? .08
                          : 0,
            ),
            shape: BoxShape.circle,
          ),
          // The arrow leans the way it leads.
          child: AnimatedSlide(
            offset: Offset(
              on && state.hovered ? (back ? -.1 : .1) : 0,
              0,
            ),
            duration: MediaQuery.disableAnimationsOf(context)
                ? Duration.zero
                : const Duration(milliseconds: 220),
            curve: M.dock,
            child: AnimatedOpacity(
              opacity: on ? 1 : .35,
              duration: const Duration(milliseconds: 200),
              child: SymbolIcon(
                back ? 'arrow_back' : 'arrow_forward',
                size: 22,
                color: C.onSurfaceVariant,
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => CssPart(
        'history',
        child: ListenableBuilder(
          listenable: appHistory,
          builder: (context, _) => Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              _button(context, back: true),
              _button(context, back: false),
            ],
          ),
        ),
      );
}
