# Live lab helpers: a marked lab FM_HOME, a real tmux server on a private socket,
# a stand-in worker pane (python3) whose screen shows BUSYTOKEN while $LAB/busy exists,
# and the real bin/fm-watch.sh started inside that tmux server.
WT={run-worktree}
lab_up() {
  LAB=$(mktemp -d "${TMPDIR:-/tmp}/fm-lab.XXXXXX")
  "$WT/bin/fm-lab-home.sh" create "$LAB" >/dev/null
  mkdir -p "$LAB/tmux"
  cat > "$LAB/worker.py" <<'PY'
import os, sys, time, select
lab = sys.argv[1]
while True:
    r, _, _ = select.select([sys.stdin], [], [], 1)
    if r:
        line = sys.stdin.readline()
        if line.strip():
            open(lab + "/typed.log", "a").write(line)
    sys.stdout.write("\033[2J\033[H" + ("worker running a long turn\nBUSYTOKEN active\n" if os.path.exists(lab + "/busy") else "worker idle\n> \n"))
    sys.stdout.flush()
PY
  : > "$LAB/busy"; : > "$LAB/typed.log"
  T() { env -u NO_MISTAKES_GATE -u FM_GATE_REFUSE_BYPASS -u FM_ROOT_OVERRIDE -u FM_STATE_OVERRIDE -u FM_DATA_OVERRIDE -u FM_CONFIG_OVERRIDE -u FM_PROJECTS_OVERRIDE -u TMUX TMUX_TMPDIR="$LAB/tmux" tmux -L fm-lab "$@"; }
  T new-session -d -s lab -n fm-t1 -x 100 -y 30 -c "$WT" -e FM_HOME="$LAB" "python3 $LAB/worker.py $LAB"
  printf 'window=lab:fm-t1\nkind=ship\nharness=grok\n' > "$LAB/state/t1.meta"
}
steer() {  # write one unread steering-inbox record through the production library, aged past grace
  REC=$(FM_HOME="$LAB" bash -c '. "$1" && fm_task_inbox_write "$2" t1 "please continue"' _ "$WT/bin/fm-task-inbox-lib.sh" "$LAB/state")
  touch -t 202001010000 "$REC"
}
watch_start() {  # [extra env assignments...]  real watcher, inside the lab tmux server
  local n=${WN:-1}; WN=$((n + 1))
  T new-window -d -t lab -n "watch$n" -c "$WT" \
    "env FM_HOME=$LAB FM_POLL=1 FM_SIGNAL_GRACE=1 FM_CHECK_INTERVAL=999999 FM_HEARTBEAT=999999 FM_TASK_INBOX_GRACE_SECS=1 FM_BUSY_REGEX=BUSYTOKEN $* bin/fm-watch.sh > $LAB/watch$n.out 2> $LAB/watch$n.err; echo \$? > $LAB/watch$n.rc"
  WOUT=$LAB/watch$n.out; WRC=$LAB/watch$n.rc
}
watch_stop() { T kill-window -t "lab:watch$((WN - 1))" 2>/dev/null || true; }
wait_rc() { local i; for ((i=0; i<${1:-600}; i++)); do [ -f "$WRC" ] && return 0; sleep 0.1; done; return 1; }
busy_state() { cat "$LAB/state/t1.inbox/.busy-state" 2>/dev/null | tr '\t' ' '; }
wakes() { cat "$LAB/state/.wake-queue" 2>/dev/null; }
lab_down() { T kill-server 2>/dev/null || true; rm -rf "$LAB"; }
# A watcher killed mid-poll leaves its lock behind; the next start reports that
# downtime as a one-shot "check:" line and exits, and the start after it polls.
# watch_resume re-arms the way the primary does, until a watcher keeps polling.
watch_resume() {
  local try
  for try in 1 2 3; do
    watch_start "$@"; sleep 3
    [ -f "$WRC" ] || return 0
    grep -q stuck-busy "$WOUT" && return 0
    printf '  (restarted watcher reported "%s" and exited; re-arming)\n' "$(tr '\n' ' ' < "$WOUT")"
  done
  return 1
}
