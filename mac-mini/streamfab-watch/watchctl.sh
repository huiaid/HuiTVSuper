#!/bin/bash
# watchctl.sh on|off|status|run  - IT Lead, 10 Dec 2026. Turns the StreamFab watcher's launchd agent on/off.
L=com.huicapital.streamfab-watch
P="$HOME/Library/LaunchAgents/$L.plist"; D="$P.disabled"; U=$(id -u)
case "$1" in
  on)  [ -f "$D" ] && mv "$D" "$P"; launchctl bootout gui/$U/$L 2>/dev/null; launchctl bootstrap gui/$U "$P" && echo "watcher ON (every 4 min)";;
  off) launchctl bootout gui/$U/$L 2>/dev/null; [ -f "$P" ] && mv "$P" "$D"; echo "watcher OFF";;
  status) if launchctl print gui/$U/$L >/dev/null 2>&1; then echo "loaded"; else echo "not loaded"; fi; ls "$HOME/Library/LaunchAgents" | grep streamfab; tail -5 "$HOME/Projects/streamfab-watch/watch.log" 2>/dev/null;;
  run) /usr/bin/python3 "$HOME/Projects/streamfab-watch/watch.py" "${@:2}";;
  *) echo "usage: $0 on|off|status|run";;
esac
