import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../css.dart';
import '../art_cache.dart';
import '../config.dart';
import '../couch_mode/scale.dart';
import '../epic.dart';
import '../notifications.dart';
import '../platform.dart' show errorText;
import '../profile_sidebar/parts.dart' show ProfileAccountRow;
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
    required this.libraryVersion,
    this.compact = false,
  });

  /// One clickable row per store, for the profile sidebar.
  final bool compact;

  final Config config;
  final ValueChanged<Config> onChange;
  final VoidCallback onLibraryChange;
  final int libraryVersion;

  @override
  State<StoresView> createState() => _StoresViewState();
}

class _StoresViewState extends State<StoresView> {
  String? _busy;
  SteamAccount? _steam;
  EpicAccount? _epic;
  String _epicStatus = '';
  List<EpicAccount> _epicAccounts = [];

  @override
  void initState() {
    super.initState();
    steamAccount().then((account) {
      if (!mounted) return;
      setState(() => _steam = account);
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

  @override
  void didUpdateWidget(covariant StoresView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.libraryVersion != widget.libraryVersion && _busy == null) {
      unawaited(_followSteamAccount());
    }
  }

  /// Picks up a login or switch made in Steam itself.
  Future<void> _followSteamAccount() async {
    try {
      final account = await steamAccount();
      if (!mounted || _busy != null) return;
      setState(() => _steam = account);
      final epic = await epicAccount();
      if (!mounted || _busy != null) return;
      setState(() => _epic = epic);
    } catch (_) {}
    await _refreshSavedAccounts();
  }

  Future<void> _refreshSavedAccounts() async {
    try {
      final epic = await epicSavedAccounts();
      if (!mounted) return;
      setState(() {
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

  bool get _steamOn => widget.config.stores.contains('Steam');

  /// Runs one Steam action with the row showing [busy], then reloads.
  Future<void> _steamAction(
    String busy,
    String failure,
    Future<String?> Function() action,
  ) async {
    if (_busy != null) return;
    setState(() => _busy = busy);
    final libraryChanged = widget.onLibraryChange;
    try {
      final done = await action();
      if (!mounted) return libraryChanged();
      final account = await steamAccount();
      if (!mounted) return libraryChanged();
      setState(() => _steam = account);
      await _refreshSavedAccounts();
      if (!mounted) return;
      widget.onLibraryChange();
      if (done != null) {
        notifications.notify(title: 'Steam', body: done, icon: 'storefront');
      }
    } catch (error) {
      notifications.notify(
        title: failure,
        body: errorText(error),
        icon: 'error',
      );
    } finally {
      if (mounted) setState(() => _busy = null);
    }
  }

  Future<void> _connectSteam() => _steamAction(
        'Steam-login',
        'Could not open Steam',
        () async {
          _setStore('Steam', true);
          final account = await steamAccount();
          if (account != null) return 'Showing the games of ${account.name}.';
          if (!mounted || couchMode.value && !await askSteamLogin(context)) {
            return null;
          }
          // The first login happens in Steam's own window, once.
          await openSteamLogin(
            widget.config.startup.steamSource,
            closeAfter: couchMode.value,
          );
          return null;
        },
      );

  Future<void> _disconnectSteam() => _steamAction(
        'Steam-logout',
        'Could not disconnect Steam',
        () async {
          await forgetSteamSignIn();
          _setStore('Steam', false);
          return 'Disconnected. Steam itself stays logged in.';
        },
      );

  Future<void> _switchSteamAccount() async {
    if (_busy != null) return;
    final accounts = await steamSavedAccounts();
    if (!mounted) return;
    final choice = await showDialog<String>(
      context: context,
      barrierColor: fade(C.scrim, 0.65),
      builder: (context) => AccountPickerDialog(
        title: 'Switch Steam account',
        description: 'Steam restarts if it is open.',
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
        signOutLabel: widget.compact ? 'Disconnect' : null,
      ),
    );
    if (choice == null || !mounted || choice == _steam?.id) return;
    if (choice == AccountPickerDialog.signOut) return _disconnectSteam();
    final add = choice == AccountPickerDialog.addAccount;
    if (add && couchMode.value && !await askSteamLogin(context)) return;
    await _steamAction('Steam-switch', 'Steam switch failed', () async {
      await switchSteamAccount(add ? null : choice);
      if (add) {
        if (couchMode.value) {
          unawaited(
              closeSteamAfterLogin(widget.config.startup.steamSource));
        }
        return 'Log in to the new account in Steam.';
      }
      final name =
          accounts.firstWhere((account) => account.id == choice).name;
      return 'Switched to $name.';
    });
  }

  Future<void> _afterEpicLogin(EpicAccount account) async {
    if (!mounted) return;
    setState(() {
      _epic = account;
      _epicStatus = 'Syncing Epic library with Legendary…';
    });
    _setStore('Epic', true);
    // The sidebar may close before the sync is done.
    final libraryChanged = widget.onLibraryChange;
    try {
      await refreshLegendaryLibrary();
      if (!mounted) return libraryChanged();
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
        signOutLabel: widget.compact && _epic != null ? 'Log out' : null,
      ),
    );
    if (choice == null || !mounted) return;
    if (choice == AccountPickerDialog.addAccount) {
      await _logInEpic();
      return;
    }
    if (choice == AccountPickerDialog.signOut) return _logOutEpic();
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
    if (!couchMode.value) await openEpicLoginPage();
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
    final steamStatus = switch (_busy) {
      'Steam-login' => 'Opening Steam…',
      'Steam-logout' => 'Disconnecting…',
      'Steam-switch' => 'Switching account…',
      _ when !_steamOn => 'Not connected',
      _ when steam == null => 'Log in once in Steam to load your games',
      _ => 'Using ${steam.name} from Steam',
    };
    if (widget.compact) {
      return Column(
        children: [
          ProfileAccountRow(
            store: 'Steam',
            label: 'Steam',
            name: steamBusy
                ? steamStatus
                : !_steamOn
                    ? 'Click to connect'
                    : steam?.name ?? 'Click to log in once in Steam',
            connected: _steamOn && steam != null,
            onTap: _busy != null
                ? null
                : _steamOn && steam != null
                    ? _switchSteamAccount
                    : _connectSteam,
          ),
          const SizedBox(height: 6),
          ProfileAccountRow(
            store: 'Epic',
            label: 'Epic Games',
            name: switch (_busy) {
              'Epic-logout' => 'Logging out…',
              'Epic-switch' => 'Switching account…',
              'Epic-sync' => 'Syncing library…',
              _ => _epic?.name ?? 'Click to log in',
            },
            connected: _epic != null,
            onTap: _busy != null
                ? null
                : _epic == null && _epicAccounts.isEmpty
                    ? _logInEpic
                    : _switchEpicAccount,
          ),
        ],
      );
    }
    Widget steamButton(String label, VoidCallback? onTap) => CssButton(
          label: label,
          kind: CssButtonKind.tonal,
          enabled: _busy == null,
          onTap: onTap,
        );
    final steamActions = <Widget>[
      if (steamBusy)
        steamButton('Please wait…', null)
      else if (!_steamOn)
        steamButton('Connect', _connectSteam)
      else ...[
        if (steam == null)
          steamButton('Open Steam', _connectSteam)
        else
          steamButton('Switch account', _switchSteamAccount),
        const SizedBox(width: 8),
        steamButton('Disconnect', _disconnectSteam),
      ],
    ];

    final rows = <Widget>[];
    rows.add(_row(
      leading: _steamOn && steam != null && steam.avatar.isNotEmpty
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
      final epicBusy = _busy == 'Epic-logout' ||
          _busy == 'Epic-refresh' ||
          _busy == 'Epic-sync' ||
          _busy == 'Epic-switch';
      final status = _busy == 'Epic-logout'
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
            label: _busy == 'Epic-logout'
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
    return CssBox('store-account',
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
      decoration: BoxDecoration(
        color: C.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(S.l),
      ),
      child: Row(
        children: [
          CssBox('store-icon',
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
                CssText(
                  title,
                  style: gs(18,
                      weight: 600, lineHeight: 24 / 18, color: C.onSurface),
                ),
                const SizedBox(height: 2),
                CssText(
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
