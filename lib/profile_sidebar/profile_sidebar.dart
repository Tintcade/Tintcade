import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../config.dart';
import '../epic.dart';
import '../game_library.dart';
import '../notifications.dart';
import '../platform.dart' show errorText, openExternalUrl;
import '../pages/friends.dart' show showFriendMenu;
import '../pages/stores.dart';
import '../steam.dart';
import '../steam_wallet.dart';
import '../tokens.dart';
import 'data.dart';
import 'parts.dart';

class ProfileSidebar extends StatefulWidget {
  const ProfileSidebar({
    super.key,
    required this.open,
    required this.onClose,
    required this.config,
    required this.games,
    required this.onChange,
    required this.onReloadLibrary,
    required this.onFavorites,
    required this.onChat,
    required this.onSettings,
    required this.wallet,
    required this.onWallet,
    required this.libraryVersion,
  });

  final SteamWalletModel wallet;
  final VoidCallback onWallet;
  final int libraryVersion;

  final bool open;
  final VoidCallback onClose;
  final Config config;
  final List<Game> games;
  final ValueChanged<Config> onChange;
  final VoidCallback onReloadLibrary;
  final VoidCallback onFavorites;

  /// Opens the conversation with a friend.
  final ValueChanged<String> onChat;
  final VoidCallback onSettings;

  @override
  State<ProfileSidebar> createState() => _ProfileSidebarState();
}

class _ProfileSidebarState extends State<ProfileSidebar>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 360),
    reverseDuration: const Duration(milliseconds: 220),
  );
  final FocusNode _panelFocus = FocusNode();
  ProfileSidebarData? _data;
  bool _signingOut = false;
  final _answering = <String>{};
  int _loadToken = 0;

  @override
  void initState() {
    super.initState();
    if (widget.open) _controller.value = 1;
    _load();
  }

  @override
  void didUpdateWidget(covariant ProfileSidebar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.libraryVersion != oldWidget.libraryVersion) _load();
    if (widget.open == oldWidget.open) return;
    if (widget.open) {
      _load();
      _controller.forward(from: 0);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && widget.open) _panelFocus.requestFocus();
      });
    } else {
      _controller.reverse();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    _panelFocus.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final token = ++_loadToken;
    try {
      final data = await loadProfileSidebarData(widget.config);
      if (!mounted || token != _loadToken) return;
      // Keep the people shown before until Steam has answered again.
      setState(
        () => _data = ProfileSidebarData(
          steam: data.steam,
          epic: data.epic,
          social: data.social,
          requests: _data?.requests ?? const [],
          friends: _data?.friends ?? const [],
        ),
      );
      if (!widget.open) return;
      final full = await withSteamPeople(data, widget.config);
      if (!mounted || token != _loadToken) return;
      setState(() => _data = full);
    } catch (_) {}
  }

  Future<void> _viewProfile() async {
    final data = _data;
    var url = '';
    final steam = data?.displaySteam;
    if (steam != null && steam.id.isNotEmpty) {
      url = steamProfileUrl(steam.id);
    }
    if (url.isEmpty) url = data?.social?.user.url ?? '';
    if (url.isEmpty) {
      notifications.notify(
        title: 'Profile',
        body: 'Log in once in Steam to view your profile.',
        icon: 'error',
      );
      return;
    }
    await _openPage(url);
  }

  Future<void> _answer(ProfilePerson person, {required bool accept}) async {
    if (!_answering.add(person.id)) return;
    try {
      if (accept) {
        await addSteamFriend(person.id);
      } else {
        await ignoreSteamRequest(person.id);
      }
      if (!mounted) return;
      final data = _data;
      setState(
        () => _data = ProfileSidebarData(
          steam: data?.steam,
          epic: data?.epic,
          social: data?.social,
          friends: data?.friends ?? const [],
          requests: [
            for (final other in data?.requests ?? const <ProfilePerson>[])
              if (other.id != person.id) other,
          ],
        ),
      );
    } catch (error) {
      notifications.notify(
        title: accept ? 'Could not accept' : 'Could not ignore',
        body: errorText(error),
        icon: 'error',
      );
    } finally {
      _answering.remove(person.id);
    }
  }

  Widget _person(
    ProfilePerson person, {
    VoidCallback? onAccept,
    VoidCallback? onIgnore,
  }) =>
      ProfileFriendRow(
        onAccept: onAccept,
        onIgnore: onIgnore,
        name: person.name,
        status: person.status,
        avatar: person.avatar,
        onTap: onAccept == null
            ? () => widget.onChat(person.id)
            : () => _openPage(steamProfileUrl(person.id)),
        onMenu: (at) => unawaited(showFriendMenu(
          context,
          at,
          id: person.id,
          onMessage: onAccept == null ? () => widget.onChat(person.id) : null,
          onAccept: onAccept,
          onIgnore: onIgnore,
        )),
      );

  Future<void> _openPage(String url) async {
    final opened = await openExternalUrl(url);
    if (!mounted) return;
    if (!opened) {
      notifications.notify(
        title: 'Profile',
        body: 'Could not open the page in your browser.',
        icon: 'error',
      );
      return;
    }
    widget.onClose();
  }

  Future<void> _signOut() async {
    if (_signingOut) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        elevation: 0,
        shadowColor: Colors.transparent,
        surfaceTintColor: Colors.transparent,
        backgroundColor: C.surfaceContainerHigh,
        title: const Text('Sign out?'),
        content: const Text(
          'Tintcade disconnects from Steam and signs out of Epic Games. '
          'Steam itself stays logged in. You can connect again from Stores.',
        ),
        actions: [
          TextButton(
            autofocus: true,
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Sign out'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => _signingOut = true);
    try {
      final data = _data;
      var any = false;
      if (widget.config.stores.contains('Steam') ||
          data?.displaySteam != null) {
        await forgetSteamSignIn();
        any = true;
      }
      if (widget.config.stores.contains('Epic') || data?.epic != null) {
        await epicLogout();
        any = true;
      }
      if (!mounted) return;
      final hadStores = widget.config.stores.isNotEmpty;
      final hadEpic = widget.config.stores.contains('Epic');
      if (hadStores) {
        widget.onChange(widget.config.copyWith(stores: const []));
      }
      if (!hadStores || !hadEpic) widget.onReloadLibrary();
      notifications.notify(
        title: 'Accounts',
        body: any ? 'Signed out.' : 'No accounts are signed in.',
        icon: 'storefront',
      );
      widget.onClose();
    } catch (error) {
      if (!mounted) return;
      setState(() => _signingOut = false);
      notifications.notify(
        title: 'Sign out failed',
        body: errorText(error),
        icon: 'error',
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final reduced = MediaQuery.disableAnimationsOf(context);
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, _) {
        if (!widget.open && (reduced || _controller.isDismissed)) {
          return const SizedBox.shrink();
        }
        final t = reduced
            ? (widget.open ? 1.0 : 0.0)
            : M.emphasized.transform(_controller.value).clamp(0.0, 1.0);
        return LayoutBuilder(
          builder: (context, constraints) {
            final width =
                math.min(376.0, math.max(0.0, constraints.maxWidth - 24));
            final slide = width + 12;
            return Stack(
              children: [
                Positioned.fill(
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: widget.onClose,
                    child: ColoredBox(
                      color: fade(C.scrim, 0.5 * t),
                    ),
                  ),
                ),
                Positioned(
                  top: 12,
                  bottom: 12,
                  right: 12 - (1 - t) * slide,
                  width: width,
                  child: Focus(
                    focusNode: _panelFocus,
                    autofocus: true,
                    onKeyEvent: (node, event) {
                      if (event is KeyDownEvent &&
                          event.logicalKey == LogicalKeyboardKey.escape) {
                        widget.onClose();
                        return KeyEventResult.handled;
                      }
                      return KeyEventResult.ignored;
                    },
                    child: _panel(context),
                  ),
                ),
              ],
            );
          },
        );
      },
    );
  }

  Widget _panel(BuildContext context) {
    final data = _data;
    final name = data?.displayName ?? 'Player';
    final online = data?.online ?? false;
    final requests = data?.requests ?? const <ProfilePerson>[];
    final friends = data?.friends ?? const <ProfilePerson>[];

    return Container(
      decoration: BoxDecoration(
        color: C.surfaceContainer,
        borderRadius: BorderRadius.circular(S.xl),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          Expanded(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(24, 28, 24, 4),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      ProfileAvatar(
                        url: data?.avatarUrl ?? '',
                        size: 64,
                        iconSize: 36,
                      ),
                      const SizedBox(width: 20),
                      Expanded(
                        child: SizedBox(
                          height: 64,
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: gs(
                                  22,
                                  weight: 700,
                                  lineHeight: 28 / 22,
                                  color: C.onSurface,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                online ? 'Online' : 'Offline',
                                style: gs(
                                  13,
                                  lineHeight: 18 / 13,
                                  color: online ? C.online : C.onSurfaceVariant,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      Transform.translate(
                        offset: const Offset(10, 0),
                        child: ProfileIconButton(
                          icon: 'close',
                          label: 'Close profile',
                          onTap: widget.onClose,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 24),
                  ProfileStatsRow(
                    games: widget.games.length,
                    played: playedLabel(widget.games),
                    trophies: unlockedAchievementCount(widget.games),
                  ),
                  const SizedBox(height: 20),
                  const ProfileSectionLabel('Accounts'),
                  StoresView(
                    compact: true,
                    config: widget.config,
                    onChange: widget.onChange,
                    onLibraryChange: widget.onReloadLibrary,
                    libraryVersion: widget.libraryVersion,
                  ),
                  ValueListenableBuilder(
                    valueListenable: widget.wallet,
                    builder: (context, status, _) =>
                        status.state == WalletState.signedOut
                            ? const SizedBox.shrink()
                            : Padding(
                                padding: const EdgeInsets.only(top: 6),
                                child: ProfileAccountRow(
                                  label: 'Steam Wallet',
                                  name: switch (status.state) {
                                    WalletState.locked =>
                                      'Open Steam to see it',
                                    WalletState.failed => 'Try again',
                                    _ => status.wallet?.balance ?? 'Loading…',
                                  },
                                  connected: false,
                                  onTap: widget.onWallet,
                                ),
                              ),
                  ),
                  if (requests.isNotEmpty) ...[
                    const SizedBox(height: 18),
                    ProfileSectionLabel('Friend requests · ${requests.length}'),
                    for (final person in requests)
                      _person(
                        person,
                        onAccept: () => _answer(person, accept: true),
                        onIgnore: () => _answer(person, accept: false),
                      ),
                  ],
                  if (friends.isNotEmpty) ...[
                    const SizedBox(height: 18),
                    const ProfileSectionLabel('Friends online'),
                    for (final person in friends) _person(person),
                  ],
                ],
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 6, 24, 20),
            child: Column(
              children: [
                ProfileActionRow(
                  icon: 'account_circle',
                  label: 'View profile',
                  onTap: _viewProfile,
                ),
                const SizedBox(height: 6),
                ProfileActionRow(
                  icon: 'favorite',
                  label: 'Favorites',
                  onTap: widget.onFavorites,
                ),
                const SizedBox(height: 6),
                ProfileActionRow(
                  icon: 'settings',
                  label: 'Settings',
                  onTap: widget.onSettings,
                ),
                const SizedBox(height: 6),
                ProfileActionRow(
                  icon: 'logout',
                  label: _signingOut ? 'Signing out…' : 'Sign out',
                  error: true,
                  enabled: !_signingOut,
                  onTap: _signOut,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
