import 'package:material_ui/material_ui.dart';

import '../css.dart';
import '../tokens.dart';

/// The shape of what is still being loaded, with light passing over it.
class Skeleton extends StatefulWidget {
  const Skeleton({super.key, required this.child});

  /// Lines, as many as given, like the text that will be there.
  factory Skeleton.lines(int count, {Key? key}) => Skeleton(
        key: key,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          spacing: 10,
          children: [
            for (var i = 0; i < count; i++)
              FractionallySizedBox(
                widthFactor: i == count - 1 ? .55 : 1 - (i % 3) * .08,
                child: const Bone(height: 14),
              ),
          ],
        ),
      );

  /// Rows with a picture, like a list.
  factory Skeleton.rows(int count, {Key? key, double picture = 44}) => Skeleton(
        key: key,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          spacing: 14,
          children: [
            for (var i = 0; i < count; i++)
              Row(
                spacing: 14,
                children: [
                  Bone(width: picture, height: picture, round: true),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      spacing: 8,
                      children: [
                        FractionallySizedBox(
                          widthFactor: .5 - (i % 3) * .08,
                          child: const Bone(height: 13),
                        ),
                        FractionallySizedBox(
                          widthFactor: .3 + (i % 2) * .08,
                          child: const Bone(height: 11),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
          ],
        ),
      );

  final Widget child;

  @override
  State<Skeleton> createState() => _SkeletonState();
}

class _SkeletonState extends State<Skeleton>
    with SingleTickerProviderStateMixin {
  late final _pass = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1500),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      _pass.stop();
    } else if (!_pass.isAnimating) {
      _pass.repeat();
    }
  }

  @override
  void dispose() {
    _pass.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
        child: RepaintBoundary(
          child: FadeTransition(
            opacity: TweenSequence([
              TweenSequenceItem(tween: Tween(begin: .55, end: 1.0), weight: 1),
              TweenSequenceItem(tween: Tween(begin: 1.0, end: .55), weight: 1),
            ]).animate(CurvedAnimation(parent: _pass, curve: M.easeInOut)),
            child: widget.child,
          ),
        ),
      );
}

/// One piece of a [Skeleton].
class Bone extends StatelessWidget {
  const Bone({super.key, this.width, this.height, this.round = false});

  final double? width;
  final double? height;
  final bool round;

  @override
  Widget build(BuildContext context) => CssBox(
        'skeleton',
        width: width,
        height: height,
        decoration: BoxDecoration(
          color: fade(C.onSurface, .08),
          borderRadius: BorderRadius.circular(round ? S.full : S.s),
        ),
      );
}
