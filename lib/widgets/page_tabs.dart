import 'package:material_ui/material_ui.dart';

import '../css.dart';
import '../tokens.dart';
import 'pressable.dart';

/// The parts of a page, with a line below the one that is open.
class PageTabs extends StatelessWidget {
  const PageTabs({
    super.key,
    required this.tabs,
    required this.current,
    required this.onPick,
  });

  final List<String> tabs;
  final String current;
  final ValueChanged<String> onPick;

  @override
  Widget build(BuildContext context) {
    final still = MediaQuery.disableAnimationsOf(context);
    return Container(
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: fade(C.onSurface, .1))),
      ),
      child: Row(
        spacing: 4,
        children: [
          for (final tab in tabs)
            Pressable(
              onTap: () => onPick(tab),
              focusRadius: S.m,
              semanticLabel: tab,
              builder: (context, state) => CssBox(
                'page-tab',
                checked: tab == current,
                height: 44,
                padding: const EdgeInsets.symmetric(horizontal: 14),
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    CssText(
                      tab,
                      style: gs(
                        15,
                        weight: 600,
                        color: tab == current || state.hovered
                            ? C.onSurface
                            : C.onSurfaceVariant,
                      ),
                    ),
                    Positioned(
                      left: 0,
                      right: 0,
                      bottom: 0,
                      child: AnimatedFractionallySizedBox(
                        duration: still
                            ? Duration.zero
                            : const Duration(milliseconds: 260),
                        curve: M.emphasized,
                        widthFactor: tab == current ? 1 : 0,
                        child: Container(
                          height: 3,
                          decoration: BoxDecoration(
                            color: C.primary,
                            borderRadius: BorderRadius.circular(S.full),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}
