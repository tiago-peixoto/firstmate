#!/usr/bin/env bash
# usage: restart-after-stop.sh <tree>: stop a parked host, start the next one in the same home, deliver a wake
cd "$1" || exit 1
. tests/supervision-host-helpers.sh
h=$(make_home restart attended); start_host "$h"
wait_until 300 grep -qs '^watcher: started ' "$h/host.out" || { echo "no arm"; exit 1; }
sleep 2.5
kill -TERM "$(awk -F '\t' '$1=="host"{print $2; exit}' "$h/state/.supervision-host")"
wait_until_deadline 40 host_exited "$h"; echo "first host: TERM rc=$(cat "$h/host.rc")"
rm -f "$h/host.rc"; start_host "$h"
sleep 1; wait_until 300 grep -qs '^watcher: started ' "$h/host.out" || { echo "next host did not arm"; cat "$h/host.out"; exit 1; }
append_status "$h" 'which export format?' needs-decision
wait_until_deadline 40 host_exited "$h"
echo "next host: rc=$(cat "$h/host.rc"), main receives:"; sed "s#$h#HOME#g; s/pid=[0-9]*/pid=N/; s/^/  /" "$h/host.out"
ls -d /tmp/fm-supervision-host-probe.* 2>/dev/null || echo "no probe directories left in the temp dir"
