# source me. Disposable firstmate homes + real claude CLI on a private tmux socket.
W={run-worktree}
E=~/.no-mistakes/evidence/01MAY9QT9H3DSQQF3F6W5JF49D
CLEAN="env -u NO_MISTAKES_GATE -u FM_GATE_REFUSE_BYPASS -u FM_ROOT_OVERRIDE -u FM_STATE_OVERRIDE -u FM_DATA_OVERRIDE -u FM_CONFIG_OVERRIDE -u FM_PROJECTS_OVERRIDE"
newlab() { # name -> sets LAB,H,A
  LAB=$(mktemp -d /tmp/fm-lab.XXXXXX); "$W/bin/fm-lab-home.sh" create "$LAB" >/dev/null
  git -C "$W" archive HEAD | tar x -C "$LAB"
  (cd "$LAB" && git init -qb main && git add -A && git -c user.name=lab -c user.email=lab@example.invalid commit -qm lab)
  H=$(mktemp -d /tmp/fm-labhome.XXXXXX); A=$(mktemp -d /tmp/fm-labapi.XXXXXX); echo ok > "$A/mode"; : > "$A/requests.log"
  setsid python3 -I "$E/emulator.py" "$A" </dev/null >/dev/null 2>&1 & echo $! > "$A/pid"; while [ ! -s "$A/port" ]; do sleep .1; done
  jq -n --arg p "$LAB" '{hasCompletedOnboarding:true,theme:"dark",projects:{($p):{hasTrustDialogAccepted:true,hasCompletedProjectOnboarding:true}}}' > "$H/.claude.json"
  T=$("$W/bin/fm-lab-home.sh" tmux-dir "$LAB"); printf 'LAB=%s\nH=%s\nA=%s\nT=%s\n' "$LAB" "$H" "$A" "$T" > "/tmp/fm-labenv.$1"
}
use() { . "/tmp/fm-labenv.$1"; SOCK="$T/tmux-$(id -u)/fm-lab"; }
start() { mkdir -p "$(dirname "$SOCK")"; chmod 700 "$(dirname "$SOCK")"
  env -i HOME="$H" PATH="~/.local/bin:/usr/local/bin:/usr/bin:/bin" TERM=xterm-256color LANG=C.UTF-8 TMUX_TMPDIR="$T" tmux -S "$SOCK" new-session -d -s primary -x 150 -y 45 -c "$LAB" \
   -e FM_HOME="$LAB" -e ANTHROPIC_BASE_URL="http://127.0.0.1:$(cat $A/port)" -e ANTHROPIC_AUTH_TOKEN=synthetic-not-a-credential -e CLAUDE_CODE_MAX_RETRIES=0 -e CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC=1 -e DISABLE_AUTOUPDATER=1 \
   -e FM_CLAUDE_STOPFAILURE_REWAKE_COOLDOWN=${COOL:-6} "~/.local/bin/claude"; }
say() { tmux -S "$SOCK" send-keys -t primary -l "$1"; sleep .5; tmux -S "$SOCK" send-keys -t primary Enter; }
pane() { tmux -S "$SOCK" capture-pane -p -t primary "$@"; }
turns() { grep -c ' turn ' "$A/requests.log"; }
st() { echo "turn requests: $(turns) | count file: $(cat $LAB/state/.claude-turn-failure-count 2>/dev/null || echo absent) | epoch: $(tr '\n' ' ' < $LAB/state/.claude-autoarm-epoch 2>/dev/null)"; echo "supervisor-health.status:"; cat $LAB/state/supervisor-health.status 2>/dev/null || echo '(absent)'; }
down() { [ -S "$SOCK" ] && tmux -S "$SOCK" kill-server; kill "$(cat $A/pid)" 2>/dev/null; sleep 1
  for p in $(pgrep -f "$LAB/"); do kill "$p" 2>/dev/null; done; sleep 1; "$W/bin/fm-lab-home.sh" teardown "$LAB"; rm -rf "$LAB" "$H" "$A" "/tmp/fm-labenv.$1"; }
waitfor() { local i=0; while ! eval "$2"; do sleep .5; i=$((i+1)); [ $i -lt $(($1*2)) ] || { echo "TIMEOUT waiting: $2"; return 1; }; done; }
ready() { waitfor 40 '[ -s $LAB/state/.session-start-complete ]' && sleep 1; }
work() { printf 'kind=ship\nproject=lab\n' > "$LAB/state/labtask.meta"; printf 'blocked [key=lab-%s]: synthetic lab event %s\n' "$1" "$1" >> "$LAB/state/labtask.status"; }
mode() { echo "$1" > "$A/mode"; }
emu() { kill -0 "$(cat $A/pid)" 2>/dev/null || { setsid python3 -I "$E/emulator.py" "$A" "$(cat $A/port)" </dev/null >/dev/null 2>&1 & echo $! > "$A/pid"; sleep .5; }; }
log() { echo "requests (time, kind, injected API result):"; grep ' turn ' "$A/requests.log" | cut -d' ' -f1-3 ; }
