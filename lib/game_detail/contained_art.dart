import 'package:material_ui/material_ui.dart';

import '../art_cache.dart';

class ContainedArt extends StatefulWidget {
  const ContainedArt({
    super.key,
    required this.url,
    required this.maxWidth,
    required this.maxHeight,
    this.onFailed,
  });

  final String? url;
  final double maxWidth;
  final double maxHeight;
  final VoidCallback? onFailed;

  @override
  State<ContainedArt> createState() => _ContainedArtState();
}

class _ContainedArtState extends State<ContainedArt> {
  ArtData? _data;
  bool _failed = false;
  int _request = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(covariant ContainedArt oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.url != widget.url) _load();
  }

  void _load() {
    final url = widget.url;
    final request = ++_request;
    _failed = false;
    _data = null;
    if (url == null || url.isEmpty) return;
    final cached = ArtCache.peek(url);
    if (cached != null) {
      _data = cached;
      return;
    }
    ArtCache.load(url).then((data) {
      if (!mounted || request != _request) return;
      if (data == null) {
        setState(() => _failed = true);
        widget.onFailed?.call();
      } else {
        setState(() => _data = data);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final data = _failed ? null : _data;
    if (data == null) return const SizedBox.shrink();
    final natural = Size(
      (data.width ?? 1).toDouble(),
      (data.height ?? 1).toDouble(),
    );
    final fitted = applyBoxFit(
      BoxFit.contain,
      natural,
      Size(widget.maxWidth, widget.maxHeight),
    ).destination;
    final dpr = MediaQuery.devicePixelRatioOf(context);
    return Image.memory(
      data.bytes,
      width: fitted.width,
      height: fitted.height,
      fit: BoxFit.contain,
      cacheWidth: (fitted.width * dpr).round(),
      filterQuality: FilterQuality.low,
      gaplessPlayback: true,
      errorBuilder: (context, error, stack) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          setState(() => _failed = true);
          widget.onFailed?.call();
        });
        return const SizedBox.shrink();
      },
    );
  }
}

