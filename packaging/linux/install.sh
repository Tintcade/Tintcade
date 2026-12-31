#!/bin/sh
# Installs Tintcade for the user who runs this, without root.
#   ./install.sh [folder]     (default: ~/.local/lib/tintcade)
set -eu

id=dev.noxygalaxy.tintcade
mark=installed-by-tintcade
from=$(cd -- "$(dirname -- "$0")" && pwd -P)
dir=${1:-$HOME/.local/lib/tintcade}
data=${XDG_DATA_HOME:-$HOME/.local/share}

fail() { echo "$1" >&2; exit 1; }

[ "$(id -u)" != 0 ] || fail 'Run this as yourself, not as root.'
case $dir in /*) ;; *) fail 'The folder has to start with /.' ;; esac
case $dir in *'"'* | *'\'* | *'`'* | *'$'* | *'%'* | *'
'*) fail 'The folder has signs in its name that menus cannot handle.' ;; esac
[ -x "$from/tintcade" ] || fail 'This script belongs beside the program.'
[ "$from" != "$dir" ] || fail 'It is already there.'
[ ! -L "$dir" ] || fail "$dir is a link."
if [ -e "$dir" ] && [ ! -f "$dir/$mark" ]; then
  fail "$dir exists and is not from this installer. Nothing was changed."
fi
for program in /proc/[0-9]*/exe; do
  if [ "$(readlink "$program" 2>/dev/null || :)" = "$dir/tintcade" ]; then
    fail 'Tintcade is open. Close it first.'
  fi
done

if command -v ldd >/dev/null; then
  missing=$(for file in "$from/tintcade" "$from"/lib/*.so* "$from"/libexec/*; do
    # Comes along with a Flutter package and is only used on Android.
    case $file in */libdartjni.so) continue ;; esac
    LD_LIBRARY_PATH="$from/lib" ldd "$file" 2>/dev/null || :
  done | sed -n 's/^[[:space:]]*\(.*\) => not found$/\1/p' | sort -u)
  if [ -n "$missing" ]; then
    echo 'Your system lacks these libraries, install them too:' >&2
    echo "$missing" | sed 's/^/  /' >&2
  fi
fi

mkdir -p "$(dirname -- "$dir")"
fresh=$(mktemp -d "$dir.XXXXXX")
trap 'rm -rf -- "$fresh"' EXIT
cp -R -- "$from/." "$fresh/"
chmod 755 "$fresh"
: > "$fresh/$mark"
if [ -e "$dir" ]; then
  before=$(mktemp -d "$dir.XXXXXX")
  mv -T -- "$dir" "$before"
  if ! mv -T -- "$fresh" "$dir"; then
    mv -T -- "$before" "$dir"
    fail 'The new version could not be put in place.'
  fi
  rm -rf -- "$before"
else
  mv -T -- "$fresh" "$dir"
fi

mkdir -p "$data/applications" "$data/icons/hicolor/scalable/apps"
cp -- "$dir/$id.svg" "$data/icons/hicolor/scalable/apps/$id.svg"
while IFS= read -r line; do
  case $line in
    Exec=*) printf 'Exec="%s/tintcade"\n' "$dir" ;;
    *) printf '%s\n' "$line" ;;
  esac
done < "$dir/$id.desktop" > "$data/applications/$id.desktop"
if command -v update-desktop-database >/dev/null; then
  update-desktop-database -q "$data/applications" 2>/dev/null || :
fi
echo "Tintcade is in $dir and in your menu. To remove it: $dir/uninstall.sh"
