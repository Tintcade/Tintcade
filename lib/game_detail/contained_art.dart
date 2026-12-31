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
  ArtSize? _size;
  ArtBounds? _bounds;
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
    _size = null;
    _bounds = null;
    if (url == null || url.isEmpty) return;
    ArtCache.measure(url).then((size) async {
      if (!mounted || request != _request) return;
      if (size == null) {
        setState(() => _failed = true);
        widget.onFailed?.call();
        return;
      }
      final bounds = await ArtCache.trimBounds(url);
      if (!mounted || request != _request) return;
      setState(() {
        _size = size;
        _bounds = bounds;
      });
    });
  }

  @override
  Widget build(BuildContext context) {
    final url = widget.url;
    final size = _failed ? null : _size;
    if (url == null || size == null) return const SizedBox.shrink();
    final rect = _bounds ?? ArtBounds.full;
    final natural = Size(
      size.width * rect.width,
      size.height * rect.height,
    );
    if (natural.width <= 0 || natural.height <= 0) {
      return const SizedBox.shrink();
    }
    final fitted = applyBoxFit(
      BoxFit.contain,
      natural,
      Size(widget.maxWidth, widget.maxHeight),
    ).destination;
    return SizedBox(
      width: fitted.width,
      height: fitted.height,
      child: TrimmedArt(
        url: url,
        size: size,
        bounds: _bounds,
        errorBuilder: (context, error, stack) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (!mounted) return;
            setState(() => _failed = true);
            widget.onFailed?.call();
          });
          return const SizedBox.shrink();
        },
      ),
    );
  }
}

