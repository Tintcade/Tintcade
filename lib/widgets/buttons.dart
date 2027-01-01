import 'package:material_ui/material_ui.dart';

import '../css.dart';
import '../tokens.dart';
import 'icons.dart';
import 'motion.dart';
import 'pressable.dart';

enum MDButtonKind { filled, tonal, outlined, text }

class MDButton extends StatelessWidget {
  const MDButton({
    super.key,
    required this.label,
    this.kind = MDButtonKind.filled,
    this.onTap,
    this.enabled = true,
    this.icon,
    this.trailing = false,
    this.height = 40,
    this.textSize = 14,
    this.textWeight = 600,
    this.iconSize = 22,
    this.leadingSpace = 24,
    this.trailingSpace = 24,
    this.withLeadingIconLeadingSpace = 20,
    this.withTrailingIconTrailingSpace = 18,
    double? borderRadius,
  }) : _radius = borderRadius;

  final String label;
  final MDButtonKind kind;
  final VoidCallback? onTap;
  final bool enabled;
  final String? icon;
  final bool trailing;
  final double height;
  final double textSize;
  final double textWeight;
  final double iconSize;
  final double leadingSpace;
  final double trailingSpace;
  final double withLeadingIconLeadingSpace;
  final double withTrailingIconTrailingSpace;
  final double? _radius;
  double get borderRadius => _radius ?? S.full;

  @override
  Widget build(BuildContext context) {
    final hasIcon = icon != null;
    final isLeading = hasIcon && !trailing;
    final isTrailing = hasIcon && trailing;

    late Color bg;
    late Color fg;
    Color? borderColor;
    var opacity = 1.0;

    switch (kind) {
      case MDButtonKind.filled:
        if (enabled) {
          bg = C.primary;
          fg = C.onPrimary;
        } else {
          bg = C.surfaceContainerHighest;
          fg = C.onSurfaceVariant;
          opacity = 0.6;
        }
      case MDButtonKind.tonal:
        if (enabled) {
          bg = C.secondaryContainer;
          fg = C.onSecondaryContainer;
        } else {
          bg = fade(C.onSurface, 0.12);
          fg = fade(C.onSurface, 0.38);
        }
      case MDButtonKind.outlined:
        bg = Colors.transparent;
        if (enabled) {
          fg = C.primary;
          borderColor = C.outline;
        } else {
          fg = fade(C.onSurface, 0.38);
          borderColor = fade(C.onSurface, 0.12);
        }
      case MDButtonKind.text:
        bg = Colors.transparent;
        fg = enabled ? C.primary : fade(C.onSurface, 0.38);
    }

    final labelText = CssText(
      label,
      style: gs(textSize, weight: textWeight, lineHeight: 20 / textSize),
    );

    final content = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (isLeading)
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: SymbolIcon(icon!, size: iconSize),
          ),
        labelText,
        if (isTrailing)
          Padding(
            padding: const EdgeInsets.only(left: 8),
            child: SymbolIcon(icon!, size: iconSize),
          ),
      ],
    );

    return Pressable(
      onTap: enabled ? onTap : null,
      enabled: enabled,
      cursor: enabled && onTap != null
          ? SystemMouseCursors.click
          : MouseCursor.defer,
      focusRadius: borderRadius,
      builder: (context, state) {
        return Opacity(
          opacity: opacity,
          child: CssBox(
            'button',
            classes: {kind.name},
            disabled: !enabled,
            height: height,
            padding: EdgeInsets.only(
              left: isLeading ? withLeadingIconLeadingSpace : leadingSpace,
              right: isTrailing ? withTrailingIconTrailingSpace : trailingSpace,
            ),
            decoration: BoxDecoration(
              color: bg,
              borderRadius: BorderRadius.circular(borderRadius),
              border: borderColor == null
                  ? null
                  : Border.all(color: borderColor, width: 1),
            ),
            child: Align(
              widthFactor: 1,
              child: TweenColor(
                color: fg,
                duration: Duration.zero,
                child: content,
              ),
            ),
          ),
        );
      },
    );
  }
}

enum CssButtonKind { filled, tonal, outlineLight, text }

class CssButton extends StatelessWidget {
  const CssButton({
    super.key,
    required this.label,
    this.kind = CssButtonKind.filled,
    this.onTap,
    this.enabled = true,
    this.icon,
    this.iconSize = 22,
    this.textSize = 14,
    this.height = 40,
    this.horizontalPadding,
    double? borderRadius,
    this.focusable,
    this.focusNode,
  }) : _radius = borderRadius;

  final String label;
  final CssButtonKind kind;
  final VoidCallback? onTap;
  final bool enabled;
  final String? icon;
  final double iconSize;
  final double textSize;
  final double height;
  final double? horizontalPadding;
  final double? _radius;
  double get borderRadius => _radius ?? S.full;
  final bool? focusable;
  final FocusNode? focusNode;

  @override
  Widget build(BuildContext context) {
    final pad = horizontalPadding ?? (kind == CssButtonKind.text ? 16.0 : 24.0);
    return Pressable(
      focusNode: focusNode,
      onTap: enabled ? onTap : null,
      enabled: enabled,
      focusable: focusable,
      cursor: enabled && onTap != null
          ? SystemMouseCursors.click
          : MouseCursor.defer,
      focusRadius: borderRadius,
      builder: (context, state) {
        Color bg;
        Color fg;
        Color? border;
        switch (kind) {
          case CssButtonKind.filled:
            fg = enabled ? C.onPrimary : C.onSurfaceVariant;
            bg = !enabled
                ? C.surfaceContainerHighest
                : state.pressed
                ? mix(C.onPrimary, 0.12, C.primary)
                : state.hovered
                    ? mix(C.onPrimary, 0.08, C.primary)
                    : C.primary;
          case CssButtonKind.tonal:
            if (!enabled) {
              bg = C.surfaceContainerHighest;
              fg = C.onSurfaceVariant;
            } else {
              fg = C.onSecondaryContainer;
              bg = state.pressed
                  ? mix(C.onSecondaryContainer, 0.12, C.secondaryContainer)
                  : state.hovered
                      ? mix(C.onSecondaryContainer, 0.08, C.secondaryContainer)
                      : C.secondaryContainer;
            }
          case CssButtonKind.outlineLight:
            fg = C.onPrimaryContainer;
            border = fade(C.onPrimaryContainer, 0.45);
            bg = state.pressed
                ? fade(C.onPrimaryContainer, 0.12)
                : state.hovered
                    ? fade(C.onPrimaryContainer, 0.08)
                    : Colors.transparent;
          case CssButtonKind.text:
            fg = C.primary;
            bg = state.pressed
                ? fade(C.primary, 0.12)
                : state.hovered
                    ? fade(C.primary, 0.08)
                    : Colors.transparent;
        }
        final cursor = enabled ? SystemMouseCursors.click : MouseCursor.defer;
        return MouseRegion(
          cursor: cursor,
          child: Springy(
            scale: state.pressed && enabled ? 0.95 : 1,
            child: CssBox(
              'button',
              classes: {kind.name},
              disabled: !enabled,
              duration: const Duration(milliseconds: 160),
              curve: M.emphasized,
              constraints: BoxConstraints(minHeight: height),
              padding: EdgeInsets.symmetric(horizontal: pad),
              decoration: BoxDecoration(
                color: bg,
                borderRadius: BorderRadius.circular(borderRadius),
                border: border == null ? null : Border.all(color: border, width: 1),
              ),
              child: TweenColor(
                color: fg,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    if (icon != null)
                      Padding(
                        padding: const EdgeInsets.only(right: 8),
                        child: SymbolIcon(icon!, size: iconSize),
                      ),
                    CssText(
                      label,
                      style: gs(textSize,
                          weight: 600, lineHeight: 20 / textSize),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

class ChipButton extends StatelessWidget {
  const ChipButton({
    super.key,
    required this.label,
    required this.selected,
    this.onTap,
    this.enabled = true,
    this.focusNode,
  });

  final String label;
  final bool selected;
  final VoidCallback? onTap;
  final bool enabled;
  final FocusNode? focusNode;

  @override
  Widget build(BuildContext context) {
    return Pressable(
      onTap: enabled ? onTap : null,
      enabled: enabled,
      focusNode: focusNode,
      builder: (context, state) {
        Color bg;
        Color fg;
        Color? border;
        if (selected) {
          fg = C.onSecondaryContainer;
          bg = state.pressed
              ? mix(C.onSecondaryContainer, 0.12, C.secondaryContainer)
              : state.hovered
                  ? mix(C.onSecondaryContainer, 0.08, C.secondaryContainer)
                  : C.secondaryContainer;
        } else {
          fg = state.hovered ? C.onSurface : C.onSurfaceVariant;
          bg = state.pressed
              ? fade(C.onSurface, 0.12)
              : state.hovered
                  ? fade(C.onSurface, 0.08)
                  : Colors.transparent;
          border = C.outlineVariant;
        }
        return CssBox(
          'chip',
          checked: selected,
          disabled: !enabled,
          duration: const Duration(milliseconds: 160),
          curve: M.emphasized,
          constraints: const BoxConstraints(minHeight: 36),
          padding: const EdgeInsets.symmetric(horizontal: 16),
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(S.full),
            border: border == null ? null : Border.all(color: border, width: 1),
          ),
          child: Align(
            widthFactor: 1,
            child: TweenColor(
              color: fg,
              child: CssText(label, style: gs(14, weight: 500)),
            ),
          ),
        );
      },
    );
  }
}

class DownloadButton extends StatelessWidget {
  const DownloadButton(this.label, this.icon, this.onTap,
      {super.key, this.title});
  final String label;
  final String icon;
  final VoidCallback? onTap;
  final String? title;

  @override
  Widget build(BuildContext context) {
    return CssTip(
      message: label,
      excludeFromSemantics: true,
      child: Pressable(
        semanticLabel: title == null ? label : '$label $title',
        focusRadius: L.dockItemRadius,
        enabled: onTap != null,
        onTap: onTap,
        builder: (context, state) => CssBox(
          'download-button',
          disabled: onTap == null,
          width: 44,
          height: 44,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: mix(
              C.onSecondaryContainer,
              state.pressed
                  ? .16
                  : state.hovered
                  ? .10
                  : 0,
              C.downloadButton,
            ),
            borderRadius: BorderRadius.circular(L.dockItemRadius),
          ),
          child: SymbolIcon(
            icon,
            size: 24,
            color: onTap == null
                ? fade(C.onSecondaryContainer, .4)
                : C.onSecondaryContainer,
          ),
        ),
      ),
    );
  }
}
