# Packages

`packaging/linux/package.sh <bundle> <output>` turns a release build into:

- `tintcade-<version>-linux-<arch>.tar.gz`, with `install.sh` and `uninstall.sh`.
  It installs to `~/.local/lib/tintcade` without root, adds a menu entry and an
  icon, and can update itself from the settings.
- `tintcade-<version>-linux-<arch>.AppImage`, when `APPIMAGETOOL` and
  `APPIMAGE_RUNTIME` name those two files. It does not update itself; Tintcade
  only tells about new versions.

Both use GTK 3, libsoup 3 and GStreamer from the system, and need a glibc as new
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
