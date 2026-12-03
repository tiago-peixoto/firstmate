#!/usr/bin/env bash
# Drives the real bin/fm-watch.sh against a disposable lab home and a real tmux pane.
set -u
. "$(dirname "$0")/lab-lib.sh"
cd "$WT"
FAILS=0
say() { printf '%s\n' "$*"; }
ok() { say "  PASS: $*"; }
bad() { say "  FAIL: $*"; FAILS=$((FAILS + 1)); }
nwakes() { wakes | grep -c . ; }
count() { busy_state | cut -d' ' -f2; }
since() { busy_state | cut -d' ' -f3; }
wait_count() { local i; for ((i=0; i<300; i++)); do [ "$(count)" -ge "$1" ] 2>/dev/null && return 0; sleep 0.1; done; return 1; }
finish() { say "  worker pane now: $(T capture-pane -p -t lab:fm-t1 | grep . | tr '\n' '|')"; say "  typed into worker: [$(cat "$LAB/typed.log")]"; lab_down; unset WN; }

say "== A. flag absent: count-based alert after two busy deferrals =="
lab_up; steer; watch_start
wait_rc 300 || bad "watcher never woke"
say "  busy-state: $(busy_state)"; say "  wake: $(wakes)"
[ "$(nwakes)" = 1 ] && wakes | grep -q 'stuck-busy after 2 consecutive busy-deferred due doorbells' && ok "one alert at 2 deferrals" || bad "expected one 2-deferral alert"
[ ! -s "$LAB/typed.log" ] && ok "nothing typed into busy worker" || bad "typed into busy worker"
finish

say "== B. flag present, FM_BUSY_TURN_MAX_SECS=20: silent before bound across a watcher restart, one alert after =="
lab_up; touch "$LAB/config/task-inbox-busy-bound"; steer; watch_start FM_BUSY_TURN_MAX_SECS=20
wait_count 4 || bad "watcher did not reach 4 deferrals"
s0=$(since); say "  t+$(( $(date +%s) - s0 ))s busy-state: $(busy_state) wakes=$(nwakes)"
[ "$(nwakes)" = 0 ] && [ ! -f "$WRC" ] && ok "no alert at $(count) deferrals (count bound of 2 passed)" || bad "alerted before the time bound"
watch_stop; c0=$(count); say "  first watcher killed; starting a fresh watcher"
watch_resume FM_BUSY_TURN_MAX_SECS=20
wait_count $((c0 + 2)) || bad "fresh watcher did not continue deferring"
say "  t+$(( $(date +%s) - s0 ))s busy-state: $(busy_state) wakes=$(nwakes)"
[ "$(since)" = "$s0" ] && ok "fresh watcher kept the durable busy-run start $s0" || bad "busy-run start changed across restart: $s0 -> $(since)"
[ "$(nwakes)" = 0 ] && ok "still silent before the bound" || bad "alerted before the bound: $(wakes)"
wait_rc 400 || bad "watcher never alerted at the bound"
say "  alert at t+$(( $(date +%s) - s0 ))s: $(wakes)"
secs=$(wakes | sed -n 's/.*stuck-busy after \([0-9]*\)s and \([0-9]*\) consecutive busy-deferred due doorbells.*/\1 \2/p')
set -- $secs
[ "$(nwakes)" = 1 ] && [ "${1:-0}" -ge 20 ] && [ "${1:-0}" -le 25 ] && [ "${2:-0}" -gt 4 ] && ok "one alert naming busy time ${1}s and ${2} deferred doorbells" || bad "alert reason wrong: $secs"
watch_start FM_BUSY_TURN_MAX_SECS=20 FM_WATCH_HANDLING_SUCCESSOR=1; sleep 6; watch_stop
[ "$(nwakes)" = 1 ] && ok "a later watcher did not repeat the alert" || bad "alert repeated: $(wakes)"
[ -f "$REC" ] && ok "unread instruction still in the inbox" || bad "instruction lost"
[ ! -s "$LAB/typed.log" ] && ok "nothing typed into busy worker" || bad "typed into busy worker"
finish

say "== C. flag present, default bound (3600s): silent, then a fresh watcher alerts from a durable start 3601s old =="
lab_up; touch "$LAB/config/task-inbox-busy-bound"; steer; watch_start
wait_count 5 || bad "no deferrals"
[ "$(nwakes)" = 0 ] && ok "no alert at $(count) deferrals under default bound" || bad "alerted early"
watch_stop; c0=$(count)
printf '001.msg\t%s\t%s\n' "$c0" "$(( $(date +%s) - 3601 ))" > "$LAB/state/t1.inbox/.busy-state"
say "  backdated durable busy-state: $(busy_state)"
watch_resume; wait_rc 300 || bad "fresh watcher did not alert"
say "  wake: $(wakes)"
[ "$(nwakes)" = 1 ] && wakes | grep -Eq "stuck-busy after 360[1-9]s and $((c0 + 1)) consecutive busy-deferred due doorbells" && ok "one alert at the 3600s bound with time and count" || bad "wrong alert"
finish

say "== D. flag present: an allowed check and an acknowledgement each reset the busy record =="
lab_up; touch "$LAB/config/task-inbox-busy-bound"; steer; watch_start FM_BUSY_TURN_MAX_SECS=3600 FM_TASK_INBOX_RING_MAX=99
wait_count 3 || bad "no deferrals"; s0=$(since); say "  busy-state before idle: $(busy_state)"
rm "$LAB/busy"
for ((i=0; i<150; i++)); do [ -s "$LAB/typed.log" ] && break; sleep 0.1; done
say "  worker went idle; typed into worker: [$(head -1 "$LAB/typed.log")]"
[ -s "$LAB/typed.log" ] && ok "allowed check rang the doorbell" || bad "no doorbell on idle worker"
[ -z "$(busy_state)" ] && ok "allowed check cleared the busy record" || bad "busy record survived: $(busy_state)"
sleep 2; : > "$LAB/busy"; wait_count 1 || bad "no new deferral"; sleep 0.2
say "  busy again, busy-state: $(busy_state)"
[ "$(since)" -gt "$s0" ] && [ "$(count)" -le 3 ] && ok "new busy run restarted count and start ($s0 -> $(since))" || bad "busy run not restarted"
wait_count 2
mkdir -p "$LAB/state/t1.inbox/handled"; mv "$REC" "$LAB/state/t1.inbox/handled/"; sleep 4
say "  after acknowledgement busy-state: [$(busy_state)] wakes=$(nwakes)"
[ -z "$(busy_state)" ] && ok "acknowledgement cleared the busy record" || bad "busy record survived the ack"
[ "$(nwakes)" = 0 ] && [ ! -f "$WRC" ] && ok "no alert raised" || bad "unexpected alert: $(wakes)"
watch_stop; finish

say "== E. flag present, unreadable bound FM_BUSY_TURN_MAX_SECS=1h: alerts once instead of never =="
lab_up; touch "$LAB/config/task-inbox-busy-bound"; steer; watch_start FM_BUSY_TURN_MAX_SECS=1h
wait_rc 300 || bad "watcher stayed silent with an unreadable bound"
say "  wake: $(wakes)"
[ "$(nwakes)" = 1 ] && wakes | grep -q 'stuck-busy after' && ok "one stuck-busy alert" || bad "expected one alert"
watch_start FM_BUSY_TURN_MAX_SECS=1h FM_WATCH_HANDLING_SUCCESSOR=1; sleep 5; watch_stop
[ "$(nwakes)" = 1 ] && ok "not repeated" || bad "alert repeated"
finish

say "RESULT: $FAILS failure(s)"
exit "$FAILS"
