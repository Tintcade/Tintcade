import 'package:material_ui/material_ui.dart';

import '../art_cache.dart';

class ShellBackdrop extends StatelessWidget {
  const ShellBackdrop({super.key, required this.url, required this.banner});

  final String url;
  final bool banner;

  Widget _picture(double width, double? height, double dpr) => Image(
        image: ArtPicture(url, width: width * dpr),
        fit: BoxFit.cover,
        alignment: Alignment.topCenter,
        width: height == null ? double.infinity : width,
        height: height ?? double.infinity,
        gaplessPlayback: true,
        filterQuality: FilterQuality.low,
        errorBuilder: (_, _, _) => const SizedBox.shrink(),
      );

  @override
  Widget build(BuildContext context) {
    if (banner) {
      return LayoutBuilder(
        builder: (context, constraints) {
          final width = constraints.maxWidth;
          final height = constraints.maxHeight / 2;
          final dpr = MediaQuery.devicePixelRatioOf(context);
          return Align(
            alignment: Alignment.topCenter,
            child: SizedBox(
              width: width,
              height: height,
              child: ShaderMask(
                blendMode: BlendMode.dstIn,
                shaderCallback: (rect) => const LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  stops: [0, 0.65, 1],
                  colors: [
                    Colors.white,
                    Colors.white,
                    Color(0x00FFFFFF),
                  ],
                ).createShader(rect),
                child: Opacity(
                  opacity: 0.48,
                  child: _picture(width, height, dpr),
                ),
              ),
            ),
          );
        },
      );
    }
    final dpr = MediaQuery.devicePixelRatioOf(context);
    final width = MediaQuery.sizeOf(context).width;
    return ShaderMask(
      blendMode: BlendMode.dstIn,
      shaderCallback: (rect) => const LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [Colors.white, Color(0x00FFFFFF)],
      ).createShader(rect),
      child: Opacity(
        opacity: 0.48,
        child: _picture(width, null, dpr),
      ),
    );
  }
}
