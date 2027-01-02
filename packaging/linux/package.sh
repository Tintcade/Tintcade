#!/bin/sh
# Makes the .tar.gz and, with appimagetool, the AppImage from a release build.
#   packaging/linux/package.sh <bundle> <output folder>
# For the AppImage, APPIMAGETOOL and APPIMAGE_RUNTIME name the two files.
set -eu

here=$(cd -- "$(dirname -- "$0")" && pwd -P)
root=$(cd -- "$here/../.." && pwd -P)
bundle=$(cd -- "$1" && pwd -P)
mkdir -p -- "$2"
out=$(cd -- "$2" && pwd -P)
id=dev.noxygalaxy.tintcade

for file in tintcade lib/libapp.so lib/libflutter_linux_gtk.so \
  libexec/legendary libexec/tintcade-game-overlay libexec/tintcade-nest \
  libexec/tintcade-recorder libexec/tintcade-servers libexec/tintcade-tray libexec/tintcade-video; do
  [ -f "$bundle/$file" ] || { echo "The build lacks $file." >&2; exit 1; }
done
version=$(sed -n 's/.*"version":"\([0-9.]*\)".*/\1/p' \
  "$bundle/data/flutter_assets/version.json")
[ -n "$version" ] || { echo 'The build has no version.' >&2; exit 1; }
case $(od -An -tx1 -j18 -N1 "$bundle/tintcade" | tr -d ' ') in
  3e) arch=x86_64 ;;
  b7) arch=aarch64 ;;
  *) echo 'Unknown kind of processor.' >&2; exit 1 ;;
esac

work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
mkdir "$work/tar" "$work/tar/tintcade"
cp -R -- "$bundle/." "$work/tar/tintcade/"
cp -- "$here/install.sh" "$here/uninstall.sh" "$here/game-mode.sh" \
  "$here/$id.desktop" \
  "$work/tar/tintcade/"
cp -- "$root/assets/logo.svg" "$work/tar/tintcade/$id.svg"
chmod 755 "$work/tar/tintcade/install.sh" "$work/tar/tintcade/uninstall.sh" \
  "$work/tar/tintcade/game-mode.sh"

# The same build always gives the same file.
name=tintcade-$version-linux-$arch
tar --sort=name --owner=0 --group=0 --numeric-owner \
  --mtime="@${SOURCE_DATE_EPOCH:-0}" -C "$work/tar" -cf - tintcade |
  gzip -9n > "$out/$name.tar.gz"

appimage() {
  cp -- "$here/$id.desktop" "$1/$id.desktop"
  cp -- "$root/assets/logo.svg" "$1/$id.svg"
  ln -sf "$id.svg" "$1/.DirIcon"
  chmod 755 "$1/AppRun"
  ARCH=$arch APPIMAGE_EXTRACT_AND_RUN=1 "$APPIMAGETOOL" --no-appstream \
    --runtime-file "$APPIMAGE_RUNTIME" "$1" "$out/$2.AppImage"
}

if [ -n "${APPIMAGETOOL:-}" ]; then
  app=$work/Tintcade.AppDir
  mkdir -p "$app/usr/lib"
  cp -R -- "$bundle/." "$app/usr/lib/tintcade"
  cat > "$app/AppRun" <<'RUN'
#!/bin/sh
exec "$(dirname -- "$(readlink -f -- "$0")")/usr/lib/tintcade/tintcade" "$@"
RUN
  appimage "$app" "$name"

  installer=$work/Installer.AppDir
  mkdir -p "$installer/usr/lib"
  mv -- "$work/tar/tintcade" "$installer/usr/lib/tintcade"
  cp -- "$here/desktop-install.sh" "$installer/AppRun"
  appimage "$installer" "$name-installer"

  if [ "$arch" = x86_64 ]; then
    cp -- "$here/deck-install.sh" "$installer/AppRun"
    appimage "$installer" "tintcade-$version-steam-deck-installer"
  fi
fi
