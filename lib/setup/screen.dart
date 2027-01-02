import 'dart:async';

import 'package:flutter/services.dart' show KeyEvent;
import 'package:material_ui/material_ui.dart';

import '../couch_mode/hints.dart';
import '../couch_mode/keyboard.dart';
import '../couch_mode/pad.dart';
import '../css.dart';
import '../config.dart';
import '../notifications.dart';
import '../platform.dart' show errorText;
import '../setup_steps.dart';
import '../tokens.dart';
import '../widgets.dart';
import 'account_grid.dart';
import 'step_dot.dart';
import 'steps.dart';

class Setup extends StatefulWidget {
  const Setup({
    super.key,
    required this.config,
    required this.onChange,
    required this.onFinish,
  });

  final Config config;
  final ValueChanged<Config> onChange;
  final ValueChanged<bool> onFinish;

  @override
  State<Setup> createState() => _SetupState();
}

class _SetupState extends State<Setup> with TickerProviderStateMixin {
  int _step = 0;
  bool _leaving = false;
  bool _saving = false;
  Timer? _leaveTimer;
  bool _byPad = false;
  final _all = FocusNode(canRequestFocus: false, skipTraversal: true);
  final _body = FocusNode(canRequestFocus: false, skipTraversal: true);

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
    pads.listen(_onPad);
    _reveal.forward();
    _headIn.forward();
    _bodyIn.forward();
  }

  @override
  void dispose() {
    pads.ignore(_onPad);
    _leaveTimer?.cancel();
    _all.dispose();
    _body.dispose();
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
      if (_byPad) _chooseFirst();
    });
  }

  void _chooseFirst() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final nodes = _body.traversalDescendants.toList()
        ..sort((a, b) => a.rect.top != b.rect.top
            ? a.rect.top.compareTo(b.rect.top)
            : a.rect.left.compareTo(b.rect.left));
      nodes.firstOrNull?.requestFocus();
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  bool get _last => _step == setupSteps.length - 1;
  bool get _canGoOn => !_saving && !(_step == 0 && widget.config.stores.isEmpty);

  void _next() => _last ? unawaited(_finish()) : _go(_step + 1);

  void _onPad(PadKey key) {
    _byPad = true;
    if (_saving || _leaving || steerPopup(context, key)) return;
    switch (key) {
      case PadKey.back || PadKey.l1:
        if (_step > 0) _go(_step - 1);
      case PadKey.r1:
        if (!_last && _canGoOn) _go(_step + 1);
      case PadKey.menu:
        if (_canGoOn) _next();
      default:
        _all.hasFocus ? steer(key) : _chooseFirst();
    }
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    _byPad = false;
    pads.typed();
    return KeyEventResult.ignored;
  }

  Future<void> _finish() async {
    setState(() {
      _saving = true;
    });
    try {
      final saved = await saveConfig(
        widget.config.copyWith(firstSetupCompleted: true),
      );
      widget.onChange(saved);
      widget.onFinish(_byPad);
    } catch (error) {
      if (!mounted) return;
      notifications.notify(
        title: 'Settings',
        body: 'Could not save settings: ${errorText(error)}',
        icon: 'error',
      );
      setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) => Listener(
        onPointerDown: (_) => _byPad = false,
        child: TapToType(
          child: Focus(
            focusNode: _all,
            onKeyEvent: _onKey,
            child: LayoutBuilder(builder: _layout),
          ),
        ),
      );

  Widget _layout(BuildContext context, BoxConstraints constraints) {
    final config = widget.config;
    final stores = config.stores;
    final current = setupSteps[_step];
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
                          CssText(
                            'Step ${_step + 1} of ${setupSteps.length}',
                            style: gs(14,
                                weight: 600,
                                lineHeight: 20 / 14,
                                color: C.primary),
                          ),
                          const SizedBox(height: 8),
                          CssText(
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
                            child: CssText(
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
                            child: Focus(
                              focusNode: _body,
                              child: _buildStepBody(config, stores),
                            ),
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
              return content;
            },
          ),
        ),
      ),
    );
  }

  Widget _buildStepBody(Config config, List<String> stores) {
    final gap = const SizedBox(height: 8);
    switch (_step) {
      case 0:
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            AccountGrid(
              stores: stores,
              onToggle: (name) {
                final next = stores.contains(name)
                    ? [...stores.where((s) => s != name)]
                    : [...stores, name];
                _update(config.copyWith(stores: next));
              },
            ),
          ],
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
        return CouchModeStep(
          active: _step == 4,
          volume: config.volume,
          startInCouchMode: config.startInCouchMode,
          onVolumeChange: (volume) => _update(config.copyWith(volume: volume)),
          onStartInCouchModeChange: (value) =>
              _update(config.copyWith(startInCouchMode: value)),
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

  Widget _hint(PadKey key, String label) => Row(
        spacing: 8,
        children: [
          KeyGlyph(key),
          CssText(label, style: gs(14, color: C.onSurfaceVariant)),
        ],
      );

  Widget _buildFooter(List<String> stores) {
    final last = _last;
    final footerText = CssText(
      _saving ? 'Saving settings…' : 'Settings save when you finish',
      style: gs(13.33, color: C.onSurfaceVariant),
    );
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Expanded(
          child: ListenableBuilder(
            listenable: pads,
            builder: (context, _) => pads.kind == PadKind.keyboard || _saving
                ? footerText
                : FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: Row(
                      spacing: 20,
                      children: [
                        _hint(PadKey.accept, 'Select'),
                        if (_step > 0) _hint(PadKey.back, 'Back'),
                        _hint(PadKey.menu, last ? 'Finish' : 'Next'),
                      ],
                    ),
                  ),
          ),
        ),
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
              enabled: _canGoOn,
              onTap: _next,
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
          StepDot(
            current: index == _step,
            enabled: !(_saving || (index > 0 && stores.isEmpty)),
            label: 'Step ${index + 1}: ${setupSteps[index].label}',
            onTap: () => _go(index),
          ),
      ],
    );
  }
}

