#!/usr/bin/env bash
# usage: count-park-processes.sh <tree> <label>
# Parks a real host, logs every process it starts for 12s once its arm has
# reported, then closes the arm with a decision and shows what main receives.
# The logging shims come from this change's own test file, in $SHIMS_FROM.
cd "$1" || exit 1
. tests/supervision-host-helpers.sh
eval "$(sed -n '/^install_host_process_shims()/,/^}/p' "$SHIMS_FROM/tests/fm-supervision-host.test.sh")"
h=$(make_home count attended); install_host_process_shims "$h"; start_host "$h"
wait_until 300 grep -qs '^watcher: started ' "$h/host.out" || { echo "no arm"; exit 1; }
sleep 2.5
awk -F '\t' '$1=="host"{print $2; exit}' "$h/state/.supervision-host" > "$h/probe-host"
sleep 12
cp "$h/host-processes" "$h/window" 2>/dev/null || : > "$h/window"
rm -f "$h/probe-host"
echo "$2: processes the parked host started in 12s: $(wc -l < "$h/window")"
cut -d' ' -f1 "$h/window" | sort | uniq -c | sed "s/^/$2:   /"
append_status "$h" 'which export format?' needs-decision
wait_until_deadline 40 host_exited "$h"
echo "$2: close rc=$(cat "$h/host.rc"), main receives:"; sed "s#$h#HOME#g; s/pid=[0-9]*/pid=N/; s/^/$2:   /" "$h/host.out"
