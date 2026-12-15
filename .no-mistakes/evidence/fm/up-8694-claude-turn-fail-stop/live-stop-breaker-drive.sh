#!/usr/bin/env bash
# Live drive of the real bin/fm-claude-stop-autoarm.sh in disposable homes.
set -u
WT={run-worktree}
LAB=$(mktemp -d "${TMPDIR:-/tmp}/fm-live-lab.XXXXXX")
export FM_CLAUDE_STOPFAILURE_REWAKE_COOLDOWN=0
mkdir -p "$LAB/fakebin"; ln -s /bin/bash "$LAB/fakebin/claude"
new_home() { # <name> -> prints home path
  local h="$LAB/$1"
  mkdir -p "$h/state" "$h/config"
  git init -q "$h"; git -C "$h" -c user.name=t -c user.email=t@example.invalid commit -q --allow-empty -m init
  : > "$h/AGENTS.md"; : > "$h/config/supervision-host-off"; : > "$h/state/task.meta"
  cp -r "$WT/bin" "$h/bin"
  cat > "$h/bin/fm-watch-arm.sh" <<'SH'
#!/usr/bin/env bash
if [ -n "${FM_WATCH_PREDECESSOR_ARM_PID:-}" ]; then printf "watcher: started pid=%s (beacon fresh)\n" "$$"; exit 0; fi
echo "$$" >> "$FM_HOME/state/arm-ran"
printf 'pending:downtime:fixture-generation\n' > "$FM_HOME/state/.watcher-down"
touch "$FM_HOME/state/.last-watcher-beat"
printf 'watcher: started pid=%s (beacon fresh)\n' "$$"
printf 'stale: fixture-win actionable\n'
exit 0
SH
  chmod +x "$h/bin/fm-watch-arm.sh" "$h/bin/fm-claude-stop-autoarm.sh"
  printf '%s\n' "$h"
}
fire() { # <home> <payload> -> sets RC, prints the hook output head
  local h=$1 payload=$2
  printf '%s\n' "$payload" > "$h/state/payload.json"
  PATH="$LAB/fakebin:$PATH" FM_HOME="$h" "$LAB/fakebin/claude" -c '
      printf "%s\n" "$$" > "$FM_HOME/state/.lock"
      "$FM_HOME/bin/fm-claude-stop-autoarm.sh" < "$FM_HOME/state/payload.json"' > "$h/state/last.out" 2>&1; RC=$?
  sed 's/^/    | /' "$h/state/last.out" | head -2
}
STOP='{"session_id":"sess-live","stop_hook_active":false}'
sf() { printf '{"session_id":"sess-live","hook_event_name":"StopFailure","error":"%s"}' "$1"; }
PARENT='schema=fm-secondmate-parent.v1
route=remote
parent_host=parent'
echo "== S1 flag absent: every StopFailure keeps its continuation"
h=$(new_home s1)
for e in server_error authentication_failed; do for i in 1 2 3 4; do fire "$h" "$(sf $e)"; echo "$e #$i rc=$RC"; done; done
echo "count file: $(ls "$h/state/.claude-turn-failure-count" 2>/dev/null || echo absent); blocker file: $(ls "$h/state/supervisor-health.status" 2>/dev/null || echo absent)"
echo "== S2 flag on, transient errors"
h=$(new_home s2); : > "$h/config/claude-turn-failure-stop"
for i in 1 2; do fire "$h" "$(sf server_error)"; echo "transient #$i rc=$RC"; done
fire "$h" "$(sf server_error)"; echo "transient #3 rc=$RC"
fire "$h" "$(sf server_error)"; echo "transient #4 rc=$RC"
echo "blocker lines: $(grep -c 'claude-turn-failure' "$h/state/supervisor-health.status")"; cat "$h/state/supervisor-health.status"
fire "$h" "$STOP"; echo "good turn rc=$RC"
echo "resolved: $(grep -c 'resolved \[key=claude-turn-failure\]' "$h/state/supervisor-health.status") count file: $(ls "$h/state/.claude-turn-failure-count" 2>/dev/null || echo absent)"
fire "$h" "$(sf server_error)"; echo "after recovery transient rc=$RC"
echo "== S3 flag on, account errors stop at once"
for e in authentication_failed billing_error model_not_found; do
  h=$(new_home "s3-$e"); : > "$h/config/claude-turn-failure-stop"
  fire "$h" "$(sf $e)"; echo "$e #1 rc=$RC"; fire "$h" "$(sf $e)"; echo "$e #2 rc=$RC"
  echo "blocker lines: $(grep -c 'blocked \[key=claude-turn-failure\]' "$h/state/supervisor-health.status")"; sed 's/^/  /' "$h/state/supervisor-health.status"
done
echo "== S4 secondmate, parent binding missing when the account error fires"
h=$(new_home s4); : > "$h/config/claude-turn-failure-stop"; printf "sm-autoarm-1\n" > "$h/.fm-secondmate-home"
fire "$h" "$(sf authentication_failed)"; echo "auth error, no parent binding rc=$RC (expect 2 continuation kept)"
echo "count file: $(cat "$h/state/.claude-turn-failure-count" 2>/dev/null)"
printf '%s\n' "$PARENT" > "$h/.fm-secondmate-parent"
fire "$h" "$(sf authentication_failed)"; echo "auth error, binding restored rc=$RC (expect 0)"
echo "parent blocked lines: $(grep -c 'blocked \[key=claude-turn-failure\]' "$h/state/parent-replies.status" 2>/dev/null)"
fire "$h" "$STOP"; echo "good turn rc=$RC (expect 2)"
echo "parent resolved lines: $(grep -c 'resolved \[key=claude-turn-failure\]' "$h/state/parent-replies.status" 2>/dev/null)"
echo "== S5 adversarial: tripped stop is not republished by a later server_error"
h=$(new_home s5); : > "$h/config/claude-turn-failure-stop"; printf "sm-autoarm-1\n" > "$h/.fm-secondmate-home"; printf '%s\n' "$PARENT" > "$h/.fm-secondmate-parent"
fire "$h" "$(sf authentication_failed)"; echo "auth rc=$RC"
fire "$h" "$(sf server_error)"; echo "server_error after trip rc=$RC (expect 0)"
echo "home blocked: $(grep -c 'blocked \[key=claude-turn-failure\]' "$h/state/supervisor-health.status") parent blocked: $(grep -c 'blocked \[key=claude-turn-failure\]' "$h/state/parent-replies.status")"
echo "== S6 flag removed after trip releases the breaker"
h=$(new_home s6); : > "$h/config/claude-turn-failure-stop"
fire "$h" "$(sf authentication_failed)"; echo "auth trip rc=$RC"
rm -f "$h/config/claude-turn-failure-stop"
fire "$h" "$(sf server_error)"; echo "server_error with flag removed rc=$RC (expect 2)"
echo "== S7 earlier stop from the same session does not resolve a flag-off blocker"
echo "lab: $LAB"
rm -rf "$LAB"; echo "lab removed"
