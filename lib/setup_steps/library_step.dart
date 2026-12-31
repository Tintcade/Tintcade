import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../css.dart';
import '../tokens.dart';
import 'sample_games.dart';
import 'toggle.dart';

class LibraryStep extends StatefulWidget {
  const LibraryStep({
    super.key,
    required this.stores,
    required this.active,
    required this.hideUninstalled,
    required this.hideTools,
    required this.onHideUninstalledChange,
    required this.onHideToolsChange,
  });

  final List<String> stores;
  final bool active;
  final bool hideUninstalled;
  final bool hideTools;
  final ValueChanged<bool> onHideUninstalledChange;
  final ValueChanged<bool> onHideToolsChange;

  @override
  State<LibraryStep> createState() => _LibraryStepState();
}

class _LibraryStepState extends State<LibraryStep> {
  int _count = 0;
  Timer? _timer;

  List<SampleGame> get _library =>
      sampleGames.where((game) => widget.stores.contains(game.store)).toList();

  @override
  void initState() {
    super.initState();
    _schedule();
  }

  @override
  void didUpdateWidget(covariant LibraryStep oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.active != widget.active ||
        oldWidget.stores.length != widget.stores.length) {
      _timer?.cancel();
      _schedule();
    }
  }

  void _schedule() {
    if (!widget.active || _count >= _library.length) return;
    _timer?.cancel();
    _timer = Timer(const Duration(milliseconds: 420), () {
      if (!mounted) return;
      setState(() => _count += 1);
      _schedule();
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final library = _library;
    final synced = library.take(_count.clamp(0, library.length)).toList();
    final visible = synced
        .where((game) =>
            (!widget.hideUninstalled || game.installed) &&
            (!widget.hideTools || !game.tool))
        .toList();
    final complete = _count == library.length;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Wrap(
                spacing: 12,
                runSpacing: 4,
                children: [
                  for (final store in widget.stores)
                    CssText(
                      '$store · ${synced.where((g) => g.store == store).length}',
                      style: gs(16, color: C.primary),
                    ),
                ],
              ),
            ),
            CssText(
              complete ? 'Sync complete' : 'Syncing…',
              style: gs(13.33, color: C.onSurfaceVariant),
            ),
          ],
        ),
        const SizedBox(height: 8),
        CssBox('library-step',
          height: 96,
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          decoration: BoxDecoration(
            color: C.surfaceContainerLow,
            borderRadius: BorderRadius.circular(S.m),
          ),
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (visible.isNotEmpty)
                  for (final game in visible)
                    Padding(
                      padding: const EdgeInsets.all(4),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          CssText.raw(game.title, style: gs(16)),
                          CssText(
                            game.store,
                            style: gs(13.33, color: C.onSurfaceVariant),
                          ),
                        ],
                      ),
                    )
                else
                  Padding(
                    padding: const EdgeInsets.all(4),
                    child: Row(
                      children: [
                        CssText(
                          _count > 0
                              ? 'No games match these filters'
                              : 'Waiting for games…',
                          style: gs(16),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 8),
        Toggle(
          label: 'Hide uninstalled games',
          checked: widget.hideUninstalled,
          onChange: widget.onHideUninstalledChange,
        ),
        const SizedBox(height: 8),
        Toggle(
          label: 'Hide tools',
          checked: widget.hideTools,
          onChange: widget.onHideToolsChange,
        ),
      ],
    );
  }
}

