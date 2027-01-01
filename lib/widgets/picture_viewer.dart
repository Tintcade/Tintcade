import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../art_cache.dart';
import '../couch_mode/pad.dart';
import '../couch_mode/pad_keys.dart';
import '../css.dart';
import '../tokens.dart';
import '../widgets.dart';

/// A small picture that is there at once, and the same one in full.
typedef ViewedPicture = ({String small, String large});

/// Shows [pictures] as large as the window. Answers with the last one shown.
/// [actions] are on top, for the picture at that place.
Future<int?> showPictures(
  BuildContext context,
  List<ViewedPicture> pictures, {
  int first = 0,
  List<(String icon, String label, void Function(int at) onTap)> actions =
      const [],
}) =>
    showDialog<int>(
      context: context,
      barrierColor: fade(C.scrim, .88),
      builder: (context) =>
          _PictureViewer(pictures: pictures, first: first, actions: actions),
    );

/// A round button over a picture.
class PictureButton extends StatelessWidget {
  const PictureButton({
    super.key,
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final String icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => CssTip(
        message: label,
        child: Pressable(
          onTap: onTap,
          focusRadius: S.full,
          semanticLabel: label,
          builder: (context, state) => Container(
            width: 40,
            height: 40,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: fade(C.scrim, state.hovered ? .8 : .5),
              shape: BoxShape.circle,
            ),
            child: SymbolIcon(icon, size: 26, color: Colors.white),
          ),
        ),
      );
}

class _PictureViewer extends StatefulWidget {
  const _PictureViewer({
    required this.pictures,
    required this.first,
    required this.actions,
  });

  final List<ViewedPicture> pictures;
  final int first;
  final List<(String, String, void Function(int))> actions;

  @override
  State<_PictureViewer> createState() => _PictureViewerState();
}

class _PictureViewerState extends State<_PictureViewer> {
  late int _at = widget.first;

  void _step(int by) =>
      setState(() => _at = (_at + by) % widget.pictures.length);

  void _close() => Navigator.of(context).pop(_at);

  bool _pad(PadKey key) {
    switch (key) {
      case PadKey.left || PadKey.l1 || PadKey.l2:
        _step(-1);
      case PadKey.right || PadKey.r1 || PadKey.r2:
        _step(1);
      case PadKey.accept || PadKey.back:
        _close();
      default:
    }
    return true;
  }

  @override
  Widget build(BuildContext context) {
    final picture = widget.pictures[_at];
    final several = widget.pictures.length > 1;
    return PadKeys(
      onKey: _pad,
      child: CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.arrowLeft): () => _step(-1),
          const SingleActivator(LogicalKeyboardKey.arrowRight): () => _step(1),
          const SingleActivator(LogicalKeyboardKey.escape): _close,
        },
        child: Focus(
          autofocus: true,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: _close,
            child: CssBox(
              'picture-viewer',
              padding: const EdgeInsets.all(32),
              child: Stack(
                fit: StackFit.expand,
                children: [
                  ArtImage(url: picture.small, fit: BoxFit.contain),
                  ArtImage(url: picture.large, fit: BoxFit.contain),
                  if (several) ...[
                    Align(
                      alignment: Alignment.centerLeft,
                      child: PictureButton(
                        icon: 'chevron_left',
                        label: 'Previous picture',
                        onTap: () => _step(-1),
                      ),
                    ),
                    Align(
                      alignment: Alignment.centerRight,
                      child: PictureButton(
                        icon: 'chevron_right',
                        label: 'Next picture',
                        onTap: () => _step(1),
                      ),
                    ),
                  ],
                  Align(
                    alignment: Alignment.topRight,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      spacing: 8,
                      children: [
                        for (final (icon, label, onTap) in widget.actions)
                          PictureButton(
                            icon: icon,
                            label: label,
                            onTap: () => onTap(_at),
                          ),
                        PictureButton(
                          icon: 'close',
                          label: 'Close',
                          onTap: _close,
                        ),
                      ],
                    ),
                  ),
                  if (several)
                    Align(
                      alignment: Alignment.bottomCenter,
                      child: CssText(
                        '${_at + 1} / ${widget.pictures.length}',
                        style: gs(14, weight: 500, color: Colors.white),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
