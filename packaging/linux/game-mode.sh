#!/bin/bash
set -u

me=$(readlink -f -- "$0")
dir=$(dirname -- "$me")
id=dev.noxygalaxy.tintcade
units=${XDG_CONFIG_HOME:-$HOME/.config}/systemd/user
part=$units/steam-launcher.service.d/tintcade.conf
entry=${XDG_DATA_HOME:-$HOME/.local/share}/applications/$id.return.desktop
run=${XDG_RUNTIME_DIR:-/run/user/$(id -u)}
wants_steam=$run/tintcade-wants-steam
now=$run/tintcade-session
starts=$run/tintcade-starts
shown=$run/tintcade-shown
steam_launcher=${TINTCADE_STEAM_LAUNCHER:-/usr/lib/steamos/steam-launcher}
tracker=/usr/lib/steamos/steam-short-session-tracker

fail() { echo "$1" >&2; exit 1; }

icon() {
  folder=$(xdg-user-dir DESKTOP 2>/dev/null) || folder=
  [ -n "$folder" ] && [ "$folder" != "$HOME" ] || folder=$HOME/Desktop
  echo "$folder/Return to Tintcade.desktop"
}

steam_runs() {
  pid=$(cat "$HOME/.steam/steam.pid" 2>/dev/null) && [ -n "$pid" ] &&
    [ "$(cat "/proc/$pid/comm" 2>/dev/null)" = steam ]
}

start_steam() {
  echo steam > "$now"
  systemctl --user --no-block start steamos-powerbuttond.service 2>/dev/null
  [ ! -x "$tracker" ] || "$tracker" --track-started
  [ ! -x "$steam_launcher" ] || exec "$steam_launcher"
  exec steam -steamos3 -steampal -steamdeck -gamepadui
}

crashes() {
  since=$(($(date +%s) - 60))
  recent=$(awk -v since="$since" '$1 >= since' "$starts" 2>/dev/null)
  { [ -z "$recent" ] || echo "$recent"; date +%s; } > "$starts"
  [ "$(wc -l < "$starts")" -gt 3 ]
}

case ${1:-} in
  on)
    case $dir in *'"'* | *'\'* | *'%'* | *'$'* | *"'"*)
      fail 'The folder of Tintcade has signs in its name that systemd cannot handle.' ;;
    esac
    systemctl --user cat steam-launcher.service >/dev/null 2>&1 ||
      fail 'This system has no Game Mode that Tintcade knows.'
    "$me" clean
    mkdir -p "$(dirname -- "$part")" "$(dirname -- "$entry")"
    cat > "$part" <<UNIT
[Service]
ExecStartPre=
ExecStart=
ExecStart=/bin/bash -c 'if [ -x "$me" ]; then exec "$me" run; else exec $steam_launcher; fi'
ExecStop=
ExecStop=-/bin/bash -c 'if [ -x "$me" ]; then exec "$me" stop; else kill -TERM \$(pgrep -P \$MAINPID || echo \$MAINPID); fi'
ExecStopPost=
ExecStopPost=-/bin/bash -c '[ ! -x "$me" ] || exec "$me" stopped'
UNIT
    cat > "$entry" <<ENTRY
[Desktop Entry]
Type=Application
Name=Return to Tintcade
Comment=Opens Game Mode with Tintcade
Exec="$me" enter
Icon=$id
Terminal=false
StartupNotify=false
Categories=Game;
ENTRY
    chmod 755 "$entry"
    shortcut=$(icon)
    [ ! -d "$(dirname -- "$shortcut")" ] || cp -p -- "$entry" "$shortcut"
    systemctl --user daemon-reload
    ;;
  off)
    "$me" clean
    rm -f -- "$part" "$entry" "$(icon)"
    rmdir -- "$(dirname -- "$part")" 2>/dev/null
    systemctl --user daemon-reload
    ;;
  clean)
    rm -f -- "$units/gamescope-session.target.wants/tintcade-game-mode.service" \
      "$units/tintcade-game-mode.service"
    ;;
  state)
    [ -f "$part" ] && echo on || echo off
    ;;
  run)
    if [ -e "$wants_steam" ] || [ ! -x "$dir/tintcade" ]; then start_steam; fi
    if crashes; then
      echo 'Tintcade ended too often. Steam starts instead.' >&2
      touch "$wants_steam"
      rm -f -- "$starts"
      start_steam
    fi
    echo tintcade > "$now"
    rm -f -- "$shown"
    systemctl --user --no-block stop steamos-powerbuttond.service 2>/dev/null
    main=$$
    (
      sleep "${TINTCADE_SHOWN_WITHIN:-60}"
      [ ! -e "$shown" ] || exit 0
      echo 'Tintcade showed nothing. Steam starts instead.' >&2
      touch "$wants_steam"
      kill -KILL "$main"
    ) &
    unset GTK_IM_MODULE QT_IM_MODULE SRT_URLOPEN_PREFER_STEAM SteamGamepadUI \
      STEAM_MULTIPLE_XWAYLANDS
    export TINTCADE_SESSION=1 GDK_BACKEND=x11 XDG_CURRENT_DESKTOP=gamescope
    exec "$dir/tintcade"
    ;;
  stop)
    if [ "$(cat "$now" 2>/dev/null)" != tintcade ]; then
      kill -TERM $(pgrep -P "$MAINPID" || echo "$MAINPID")
      exit
    fi
    if steam_runs; then
      "$HOME/.steam/root/steam.sh" -shutdown >/dev/null 2>&1 &
      for _ in $(seq 100); do
        steam_runs || break
        sleep .2
      done
    fi
    kill -TERM "$MAINPID"
    ;;
  stopped)
    if [ "$(cat "$now" 2>/dev/null)" = steam ] && [ -x "$tracker" ]; then
      "$tracker" --track-stopped
    fi
    rm -f -- "$now"
    ;;
  steam)
    touch "$wants_steam"
    systemctl --user --no-block restart steam-launcher.service
    ;;
  desktop)
    said=$(steamosctl switch-to-desktop-mode 2>&1) && exit
    command -v steamos-session-select >/dev/null || fail "$said"
    exec steamos-session-select plasma
    ;;
  enter)
    rm -f -- "$wants_steam" "$starts"
    if ! command -v steamosctl >/dev/null; then
      exec steamos-session-select gamescope
    fi
    if [ "$(steamosctl get-default-login-mode)" = desktop ]; then
      exec steamosctl switch-to-game-mode
    fi
    exec qdbus org.kde.Shutdown /Shutdown org.kde.Shutdown.logout
    ;;
  *)
    fail "Usage: $0 on|off|state|enter|desktop|steam"
    ;;
esac
