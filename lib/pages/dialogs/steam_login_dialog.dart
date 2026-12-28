import 'package:material_ui/material_ui.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../notifications.dart';
import '../../platform.dart' show errorText;
import '../../steam.dart';
import '../../tokens.dart';
import '../../widgets.dart';

enum _LoginMode { qr, password }

class SteamLoginDialog extends StatefulWidget {
  const SteamLoginDialog({super.key});

  @override
  State<SteamLoginDialog> createState() => _SteamLoginDialogState();
}

class _SteamLoginDialogState extends State<SteamLoginDialog> {
  final TextEditingController _username = TextEditingController();
  final TextEditingController _password = TextEditingController();
  final TextEditingController _guard = TextEditingController();
  _LoginMode _mode = _LoginMode.qr;
  late AureliaLoginSession _session;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _session = AureliaLoginSession();
    _runQr(_session);
  }

  @override
  void dispose() {
    _session.dispose();
    _username.dispose();
    _password.dispose();
    _guard.dispose();
    super.dispose();
  }

  void _selectMode(_LoginMode mode) {
    if (_mode == mode) return;
    final old = _session;
    final session = AureliaLoginSession();
    setState(() {
      _mode = mode;
      _session = session;
      _busy = false;
      _password.clear();
      _guard.clear();
    });
    old.dispose();
    if (mode == _LoginMode.qr) _runQr(session);
  }

  Future<void> _runQr(AureliaLoginSession session) async {
    try {
      final account = await session.startQr();
      if (!mounted || !identical(_session, session)) return;
      Navigator.of(context).pop(account);
    } catch (error) {
      if (!mounted || !identical(_session, session)) return;
      if (errorText(error) == 'Steam login was cancelled.') return;
      Navigator.of(context).pop(error);
    }
  }

  Future<void> _submitPassword() async {
    if (_busy) return;
    final username = _username.text.trim();
    final password = _password.text;
    if (username.isEmpty || password.isEmpty) {
      notifications.notify(
        title: 'Steam',
        body: 'Enter your Steam username and password.',
        icon: 'error',
      );
      return;
    }
    final old = _session;
    final session = AureliaLoginSession();
    setState(() {
      _session = session;
      _busy = true;
      _guard.clear();
    });
    old.dispose();
    try {
      final account = await session.loginWithPassword(
        username: username,
        password: password,
      );
      if (!mounted || !identical(_session, session)) return;
      Navigator.of(context).pop(account);
    } catch (error) {
      if (!mounted || !identical(_session, session)) return;
      final message = errorText(error);
      if (message == 'Steam login was cancelled.') return;
      setState(() {
        _busy = false;
        _session = AureliaLoginSession();
      });
      session.dispose();
      notifications.notify(
        title: 'Steam sign in failed',
        body: message,
        icon: 'error',
      );
    }
  }

  Future<void> _submitGuard() async {
    if (_guard.text.trim().isEmpty) return;
    await _session.submitGuardCode(_guard.text);
    if (!mounted) return;
    _guard.clear();
  }

  Widget _field({
    required TextEditingController controller,
    required String hint,
    bool obscure = false,
    bool enabled = true,
    bool autofocus = false,
    TextInputAction? textInputAction,
    ValueChanged<String>? onSubmitted,
  }) {
    return TextField(
      controller: controller,
      enabled: enabled,
      autofocus: autofocus,
      obscureText: obscure,
      maxLines: 1,
      textInputAction: textInputAction,
      textAlignVertical: TextAlignVertical.center,
      style: gs(14, color: C.onSurface),
      cursorColor: C.primary,
      onSubmitted: onSubmitted,
      decoration: InputDecoration(
        filled: true,
        fillColor: C.surfaceContainerHigh,
        hintText: hint,
        hintStyle: gs(14, color: C.onSurfaceVariant),
        contentPadding:
            const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(S.m),
          borderSide: BorderSide.none,
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(S.m),
          borderSide: BorderSide.none,
        ),
        disabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(S.m),
          borderSide: BorderSide.none,
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(S.m),
          borderSide: const BorderSide(color: C.primary, width: 2),
        ),
      ),
    );
  }

  Widget _qrBody(AureliaLoginSession session) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Center(
          child: ValueListenableBuilder<String?>(
            valueListenable: session.qrUrl,
            builder: (context, url, _) {
              if (url == null || url.isEmpty) {
                return SizedBox(
                  width: 220,
                  height: 220,
                  child: Center(
                    child: CircularProgressIndicator(color: C.primary),
                  ),
                );
              }
              return Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: C.inverseSurface,
                  borderRadius: BorderRadius.circular(S.l),
                ),
                child: QrImageView(
                  data: url,
                  size: 220,
                  padding: const EdgeInsets.all(8),
                  backgroundColor: C.inverseSurface,
                  eyeStyle: const QrEyeStyle(
                    eyeShape: QrEyeShape.square,
                    color: C.inverseOnSurface,
                  ),
                  dataModuleStyle: const QrDataModuleStyle(
                    dataModuleShape: QrDataModuleShape.square,
                    color: C.inverseOnSurface,
                  ),
                  gapless: true,
                  semanticsLabel: 'Steam login QR code',
                ),
              );
            },
          ),
        ),
        const SizedBox(height: 16),
        ValueListenableBuilder<String>(
          valueListenable: session.status,
          builder: (context, status, _) => Text(
            status.isEmpty ? 'Starting Steam sign in…' : status,
            textAlign: TextAlign.center,
            style: gs(13, color: C.onSurfaceVariant),
          ),
        ),
        const SizedBox(height: 12),
        Row(
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            CssButton(
              label: 'Cancel',
              kind: CssButtonKind.text,
              onTap: () => Navigator.of(context).pop(),
            ),
          ],
        ),
      ],
    );
  }

  Widget _passwordBody(AureliaLoginSession session) {
    return ValueListenableBuilder<String?>(
      valueListenable: session.guardType,
      builder: (context, guardType, _) {
        final needsCode = guardType == 'email' || guardType == 'device';
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _field(
              controller: _username,
              hint: 'Steam username',
              enabled: !_busy,
              autofocus: true,
              textInputAction: TextInputAction.next,
            ),
            const SizedBox(height: 10),
            _field(
              controller: _password,
              hint: 'Steam password',
              obscure: true,
              enabled: !_busy,
              onSubmitted: (_) => _submitPassword(),
            ),
            if (needsCode) ...[
              const SizedBox(height: 10),
              _field(
                controller: _guard,
                hint: guardType == 'email'
                    ? 'Email Steam Guard code'
                    : 'Steam Guard code',
                enabled: true,
                autofocus: true,
                onSubmitted: (_) => _submitGuard(),
              ),
            ],
            const SizedBox(height: 12),
            ValueListenableBuilder<String>(
              valueListenable: session.status,
              builder: (context, status, _) => status.isEmpty
                  ? const SizedBox.shrink()
                  : Text(
                      status,
                      textAlign: TextAlign.center,
                      style: gs(13, color: C.onSurfaceVariant),
                    ),
            ),
            const SizedBox(height: 10),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                CssButton(
                  label: 'Cancel',
                  kind: CssButtonKind.text,
                  onTap: () => Navigator.of(context).pop(),
                ),
                const SizedBox(width: 8),
                if (needsCode)
                  ValueListenableBuilder<TextEditingValue>(
                    valueListenable: _guard,
                    builder: (context, value, _) => CssButton(
                      label: 'Verify',
                      enabled: value.text.trim().isNotEmpty,
                      onTap: _submitGuard,
                    ),
                  )
                else
                  CssButton(
                    label: _busy
                        ? (guardType == 'device_confirmation'
                            ? 'Waiting for approval…'
                            : 'Signing in…')
                        : 'Log in',
                    enabled: !_busy,
                    onTap: _submitPassword,
                  ),
              ],
            ),
          ],
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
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
        constraints: const BoxConstraints(maxWidth: 440),
        child: SingleChildScrollView(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(24, 20, 24, 18),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'Log in to Steam',
                  style: gs(24, weight: 700, color: C.onSurface),
                ),
                const SizedBox(height: 8),
                Text(
                  _mode == _LoginMode.qr
                      ? 'Open the Steam Mobile app, scan this code, then approve the sign-in.'
                      : 'Use your Steam account name and password. Steam may ask for a Steam Guard code.',
                  style: gs(14,
                      lineHeight: 20 / 14, color: C.onSurfaceVariant),
                ),
                const SizedBox(height: 14),
                Row(
                  children: [
                    ChipButton(
                      label: 'QR code',
                      selected: _mode == _LoginMode.qr,
                      onTap: () => _selectMode(_LoginMode.qr),
                    ),
                    const SizedBox(width: 8),
                    ChipButton(
                      label: 'Username and password',
                      selected: _mode == _LoginMode.password,
                      onTap: () => _selectMode(_LoginMode.password),
                    ),
                  ],
                ),
                const SizedBox(height: 18),
                if (_mode == _LoginMode.qr)
                  _qrBody(_session)
                else
                  _passwordBody(_session),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
