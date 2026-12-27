#!/usr/bin/env bash
# usage: term.sh <tree> <label> <n>: park n real hosts, TERM each, report exit codes
cd "$1"; . tests/supervision-host-helpers.sh
hs=()
for i in $(seq "$3"); do h=$(make_home "t$i" attended); start_host "$h"; hs+=("$h"); done
for h in "${hs[@]}"; do wait_until 300 grep -qs '^watcher: started ' "$h/host.out" || echo "no arm $h"; done
sleep 3; i=0
for h in "${hs[@]}"; do i=$((i+1)); sleep 0.$((i*13%50+10)); kill -TERM "$(awk -F '\t' '$1=="host"{print $2}' "$h/state/.supervision-host")"; done
for h in "${hs[@]}"; do wait_until 200 host_exited "$h"; echo "$2 TERM rc=$(cat "$h/host.rc") record=$([ -e "$h/state/.supervision-host" ] && echo left || echo removed) armleft=$(pgrep -f "$h/" | wc -l) out: $(grep -v '^watcher: started' "$h/host.out" | tr '\n' '|')"; done
echo "--- stderr"; cat "$TMP_ROOT"/t*/claude.err | sort | uniq -c | head
