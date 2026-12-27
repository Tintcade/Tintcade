import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'config.dart';
import 'platform.dart' show errorText;
import 'setup_steps.dart';
import 'tokens.dart';
import 'widgets.dart';

const setupSteps = [
  (
    label: 'Accounts',
    title: 'Connect accounts',
    hint: 'Choose at least one store to continue.',
  ),
  (
    label: 'Library',
    title: 'Import your library',
    hint: 'Preview a sync with example games from your connected stores.',
  ),
  (
    label: 'Appearance',
    title: 'Appearance',
    hint: 'Choose a theme and preview your accent color.',
  ),
  (
    label: 'Home screen',
    title: 'Home screen',
    hint: 'Choose what you see when you open Tintcade.',
  ),
  (
    label: 'Big Picture',
    title: 'Big Picture',
    hint: 'Test your controller and set up couch play.',
  ),
  (
    label: 'Startup',
    title: 'Startup',
    hint: 'Choose how Tintcade should behave at your desk.',
  ),
];

class Setup extends StatefulWidget {
  const Setup({
    super.key,
    required this.config,
    required this.onChange,
    required this.onFinish,
  });

  final Config config;
  final ValueChanged<Config> onChange;
  final VoidCallback onFinish;

  @override
  State<Setup> createState() => _SetupState();
}

class _SetupState extends State<Setup> with TickerProviderStateMixin {
  int _step = 0;
  bool _leaving = false;
  bool _saving = false;
  String _saveError = '';
  Timer? _leaveTimer;

  late final AnimationController _reveal = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 240),
  );
  late final AnimationController _headIn = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 220),
  );
  late final AnimationController _bodyIn = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 240),
  );
  late final AnimationController _leave = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 140),
  );

  @override
  void initState() {
    super.initState();
    _reveal.forward();
    _headIn.forward();
    _bodyIn.forward();
  }

  @override
  void dispose() {
    _leaveTimer?.cancel();
    _reveal.dispose();
    _headIn.dispose();
    _bodyIn.dispose();
    _leave.dispose();
    super.dispose();
  }

  void _update(Config next) => widget.onChange(next);

  void _go(int next) {
    if (next == _step || _leaving) return;
    setState(() => _leaving = true);
    _leave.forward(from: 0);
    _leaveTimer?.cancel();
    _leaveTimer = Timer(const Duration(milliseconds: 140), () {
      if (!mounted) return;
      setState(() {
        _step = next;
        _leaving = false;
      });
      _leave.value = 0;
      _headIn.forward(from: 0);
      _bodyIn.forward(from: 0);
    });
  }

  Future<void> _finish() async {
    setState(() {
      _saving = true;
      _saveError = '';
    });
    try {
      final saved = await saveConfig(
        widget.config.copyWith(firstSetupCompleted: true),
      );
      widget.onChange(saved);
      widget.onFinish();
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _saveError = errorText(error);
        _saving = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final config = widget.config;
    final stores = config.stores;
    final current = setupSteps[_step];

    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final height = constraints.maxHeight;
        final cardWidth = width <= 760
            ? width - 32
            : (708.0 < width - 112 ? 708.0 : width - 112);
        final cardHeight =
            height < 648 ? (height - 48).clamp(0.0, 600.0) : 600.0;
        final hPadding = clampNum(0.035 * width, 24, 44);
        final titleSize = clampNum(0.03 * width, 26, 34);
        final scrollable = width <= 760 || height <= 660;

        return Center(
          child: FadeTransition(
            opacity: CurvedAnimation(parent: _reveal, curve: M.easeOut),
            child: SizedBox(
              width: cardWidth,
              height: cardHeight,
              child: AnimatedBuilder(
                animation: Listenable.merge([_headIn, _bodyIn, _leave]),
                builder: (context, _) {
                  final leaveT =
                      _leaving ? M.easeIn.transform(_leave.value) : 0.0;
                  final headIn = M.easeOut.transform(_headIn.value);
                  final bodyIn = M.emphasized.transform(_bodyIn.value);
                  final headOpacity = _leaving ? 1 - leaveT : headIn;
                  final bodyOpacity = _leaving ? 1 - leaveT : bodyIn;
                  final bodyDy = _leaving ? 0.0 : 6 * (1 - bodyIn);

                  final content = Padding(
                    padding: EdgeInsets.fromLTRB(hPadding, 28, hPadding, 20),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Opacity(
                          opacity: headOpacity.clamp(0.0, 1.0),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Step ${_step + 1} of ${setupSteps.length}',
                                style: gs(14,
                                    weight: 600,
                                    lineHeight: 20 / 14,
                                    color: C.primary),
                              ),
                              const SizedBox(height: 8),
                              Text(
                                current.title,
                                style: gs(titleSize,
                                    weight: 450,
                                    lineHeight: 1.15,
                                    letterSpacingEm: -0.035,
                                    color: C.onSurface),
                              ),
                              Padding(
                                padding:
                                    const EdgeInsets.only(top: 8, bottom: 16),
                                child: Text(
                                  current.hint,
                                  style: gs(16,
                                      lineHeight: 1.45,
                                      color: C.onSurfaceVariant),
                                ),
                              ),
                            ],
                          ),
                        ),
                        Expanded(
                          child: Opacity(
                            opacity: bodyOpacity.clamp(0.0, 1.0),
                            child: Transform.translate(
                              offset: Offset(0, bodyDy),
                              child: SingleChildScrollView(
                                physics: scrollable
                                    ? null
                                    : const NeverScrollableScrollPhysics(),
                                child: _buildStepBody(config, stores),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(height: 20),
                        _buildFooter(stores),
                        const SizedBox(height: 8),
                        _buildDots(stores),
                      ],
                    ),
                  );
                  if (scrollable) return SingleChildScrollView(child: content);
                  return content;
                },
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildStepBody(Config config, List<String> stores) {
    final gap = const SizedBox(height: 8);
    switch (_step) {
      case 0:
        return _AccountGrid(
          stores: stores,
          onToggle: (name) {
            final next = stores.contains(name)
                ? [...stores.where((s) => s != name)]
                : [...stores, name];
            _update(config.copyWith(stores: next));
          },
        );
      case 1:
        return LibraryStep(
          key: ValueKey(stores.join('-')),
          stores: stores,
          active: _step == 1,
          hideUninstalled: config.library.hideUninstalled,
          hideTools: config.library.hideTools,
          onHideUninstalledChange: (value) => _update(config.copyWith(
            library: config.library.copyWith(hideUninstalled: value),
          )),
          onHideToolsChange: (value) => _update(config.copyWith(
            library: config.library.copyWith(hideTools: value),
          )),
        );
      case 2:
        return AppearanceStep(
          value: config.appearance,
          onChange: (appearance) =>
              _update(config.copyWith(appearance: appearance)),
        );
      case 3:
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Choice(
              label: 'Tile size',
              options: tileSizes,
              value: config.home.tileSize,
              onChange: (tileSize) => _update(config.copyWith(
                home: config.home.copyWith(tileSize: tileSize),
              )),
            ),
            gap,
            Toggle(
              label: 'Recently played row',
              checked: config.home.recentlyPlayed,
              onChange: (v) => _update(config.copyWith(
                home: config.home.copyWith(recentlyPlayed: v),
              )),
            ),
            gap,
            Toggle(
              label: 'Favorites row',
              checked: config.home.favorites,
              onChange: (v) => _update(config.copyWith(
                home: config.home.copyWith(favorites: v),
              )),
            ),
            gap,
            Toggle(
              label: 'All games row',
              checked: config.home.allGames,
              onChange: (v) => _update(config.copyWith(
                home: config.home.copyWith(allGames: v),
              )),
            ),
            gap,
            Toggle(
              label: 'Background music',
              checked: config.home.backgroundMusic,
              onChange: (v) => _update(config.copyWith(
                home: config.home.copyWith(backgroundMusic: v),
              )),
            ),
          ],
        );
      case 4:
        return BigPictureStep(
          active: _step == 4,
          volume: config.volume,
          startInBigPicture: config.startInBigPicture,
          onVolumeChange: (volume) => _update(config.copyWith(volume: volume)),
          onStartInBigPictureChange: (value) =>
              _update(config.copyWith(startInBigPicture: value)),
        );
      case 5:
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Toggle(
              label: 'Open when the computer starts',
              checked: config.startup.openAtLogin,
              onChange: (v) => _update(config.copyWith(
                startup: config.startup.copyWith(openAtLogin: v),
              )),
            ),
            gap,
            Toggle(
              label: 'Minimize to tray',
              checked: config.startup.minimizeToTray,
              onChange: (v) => _update(config.copyWith(
                startup: config.startup.copyWith(minimizeToTray: v),
              )),
            ),
            gap,
            Choice(
              label: 'When a game launches',
              options: launchBehaviors,
              value: config.startup.whenGameLaunches,
              onChange: (value) => _update(config.copyWith(
                startup: config.startup.copyWith(whenGameLaunches: value),
              )),
            ),
          ],
        );
    }
    return const SizedBox.shrink();
  }

  Widget _buildFooter(List<String> stores) {
    final last = _step == setupSteps.length - 1;
    final Widget footerText;
    if (_saveError.isNotEmpty) {
      footerText = Text(
        'Could not save settings: $_saveError',
        style: gs(13.33, color: C.error),
      );
    } else {
      footerText = Text(
        _saving ? 'Saving settings…' : 'Settings save when you finish',
        style: gs(13.33, color: C.onSurfaceVariant),
      );
    }
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Expanded(child: footerText),
        const SizedBox(width: 12),
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (_step > 0) ...[
              MDButton(
                label: 'Back',
                kind: MDButtonKind.text,
                height: 48,
                textSize: 15,
                leadingSpace: 20,
                trailingSpace: 20,
                enabled: !_saving,
                onTap: () => _go(_step - 1),
              ),
              const SizedBox(width: 8),
            ],
            MDButton(
              label: last ? 'Finish' : 'Next',
              kind: MDButtonKind.filled,
              icon: last ? 'check' : 'arrow_forward',
              trailing: true,
              height: 48,
              textSize: 15,
              iconSize: 22,
              leadingSpace: 24,
              trailingSpace: 24,
              withTrailingIconTrailingSpace: 18,
              enabled: !_saving && !(_step == 0 && stores.isEmpty),
              onTap: () {
                if (last) {
                  _finish();
                } else {
                  _go(_step + 1);
                }
              },
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildDots(List<String> stores) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        for (var index = 0; index < setupSteps.length; index++)
          _StepDot(
            current: index == _step,
            enabled: !(_saving || (index > 0 && stores.isEmpty)),
            label: 'Step ${index + 1}: ${setupSteps[index].label}',
            onTap: () => _go(index),
          ),
      ],
    );
  }
}

class _StepDot extends StatelessWidget {
  const _StepDot({
    required this.current,
    required this.enabled,
    required this.label,
    required this.onTap,
  });

  final bool current;
  final bool enabled;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Pressable(
      onTap: enabled ? onTap : null,
      enabled: enabled,
      focusInside: true,
      focusOutlineOffset: -8,
      focusRadius: S.full,
      semanticLabel: label,
      builder: (context, state) {
        final bg = state.hovered && enabled
            ? fade(C.primary, 0.08)
            : Colors.transparent;
        return Opacity(
          opacity: enabled ? 1 : 0.4,
          child: TweenAnimationBuilder<double>(
            tween: Tween(end: current ? 58 : 40),
            duration: const Duration(milliseconds: 300),
            curve: M.emphasized,
            builder: (context, outerWidth, child) {
              return Container(
                width: outerWidth,
                height: 48,
                decoration: BoxDecoration(
                  color: bg,
                  borderRadius: BorderRadius.circular(S.full),
                ),
                alignment: Alignment.center,
                child: child,
              );
            },
            child: TweenAnimationBuilder<double>(
              tween: Tween(end: current ? 42 : 8),
              duration: const Duration(milliseconds: 300),
              curve: M.emphasized,
              builder: (context, innerWidth, _) {
                return Container(
                  width: innerWidth,
                  height: 8,
                  decoration: BoxDecoration(
                    color: fade(C.primary, current ? 1 : 0.6),
                    borderRadius: BorderRadius.circular(8),
                  ),
                );
              },
            ),
          ),
        );
      },
    );
  }
}

class _AccountGrid extends StatelessWidget {
  const _AccountGrid({required this.stores, required this.onToggle});

  final List<String> stores;
  final ValueChanged<String> onToggle;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        var columns =
            ((width + 8) / (160 + 8)).floor().clamp(1, 6);
        if (columns > 2) columns = 2;
        final itemWidth = (width - 8 * (columns - 1)) / columns;
        return Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final name in ['Steam', 'Epic'])
              SizedBox(
                width: itemWidth,
                child: _AccountCard(
                  name: name,
                  connected: stores.contains(name),
                  onTap: () => onToggle(name),
                ),
              ),
          ],
        );
      },
    );
  }
}

class _AccountCard extends StatelessWidget {
  const _AccountCard({
    required this.name,
    required this.connected,
    required this.onTap,
  });

  final String name;
  final bool connected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Pressable(
      onTap: onTap,
      focusRadius: S.l,
      builder: (context, state) {
        final bg = connected
            ? C.secondaryContainer
            : state.pressed
                ? mix(C.onSurface, 0.12, C.surfaceContainerLow)
                : state.hovered
                    ? mix(C.onSurface, 0.08, C.surfaceContainerLow)
                    : C.surfaceContainerLow;
        final fg = connected ? C.onSecondaryContainer : C.onSurface;
        final smallFg = connected
            ? C.onSecondaryContainer.withValues(alpha: 0.8)
            : C.onSurfaceVariant;
        return AnimatedContainer(
          duration: const Duration(milliseconds: 200),
          curve: M.emphasized,
          padding: const EdgeInsets.all(20),
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(S.l),
            border: Border.all(
              color: connected ? Colors.transparent : C.outlineVariant,
              width: 1,
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              StoreIcon(name, size: 32),
              const SizedBox(height: 16),
              TweenColor(
                color: fg,
                duration: const Duration(milliseconds: 200),
                child: Text(
                  name == 'Epic' ? 'Epic Games' : connected ? '$name connected' : 'Sign in with $name',
                  style: gs(16, weight: 700),
                ),
              ),
              const SizedBox(height: 6),
              TweenColor(
                color: smallFg,
                duration: const Duration(milliseconds: 200),
                child: Text(
                  name == 'Epic' ? (connected ? 'Library sync enabled' : 'Enable library sync') : connected
                      ? 'Disconnect demo account'
                      : 'Connect demo account',
                  style: gs(13.33),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}
