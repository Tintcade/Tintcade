import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../art_cache.dart';
import '../game_action.dart';
import '../game_library.dart';
import '../notifications.dart';
import '../platform.dart' show errorText;
import '../steam.dart' show steamBrowserOff;
import '../steam_ready.dart';
import '../tokens.dart';
import '../widgets.dart';
import 'achievement_progress.dart';
import 'achievement_sets.dart';
import 'achievements_dialog.dart';
import 'art_editor_dialog.dart';
import 'contained_art.dart';
import 'settings_dialog.dart';

class GameDetail extends StatefulWidget {
  const GameDetail({
    super.key,
    required this.game,
    required this.origin,
    required this.onBack,
    required this.onInstall,
    required this.save,
    required this.useGameBackground,
    this.steamGridDbKey = '',
    this.logoOnRight = false,
    this.showProton = false,
    this.onRemoved,
  });

  final Game game;
  final String origin;
  final VoidCallback onBack;
  final ValueChanged<Game> onInstall;
  final SaveGame save;
  final bool useGameBackground;
  final String steamGridDbKey;
  final bool logoOnRight;
  final bool showProton;
  final VoidCallback? onRemoved;

  @override
  State<GameDetail> createState() => _GameDetailState();
}

class _GameDetailState extends State<GameDetail> {
  bool _editing = false;
  bool _achievementsOpening = false;
  bool _busy = false;
  bool _logoFailed = false;
  bool _menuOpen = false;
  bool _uninstalling = false;
  bool _menuHovered = false;
  final bool _menuPressed = false;
  final OverlayPortalController _menuPortal = OverlayPortalController();
  final LayerLink _menuLink = LayerLink();
  final Object _menuTapGroup = Object();
  final GlobalKey _achievementsKey = GlobalKey();
  late final ValueNotifier<Game> _gameNotifier;

  @override
  void initState() {
    super.initState();
    _gameNotifier = ValueNotifier<Game>(widget.game);
  }

  @override
  void dispose() {
    _gameNotifier.dispose();
    super.dispose();
  }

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
    if (oldWidget.game != widget.game) {
      _gameNotifier.value = widget.game;
    }
    if (oldWidget.game.id != widget.game.id) {
      _logoFailed = false;
    }
    if (oldWidget.game.art.logo != widget.game.art.logo) {
      _logoFailed = false;
    }
  }



  Future<void> _toggleFavorite() async {
    setState(() => _busy = true);
    try {
      await widget.save(
        widget.game.copyWith(favorite: !widget.game.favorite),
      );
    } catch (_) {
      notifications.notify(
        title: widget.game.name,
        body: 'Could not save favorite.',
        icon: 'error',
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _openFolder() async {
    try {
      final result = await showGameFolder(widget.game);
      if (result.isNotEmpty) {
        notifications.notify(
          title: widget.game.name,
          body: result,
          icon: 'error',
        );
      }
    } catch (e) {
      notifications.notify(
        title: widget.game.name,
        body: errorText(e),
        icon: 'error',
      );
    }
  }

  Future<void> _uninstall() async {
    final game = widget.game;
    final method = uninstallMethod(game);
    _setMenu(false);
    if (_uninstalling || method == null) return;
    void notify(String body, {String icon = 'delete'}) =>
        notifications.notify(title: game.name, body: body, icon: icon);
    if (isGameActive(game)) {
      notify('Close the game first.', icon: 'error');
      return;
    }
    // Steam asks by itself, when it has a window to do so.
    if (method != UninstallMethod.steam || await steamBrowserOff()) {
      if (!mounted) return;
      final local = method == UninstallMethod.local;
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(
            local ? 'Remove ${game.name}?' : 'Uninstall ${game.name}?',
          ),
          content: Text(
            local
                ? 'It will only disappear from Tintcade. The game files stay on your computer.'
                : 'The game files will be deleted. Saves that are not in the cloud may be lost.',
          ),
          actions: [
            TextButton(
              autofocus: true,
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancel'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(local ? 'Remove' : 'Uninstall'),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;
    } else {
      notify('Confirm in the Steam window that opens.');
    }
    _uninstalling = true;
    try {
      if (method == UninstallMethod.steam && await steamBrowserOff()) {
        if (!mounted || !await readySteam(context, owner: game.steamOwner)) {
          return;
        }
      }
      if (await uninstallGame(game)) {
        notify(method == UninstallMethod.local
            ? 'Removed from Tintcade.'
            : 'Uninstalled.');
        if (mounted) widget.onRemoved?.call();
      }
    } catch (error) {
      notify(errorText(error), icon: 'error');
    } finally {
      _uninstalling = false;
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
      builder: (context) => ArtEditorDialog(
        game: widget.game,
        save: widget.save,
        steamGridDbKey: widget.steamGridDbKey,
      ),
    );
    if (mounted) setState(() => _editing = false);
  }

  Future<void> _setAchievementPriority(String priority) async {
    try {
      await widget.save(widget.game.copyWith(achievementPriority: priority));
    } catch (_) {
      notifications.notify(
        title: widget.game.name,
        body: 'Could not save settings.',
        icon: 'error',
      );
    }
  }

  Future<void> _openSettings() async {
    if (_editing) return;
    _setMenu(false);
    setState(() => _editing = true);
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      barrierColor: fade(C.scrim, 0.65),
      builder: (context) => GameSettingsDialog(
        game: _gameNotifier,
        onPriority: _setAchievementPriority,
      ),
    );
    if (mounted) setState(() => _editing = false);
  }

  Future<void> _openAchievements() async {
    if (_achievementsOpening) return;
    final reduced = MediaQuery.maybeOf(context)?.disableAnimations ?? false;
    final box =
        _achievementsKey.currentContext?.findRenderObject() as RenderBox?;
    Rect? startRect;
    if (box != null && box.hasSize) {
      startRect = box.localToGlobal(Offset.zero) & box.size;
    }
    setState(() => _achievementsOpening = true);
    await showGeneralDialog<void>(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'Close achievements',
      barrierColor: fade(C.scrim, 0.65),
      transitionDuration:
          reduced ? Duration.zero : M.achievementsExpandDuration,
      pageBuilder: (context, animation, secondaryAnimation) =>
          AchievementsDialog(game: _gameNotifier),
      transitionBuilder: (context, animation, secondaryAnimation, child) {
        double revealAt(double value, double start, double end) {
          final x = ((value - start) / (end - start)).clamp(0.0, 1.0);
          return M.achievementsText.transform(x);
        }

        return LayoutBuilder(
          builder: (context, constraints) {
            final width =
                (constraints.maxWidth - 48).clamp(0.0, 760.0).toDouble();
            final height =
                (constraints.maxHeight - 48).clamp(0.0, 640.0).toDouble();
            final endRect = Rect.fromCenter(
              center: Offset(
                  constraints.maxWidth / 2, constraints.maxHeight / 2),
              width: width,
              height: height,
            );
            final from = startRect ??
                Rect.fromCenter(
                  center: endRect.center,
                  width: 200,
                  height: 120,
                );
            return AnimatedBuilder(
              animation: animation,
              builder: (context, _) {
                final raw = animation.value;
                final closing = animation.status == AnimationStatus.reverse;
                final curve =
                    closing ? M.achievementsShrink : M.achievementsExpand;
                final t = reduced ? 1.0 : curve.transform(raw);
                final rect = reduced ? endRect : Rect.lerp(from, endRect, t)!;
                final reveal = reduced
                    ? 1.0
                    : closing
                        ? revealAt(raw, 0.55, 0.88)
                        : revealAt(raw, 0.30, 0.68);
                final color =
                    Color.lerp(C.surfaceContainerHigh, C.surfaceContainer,
                        curve.transform(reduced ? 1.0 : raw)) ??
                        C.surfaceContainer;
                return SizedBox.expand(
                  child: Stack(
                    children: [
                      Positioned.fromRect(
                        rect: rect,
                        child: Container(
                          decoration: BoxDecoration(
                            color: color,
                            borderRadius: BorderRadius.circular(S.xl),
                          ),
                          clipBehavior: Clip.antiAlias,
                          child: OverflowBox(
                            alignment: Alignment.center,
                            minWidth: width,
                            maxWidth: width,
                            minHeight: height,
                            maxHeight: height,
                            child: Transform.scale(
                              scale: reduced ? 1.0 : 0.97 + 0.03 * reveal,
                              child: Opacity(
                                opacity: reveal,
                                child: child,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                );
              },
            );
          },
        );
      },
    );
    if (!mounted) return;
    if (!reduced) {
      await Future<void>.delayed(M.achievementsExpandDuration);
      if (!mounted) return;
    }
    setState(() => _achievementsOpening = false);
  }

  @override
  Widget build(BuildContext context) {
    final game = widget.game;
    final hasBackdrop = !widget.useGameBackground &&
        game.art.background != null &&
        game.art.background!.isNotEmpty;

    final stats = <(String, String?, String)>[
      ('Playtime', game.playtime, 'schedule'),
      ('Last played', game.lastPlayed, 'calendar_month'),
      ('Size on disk', game.size, 'storage'),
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

          final hasLogo = game.art.logo != null &&
              game.art.logo!.isNotEmpty &&
              !_logoFailed;
          addGap();
          if (widget.logoOnRight && hasLogo) {
            infoChildren.add(_buildRightHeader(game, hasBackdrop));
          } else {
            infoChildren.add(_buildHeading(game, hasBackdrop));
            addGap();
            infoChildren.add(_buildActions(game));
          }
          if (stats.isNotEmpty) {
            addGap();
            infoChildren.add(
              Row(
                children: [
                  for (var i = 0; i < stats.length; i++) ...[
                    if (i > 0) const SizedBox(width: 12),
                    Expanded(
                      child: _statCard(stats[i].$1, stats[i].$2!, stats[i].$3),
                    ),
                  ],
                ],
              ),
            );
          }
          final about = game.description.isNotEmpty;
          final achieve = hasAchievements(game);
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
    final fallbackTitle = Row(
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
    final meta = Text(
      '${game.stores.map(storeLabel).join(' · ')} · ${game.installed ? 'Installed' : 'Not installed'}',
      style: gs(16, color: C.onSurfaceVariant),
    );

    final content = Padding(
      padding: hasBackdrop
          ? const EdgeInsets.all(16)
          : const EdgeInsets.symmetric(vertical: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          showLogo
              ? ContainedArt(
                  url: game.art.logo,
                  maxWidth: 220,
                  maxHeight: 86,
                  onFailed: () {
                    if (mounted) setState(() => _logoFailed = true);
                  },
                )
              : Row(children: [Flexible(child: fallbackTitle)]),
          const SizedBox(height: 12),
          meta,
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

  Widget _buildRightHeader(Game game, bool hasBackdrop) {
    final meta = Text(
      '${game.stores.map(storeLabel).join(' · ')} · ${game.installed ? 'Installed' : 'Not installed'}',
      style: gs(16, color: C.onSurfaceVariant),
    );
    final content = Padding(
      padding: hasBackdrop
          ? const EdgeInsets.all(16)
          : const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            flex: 3,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                meta,
                const SizedBox(height: 12),
                _buildActions(game),
              ],
            ),
          ),
          const SizedBox(width: 20),
          Expanded(
            flex: 2,
            child: SizedBox(
              height: 72,
              child: ArtImage(
                url: game.art.logo,
                fit: BoxFit.contain,
                alignment: Alignment.centerRight,
                trimTransparent: true,
                onFailed: () {
                  if (mounted) setState(() => _logoFailed = true);
                },
              ),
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
                    child: IntrinsicWidth(
                      child: Container(
                        padding: const EdgeInsets.all(6),
                        decoration: BoxDecoration(
                          color: C.surfaceContainerHigh,
                          borderRadius: BorderRadius.circular(S.l),
                        ),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            CssButton(
                              label: 'Settings',
                              icon: 'settings',
                              kind: CssButtonKind.text,
                              borderRadius: S.m,
                              height: 40,
                              horizontalPadding: 14,
                              onTap: _openSettings,
                            ),
                            const SizedBox(height: 2),
                            CssButton(
                              label: 'Manage Art',
                              icon: 'image',
                              kind: CssButtonKind.text,
                              borderRadius: S.m,
                              height: 40,
                              horizontalPadding: 14,
                              onTap: _openArtEditor,
                            ),
                            if (uninstallMethod(game) case final method?) ...[
                              const SizedBox(height: 2),
                              CssButton(
                                label: method == UninstallMethod.local
                                    ? 'Remove from Tintcade'
                                    : 'Uninstall',
                                icon: 'delete',
                                kind: CssButtonKind.text,
                                borderRadius: S.m,
                                height: 40,
                                horizontalPadding: 14,
                                onTap: _uninstall,
                              ),
                            ],
                          ],
                        ),
                      ),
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
        GameAction(game: game, onInstall: () => widget.onInstall(game)),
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
        if (widget.showProton && game.steamId != null)
          ProtonChip(appid: game.steamId!),
      ],
    );
  }

  Widget _statCard(String label, String value, String icon) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
      decoration: BoxDecoration(
        color: C.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(S.xl),
      ),
      child: Row(
        children: [
          SymbolIcon(icon, size: 28, color: C.onSurfaceVariant),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(label, style: gs(13.33, color: C.onSurfaceVariant)),
                Text(
                  value,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: gs(16, weight: 700, color: C.onSurface),
                ),
              ],
            ),
          ),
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
            child: LinkText(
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
    final summary = priorityAchievementSet(game);
    if (summary == null) return const SizedBox.shrink();
    final unlocked = summary.unlockedCount;
    final total = summary.totalCount;
    final reduced = MediaQuery.maybeOf(context)?.disableAnimations ?? false;
    final duration = Duration(milliseconds: reduced ? 0 : 140);
    final curve = M.achievementsCard;

    return Pressable(
      key: _achievementsKey,
      onTap: _achievementsOpening ? null : _openAchievements,
      focusRadius: S.xl,
      semanticLabel: 'Open achievements',
      builder: (context, state) {
        return AnimatedContainer(
          duration: Duration(milliseconds: reduced ? 0 : 160),
          curve: curve,
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
          decoration: BoxDecoration(
            color: state.hovered
                ? mix(C.onSurface, 0.06, C.surfaceContainerHigh)
                : C.surfaceContainerHigh,
            borderRadius: BorderRadius.circular(S.xl),
          ),
          child: AnimatedOpacity(
            opacity: _achievementsOpening ? 0 : 1,
            duration: duration,
            curve: curve,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Achievements',
                  style: gs(22,
                      weight: 500, lineHeight: 1.3, color: C.onSurface),
                ),
                if (unlocked != null && total != null) ...[
                  Padding(
                    padding: const EdgeInsets.only(top: 2, bottom: 10),
                    child: Text(
                      '$unlocked / $total',
                      style: gs(28,
                          weight: 600, lineHeight: 1.2, color: C.onSurface),
                    ),
                  ),
                  AchievementProgress(value: unlocked, max: total),
                  Padding(
                    padding: const EdgeInsets.only(top: 10),
                    child: Text(
                      '${(100 * unlocked / (total == 0 ? 1 : total)).round()}% complete',
                      style: gs(16, color: C.onSurfaceVariant),
                    ),
                  ),
                ] else if (total != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(
                      '$total achievements',
                      style: gs(16, color: C.onSurfaceVariant),
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }
}

