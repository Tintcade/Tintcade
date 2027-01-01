#!/bin/sh
# Removes what install.sh made. Settings, plugins and games stay.
set -eu

id=dev.noxygalaxy.tintcade
mark=installed-by-tintcade
dir=$(cd -- "$(dirname -- "$0")" && pwd -P)
data=${XDG_DATA_HOME:-$HOME/.local/share}

fail() { echo "$1" >&2; exit 1; }

[ -f "$dir/$mark" ] && [ -f "$dir/tintcade" ] ||
  fail 'This copy was not installed with install.sh. Nothing was changed.'
for program in /proc/[0-9]*/exe; do
  if [ "$(readlink "$program" 2>/dev/null || :)" = "$dir/tintcade" ]; then
    fail 'Tintcade is open. Close it first.'
  fi
done

if [ -x "$dir/game-mode.sh" ] && [ "$("$dir/game-mode.sh" state)" = on ]; then
  "$dir/game-mode.sh" off || :
fi

# Only the entry that belongs to this copy.
entry=$data/applications/$id.desktop
if [ -f "$entry" ] && grep -qxF "Exec=\"$dir/tintcade\"" "$entry"; then
  rm -f -- "$entry" "$data/icons/hicolor/scalable/apps/$id.svg"
fi
cd /
rm -rf -- "$dir"
if [ -f "$dir.old/$mark" ] && [ ! -L "$dir.old" ]; then
  rm -rf -- "$dir.old"
fi
echo 'Tintcade is removed. Your settings are still in ~/.config/Tintcade.'
