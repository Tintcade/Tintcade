# Packages

`packaging/linux/package.sh <bundle> <output>` turns a release build into:

- `tintcade-<version>-linux-<arch>.tar.gz`, with `install.sh` and `uninstall.sh`.
  It installs to `~/.local/lib/tintcade` without root, adds a menu entry and an
  icon, and can update itself from the settings.
- `tintcade-<version>-linux-<arch>.AppImage`, when `APPIMAGETOOL` and
  `APPIMAGE_RUNTIME` name those two files. It does not update itself; Tintcade
  only tells about new versions.
- `tintcade-<version>-linux-<arch>-installer.AppImage`, with the same two tools.
  Opened on a desktop it runs `install.sh`, says how that went and starts
  Tintcade. That copy updates itself. Opening a newer installer updates it too
  and keeps its settings.
- `tintcade-<version>-steam-deck-installer.AppImage`, with the same two tools, on
  x86_64. Opened in the Deck's Desktop Mode it runs `install.sh` and offers to
  open Tintcade instead of Steam in Game Mode, or to add it to Steam. SteamOS
  removes packages installed with pacman on every system update, but leaves the
  home folder alone. Opening a newer installer updates Tintcade and keeps its
  settings.

`game-mode.sh on` replaces Steam in the Game Mode of SteamOS with a drop-in for
`steam-launcher.service` in `~/.config/systemd/user`. gamescope and everything
else of that session stay as they are. Steam opens as before when Tintcade is
missing, shows no window within a minute, or ends more than three times in one.
`game-mode.sh off` undoes it, and so does `uninstall.sh`.

All use GTK 3, libsoup 3 and GStreamer from the system, and need a glibc as new
as the one they were built with (2.39 from the workflow). With gtk-layer-shell
installed the overlay stays above games on Hyprland, Sway and KDE as well.

Sounds and music need GStreamer's plugins "good" (`gst-plugins-good` on Arch).
Without them Tintcade stays silent.

Games are recorded with GStreamer's plugins "good" and "bad"; AMD and Intel also
need the one for VA-API (`gst-plugin-va` on Arch, part of "bad" elsewhere). Where
they are missing, `gpu-screen-recorder` is used if it is installed.

There is no Flatpak. Tintcade reads and changes Steam's files, starts and watches
programs of the host, and its overlay looks at the windows and processes of
games. In a sandbox that needs `flatpak-spawn --host` for nearly everything,
which leaves nothing of the sandbox and breaks the overlay.

## Releases

Pushing a tag like `v0.2.0` that matches the version in `pubspec.yaml` runs
`.github/workflows/release.yml`. It makes a **draft** release with the packages
and `SHA256SUMS`. Write what is new into it and publish it by hand; the app shows
that text and only sees published releases.

The checksums protect against damaged downloads. They come from the same place as
the packages, so they do not protect against someone who can change the release.
