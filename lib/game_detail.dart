import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'art_cache.dart';
import 'game_library.dart';
import 'platform.dart' show errorText;
import 'tokens.dart';
import 'widgets.dart';

typedef SaveGame = Future<void> Function(Game next);

String storeLabel(String store) => store == 'Epic' ? 'Epic Games' : store;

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

class GameDetail extends StatefulWidget {
  const GameDetail({
    super.key,
    required this.game,
    required this.origin,
    required this.onBack,
    required this.save,
    required this.useGameBackground,
  });

  final Game game;
  final String origin;
  final VoidCallback onBack;
  final SaveGame save;
  final bool useGameBackground;

  @override
  State<GameDetail> createState() => _GameDetailState();
}

class _GameDetailState extends State<GameDetail> {
  bool _editing = false;
  bool _busy = false;
  String _status = '';
  bool _logoFailed = false;
  bool _menuOpen = false;
  bool _menuHovered = false;
  final bool _menuPressed = false;
  final OverlayPortalController _menuPortal = OverlayPortalController();
  final LayerLink _menuLink = LayerLink();
  final Object _menuTapGroup = Object();

  void _setMenu(bool open) {
    if (open == _menuOpen) return;
    setState(() => _menuOpen = open);
    if (open) {
      _menuPortal.show();
    } else {
      _menuPortal.hide();
    }
  }

  @override
  void didUpdateWidget(covariant GameDetail oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.game.id != widget.game.id) {
      _logoFailed = false;
      _status = '';
    }
    if (oldWidget.game.art.logo != widget.game.art.logo) {
      _logoFailed = false;
    }
  }

  Future<void> _play() async {
    try {
      final result = await playGame(widget.game);
      if (mounted) setState(() => _status = result);
    } catch (e) {
      if (mounted) setState(() => _status = errorText(e));
    }
  }

  Future<void> _toggleFavorite() async {
    setState(() => _busy = true);
    try {
      await widget.save(
        widget.game.copyWith(favorite: !widget.game.favorite),
      );
    } catch (_) {
      if (mounted) setState(() => _status = 'Could not save favorite.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _openFolder() async {
    try {
      final result = await showGameFolder(widget.game);
      if (mounted) setState(() => _status = result);
    } catch (e) {
      if (mounted) setState(() => _status = errorText(e));
    }
  }

  Future<void> _openArtEditor() async {
    if (_editing) return;
    _setMenu(false);
    setState(() => _editing = true);
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      barrierColor: fade(C.scrim, 0.65),
      builder: (context) => _ArtEditorDialog(
        game: widget.game,
        save: widget.save,
      ),
    );
    if (mounted) setState(() => _editing = false);
  }

  @override
  Widget build(BuildContext context) {
    final game = widget.game;
    final hasBackdrop = !widget.useGameBackground &&
        game.art.background != null &&
        game.art.background!.isNotEmpty;

    final stats = <(String, String?)>[
      ('Playtime', game.playtime),
      ('Last played', game.lastPlayed),
      ('Size on disk', game.size),
    ].where((entry) => entry.$2 != null && entry.$2!.isNotEmpty).toList();

    return Focus(
      autofocus: true,
      onKeyEvent: (node, event) {
        if (event is KeyDownEvent &&
            event.logicalKey == LogicalKeyboardKey.escape) {
          if (_menuOpen) {
            _setMenu(false);
          } else {
            widget.onBack();
          }
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: LayoutBuilder(
        builder: (context, constraints) {
          final narrow = constraints.maxWidth <= 680;
          final aside = SizedBox(
            width: narrow ? 200 : 300,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                AspectRatio(
                  aspectRatio: 300 / 420,
                  child: Cover(
                    game: game,
                    radius: S.xl,
                    labelSize: L.coverType,
                  ),
                ),
                const SizedBox(height: 12),
                CssButton(
                  label: 'Back to ${widget.origin}',
                  kind: CssButtonKind.text,
                  icon: 'arrow_back',
                  iconSize: 22,
                  onTap: widget.onBack,
                ),
              ],
            ),
          );

          final infoChildren = <Widget>[];
          void addGap() {
            if (infoChildren.isNotEmpty) infoChildren.add(const SizedBox(height: 12));
          }

          addGap();
          infoChildren.add(_buildHeading(game, hasBackdrop));
          addGap();
          infoChildren.add(_buildActions(game));
          if (stats.isNotEmpty) {
            addGap();
            infoChildren.add(
              Row(
                children: [
                  for (var i = 0; i < stats.length; i++) ...[
                    if (i > 0) const SizedBox(width: 12),
                    Expanded(child: _statCard(stats[i].$1, stats[i].$2!)),
                  ],
                ],
              ),
            );
          }
          final about = game.description.isNotEmpty;
          final achieve = game.achievements != null ||
              (game.achievementTotal != null);
          if (about || achieve) {
            addGap();
            if (about && achieve) {
              infoChildren.add(
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(flex: 3, child: _aboutCard(game)),
                    const SizedBox(width: 12),
                    Expanded(flex: 1, child: _achievementsCard(game)),
                  ],
                ),
              );
            } else if (about) {
              infoChildren.add(_aboutCard(game));
            } else {
              infoChildren.add(_achievementsCard(game));
            }
          }

          final info = Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: infoChildren,
          );

          if (narrow) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                aside,
                const SizedBox(height: 32),
                info,
              ],
            );
          }
          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              aside,
              const SizedBox(width: 32),
              Expanded(child: info),
            ],
          );
        },
      ),
    );
  }

  Widget _buildHeading(Game game, bool hasBackdrop) {
    final showLogo = game.art.logo != null &&
        game.art.logo!.isNotEmpty &&
        !_logoFailed;
    final headingTitle = showLogo
        ? ContainedArt(
            url: game.art.logo,
            maxWidth: 220,
            maxHeight: 72,
            onFailed: () {
              if (mounted) setState(() => _logoFailed = true);
            },
          )
        : Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (game.art.icon != null && game.art.icon!.isNotEmpty) ...[
                SizedBox(
                  width: 36,
                  height: 36,
                  child: ArtImage(url: game.art.icon, fit: BoxFit.contain),
                ),
                const SizedBox(width: 12),
              ],
              Flexible(
                child: Text(
                  game.name,
                  style: gs(40,
                      weight: 450,
                      lineHeight: 1.15,
                      letterSpacingEm: -0.035,
                      color: C.onSurface),
                ),
              ),
            ],
          );

    final content = Padding(
      padding: hasBackdrop
          ? const EdgeInsets.all(16)
          : const EdgeInsets.symmetric(vertical: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          showLogo
              ? headingTitle
              : Row(children: [Flexible(child: headingTitle)]),
          const SizedBox(height: 12),
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Text(
              '${storeLabel(game.store)} · ${game.installed ? 'Installed' : 'Not installed'}',
              style: gs(16, color: C.onSurfaceVariant),
            ),
          ),
        ],
      ),
    );

    return ClipRRect(
      borderRadius: BorderRadius.circular(S.l),
      child: Stack(
        children: [
          if (hasBackdrop)
            Positioned.fill(
              child: Opacity(
                opacity: 0.24,
                child: ArtImage(
                  url: game.art.background,
                  fit: BoxFit.cover,
                ),
              ),
            ),
          content,
        ],
      ),
    );
  }

  Widget _buildActions(Game game) {
    final favoriteBg = game.favorite
        ? C.primary
        : _busy
            ? C.surfaceContainerHighest
            : C.secondaryContainer;
    final favoriteFg = game.favorite
        ? C.onPrimary
        : _busy
            ? C.onSurfaceVariant
            : C.onSecondaryContainer;

    Widget moreMenu() {
      return CompositedTransformTarget(
        link: _menuLink,
        child: TapRegion(
          groupId: _menuTapGroup,
          child: OverlayPortal(
            controller: _menuPortal,
            overlayChildBuilder: (context) {
              return Align(
                alignment: Alignment.topLeft,
                child: CompositedTransformFollower(
                  link: _menuLink,
                  showWhenUnlinked: false,
                  targetAnchor: Alignment.bottomLeft,
                  offset: const Offset(0, 6),
                  child: TapRegion(
                    groupId: _menuTapGroup,
                    onTapOutside: (_) => _setMenu(false),
                    child: CssButton(
                      label: 'Manage Art',
                      kind: CssButtonKind.tonal,
                      borderRadius: S.m,
                      height: 40,
                      onTap: _openArtEditor,
                    ),
                  ),
                ),
              );
            },
            child: Pressable(
              onTap: () => _setMenu(!_menuOpen),
              focusRadius: S.full,
              semanticLabel: 'More options',
              builder: (context, state) {
                final hovered = _menuHovered || state.hovered;
                final pressed = _menuPressed || state.pressed;
                final bg = pressed
                    ? mix(C.onSecondaryContainer, 0.12, C.secondaryContainer)
                    : hovered
                        ? mix(C.onSecondaryContainer, 0.08,
                            C.secondaryContainer)
                        : C.secondaryContainer;
                return MouseRegion(
                  onEnter: (_) => setState(() => _menuHovered = true),
                  onExit: (_) => setState(() => _menuHovered = false),
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 160),
                    curve: M.emphasized,
                    width: 42,
                    height: 40,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: bg,
                      borderRadius: BorderRadius.circular(S.full),
                    ),
                    child: const SymbolIcon('more_horiz',
                        size: 22, color: C.onSecondaryContainer),
                  ),
                );
              },
            ),
          ),
        ),
      );
    }

    return Wrap(
      spacing: 8,
      runSpacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        CssButton(
          label: game.installed ? 'Play' : 'Install',
          kind: CssButtonKind.filled,
          icon: game.installed ? 'play_arrow' : 'download',
          iconSize: 22,
          onTap: _play,
        ),
        Pressable(
          onTap: _busy ? null : _toggleFavorite,
          enabled: !_busy,
          focusRadius: S.full,
          semanticLabel: 'Favorite',
          builder: (context, state) {
            final bg = game.favorite
                ? favoriteBg
                : state.pressed
                    ? (game.favorite
                        ? favoriteBg
                        : mix(C.onSecondaryContainer, 0.12,
                            C.secondaryContainer))
                    : state.hovered && !_busy
                        ? mix(C.onSecondaryContainer, 0.08,
                            C.secondaryContainer)
                        : C.secondaryContainer;
            final inner = AnimatedContainer(
              duration: const Duration(milliseconds: 160),
              curve: M.emphasized,
              width: 42,
              height: 40,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: game.favorite ? C.primary : bg,
                borderRadius: BorderRadius.circular(S.full),
              ),
              child: SymbolIcon(
                'favorite',
                size: 22,
                color: game.favorite ? favoriteFg : C.onSecondaryContainer,
              ),
            );
            return inner;
          },
        ),
        if (game.installed)
          Pressable(
            onTap: _openFolder,
            focusRadius: S.full,
            semanticLabel: 'Open folder',
            builder: (context, state) {
              final bg = state.pressed
                  ? mix(C.onSecondaryContainer, 0.12, C.secondaryContainer)
                  : state.hovered
                      ? mix(C.onSecondaryContainer, 0.08, C.secondaryContainer)
                      : C.secondaryContainer;
              return AnimatedContainer(
                duration: const Duration(milliseconds: 160),
                curve: M.emphasized,
                width: 42,
                height: 40,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: bg,
                  borderRadius: BorderRadius.circular(S.full),
                ),
                child: const SymbolIcon('folder_open',
                    size: 22, color: C.onSecondaryContainer),
              );
            },
          ),
        moreMenu(),
        if (_status.isNotEmpty)
          Text(_status, style: gs(13.33)),
      ],
    );
  }

  Widget _statCard(String label, String value) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
      decoration: BoxDecoration(
        color: C.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(S.xl),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: gs(13.33, color: C.onSurfaceVariant)),
          Text(value, style: gs(16, weight: 700, color: C.onSurface)),
        ],
      ),
    );
  }

  Widget _aboutCard(Game game) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
      decoration: BoxDecoration(
        color: C.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(S.xl),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'About',
            style: gs(22, weight: 500, lineHeight: 1.3, color: C.onSurface),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Text(
              game.description,
              style: gs(16, color: C.onSurfaceVariant),
            ),
          ),
          if (game.genres.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final genre in game.genres)
                    Container(
                      constraints: const BoxConstraints(minHeight: 24),
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                      decoration: BoxDecoration(
                        color: C.secondaryContainer,
                        borderRadius: BorderRadius.circular(S.full),
                      ),
                      child: Align(
                        widthFactor: 1,
                        child: Text(
                          genre,
                          style: gs(11,
                              weight: 500,
                              lineHeight: 16 / 11,
                              color: C.onSecondaryContainer),
                        ),
                      ),
                    ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _achievementsCard(Game game) {
    final achievements = game.achievements;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
      decoration: BoxDecoration(
        color: C.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(S.xl),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Achievements',
            style: gs(22, weight: 500, lineHeight: 1.3, color: C.onSurface),
          ),
          if (achievements != null && achievements.length >= 2) ...[
            Padding(
              padding: const EdgeInsets.only(top: 2, bottom: 10),
              child: Text(
                '${achievements[0]} / ${achievements[1]}',
                style: gs(28,
                    weight: 600, lineHeight: 1.2, color: C.onSurface),
              ),
            ),
            _AchievementProgress(
              value: achievements[0],
              max: achievements[1],
            ),
            Padding(
              padding: const EdgeInsets.only(top: 10),
              child: Text(
                '${(100 * achievements[0] / (achievements[1] == 0 ? 1 : achievements[1])).round()}% complete',
                style: gs(16, color: C.onSurfaceVariant),
              ),
            ),
          ] else if (game.achievementTotal != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                '${game.achievementTotal} achievements',
                style: gs(16, color: C.onSurfaceVariant),
              ),
            ),
        ],
      ),
    );
  }
}

class _AchievementProgress extends StatelessWidget {
  const _AchievementProgress({required this.value, required this.max});

  final int value;
  final int max;

  @override
  Widget build(BuildContext context) {
    final fraction = max <= 0 ? 0.0 : (value / max).clamp(0.0, 1.0);
    return Semantics(
      label: 'Achievements unlocked',
      value: '$value of $max',
      child: ClipRRect(
        borderRadius: BorderRadius.circular(4),
        child: SizedBox(
          height: 8,
          child: Stack(
            children: [
              Positioned.fill(
                child: ColoredBox(color: fade(C.onSurface, 0.18)),
              ),
              FractionallySizedBox(
                widthFactor: fraction,
                child: const ColoredBox(color: C.primary),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ArtEditorDialog extends StatefulWidget {
  const _ArtEditorDialog({required this.game, required this.save});

  final Game game;
  final SaveGame save;

  @override
  State<_ArtEditorDialog> createState() => _ArtEditorDialogState();
}

class _ArtEditorDialogState extends State<_ArtEditorDialog> {
  late final TextEditingController _name =
      TextEditingController(text: widget.game.name);
  late final GameArt _art = widget.game.art.copy();
  int _reading = 0;
  bool _saving = false;
  String _error = '';

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _pickImage(String slot) async {
    int request = 0;
    setState(() {
      _reading += 1;
      _error = '';
      request = _reading;
    });
    try {
      final path = await pickImagePath();
      if (path == null) return;
      final bytes = await File(path).readAsBytes();
      final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
      final descriptor = await ui.ImageDescriptor.encoded(buffer);
      descriptor.dispose();
      buffer.dispose();
      final lower = path.toLowerCase();
      final mime = lower.endsWith('.png')
          ? 'image/png'
          : (lower.endsWith('.jpg') || lower.endsWith('.jpeg'))
              ? 'image/jpeg'
              : lower.endsWith('.webp')
                  ? 'image/webp'
                  : lower.endsWith('.gif')
                      ? 'image/gif'
                      : lower.endsWith('.bmp')
                          ? 'image/bmp'
                          : 'application/octet-stream';
      final dataUrl = 'data:$mime;base64,${base64Encode(bytes)}';
      if (!mounted) return;
      setState(() {
        _art.set(slot, dataUrl);
      });
    } catch (_) {
      if (mounted) {
        setState(() {
          _error = 'This image could not be opened. Choose another file.';
        });
      }
    } finally {
      if (mounted) {
        setState(() {
          _reading -= 1;
        });
      }
    }
    if (request < 0) return;
  }

  Future<void> _submit() async {
    if (_saving || _reading > 0 || _name.text.trim().isEmpty) return;
    setState(() {
      _saving = true;
      _error = '';
    });
    try {
      await widget.save(widget.game.copyWith(
        name: _name.text.trim(),
        art: _art,
      ));
      if (mounted) Navigator.of(context).pop();
    } catch (_) {
      if (mounted) {
        setState(() {
          _error =
              'Could not save artwork. Check the available storage and try again.';
          _saving = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final nameValid = _name.text.trim().isNotEmpty;
    final canSave = nameValid && !_saving && _reading == 0;
    final busyPicking = _saving || _reading > 0;

    return Dialog(
      backgroundColor: C.surfaceContainer,
      elevation: 0,
      shadowColor: Colors.transparent,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(S.xl),
      ),
      insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 660, maxHeight: 640),
        child: Shortcuts(
          shortcuts: const <ShortcutActivator, Intent>{
            SingleActivator(LogicalKeyboardKey.escape): DismissIntent(),
          },
          child: Actions(
            actions: <Type, Action<Intent>>{
              DismissIntent: CallbackAction<DismissIntent>(
                onInvoke: (_) {
                  if (!_saving) Navigator.of(context).pop();
                  return null;
                },
              ),
            },
            child: Focus(
              autofocus: true,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 24, vertical: 18),
                    child: Text(
                      'Manage Art',
                      style: gs(24, weight: 700, color: C.onSurface),
                    ),
                  ),
                  Flexible(
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.symmetric(horizontal: 24),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text('Game name',
                                  style: gs(16, color: C.onSurface)),
                              const SizedBox(height: 6),
                              TextField(
                                controller: _name,
                                enabled: !_saving,
                                maxLength: 100,
                                style: gs(16, color: C.onSurface),
                                decoration: InputDecoration(
                                  counterText: '',
                                  filled: true,
                                  fillColor: C.surfaceContainerLow,
                                  isDense: true,
                                  contentPadding: const EdgeInsets.symmetric(
                                      horizontal: 12, vertical: 10),
                                  enabledBorder: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(S.s),
                                    borderSide: const BorderSide(
                                        color: C.outline, width: 1),
                                  ),
                                  focusedBorder: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(S.s),
                                    borderSide: const BorderSide(
                                        color: C.primary, width: 2),
                                  ),
                                  disabledBorder: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(S.s),
                                    borderSide: const BorderSide(
                                        color: C.outlineVariant, width: 1),
                                  ),
                                ),
                                onChanged: (_) => setState(() {}),
                              ),
                            ],
                          ),
                          const SizedBox(height: 12),
                          for (final slot in artSlots)
                            Padding(
                              padding: const EdgeInsets.only(top: 6),
                              child: _artRow(
                                key: slot.$1,
                                label: slot.$2,
                                size: slot.$3,
                                busyPicking: busyPicking,
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                  if (_error.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(24, 8, 24, 0),
                      child: Text(
                        _error,
                        style: gs(16, color: C.error),
                      ),
                    ),
                  Padding(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 24, vertical: 18),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        Opacity(
                          opacity: _saving ? 0.45 : 1,
                          child: CssButton(
                            label: 'Cancel',
                            kind: CssButtonKind.text,
                            onTap: _saving
                                ? null
                                : () => Navigator.of(context).pop(),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Opacity(
                          opacity: canSave ? 1 : 0.45,
                          child: CssButton(
                            label: _saving ? 'Saving…' : 'Save',
                            kind: CssButtonKind.filled,
                            onTap: canSave ? _submit : null,
                          ),
                        ),
                      ],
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

  (double, double) _thumbSize(String key) {
    switch (key) {
      case 'cover':
        return (40, 60);
      case 'background':
        return (86, 28);
      case 'icon':
        return (40, 40);
      default:
        return (86, 40);
    }
  }

  Widget _artRow({
    required String key,
    required String label,
    required String size,
    required bool busyPicking,
  }) {
    final (thumbW, thumbH) = _thumbSize(key);
    final value = _art[key];
    final hasArt = value != null && value.isNotEmpty;
    final resetEnabled = hasArt && !busyPicking;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: C.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(S.m),
      ),
      child: Row(
        children: [
          SizedBox(
            width: 90,
            child: Center(
              child: Container(
                width: thumbW,
                height: thumbH,
                decoration: BoxDecoration(
                  color: C.surfaceContainerLow,
                  borderRadius: BorderRadius.circular(S.s),
                ),
                clipBehavior: Clip.antiAlias,
                child: hasArt
                    ? ArtImage(url: value, fit: BoxFit.contain)
                    : const Center(
                        child: SymbolIcon('image',
                            size: 22, color: C.onSurface),
                      ),
              ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(label,
                    style: gs(16, weight: 700, color: C.onSurface)),
                Text(size,
                    style: gs(13.33, color: C.onSurfaceVariant)),
              ],
            ),
          ),
          const SizedBox(width: 12),
          CssButton(
            label: 'Change',
            kind: CssButtonKind.tonal,
            onTap: busyPicking ? null : () => _pickImage(key),
            focusable: true,
          ),
          const SizedBox(width: 12),
          Opacity(
            opacity: resetEnabled ? 1 : 0.45,
            child: CssButton(
              label: 'Reset',
              kind: CssButtonKind.text,
              onTap: resetEnabled
                  ? () {
                      setState(() {
                        _art.set(key, null);
                      });
                    }
                  : null,
            ),
          ),
        ],
      ),
    );
  }
}
