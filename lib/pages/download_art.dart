import 'package:material_ui/material_ui.dart';

import '../css.dart';
import '../art_cache.dart';
import '../download_queue.dart';
import '../tokens.dart';

class DownloadArt extends StatelessWidget {
  const DownloadArt(
    this.item, {
    super.key,
    this.background = false,
    this.small = false,
  });

  final Download item;
  final bool background;
  final bool small;

  @override
  Widget build(BuildContext context) {
    final art = item.game.art;
    final url =
        (background ? art.background : art.wide) ??
        (background ? art.wide : art.background) ??
        art.cover;
    final image = url == null ? null : ArtImage(url: url);

    if (background) {
      if (image == null) return const SizedBox.shrink();
      return ShaderMask(
        blendMode: BlendMode.dstIn,
        shaderCallback: (rect) =>
            LinearGradient(colors: [fade(C.artTitle, 0), C.artTitle])
                .createShader(rect),
        child: image,
      );
    }
    return CssBox('download-art',
      width: small ? 110 : 256,
      height: small ? 52 : 120,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(small ? S.thumbnail : S.l),
        color: C.secondaryContainer,
      ),
      child: Stack(
        fit: StackFit.expand,
        children: [
          ?image,
          if (!small && image == null)
            Positioned(
              left: 16,
              right: 16,
              bottom: 10,
              child: ExcludeSemantics(
                child: CssText(
                  item.title.toUpperCase(),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: gs(18, weight: 700, color: C.artTitle),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
