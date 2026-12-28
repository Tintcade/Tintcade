import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../art_cache.dart';
import '../config.dart';
import '../epic.dart';
import '../notifications.dart';
import '../platform.dart' show errorText;
import '../steam.dart';
import '../tokens.dart';
import '../widgets.dart';
import 'dialogs/account_picker_dialog.dart';
import 'dialogs/epic_code_dialog.dart';
import 'dialogs/steam_login_dialog.dart';

class StoresView extends StatefulWidget {
  const StoresView({
    super.key,
    required this.config,
    required this.onChange,
    required this.onLibraryChange,
  });

  final Config config;
  final ValueChanged<Config> onChange;
  final VoidCallback onLibraryChange;

  @override
  State<StoresView> createState() => _StoresViewState();
}

class _StoresViewState extends State<StoresView> {
  String? _busy;
  SteamAccount? _steam;
  EpicAccount? _epic;
  String _epicStatus = '';
  List<SteamAccount> _steamAccounts = [];
  List<EpicAccount> _epicAccounts = [];

  @override
  void initState() {
    super.initState();
    steamAccount().then((account) {
      if (!mounted) return;
      setState(() => _steam = account);
      // Setup can select Steam before the first desktop or web sign-in.
      if (account != null) _setStore('Steam', true);
    }).catchError((Object error) {
      notifications.notify(
        title: 'Steam',
        body: errorText(error),
        icon: 'error',
      );
    });
    epicAccount().then((account) {
      if (!mounted) return;
      setState(() => _epic = account);
      _setStore('Epic', account != null);
    }).catchError((Object error) {
      notifications.notify(
        title: 'Epic Games',
        body: errorText(error),
        icon: 'error',
      );
    });
    _refreshSavedAccounts();
  }

  Future<void> _refreshSavedAccounts() async {
    try {
      final steam = await steamSavedAccounts();
      final epic = await epicSavedAccounts();
      if (!mounted) return;
      setState(() {
        _steamAccounts = steam;
        _epicAccounts = epic;
      });
    } catch (_) {}
  }

  void _setStore(String id, bool connected) {
    final current = widget.config;
    final list = current.stores;
    final next = connected
        ? (list.contains(id) ? list : [...list, id])
        : list.where((store) => store != id).toList();
    if (next.length == list.length) return;
    widget.onChange(current.copyWith(stores: next));
  }

  Future<void> _logIn() async {
    if (_busy != null) return;
    setState(() {
      _busy = 'Steam-login';
    });
    try {
      final result = await showDialog<Object>(
        context: context,
        barrierDismissible: false,
        builder: (context) => const SteamLoginDialog(),
      );
      if (!mounted || result == null) return;
      if (result is! SteamAccount) {
        notifications.notify(
          title: 'Steam sign in failed',
          body: errorText(result),
          icon: 'error',
        );
        return;
      }
      final account = result;
      setState(() => _steam = account);
      _setStore('Steam', true);
      await _refreshSavedAccounts();
      if (!mounted) return;
      widget.onLibraryChange();
      notifications.notify(
        title: 'Steam',
        body: 'Signed in as ${account.name}.',
        icon: 'storefront',
      );
    } catch (error) {
      notifications.notify(
        title: 'Steam sign in failed',
        body: errorText(error),
        icon: 'error',
      );
    } finally {
      if (mounted) setState(() => _busy = null);
    }
  }

  Future<void> _logOut() async {
    if (_busy != null) return;
    setState(() {
      _busy = 'Steam-logout';
    });
    try {
      await steamLogout();
      if (!mounted) return;
      setState(() => _steam = null);
      _setStore('Steam', false);
      await _refreshSavedAccounts();
      if (!mounted) return;
      widget.onLibraryChange();
      notifications.notify(
        title: 'Steam',
        body: 'Signed out.',
        icon: 'storefront',
      );
    } catch (error) {
      notifications.notify(
        title: 'Steam sign out failed',
        body: errorText(error),
        icon: 'error',
      );
    } finally {
      if (mounted) setState(() => _busy = null);
    }
  }

  Future<void> _switchSteamAccount() async {
    if (_busy != null) return;
    final accounts = await steamSavedAccounts();
    if (!mounted) return;
    final choice = await showDialog<String>(
      context: context,
      barrierColor: fade(C.scrim, 0.65),
      builder: (context) => AccountPickerDialog(
        title: 'Switch Steam account',
        store: 'Steam',
        accounts: [
          for (final account in accounts)
            AccountChoice(
              id: account.id,
              name: account.name,
              avatar: account.avatar,
            ),
        ],
        currentId: _steam?.id ?? '',
      ),
    );
    if (choice == null || !mounted) return;
    if (choice == AccountPickerDialog.addAccount) {
      await _logIn();
      return;
    }
    if (choice == _steam?.id) return;
    setState(() {
      _busy = 'Steam-switch';
    });
    try {
      final account = await switchSteamAccount(choice);
      if (!mounted) return;
      setState(() => _steam = account);
      _setStore('Steam', true);
      await _refreshSavedAccounts();
      if (!mounted) return;
      widget.onLibraryChange();
      notifications.notify(
        title: 'Steam',
        body: 'Switched to ${account.name}.',
        icon: 'storefront',
      );
    } catch (error) {
      notifications.notify(
        title: 'Steam switch failed',
        body: errorText(error),
        icon: 'error',
      );
    } finally {
      if (mounted) setState(() => _busy = null);
    }
  }

  Future<void> _afterEpicLogin(EpicAccount account) async {
    if (!mounted) return;
    setState(() {
      _epic = account;
      _epicStatus = 'Syncing Epic library with Legendary…';
    });
    _setStore('Epic', true);
    try {
      await refreshLegendaryLibrary();
      if (!mounted) return;
      setState(() => _epicStatus = 'Epic library synced with Legendary');
      notifications.notify(
        title: 'Epic Games',
        body: 'Epic library synced with Legendary.',
        icon: 'storefront',
      );
    } catch (error) {
      if (mounted) setState(() => _epicStatus = '');
      notifications.notify(
        title: 'Epic sync failed',
        body: errorText(error),
        icon: 'error',
      );
    }
    await _refreshSavedAccounts();
    if (mounted) widget.onLibraryChange();
  }

  Future<void> _switchEpicAccount() async {
    if (_busy != null) return;
    final accounts = await epicSavedAccounts();
    if (!mounted) return;
    final choice = await showDialog<String>(
      context: context,
      barrierColor: fade(C.scrim, 0.65),
      builder: (context) => AccountPickerDialog(
        title: 'Switch Epic Games account',
        store: 'Epic',
        accounts: [
          for (final account in accounts)
            AccountChoice(id: account.id, name: account.name),
        ],
        currentId: _epic?.id ?? '',
      ),
    );
    if (choice == null || !mounted) return;
    if (choice == AccountPickerDialog.addAccount) {
      await _logInEpic();
      return;
    }
    if (choice == _epic?.id) return;
    setState(() {
      _busy = 'Epic-switch';
      _epicStatus = '';
    });
    try {
      final account = await switchEpicAccount(choice);
      await _afterEpicLogin(account);
    } catch (error) {
      notifications.notify(
        title: 'Epic switch failed',
        body: errorText(error),
        icon: 'error',
      );
    } finally {
      if (mounted) setState(() => _busy = null);
    }
  }

  Future<void> _logInEpic() async {
    if (_busy != null) return;
    setState(() {
      _busy = 'Epic-login';
      _epicStatus = '';
    });
    try {
      final account = await epicLogin();
      await _afterEpicLogin(account);
    } catch (error) {
      notifications.notify(
        title: 'Epic sign in failed',
        body: errorText(error),
        icon: 'error',
      );
    } finally {
      if (mounted) setState(() => _busy = null);
    }
  }

  Future<void> _logInEpicWithCode() async {
    if (_busy != null) return;
    await openEpicLoginPage();
    if (!mounted) return;
    final account = await showDialog<EpicAccount>(
      context: context,
      barrierDismissible: false,
      barrierColor: fade(C.scrim, 0.65),
      builder: (context) => const EpicCodeDialog(),
    );
    if (account == null || !mounted) return;
    setState(() {
      _busy = 'Epic-sync';
      _epicStatus = '';
    });
    try {
      await _afterEpicLogin(account);
    } finally {
      if (mounted) setState(() => _busy = null);
    }
  }

  Future<void> _logOutEpic() async {
    if (_busy != null) return;
    setState(() {
      _busy = 'Epic-logout';
      _epicStatus = '';
    });
    try {
      await epicLogout();
      if (!mounted) return;
      setState(() => _epic = null);
      _setStore('Epic', false);
      await _refreshSavedAccounts();
      if (!mounted) return;
      widget.onLibraryChange();
    } catch (error) {
      notifications.notify(
        title: 'Epic sign out failed',
        body: errorText(error),
        icon: 'error',
      );
    } finally {
      if (mounted) setState(() => _busy = null);
    }
  }

  Future<void> _refreshEpic() async {
    if (_busy != null || _epic == null) return;
    setState(() {
      _busy = 'Epic-refresh';
      _epicStatus = '';
    });
    try {
      await refreshLegendaryLibrary();
      if (!mounted) return;
      widget.onLibraryChange();
      setState(() => _epicStatus = 'Epic library synced with Legendary');
    } catch (error) {
      notifications.notify(
        title: 'Epic refresh failed',
        body: errorText(error),
        icon: 'error',
      );
    } finally {
      if (mounted) setState(() => _busy = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final steam = _steam;
    final steamBusy = _busy == 'Steam-login' ||
        _busy == 'Steam-logout' ||
        _busy == 'Steam-switch';
    final steamStatus = _busy == 'Steam-login'
        ? 'Waiting for Steam sign in…'
        : _busy == 'Steam-logout'
            ? 'Logging out…'
            : _busy == 'Steam-switch'
                ? 'Switching account…'
                : (steam != null
                    ? 'Logged in as ${steam.name}'
                    : 'Not connected');
    final steamBusyLabel = _busy == 'Steam-login'
        ? 'Signing in…'
        : _busy == 'Steam-logout'
            ? 'Logging out…'
            : 'Switching…';
    final steamActions = <Widget>[
      if (steamBusy)
        CssButton(
          label: steamBusyLabel,
          kind: CssButtonKind.tonal,
          enabled: false,
          onTap: null,
        )
      else ...[
        if (steam != null || _steamAccounts.isNotEmpty) ...[
          CssButton(
            label: 'Switch account',
            kind: CssButtonKind.tonal,
            enabled: _busy == null,
            onTap: _switchSteamAccount,
          ),
          const SizedBox(width: 8),
        ],
        CssButton(
          label: steam != null ? 'Log out' : 'Log in',
          kind: CssButtonKind.tonal,
          enabled: _busy == null,
          onTap: steam != null ? _logOut : _logIn,
        ),
      ],
    ];

    final rows = <Widget>[];
    rows.add(_row(
      leading: steam != null && steam.avatar.isNotEmpty
          ? ClipRRect(
              borderRadius: BorderRadius.circular(S.m),
              child: ArtImage(url: steam.avatar, fit: BoxFit.cover),
            )
          : const StoreIcon('Steam', size: 26),
      title: 'Steam',
      status: steamStatus,
      button: Row(mainAxisSize: MainAxisSize.min, children: steamActions),
    ));
    {
      final epic = _epic;
      final epicBusy = _busy == 'Epic-login' ||
          _busy == 'Epic-logout' ||
          _busy == 'Epic-refresh' ||
          _busy == 'Epic-sync' ||
          _busy == 'Epic-switch';
      final status = _busy == 'Epic-login'
          ? 'Waiting for the Epic login window…'
          : _busy == 'Epic-logout'
              ? 'Logging out…'
              : _busy == 'Epic-refresh'
                  ? 'Refreshing…'
                  : _busy == 'Epic-sync'
                      ? 'Syncing Epic library with Legendary…'
                      : _busy == 'Epic-switch'
                          ? (_epicStatus.isNotEmpty
                              ? _epicStatus
                              : 'Switching Epic account…')
                          : epic != null
                              ? (_epicStatus.isNotEmpty
                                  ? _epicStatus
                                  : 'Logged in as ${epic.name}')
                              : 'Not connected';
      final actions = <Widget>[
        if (epic != null && !epicBusy) ...[
          CssButton(
            label: 'Refresh',
            kind: CssButtonKind.tonal,
            enabled: _busy == null,
            onTap: _refreshEpic,
          ),
          const SizedBox(width: 8),
          CssButton(
            label: 'Switch account',
            kind: CssButtonKind.tonal,
            enabled: _busy == null,
            onTap: _switchEpicAccount,
          ),
          const SizedBox(width: 8),
        ],
        if (epicBusy)
          CssButton(
            label: _busy == 'Epic-login'
                ? 'Opening Epic…'
                : _busy == 'Epic-logout'
                    ? 'Logging out…'
                    : _busy == 'Epic-refresh'
                        ? 'Refreshing…'
                        : _busy == 'Epic-switch'
                            ? 'Switching…'
                            : 'Syncing…',
            kind: CssButtonKind.tonal,
            enabled: false,
            onTap: null,
          )
        else ...[
          if (epic == null) ...[
            if (_epicAccounts.isNotEmpty) ...[
              CssButton(
                label: 'Switch account',
                kind: CssButtonKind.text,
                enabled: _busy == null,
                onTap: _switchEpicAccount,
              ),
              const SizedBox(width: 4),
            ],
            CssButton(
              label: 'Use a code',
              kind: CssButtonKind.text,
              enabled: _busy == null,
              onTap: _logInEpicWithCode,
            ),
            const SizedBox(width: 4),
          ],
          CssButton(
            label: epic != null ? 'Log out' : 'Log in',
            kind: CssButtonKind.tonal,
            enabled: _busy == null,
            onTap: epic != null ? _logOutEpic : _logInEpic,
          ),
        ],
      ];
      rows.add(_row(
        leading: const StoreIcon('Epic', size: 26),
        title: 'Epic Games',
        status: status,
        button: Row(mainAxisSize: MainAxisSize.min, children: actions),
      ));
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'Stores',
          style: gs(32,
              weight: 500,
              lineHeight: 1.2,
              letterSpacingEm: -0.035,
              color: C.onSurface),
        ),
        const SizedBox(height: 20),
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (var i = 0; i < rows.length; i++) ...[
              if (i > 0) const SizedBox(height: 12),
              rows[i],
            ],
          ],
        ),
      ],
    );
  }

  Widget _row({
    required Widget leading,
    required String title,
    required String status,
    required Widget button,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
      decoration: BoxDecoration(
        color: C.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(S.l),
      ),
      child: Row(
        children: [
          Container(
            width: 48,
            height: 48,
            alignment: Alignment.center,
            clipBehavior: Clip.antiAlias,
            decoration: BoxDecoration(
              color: C.surfaceContainerHighest,
              borderRadius: BorderRadius.circular(S.m),
            ),
            child: leading,
          ),
          const SizedBox(width: 16),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  title,
                  style: gs(18,
                      weight: 600, lineHeight: 24 / 18, color: C.onSurface),
                ),
                const SizedBox(height: 2),
                Text(
                  status,
                  style: gs(14,
                      lineHeight: 20 / 14, color: C.onSurfaceVariant),
                ),
              ],
            ),
          ),
          const SizedBox(width: 16),
          button,
        ],
      ),
    );
  }
}
