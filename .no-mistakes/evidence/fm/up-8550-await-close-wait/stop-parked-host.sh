#!/usr/bin/env bash
# usage: stop-parked-host.sh <tree> <label>
# Parks real hosts (4 per signal), stops each at a different moment of the
# half-second wait, and reports exit code, stop time and leftover state.
cd "$1" || exit 1
. tests/supervision-host-helpers.sh
set -m   # own process groups, so background hosts do not inherit an ignored INT
hs=()
for s in TERM HUP INT; do for i in 1 2 3 4; do
  h=$(make_home "stop-$s-$i" attended); start_host "$h"; hs+=("$h")
done; done
for h in "${hs[@]}"; do wait_until 400 grep -qs '^watcher: started ' "$h/host.out" || echo "no arm: $h"; done
sleep 2.5
n=0
for h in "${hs[@]}"; do
  s=${h##*/stop-}; s=${s%-*}; n=$((n+1)); sleep "0.$((n * 13 % 50 + 10))"
  watcher=$(cat "$h/state/.watch.lock/pid")
  t0=$(date +%s%N)
  kill -"$s" "$(awk -F '\t' '$1=="host"{print $2}' "$h/state/.supervision-host")"
  wait_until 300 host_exited "$h"
  ms=$(( ($(date +%s%N) - t0) / 1000000 ))
  left=$(cd "$h/state" && ls -d .supervision-host .supervision-host-arm.* .supervision-host.tmp.* .supervision-host-turn 2>/dev/null | tr '\n' ' ')
  kill -0 "$watcher" 2>/dev/null && w=RUNNING || w=stopped
  echo "$2 $s rc=$(cat "$h/host.rc" 2>/dev/null) stop=${ms}ms watcher=$w leftover=[${left}]"
done
echo "$2 stderr:"; cat "$TMP_ROOT"/stop-*/claude.err | sed 's/line [0-9]*: *[0-9]*/line N: PID/' | sort | uniq -c | cut -c1-200 | head -5
