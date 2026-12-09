#!/usr/bin/env bash
# Live driver: real herdr-core as a disposable "fleet" core, plus fm-hc-lab.sh labs.
# Usage: live-drive.sh <worktree>
set -u
WT=$1
LAB="$WT/bin/fm-hc-lab.sh"
T=$(mktemp -d /tmp/fmt.XXXX)
mkdir -p -m 700 "$T/state" "$T/run" "$T/lab" "$T/s"
export XDG_STATE_HOME="$T/state" XDG_RUNTIME_DIR="$T/run" FM_HC_LAB_DIR="$T/lab" FM_HC_LAB_SOCK_DIR="$T/s"
unset HC_SESSION HC_SOCKET HC_TERMINAL_ID HC_TERMINAL_SOCKET HC_SCOPE
FS="$T/state/herdr-core/fleetx"
fleet() { HC_SESSION=fleetx hc "$@" </dev/null; }
labdir() { printf '%s/%s' "$T/lab" "$1"; }
td() { # <session> <expect>
  bash "$LAB" teardown "$1"; local rc=$?
  echo "$1 teardown rc=$rc (expect $2)"
  if [ -d "$(labdir "$1")" ]; then echo "$1 lab dir RETAINED"; else echo "$1 lab dir removed"; fi
}
echo "herdr-core: $(hc --version)  HEAD: $(git -C "$WT" rev-parse --short HEAD)"
echo "== start disposable fleet core 'fleetx' with terminal t1"
fleet run --bg 'sleep 900' >/dev/null
sleep 1
fleet ls

echo
echo "== A: fleet core rewrites its own terminals.json (new terminal) while lab also has t1 -> pass"
S=fm-hclab-a
bash "$LAB" provision $S
bash "$LAB" run $S run --bg 'sleep 900' >/dev/null
echo "lab terminals: $(jq -c '[.terminals | to_entries[] | {k: .key, scope: .value.scope}]' "$(labdir $S)/env/xdg-state/herdr-core/$S/terminals.json" 2>/dev/null)"
echo "fleet-live.txt: $(cat "$(labdir $S)/fleet-live.txt")"
m0=$(stat -c '%i %Y %s' "$FS/terminals.json")
fleet run --bg 'sleep 901' >/dev/null; sleep 1
echo "fleet terminals.json before: $m0  after: $(stat -c '%i %Y %s' "$FS/terminals.json")"
td $S 0

echo
echo "== B: lab terminal's scope copied into the live fleet terminals.json -> trips (ids read before server stop)"
S=fm-hclab-b
bash "$LAB" provision $S
bash "$LAB" run $S run --bg 'sleep 900' >/dev/null; sleep 1
own="$(labdir $S)/env/xdg-state/herdr-core/$S/terminals.json"
scope=$(jq -r '.terminals[]?.scope' "$own" | head -1)
echo "lab terminal scope: $scope"
grep -qF "$scope" "$FS/terminals.json" && echo "BUG: scope already in fleet file" || echo "scope not in fleet terminals.json before write"
jq --arg s "$scope" '.note = $s' "$FS/terminals.json" > "$FS/terminals.tmp" && mv "$FS/terminals.tmp" "$FS/terminals.json"
td $S nonzero
echo "lab-ids.txt contains scope: $(grep -cxF "$scope" "$(labdir $S)/lab-ids.txt" 2>/dev/null)"
echo "lab's own terminals.json after teardown: $(cat "$own" 2>/dev/null || echo '<gone>')"
jq 'del(.note)' "$FS/terminals.json" > "$FS/terminals.tmp" && mv "$FS/terminals.tmp" "$FS/terminals.json"

echo
echo "== C: lab socket path written into the live fleet terminals.json -> trips"
S=fm-hclab-c
bash "$LAB" provision $S
jq --arg s "$(bash "$LAB" socket $S)" '.note = $s' "$FS/terminals.json" > "$FS/terminals.tmp" && mv "$FS/terminals.tmp" "$FS/terminals.json"
td $S nonzero
jq 'del(.note)' "$FS/terminals.json" > "$FS/terminals.tmp" && mv "$FS/terminals.tmp" "$FS/terminals.json"

echo
echo "== D: live fleet terminals.json deleted during lab -> trips"
S=fm-hclab-d
bash "$LAB" provision $S
cp "$FS/terminals.json" "$T/tj.bak"; rm "$FS/terminals.json"
td $S nonzero
cp "$T/tj.bak" "$FS/terminals.json"

echo
echo "== E: lab write to core.json in the live session folder -> trips"
S=fm-hclab-e
bash "$LAB" provision $S
cp "$FS/core.json" "$T/cj.bak"; printf 'lab\n' >> "$FS/core.json"
td $S nonzero
cp "$T/cj.bak" "$FS/core.json"

echo
echo "== F: known limit: fleet terminal ends (hc kill) -> core writes screens/<t>.snap -> trips"
S=fm-hclab-f
bash "$LAB" provision $S
fleet kill t1 >/dev/null 2>&1; sleep 2
ls "$FS/screens" 2>/dev/null
td $S "nonzero: documented known limit"

echo
echo "== cleanup"
HC_SESSION=fleetx hc server stop >/dev/null 2>&1
for d in "$T"/lab/fm-hclab-*; do
  [ -d "$d" ] || continue
  n=${d##*/}
  for p in $(ps ewwax -o pid=,command= | grep -E "HC_SESSION=$n( |$)" | grep -v grep | awk '{print $1}'); do kill -9 "$p" 2>/dev/null; done
done
for p in $(ps ewwax -o pid=,command= | grep -E "HC_SESSION=fleetx( |$)" | grep -v grep | awk '{print $1}'); do kill -9 "$p" 2>/dev/null; done
sleep 1
rm -rf "$T"
echo "removed $T"
