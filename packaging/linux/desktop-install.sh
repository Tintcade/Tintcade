#!/bin/sh
set -eu

here=$(cd -- "$(dirname -- "$(readlink -f -- "$0")")" && pwd -P)
dir=$HOME/.local/lib/tintcade
unset APPIMAGE APPDIR ARGV0 OWD APPIMAGE_EXTRACT_AND_RUN

has() { command -v "$1" >/dev/null; }

show() {
  echo "$2" >&2
  case ${XDG_CURRENT_DESKTOP:-} in *KDE*) first=kdialog ;; *) first=zenity ;; esac
  for program in "$first" zenity kdialog; do
    has "$program" || continue
    case $program-$1 in
      zenity-*) set -- "$1" "$2" "--$1" --no-markup --width=420 --text "$2" ;;
      kdialog-info) set -- "$1" "$2" --msgbox "$2" ;;
      kdialog-warning) set -- "$1" "$2" --sorry "$2" ;;
      kdialog-error) set -- "$1" "$2" --error "$2" ;;
    esac
    shift 2
    "$program" --title Tintcade "$@" >/dev/null 2>&1 || :
    return 0
  done
  ! has notify-send || notify-send -a Tintcade Tintcade "$2" 2>/dev/null || :
}

cd "$HOME"
if ! said=$("$here/usr/lib/tintcade/install.sh" "$dir" 2>&1 >/dev/null); then
  show error "Tintcade was not installed. $said"
  exit 1
fi
if [ -n "$said" ]; then
  show warning "Tintcade is installed and in your menu. $said"
  exit 0
fi
show info 'Tintcade is installed and in your menu.'
setsid -f "$dir/tintcade" >/dev/null 2>&1
