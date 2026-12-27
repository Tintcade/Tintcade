import 'package:material_ui/material_ui.dart';

import '../art_cache.dart';

class ShellBackdrop extends StatefulWidget {
  const ShellBackdrop({super.key, required this.url, required this.banner});

  final String url;
  final bool banner;

  @override
  State<ShellBackdrop> createState() => _ShellBackdropState();
}

class _ShellBackdropState extends State<ShellBackdrop> {
  ArtData? _data;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(covariant ShellBackdrop oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.url != widget.url) _load();
  }

  void _load() {
    final cached = ArtCache.peek(widget.url);
    if (cached != null) {
      _data = cached;
      return;
    }
    final url = widget.url;
    _data = null;
    ArtCache.load(url).then((data) {
      if (mounted && widget.url == url && data != null) {
        setState(() => _data = data);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final data = _data;
    if (data == null) return const SizedBox.shrink();
    if (widget.banner) {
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
                  child: Image.memory(
                    data.bytes,
                    fit: BoxFit.cover,
                    alignment: Alignment.topCenter,
                    width: width,
                    height: height,
                    cacheWidth: (width * dpr).round(),
                    gaplessPlayback: true,
                    filterQuality: FilterQuality.low,
                  ),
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
        child: Image.memory(
          data.bytes,
          fit: BoxFit.cover,
          alignment: Alignment.topCenter,
          width: double.infinity,
          height: double.infinity,
          cacheWidth: (width * dpr).round(),
          gaplessPlayback: true,
          filterQuality: FilterQuality.low,
        ),
      ),
    );
  }
}
