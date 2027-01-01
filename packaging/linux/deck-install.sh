#!/bin/sh
set -eu

id=dev.noxygalaxy.tintcade
here=$(cd -- "$(dirname -- "$(readlink -f -- "$0")")" && pwd -P)
dir=$HOME/.local/lib/tintcade
entry=${XDG_DATA_HOME:-$HOME/.local/share}/applications/$id.desktop
unset APPIMAGE APPDIR ARGV0 OWD APPIMAGE_EXTRACT_AND_RUN

dialog() {
  if command -v kdialog >/dev/null; then
    kdialog --title Tintcade "$@" 2>/dev/null
  else
    echo "$2" >&2
    return 1
  fi
}

in_steam() {
  grep -qsaiP 'appname\x00Tintcade\x00' \
    "$HOME"/.local/share/Steam/userdata/*/config/shortcuts.vdf
}

add_to_steam() {
  path=$(python3 -c 'import sys, urllib.parse
print(urllib.parse.quote(sys.argv[1], safe=""))' "$entry") || return 1
  command -v steam >/dev/null || return 1
  touch /tmp/addnonsteamgamefile
  setsid -f steam "steam://addnonsteamgame/$path" >/dev/null 2>&1
}

cd "$HOME"
if ! said=$("$here/usr/lib/tintcade/install.sh" "$dir" 2>&1); then
  dialog --error "Tintcade was not installed. $said" || :
  exit 1
fi
if [ "$("$dir/game-mode.sh" state)" = on ]; then
  "$dir/game-mode.sh" on || :
elif dialog --yesno \
  "Tintcade is installed. Open it instead of Steam in Game Mode, also when the Deck starts? Steam's own Game Mode stays in Tintcade's menu."; then
  if said=$("$dir/game-mode.sh" on 2>&1); then
    dialog --msgbox 'Done. "Return to Tintcade" on the desktop opens it in Game Mode. Set Tintcade up here first.' || :
  else
    dialog --error "Game Mode was not changed. $said" || :
  fi
elif ! in_steam && dialog --yesno \
  'Add Tintcade to Steam instead, so that you can open it from there in Game Mode?'; then
  add_to_steam ||
    dialog --error 'Steam was not found. You can add Tintcade later in its settings.' || :
fi
setsid -f "$dir/tintcade" >/dev/null 2>&1
