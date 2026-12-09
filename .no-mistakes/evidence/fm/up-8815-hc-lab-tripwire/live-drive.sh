#!/usr/bin/env bash
# Drives bin/fm-hc-lab.sh against a real herdr-core "live" session in disposable XDG roots.
T=$1 NEW=$2 OLD=$3
export XDG_STATE_HOME=$T/state XDG_RUNTIME_DIR=$T/run XDG_CONFIG_HOME=$T/cfg XDG_DATA_HOME=$T/data
export FM_HC_LAB_DIR=$T/lab FM_HC_LAB_SOCK_DIR=$T/sock
unset HC_TERMINAL_ID HC_TERMINAL_SOCKET HC_SCOPE HC_SOCKET HC_SESSION
live() { HC_SESSION=fmlive hc "$@" </dev/null; }
tj=$XDG_STATE_HOME/herdr-core/fmlive/terminals.json
cycle() { # <script> <session> <live-action>
  echo "### $1 :: $2"
  bash "$1" provision "$2"; echo "provision exit=$?"
  [ -f "$FM_HC_LAB_DIR/$2/fleet-live.txt" ] && { echo "fleet-live.txt:"; cat "$FM_HC_LAB_DIR/$2/fleet-live.txt"; }
  bash "$1" run "$2" run --bg 'echo lab-work' >/dev/null; echo "lab run exit=$?"
  stat -c 'before live write: %n %i %Y %s' "$tj"
  eval "$3"
  sleep 1.2
  stat -c 'after  live write: %n %i %Y %s' "$tj"
  bash "$1" teardown "$2"; rc=$?
  echo "teardown exit=$rc; lab dir exists: $([ -d "$FM_HC_LAB_DIR/$2" ] && echo yes || echo no)"
}
echo "== S0 baseline: OLD script, live core rewrites terminals.json during lab work"
cycle "$OLD" fm-hclab-old "live run --bg 'sleep 600' >/dev/null"
echo; echo "== S1 NEW script, live core rewrites terminals.json during lab work"
cycle "$NEW" fm-hclab-new "live run --bg 'sleep 600' >/dev/null"
echo; echo "== S2 NEW script, a lab-reachable write under the real state root (new session dir)"
cycle "$NEW" fm-hclab-leak "mkdir -p $XDG_STATE_HOME/herdr-core/leaked && echo x > $XDG_STATE_HOME/herdr-core/leaked/terminals.json"
echo; echo "== S3 NEW script, write into the real root itself while live core is up"
cycle "$NEW" fm-hclab-root "echo x > $XDG_STATE_HOME/herdr-core/stray"
echo; echo "== S4 NEW script, live core stops during lab work"
cycle "$NEW" fm-hclab-stop "live server stop --json >/dev/null; pkill -f -e 'HC_SESSION=fmlive' >/dev/null 2>&1; sleep 1; echo live core lock holders: \$(lsof -t -- $XDG_STATE_HOME/herdr-core/fmlive/core.lock | tr '\n' ' ')"
