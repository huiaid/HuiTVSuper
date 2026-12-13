#!/bin/bash
D="$HOME/Projects/mini-health"; L="$D/health.log"
if [ -f "$L" ] && [ $(stat -f%z "$L") -gt 20000000 ]; then mv -f "$L" "$L.1"; fi
TS=$(TZ=America/Los_Angeles date '+%Y-%m-%d %H:%M:%S %Z')
R=$(route -n get default 2>/dev/null); IF=$(echo "$R"|awk '/interface:/{print $2}'); GW=$(echo "$R"|awk '/gateway:/{print $2}')
IP=$(ipconfig getifaddr en1 2>/dev/null || echo none)
if ping -c1 -t2 1.1.1.1 >/dev/null 2>&1; then PG=ok; else PG=FAIL; fi
MEM=$(memory_pressure 2>/dev/null | awk -F': ' '/free percentage/{print $2}')
LA=$(sysctl -n vm.loadavg | tr -d '{}' | xargs)
if pgrep -f "Grok Bot.app/Contents/MacOS/" >/dev/null; then GB=up; else GB=DOWN; fi
echo "$TS if=$IF gw=$GW en1=$IP ping1111=$PG memfree=$MEM load=[$LA] grokbot=$GB" >> "$L"
