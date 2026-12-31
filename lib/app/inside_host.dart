import 'package:material_ui/material_ui.dart';

import '../app_history.dart';
import '../css.dart';
import '../pages/reader.dart';
import '../tokens.dart';

/// Shows a page in the place of the app's own, which wait below it.
class InsideHost extends StatefulWidget {
  const InsideHost({super.key, required this.entry, required this.child});

  final InsideEntry? entry;
  final Widget child;

  @override
  State<InsideHost> createState() => _InsideHostState();
}

class _InsideHostState extends State<InsideHost>
    with SingleTickerProviderStateMixin {
  late final _over = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 340),
    value: widget.entry == null ? 0 : 1,
  );
  late final _curve = CurvedAnimation(
    parent: _over,
    curve: M.emphasized,
    reverseCurve: M.emphasized.flipped,
  );
  late final _below = Tween<double>(begin: 1, end: 0).animate(_curve);
  late final _shrink = Tween<double>(begin: 1, end: .985).animate(_curve);

  /// Stays until its page is out of sight.
  late InsideEntry? _shown = widget.entry;

  @override
  void initState() {
    super.initState();
    _over.addStatusListener((status) {
      if (!mounted) return;
      setState(() {
        if (status == AnimationStatus.dismissed) _shown = null;
      });
    });
  }

  @override
  void didUpdateWidget(covariant InsideHost oldWidget) {
    super.didUpdateWidget(oldWidget);
    final entry = widget.entry;
    if (entry == oldWidget.entry) return;
    final still = MediaQuery.disableAnimationsOf(context);
    if (entry != null) {
      _shown = entry;
      still ? _over.value = 1 : _over.forward();
    } else if (still) {
      _over.value = 0;
      _shown = null;
    } else {
      _over.reverse();
    }
  }

  @override
  void dispose() {
    _curve.dispose();
    _over.dispose();
    super.dispose();
  }

  /// The next page comes from the right, the last one from the left.
  Widget _turn(Widget child, Animation<double> animation) {
    final coming = child.key == ObjectKey(_shown);
    final side = coming != appHistory.wentBack ? 1.0 : -1.0;
    return FadeTransition(
      opacity: animation,
      child: SlideTransition(
        position: Tween(
          begin: Offset(.045 * side, 0),
          end: Offset.zero,
        ).animate(animation),
        child: child,
      ),
    );
  }

  Widget _page(InsideEntry entry) => InsideScope(
    key: ObjectKey(entry),
    child: CssPart(
      'inside-page',
      child: Padding(
        padding: const EdgeInsets.fromLTRB(L.margin, 16, L.margin, 0),
        child: ListenableBuilder(
          listenable: entry,
          builder: (context, page) => Column(
            children: [
              // A profile begins with its name itself.
              if (entry.sheet == null && entry.profile == null)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: EntryTitle(entry: entry),
                ),
              Expanded(key: const ValueKey('page'), child: page!),
            ],
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.vertical(top: Radius.circular(S.l)),
            child: EntryView(entry: entry),
          ),
        ),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final covered = widget.entry != null;
    final shown = _shown;
    return Stack(
      fit: StackFit.expand,
      children: [
        Offstage(
          offstage: covered && _over.isCompleted,
          child: TickerMode(
            enabled: !covered,
            child: ExcludeFocus(
              excluding: covered,
              child: IgnorePointer(
                ignoring: covered,
                child: FadeTransition(
                  opacity: _below,
                  child: ScaleTransition(scale: _shrink, child: widget.child),
                ),
              ),
            ),
          ),
        ),
        if (shown != null)
          IgnorePointer(
            ignoring: !covered,
            child: FadeTransition(
              opacity: _curve,
              child: SlideTransition(
                position: Tween(
                  begin: const Offset(0, .035),
                  end: Offset.zero,
                ).animate(_curve),
                child: AnimatedSwitcher(
                  duration: MediaQuery.disableAnimationsOf(context)
                      ? Duration.zero
                      : const Duration(milliseconds: 300),
                  switchInCurve: M.emphasized,
                  switchOutCurve: M.emphasized.flipped,
                  transitionBuilder: _turn,
                  child: _page(shown),
                ),
              ),
            ),
          ),
      ],
    );
  }
}
