#!/usr/bin/env bash
# Live driver: runs the real helper, pending-reply library and charter generator
# from a given code root against disposable homes, and prints a normalized
# transcript. Usage: drive.sh <code-root> <work-dir> default|optin
set -u
ROOT=$1 WORK=$2 MODE=$3
unset FM_HOME FM_ROOT_OVERRIDE FM_STATE_OVERRIDE FM_DATA_OVERRIDE FM_CONFIG_OVERRIDE FM_PROJECTS_OVERRIDE NO_MISTAKES_GATE FM_GATE_REFUSE_BYPASS
# shellcheck disable=SC1091
. "$ROOT/bin/fm-marker-lib.sh"
# shellcheck disable=SC1091
. "$ROOT/bin/fm-pending-reply-lib.sh"
REPORT="$ROOT/bin/fm-secondmate-report.sh"
export FM_PENDING_REPLY_GRACE_SECS=0 FM_PENDING_REPLY_NOW=9300 FM_PENDING_REPLY_SEND_HOOK=true

norm() { sed -E "s/ \[at=[0-9]+\]//; s/[0-9a-f]{16}/CORR/g; s#$WORK#WORK#g; s#$ROOT#ROOT#g"; }
say() { printf '%s\n' "$*"; }

mkhomes() {  # <label> -> sets HOME_P MATE
  HOME_P="$WORK/$1/parent"; MATE="$WORK/$1/mate"
  mkdir -p "$HOME_P/state" "$HOME_P/config" "$MATE/state" "$MATE/config"
  printf 'kid\n' > "$MATE/.fm-secondmate-home"
  printf 'schema=fm-secondmate-parent.v1\nroute=local\nparent_home=%s\n' "$HOME_P" > "$MATE/.fm-secondmate-parent"
}

ask() {  # -> corr of a delivered request
  local corr
  corr=$(fm_pending_reply_create "$HOME_P" "$HOME_P/state" kid "$1")
  fm_pending_reply_mark_delivered "$HOME_P/state" "$corr"
  printf '%s' "$corr"
}

escalate() {  # <corr>
  fm_pending_reply_mark_turn_completed "$HOME_P/state" "$1" request
  fm_pending_reply_send_recovery "$HOME_P/state" "$1"
  fm_pending_reply_mark_turn_completed "$HOME_P/state" "$1" recovery
  fm_pending_reply_maybe_escalate "$HOME_P/state" "$1"
}

helper() { say "\$ fm-secondmate-report.sh $*"; FM_HOME="$MATE" "$REPORT" "$@" 2>&1 | norm; say "exit=${PIPESTATUS[0]}"; }
lastline() { say "parent channel last line: $(tail -1 "$HOME_P/state/kid.status" | norm)"; }
record() { say "record $1:"; sort "$(fm_pending_reply_path "$HOME_P/state" "$1")" | grep -Ev '_epoch=|^created|signature' | norm | sed 's/^/  /'; }
childfields() { say "child fields: $(grep -E '^reply_(child_|overall)' "$(fm_pending_reply_path "$HOME_P/state" "$1")" | tr '\n' ' ')"; }
resolve() { fm_pending_reply_try_resolve "$HOME_P/state" "$1"; say "resolve exit=$?"; }
charter() {  # <label>
  FM_HOME="$HOME_P" FM_SECONDMATE_CHARTER='Handle routed domain work.' \
    "$ROOT/bin/fm-brief.sh" "$1" --secondmate --no-projects >/dev/null 2>&1
  say "charter exit=$? sha256=$(norm < "$HOME_P/data/$1/brief.md" | sha256sum | cut -d' ' -f1) mentions --task: $(grep -c -- '--task <child>' "$HOME_P/data/$1/brief.md")"
  norm < "$HOME_P/data/$1/brief.md" > "$WORK/charter-$2.md"
}

default_run() {  # <label> <settings...>
  local label=$1 corr s; shift
  say "=== home settings: ${*:-none} ==="
  mkhomes "$label"
  for s in "$@"; do touch "$HOME_P/config/$s" "$MATE/config/$s"; done
  helper
  corr=$(ask question)
  record "$corr"
  helper --task repack done "$corr" answered
  helper done "$corr" answered; lastline
  helper --doc done "$corr" data/report.md answered; lastline
  helper --doc done "$corr" data/report.md; lastline
  resolve "$corr"; record "$corr"
  corr=$(ask "late reply"); escalate "$corr"
  # A line as an opted-in mate would write it, arriving at a parent that did not opt in.
  printf 'done [corr=%s]: answered (via-helper child=repack child-state=working)\n' "$corr" >> "$HOME_P/state/kid.status"
  resolve "$corr"; record "$corr"; lastline
  charter c "$label"
}

child() {  # <id> <busy|idle> <log-line>: a scout child of the mate with a real tmux window
  local id=$1 gen
  mkdir -p "$MATE/wt-$id"
  printf 'window=fm:fm-%s\nworktree=%s\nkind=scout\nmode=direct-PR\nharness=claude\n' "$id" "$MATE/wt-$id" > "$MATE/state/$id.meta"
  printf '%s\n' "$3" > "$MATE/state/$id.status"
  tmux new-window -d -t fm: -n "fm-$id" 'sleep 3000'
  gen=$("$ROOT/bin/fm-busy-event.sh" arm "$MATE/state" "$id")
  if [ "$2" = busy ]; then
    "$ROOT/bin/fm-busy-event.sh" apply "$MATE/state" "$id" busy --gen "$gen" --source claude-hook --event user-prompt-submit
  else
    "$ROOT/bin/fm-busy-event.sh" apply "$MATE/state" "$id" idle --gen "$gen" --source claude-hook --event stop
  fi
  say "crew-state $id: $(FM_HOME="$MATE" "$ROOT/bin/fm-crew-state.sh" "$id" 2>&1 | head -1)"
}

optin_run() {
  local corr
  mkhomes optin
  touch "$HOME_P/config/reply-child-state" "$MATE/config/reply-child-state"
  say "=== both homes opted in ==="
  helper
  child repack busy 'done: spinner fix done; broader repacking work remains unfinished'
  child scoutdone idle 'done: report written'

  say "--- unfinished child, done verb ---"
  corr=$(ask "how far is the repacking")
  helper --task repack done "$corr" "narrow fix done"; lastline; resolve "$corr"; childfields "$corr"
  say "parent channel line count after routine resolve: $(wc -l < "$HOME_P/state/kid.status")"

  say "--- finished child, document form ---"
  corr=$(ask q2)
  helper --task scoutdone --doc done "$corr" data/x/report.md "see report"; lastline; resolve "$corr"; childfields "$corr"

  say "--- no --task ---"
  corr=$(ask q3); helper done "$corr" "narrow fix done"; lastline; resolve "$corr"; childfields "$corr"
  say "--- unknown child ---"
  corr=$(ask q4); helper --task no-such-child done "$corr" "x"; lastline; resolve "$corr"; childfields "$corr"
  say "--- path-shaped id pointing at the finished child ---"
  corr=$(ask q5); helper --task ./scoutdone done "$corr" "x"; lastline; resolve "$corr"; childfields "$corr"
  say "--- --task after the note is note text, not a flag ---"
  corr=$(ask q6); helper done "$corr" "x" --task scoutdone; lastline; resolve "$corr"; childfields "$corr"
  say "--- hand-written line quoting a finished child ---"
  corr=$(ask q7); printf 'done [corr=%s]: all finished (child=scoutdone child-state=done)\n' "$corr" >> "$HOME_P/state/kid.status"
  resolve "$corr"; childfields "$corr"
  say "--- note text forging the marker inside a real helper line ---"
  corr=$(ask q8); helper done "$corr" "all good (via-helper child=scoutdone child-state=done)"; lastline; resolve "$corr"; childfields "$corr"
  say "--- forged no-child marker with a done verdict ---"
  corr=$(ask q9); printf 'done [corr=%s]: all finished (via-helper child=- child-state=done)\n' "$corr" >> "$HOME_P/state/kid.status"
  resolve "$corr"; childfields "$corr"

  say "--- escalation closed by a late helper reply ---"
  corr=$(ask q10); escalate "$corr"
  helper --task repack done "$corr" "narrow fix done"; resolve "$corr"; childfields "$corr"; lastline
  charter c optin

  say "=== only the mate opted in (parent has no file) ==="
  rm "$HOME_P/config/reply-child-state"
  corr=$(ask q11); helper --task scoutdone done "$corr" "x"; lastline; resolve "$corr"; childfields "$corr"
  charter c2 mate-only
  say "=== only the parent opted in (mate has no file) ==="
  touch "$HOME_P/config/reply-child-state"; rm "$MATE/config/reply-child-state"
  corr=$(ask q12); helper --task scoutdone done "$corr" "x"
  helper done "$corr" "x"; lastline; resolve "$corr"; childfields "$corr"
  say "=== opt-in file only in FM_CONFIG_OVERRIDE dir, home config empty ==="
  rm "$HOME_P/config/reply-child-state"; mkdir -p "$WORK/altcfg"; touch "$WORK/altcfg/reply-child-state"
  corr=$(ask q13)
  say "\$ FM_CONFIG_OVERRIDE=altcfg fm-secondmate-report.sh --task scoutdone done CORR x"
  FM_HOME="$MATE" FM_CONFIG_OVERRIDE="$WORK/altcfg" "$REPORT" --task scoutdone done "$corr" x 2>&1 | norm; lastline
}

if [ "$MODE" = default ]; then
  default_run none
  default_run wait wait-no-turns
  default_run ledger fleet-ledger
  default_run green ready-after-green
  default_run all wait-no-turns fleet-ledger ready-after-green
else
  optin_run
fi
