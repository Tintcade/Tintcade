import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../css.dart';
import '../pages/reader.dart';
import '../tokens.dart';
import 'pressable.dart';

final _urlPattern = RegExp(
  "(?:https?://|www\\.)[^\\s<>()\\[\\]{}\"']+|"
  "\\b[A-Za-z0-9-]+(?:\\.[A-Za-z0-9-]+)*\\."
  "(?:com|org|net|gg|io|dev|app|co|gl|edu|gov|uk|de|fr|me|tv|xyz|info|us|ca)"
  "\\b(?:/[^\\s<>()\\[\\]{}\"']*)?",
  caseSensitive: false,
);

String _trimUrl(String value) {
  var end = value.length;
  while (end > 0 && '.,;:!?'.contains(value[end - 1])) {
    end--;
  }
  return value.substring(0, end);
}

class LinkText extends StatelessWidget {
  const LinkText(
    this.text, {
    super.key,
    this.style,
    this.textAlign,
    this.maxLines,
    this.overflow = TextOverflow.clip,
  }) : raw = false;

  /// As with [CssText.raw].
  const LinkText.raw(
    this.text, {
    super.key,
    this.style,
    this.textAlign,
    this.maxLines,
    this.overflow = TextOverflow.clip,
  }) : raw = true;

  final bool raw;
  final String text;
  final TextStyle? style;
  final TextAlign? textAlign;
  final int? maxLines;
  final TextOverflow overflow;

  @override
  Widget build(BuildContext context) {
    final text = raw ? this.text : tr(this.text);
    final base = DefaultTextStyle.of(context).style.merge(style);
    final spans = <InlineSpan>[];
    var last = 0;
    for (final match in _urlPattern.allMatches(text)) {
      final raw = match.group(0) ?? '';
      final url = _trimUrl(raw);
      if (url.isEmpty) continue;
      final start = match.start;
      final end = start + url.length;
      if (start > last) {
        spans.add(TextSpan(text: text.substring(last, start)));
      }
      final href = url.contains('://') ? url : 'https://$url';
      spans.add(WidgetSpan(
        alignment: PlaceholderAlignment.baseline,
        baseline: TextBaseline.alphabetic,
        child: _LinkSpan(label: url, href: href, style: base),
      ));
      last = end;
    }
    if (spans.isEmpty) {
      return CssText(
        text,
        style: style,
        textAlign: textAlign,
        maxLines: maxLines,
        overflow: overflow,
      );
    }
    if (last < text.length) {
      spans.add(TextSpan(text: text.substring(last)));
    }
    return Text.rich(
      TextSpan(children: spans),
      style: style,
      textAlign: textAlign,
      maxLines: maxLines,
      overflow: overflow,
    );
  }
}

class _LinkSpan extends StatelessWidget {
  const _LinkSpan({
    required this.label,
    required this.href,
    required this.style,
  });

  final String label;
  final String href;
  final TextStyle style;

  @override
  Widget build(BuildContext context) {
    return Pressable(
      onTap: () => unawaited(openInside(context, href)),
      focusRadius: S.xs,
      cursor: SystemMouseCursors.click,
      semanticLabel: 'Open $label',
      builder: (context, state) {
        final color = state.pressed
            ? mix(C.onSurface, 0.25, C.primary)
            : state.hovered
                ? mix(C.onSurface, 0.12, C.primary)
                : C.primary;
        return CssText(
          label,
          style: style.copyWith(
            color: color,
            decoration: TextDecoration.underline,
            decorationColor: color,
          ),
        );
      },
    );
  }
}
