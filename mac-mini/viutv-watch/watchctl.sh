#!/bin/bash
# viutv watchctl.sh on|off|status|run|dry  - IT Lead, 16 Dec 2026. Separate ViuTV watcher launchd agent.
L=com.huicapital.viutv-watch
P="$HOME/Library/LaunchAgents/$L.plist"; D="$P.disabled"; U=$(id -u)
W="$HOME/Projects/viutv-watch"
case "$1" in
  on)  [ -f "$D" ] && mv "$D" "$P"; launchctl bootout gui/$U/$L 2>/dev/null; launchctl bootstrap gui/$U "$P" && echo "ViuTV watcher ON (every 4 min)";;
  off) launchctl bootout gui/$U/$L 2>/dev/null; [ -f "$P" ] && mv "$P" "$D"; echo "ViuTV watcher OFF";;
  status) if launchctl print gui/$U/$L >/dev/null 2>&1; then echo "loaded"; else echo "not loaded"; fi; ls "$HOME/Library/LaunchAgents" | grep viutv; tail -5 "$W/watch.log" 2>/dev/null;;
  run) shift; /usr/bin/python3 "$W/viutv_watch.py" "$@";;
  dry) /usr/bin/python3 "$W/viutv_watch.py" --dry-run;;
  *) echo "usage: $0 on|off|status|run|dry";;
esac
