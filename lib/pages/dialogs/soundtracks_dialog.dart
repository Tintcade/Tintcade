import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../art_cache.dart';
import '../../css.dart';
import '../../platform.dart' show errorText;
import '../../soundtrack_player.dart';
import '../../steam.dart';
import '../../tokens.dart';
import '../../widgets.dart';
import 'sheet_dialog.dart';

/// The soundtracks of the user's games, and a player for them that goes on
/// when it is closed.
class SoundtracksDialog extends StatefulWidget {
  const SoundtracksDialog({
    super.key,
    this.load = steamSoundtracks,
    this.player,
    this.onInstall,
  });

  final Future<List<SteamSoundtrack>> Function() load;
  final SoundtrackPlayer? player;
  final ValueChanged<SteamSoundtrack>? onInstall;

  @override
  State<SoundtracksDialog> createState() => _SoundtracksDialogState();
}

class _SoundtracksDialogState extends State<SoundtracksDialog> {
  List<SteamSoundtrack>? _albums;
  String _error = '';
  int? _open;

  SoundtrackPlayer get _player => widget.player ?? soundtrackPlayer;

  @override
  void initState() {
    super.initState();
    _open = _player.album?.appid;
    unawaited(_load());
  }

  Future<void> _load() async {
    try {
      final albums = await widget.load();
      if (mounted) setState(() => _albums = albums);
    } catch (error) {
      if (mounted) setState(() => _error = errorText(error));
    }
  }

  Widget _album(SteamSoundtrack album) {
    final here = album.tracks.isNotEmpty;
    final open = here && _open == album.appid;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Pressable(
          onTap: here
              ? () => setState(() => _open = open ? null : album.appid)
              : null,
          enabled: here,
          focusRadius: S.m,
          semanticLabel: album.name,
          builder: (context, state) => CssBox(
            'soundtrack',
            checked: open,
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: fade(C.onSurface, state.hovered ? .08 : .03),
              borderRadius: BorderRadius.circular(S.m),
            ),
            child: Row(
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(S.s),
                  child: SizedBox(
                    width: 92,
                    height: 43,
                    child: ArtImage(url: wideUrl(album.appid)),
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      CssText.raw(album.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: gs(15, weight: 600, color: C.onSurface)),
                      CssText(
                        here ? '${album.tracks.length} songs' : 'Not installed',
                        style: gs(13, color: C.onSurfaceVariant),
                      ),
                    ],
                  ),
                ),
                if (here)
                  CssButton(
                    label: 'Play',
                    icon: 'play_arrow',
                    kind: CssButtonKind.tonal,
                    onTap: () {
                      setState(() => _open = album.appid);
                      unawaited(_player.play(album, 0));
                    },
                  )
                else if (widget.onInstall != null)
                  CssButton(
                    label: 'Install',
                    icon: 'download',
                    kind: CssButtonKind.text,
                    onTap: () => widget.onInstall!(album),
                  ),
              ],
            ),
          ),
        ),
        if (open)
          for (final (index, path) in album.tracks.indexed)
            Pressable(
              onTap: () => unawaited(_player.play(album, index)),
              focusRadius: S.s,
              semanticLabel: trackName(path),
              builder: (context, state) {
                final now = _player.album?.appid == album.appid &&
                    _player.track == index;
                return Container(
                  height: 34,
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  decoration: BoxDecoration(
                    color: fade(C.onSurface, state.hovered ? .08 : 0),
                    borderRadius: BorderRadius.circular(S.s),
                  ),
                  child: Row(
                    children: [
                      SizedBox(
                        width: 34,
                        child: now
                            ? SymbolIcon('volume_up',
                                size: 17, color: C.primary)
                            : CssText('${index + 1}',
                                style: gs(13, color: C.onSurfaceVariant)),
                      ),
                      Expanded(
                        child: CssText.raw(
                          trackName(path),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: gs(14,
                              weight: now ? 600 : 400,
                              color: now ? C.primary : C.onSurface),
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),
      ],
    );
  }

  Widget _controls() {
    final album = _player.album;
    if (album == null) return const SizedBox.shrink();
    return CssBox(
      'soundtrack-player',
      margin: const EdgeInsets.only(top: 12),
      padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
      decoration: BoxDecoration(
        color: C.secondaryContainer,
        borderRadius: BorderRadius.circular(S.l),
      ),
      child: Row(
        children: [
          Expanded(
            child: CssText(
              _player.failed
                  ? 'This song cannot be played.'
                  : trackName(album.tracks[_player.track]),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: gs(14, weight: 600, color: C.onSecondaryContainer),
            ),
          ),
          for (final (icon, label, onTap) in [
            ('chevron_left', 'Previous song', () => _player.skip(-1)),
            (
              _player.playing ? 'pause' : 'play_arrow',
              _player.playing ? 'Pause' : 'Go on',
              _player.toggle,
            ),
            ('chevron_right', 'Next song', () => _player.skip(1)),
            ('close', 'Stop', _player.stop),
          ])
            CssTip(
              message: label,
              child: Pressable(
                onTap: () => unawaited(onTap()),
                semanticLabel: label,
                builder: (context, state) => Container(
                  width: 38,
                  height: 38,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: fade(
                        C.onSecondaryContainer, state.hovered ? .12 : 0),
                    shape: BoxShape.circle,
                  ),
                  child: SymbolIcon(icon,
                      size: 24, color: C.onSecondaryContainer),
                ),
              ),
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: _player,
        builder: (context, _) {
          final albums = _albums;
          return SheetDialog(
            title: 'Soundtracks',
            children: [
              Expanded(
                child: albums == null || albums.isEmpty
                    ? CssText(
                        albums == null
                            ? _error.isEmpty
                                ? 'Looking for your music…'
                                : _error
                            : 'Your Steam account has no soundtracks. Those '
                                'you get show up here.',
                        style: gs(15,
                            lineHeight: 1.5, color: C.onSurfaceVariant),
                      )
                    : ListView.separated(
                        itemCount: albums.length,
                        separatorBuilder: (_, _) => const SizedBox(height: 8),
                        itemBuilder: (context, index) => _album(albums[index]),
                      ),
              ),
              _controls(),
            ],
          );
        },
      );
}
