#!/usr/bin/env bash
# Self-update a running firstmate and its secondmates to the latest origin.
#
# Mechanical half of the /updatefirstmate skill. Fast-forwards the running
# firstmate repo's default branch from origin, then fast-forwards every
# registered secondmate home.
#
# Self-update source. The optional local, gitignored, not-inherited
# $FM_HOME/config/self-update-source replaces origin as the source for this
# command ONLY. It holds one line, "<remote> <branch>", naming a remote that
# already exists in this repository and a branch on it (for example a fork
# branch carrying unmerged fixes on top of upstream). When it is present:
#   - the primary fetches exactly that branch into refs/remotes/<remote>/<branch>
#     and fast-forwards to it under the same guards as the origin path;
#   - local secondmates advance to the primary's resulting default-branch commit
#     (the same commit the startup secondmate sync follows), importing it from
#     the primary first when a standalone clone lacks it;
#   - a remote secondmate is unchanged: its host runs its own copy of this
#     command, which reads the config of that host's code root, so a remote
#     home follows the source only when that code root has the same file.
# Absent, behaviour is exactly the origin path. A present but unreadable or
# malformed file, an unknown remote, or an invalid branch name stops the whole
# update before anything moves; it never falls back to origin. Nothing else
# reads the file: worker spawns, review diffs, the cleanup landed-work test,
# lint, and default-branch detection keep using origin. The fast-forward-only
# guards still apply, so the named branch must only ever move forward.
#
# Local homes are treehouse worktrees or standalone clones; remote routes update
# their configured code root on that host and then fast-forward the persistent
# home to that root. FAST-FORWARD ONLY, exactly like
# fm-fleet-sync.sh: never force, never create a merge commit, never stash.
# A secondmate divergence whose complete local tree result is already present at
# the target is reconciled with reset --keep. After a history rebuild of main,
# any clean home, the primary included, whose commits are all in an old main the
# rebuild saved on origin moves to the rebuilt main the same way; fm-ff-lib.sh
# owns that proof. It does not apply under config/self-update-source, nor to a
# remote home on a --commit run, whose `sync` is shared with session start.
# Every other unsafe target is skipped and reported, with divergence recorded
# durably by fm-ff-lib.sh.
# A tracked-files update never touches the gitignored operational
# dirs (data/, state/, config/, projects/, .no-mistakes/), so a secondmate's
# in-flight work is never disrupted. Worktrees of this repo share one object
# store, so a single fetch refreshes them all; standalone-clone homes are
# fetched on their own. Secondmate homes are leased at a detached HEAD on the
# default branch, so a fast-forward there advances HEAD only and never touches
# any other worktree's checkout or the shared `main` branch.
#
# The fast-forward mechanics live in bin/fm-ff-lib.sh (base_mode "origin" here);
# the same library drives local and remote parent-targeted secondmate sync, so
# there is one ff implementation, not several.
#
# It does NOT re-read AGENTS.md or nudge secondmates itself - those are LLM /
# tmux actions the skill performs. The script's job is the safe git mechanics
# plus a parseable summary telling the caller what to do next:
#   - one status line per target (updated/already current/skipped)
#   - reread-firstmate: yes|no    (did the running firstmate's instructions change)
#   - restart-secondmates: fm-<id>...|none (every live secondmate this pass left
#     on the update target's tip - advanced OR already there - whose recorded
#     runtime can prove a restart)
#   - nudge-secondmates: fm-<id>...|none   (the residual: live secondmates on
#     that same tip whose runtime CANNOT prove a restart, so the older re-read
#     steer is all that is honest for them)
#
# The two sets are disjoint, and restart is UNCONDITIONAL on a successful update
# of that home. It is deliberately not gated on the git diff: replacing the agent
# is the only thing that re-resolves the launch-time wiring - turn-end hooks,
# harness flags, per-harness feature switches - which a running agent froze when
# it started and which no changed_instr list describes. An unchanged tracked
# surface therefore is NOT evidence that the running agent is already on the
# current behavior, so an ALREADY-CURRENT home restarts too.
#
# Only two things keep a live mate out of the restart set, and neither is papered
# over as a reload:
#   - its home was SKIPPED (dirty, uniquely diverged, offline, unsafe). It is not
#     on the new bytes, nothing here forces, stashes, or discards it, and it gets
#     no action at all. A divergence remains in the durable reconciliation record
#     that this or a later bootstrap/update pass surfaces.
#   - its runtime cannot prove the old agent stopped and a replacement came up
#     (bin/fm-secondmate-restart-lib.sh owns that test), so it falls to the
#     honest re-read steer and is reported as a nudge, never as a reload.
# A positively dead or missing endpoint has no agent to replace and is left to
# the ordinary startup recovery.
#
# A fast-forward that lands changes bytes under bin/ in place, which desyncs
# the trust binding of any locally armed fm-procevent-when watch whose action
# executable lives in the updated repo; left alone, the watch's next fire
# would be wrongly refused. After each home's own update (primary and every
# local secondmate), this script best-effort runs that home's own
# fm-procevent-when.sh rebind-all to republish those bindings against the new
# bytes; a failure there is swallowed rather than failing the update.
#
# NAMED-COMMIT RUN (--commit <full-commit-id>). One run that moves every home to
# that exact commit and then finishes the restarts itself, so "updated" can never
# be reported while a second mate's outcome is still open:
#   - the primary imports the commit from its origin (a read; no ref there moves)
#     and fast-forwards to it; config/self-update-source is not read;
#   - local secondmates import it from the primary and fast-forward to it;
#   - a remote secondmate runs `fm-remote-secondmate-control.sh sync <id>
#     <commit>` on its host, which imports the commit into that home from the
#     host's code root or the home's own origin and never moves the code root.
#     So a shared code root needs nothing but an ordinary `git fetch` that brings
#     the commit in, done before the run; when no source has the commit, that
#     home is skipped and the run does not read as complete;
#   - every live mate the pass left on the commit then goes, in one call, to
#     bin/fm-secondmate-restart.sh, which owns the saved-work request, the wait
#     for each mate's answer, and every rule that refuses a restart.
# The run keeps one record, state/fleet-update, rewritten at the start of each
# named-commit run and only appended after that: `target <commit> <started>`,
# `firstmate <its status line>`, `mate <id> pending` for each mate sent to the
# restart command, then `mate <id> <outcome line>` - the restart command's own
# restarted:/nudged:/unreached: line, or `skipped: <reason>` for a mate whose
# home was skipped or that has no running agent - and `finished <time>` last.
# The record only stores which outcome happened; nothing reads meaning into what
# a mate wrote. The run ends by printing that record's report, which
# `fm-update.sh --status` prints again at any later time, and both exit:
#   0  finished; every home is on the commit and every live mate restarted
#   3  finished; at least one home was skipped or one mate was not restarted
#      (nudged, unreached, or skipped), each named with its reason
#   4  incomplete; the run stopped before recording every outcome, and the
#      mates still without one are named
# A stock run (no --commit) leaves the record untouched and keeps the caller
# action lines below.
#
# Usage: fm-update.sh [--commit <full-commit-id> | --status | --help]
set -eu

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
FM_ROOT="${FM_ROOT_OVERRIDE:-$(cd "$SCRIPT_DIR/.." && pwd)}"
FM_HOME="${FM_HOME:-${FM_ROOT_OVERRIDE:-$FM_ROOT}}"
STATE="${FM_STATE_OVERRIDE:-$FM_HOME/state}"
SECONDMATES_MD="$FM_HOME/data/secondmates.md"
# shellcheck source=bin/fm-ff-lib.sh
. "$SCRIPT_DIR/fm-ff-lib.sh"
# shellcheck source=bin/fm-secondmate-restart-lib.sh
. "$SCRIPT_DIR/fm-secondmate-restart-lib.sh"

"$SCRIPT_DIR/fm-guard.sh" || true

usage() { echo "usage: fm-update.sh [--commit <full-commit-id> | --status | --help]" >&2; }

# --- named-commit run record (see header) ------------------------------------

TARGET_COMMIT=""
FLEET_UPDATE_RECORD="$STATE/fleet-update"
FLEET_NOTED=""

fleet_update_note() {  # <record line>
  [ -n "$TARGET_COMMIT" ] || return 0
  printf '%s\n' "$1" >> "$FLEET_UPDATE_RECORD" \
    || echo "error: could not record '$1' in $FLEET_UPDATE_RECORD" >&2
}

note_mate() {  # <id> <outcome>
  [ -n "$TARGET_COMMIT" ] || return 0
  FLEET_NOTED="$FLEET_NOTED $1 "
  fleet_update_note "mate $1 $2"
}

fleet_update_report() {
  [ -f "$FLEET_UPDATE_RECORD" ] || { echo "fleet-update: no named-commit run recorded in $FLEET_UPDATE_RECORD"; return 0; }
  awk '
    $1 == "target" { target = $2; started = $3; next }
    $1 == "firstmate" { primary = substr($0, 11); next }
    $1 == "mate" { if (!($2 in last)) order[++n] = $2; last[$2] = substr($0, length($2) + 7); next }
    $1 == "finished" { finished = 1 }
    END {
      printf "fleet update to %s, started %s\n", target, started
      if (primary == "") missing = " firstmate"
      else if (primary ~ /^skipped/) partial = " firstmate"
      printf "  firstmate: %s\n", (primary == "" ? "no outcome recorded" : primary)
      for (i = 1; i <= n; i++) {
        id = order[i]
        printf "  %s: %s\n", id, last[id]
        if (last[id] == "pending") missing = missing " " id
        else if (last[id] !~ /^restarted:/) partial = partial " " id
      }
      if (!finished || missing != "") {
        printf "fleet-update: INCOMPLETE - no outcome recorded for:%s\n", \
          (missing == "" ? " any second mate not listed above; the run stopped before it listed them all" : missing)
        exit 4
      }
      if (partial != "") {
        printf "fleet-update: finished, but not a clean reload for:%s\n", partial
        exit 3
      }
      printf "fleet-update: complete - every home is on %s and every live second mate restarted\n", target
    }' "$FLEET_UPDATE_RECORD"
}

# Run one fast-forward call of the shared library in THIS shell, because it sets
# the FF_* globals, and on a named-commit run record each home it reported that
# no restart claimed. The library gives a skipped home's reason only in its
# printed status line, so that line is where the reason is read.
run_and_note_homes() {  # <library call...>
  local capture line id rest
  [ -n "$TARGET_COMMIT" ] || { "$@"; return 0; }
  capture=$(mktemp "${TMPDIR:-/tmp}/fm-update.XXXXXX") || { echo "error: cannot stage the update output" >&2; exit 1; }
  "$@" > "$capture"
  cat "$capture"
  while IFS= read -r line; do
    case "$line" in
      "firstmate: "*) fleet_update_note "firstmate ${line#firstmate: }" ;;
      "secondmate "*": "*)
        rest=${line#secondmate }
        id=${rest%%: *}
        rest=${rest#*: }
        case " $FLEET_NOTED " in *" $id "*) continue ;; esac
        case "$rest" in
          skipped:*) note_mate "$id" "$rest" ;;
          *) note_mate "$id" "skipped: no running agent to restart" ;;
        esac
        ;;
    esac
  done < "$capture"
  rm -f "$capture"
}

case "${1:-}" in
  --help|-h) usage; exit 0 ;;
  --status)
    [ $# -eq 1 ] || { usage; exit 1; }
    rc=0
    fleet_update_report || rc=$?
    exit "$rc"
    ;;
  --commit)
    [ $# -eq 2 ] || { usage; exit 1; }
    case "$2" in
      *[!0-9a-f]*|'') echo "error: --commit needs a full 40-character commit id: $2" >&2; exit 1 ;;
    esac
    [ "${#2}" -eq 40 ] || { echo "error: --commit needs a full 40-character commit id: $2" >&2; exit 1; }
    TARGET_COMMIT=$2
    printf 'target %s %s\n' "$TARGET_COMMIT" "$(date -u +%Y-%m-%dT%H:%M:%SZ)" > "$FLEET_UPDATE_RECORD" \
      || { echo "error: cannot write the fleet update record $FLEET_UPDATE_RECORD; nothing was updated" >&2; exit 1; }
    ;;
  '') ;;
  *) usage; exit 1 ;;
esac

# --- self-update source ----------------------------------------------------

SELF_UPDATE_SOURCE_FILE="$FM_HOME/config/self-update-source"
SELF_UPDATE_REMOTE=""
SELF_UPDATE_BRANCH=""

self_update_source_refuse() {  # <reason>
  echo "error: $SELF_UPDATE_SOURCE_FILE: $1; fix it or remove it to update from origin" >&2
  exit 1
}

# Parse config/self-update-source into SELF_UPDATE_REMOTE and SELF_UPDATE_BRANCH.
# Absent leaves both empty (the origin path); anything present but unusable exits.
read_self_update_source() {
  local content remote branch extra lines
  [ -e "$SELF_UPDATE_SOURCE_FILE" ] || [ -L "$SELF_UPDATE_SOURCE_FILE" ] || return 0
  if [ -L "$SELF_UPDATE_SOURCE_FILE" ] || [ ! -f "$SELF_UPDATE_SOURCE_FILE" ] \
    || [ ! -r "$SELF_UPDATE_SOURCE_FILE" ]; then
    self_update_source_refuse "not a readable regular file"
  fi
  content=$(cat "$SELF_UPDATE_SOURCE_FILE") || self_update_source_refuse "cannot be read"
  lines=$(printf '%s\n' "$content" | grep -c '')
  [ "$lines" -eq 1 ] || self_update_source_refuse "expected exactly one line \"<remote> <branch>\""
  case "$content" in
    *[[:cntrl:]]*) self_update_source_refuse "contains a control character" ;;
  esac
  read -r remote branch extra <<EOF
$content
EOF
  if [ -z "$remote" ] || [ -z "$branch" ] || [ -n "$extra" ]; then
    self_update_source_refuse "expected exactly one line \"<remote> <branch>\""
  fi
  case "$remote" in
    -*|*/*) self_update_source_refuse "invalid remote name '$remote'" ;;
  esac
  git -C "$FM_ROOT" remote get-url "$remote" >/dev/null 2>&1 \
    || self_update_source_refuse "remote '$remote' does not exist in $FM_ROOT"
  case "$branch" in
    -*) self_update_source_refuse "invalid branch name '$branch'" ;;
  esac
  git check-ref-format "refs/heads/$branch" >/dev/null 2>&1 \
    || self_update_source_refuse "invalid branch name '$branch'"
  SELF_UPDATE_REMOTE=$remote
  SELF_UPDATE_BRANCH=$branch
}

[ -n "$TARGET_COMMIT" ] || read_self_update_source
# shellcheck disable=SC2034 # Read by bin/fm-ff-lib.sh.
[ -n "$SELF_UPDATE_REMOTE" ] || FF_SAVED_MAIN_REMOTE=origin

# --- main firstmate repo ---------------------------------------------------

reread_firstmate="no"
if [ -n "$TARGET_COMMIT" ]; then
  FF_IMPORT_FROM=origin
  run_and_note_homes ff_target "$FM_ROOT" "firstmate" "$TARGET_COMMIT" no no
  FF_IMPORT_FROM=""
elif [ -n "$SELF_UPDATE_REMOTE" ]; then
  echo "self-update source: $SELF_UPDATE_REMOTE $SELF_UPDATE_BRANCH (config/self-update-source)"
  primary_base="refs/remotes/$SELF_UPDATE_REMOTE/$SELF_UPDATE_BRANCH"
  if git -C "$FM_ROOT" fetch --quiet --no-tags "$SELF_UPDATE_REMOTE" \
    "+refs/heads/$SELF_UPDATE_BRANCH:$primary_base" 2>/dev/null; then
    ff_target "$FM_ROOT" "firstmate" "$primary_base" no no
  else
    FF_STATUS="skipped"
    FF_INSTR=""
    echo "firstmate: skipped: fetch of $SELF_UPDATE_REMOTE $SELF_UPDATE_BRANCH failed"
  fi
else
  ff_target "$FM_ROOT" "firstmate" origin no no
fi
if [ "$FF_STATUS" = "updated" ]; then
  if [ -n "$FF_INSTR" ]; then
    reread_firstmate="yes"
  fi
  # A fast-forward changes bin/'s bytes out from under any locally armed
  # fm-procevent-when watch's trust binding, with no tampering involved; left
  # alone, the very next fire is refused and the watch dies silently. Refresh
  # every such watch now, right after the update that broke it. FM_ROOT_OVERRIDE
  # is passed explicitly rather than relying on the script's own location: this
  # process's own FM_ROOT is the repo that was just updated, which is not
  # always where this very script file happens to live (FM_ROOT_OVERRIDE, as
  # this test suite uses to point fm-update.sh at a fixture checkout).
  FM_HOME="$FM_HOME" FM_ROOT_OVERRIDE="$FM_ROOT" "$SCRIPT_DIR/fm-procevent-when.sh" rebind-all || true
fi

# --- secondmates -----------------------------------------------------------
# Every live secondmate this pass leaves on the update target is restarted,
# whether it advanced or was already there. The header above owns why the git
# diff does not gate that, and which two conditions - a skipped home, an
# unprovable runtime - are the only ways a live mate stays out of the restart set.

# FF_NUDGE_WINDOWS and FF_SEEN_HOMES are the sweep's own accumulators and are
# reset here per its contract; the instruction-gated nudge set is the session-start
# sweep's threshold, not this command's, so only the two sets below are read.
FF_NUDGE_WINDOWS=""
FF_SEEN_HOMES=""
FF_RESTART_WINDOWS=""
FF_STEER_WINDOWS=""

secondmate_agent_may_be_alive() {  # <id>
  local id=$1 meta="$STATE/$1.meta" remote_host state=unreadable
  remote_host=$(fm_meta_get "$meta" remote_host)
  if [ -n "$remote_host" ]; then
    state=$("$SCRIPT_DIR/fm-on.sh" "$id" \
      fm-remote-secondmate-control.sh state "$id" < /dev/null 2>/dev/null) || state=unreadable
  elif fm_backend_validate_task_endpoint "$meta" "$id" >/dev/null 2>&1; then
    state=$(fm_backend_agent_state "$FM_BACKEND_VALIDATED_BACKEND" \
      "$FM_BACKEND_VALIDATED_TARGET" 2>/dev/null) || state=unreadable
  fi
  case "$state" in
    dead|missing) return 1 ;;
    *) return 0 ;;
  esac
}

selector_claimed() {  # <selector>
  case " $FF_RESTART_WINDOWS $FF_STEER_WINDOWS " in
    *" $1 "*) return 0 ;;
  esac
  return 1
}

# Route one secondmate whose home this pass left on the target commit. Restart is
# the outcome unless its runtime cannot prove one, in which case it keeps the
# re-read steer and is reported as a nudge rather than as a reload. A stopped
# endpoint has no agent to replace and is left to startup recovery.
claim_settled_secondmate() {  # <id>
  local id=$1
  selector_claimed "fm-$id" && return 0
  secondmate_agent_may_be_alive "$id" || { note_mate "$id" "skipped: no running agent to restart"; return 0; }
  if fm_secondmate_restart_capable "$STATE/$id.meta"; then
    FF_RESTART_WINDOWS="$FF_RESTART_WINDOWS fm-$id"
  else
    FF_STEER_WINDOWS="$FF_STEER_WINDOWS fm-$id"
  fi
  note_mate "$id" pending
}

claim_settled_remote_secondmate() {  # <id>
  if [ -f "$STATE/$1.meta" ] && grep -qx 'kind=secondmate' "$STATE/$1.meta"; then
    claim_settled_secondmate "$1"
  else
    note_mate "$1" "skipped: no running agent to restart"
  fi
}

# bin/fm-ff-lib.sh calls this for each local home it left AT the base with a live
# endpoint - status "updated" or "current" alike. A skipped home never gets here.
# shellcheck disable=SC2329 # Invoked by the library's sweep, which runs through run_and_note_homes.
fm_ff_after_secondmate_settled() {  # <id> <home> <window> <status> <instr>
  # Same bin/-changed-out-from-under-a-watch problem as the primary home
  # above, for a local secondmate's own worktree; "current" means bin/ did
  # not move there this pass, so there is nothing to rebind. Run the
  # secondmate's OWN copy of the script, explicitly overriding FM_ROOT to its
  # own worktree rather than letting an outer FM_ROOT_OVERRIDE (this process's
  # own, if the caller set one) leak into the child and misscope it.
  if [ "${4:-}" = "updated" ] && [ -x "$2/bin/fm-procevent-when.sh" ]; then
    FM_HOME="$2" FM_ROOT_OVERRIDE="$2" "$2/bin/fm-procevent-when.sh" rebind-all || true
  fi
  claim_settled_secondmate "$1"
}

# The local secondmate target: origin by default, or the primary's resulting
# default-branch commit under a configured self-update source (see header).
secondmate_base=origin
if [ -n "$TARGET_COMMIT" ]; then
  secondmate_base=$TARGET_COMMIT
  FF_IMPORT_FROM="$FM_ROOT"
elif [ -n "$SELF_UPDATE_REMOTE" ]; then
  if secondmate_base=$(primary_head_commit "$FM_ROOT"); then
    FF_IMPORT_FROM="$FM_ROOT"
  else
    secondmate_base=""
  fi
fi

# Live direct reports first: state/<id>.meta with kind=secondmate carries the
# authoritative home= path.
if [ -n "$secondmate_base" ]; then
  run_and_note_homes sweep_live_secondmate_metas "$STATE" "$secondmate_base" yes
else
  echo "local secondmates: skipped: primary default-branch commit cannot be resolved"
fi

# Registry backstop: a secondmate registered in data/secondmates.md but without
# a live meta (e.g. between restarts) is still its persistent on-disk home.
if [ -f "$SECONDMATES_MD" ]; then
  while IFS= read -r line || [ -n "$line" ]; do
    case "$line" in
      "- "*) ;;
      *) continue ;;
    esac
    if ! secondmate_registry_parse_line "$line"; then
      echo "secondmate registry: skipped malformed entry: $line" >&2
      continue
    fi
    id=$SECONDMATE_REGISTRY_ID
    home=$SECONDMATE_REGISTRY_HOME
    if [ "$SECONDMATE_REGISTRY_REMOTE" -eq 1 ]; then
      # A named commit syncs the home alone; `update` would first move the
      # host's code root, which may be shared with another fleet.
      remote_verb=(update "$id")
      [ -z "$TARGET_COMMIT" ] || remote_verb=(sync "$id" "$TARGET_COMMIT")
      if remote_out=$("$SCRIPT_DIR/fm-on.sh" "$id" fm-remote-secondmate-control.sh "${remote_verb[@]}" < /dev/null 2>&1); then
        remote_result=$(printf '%s\n' "$remote_out" | tail -1)
        case "$remote_result" in
          synced:*)
            remote_detail=${remote_result#synced: }
            # The host reports its advance as "<commit> instr=<paths>"; a host
            # whose Firstmate copy predates that suffix reports the commit alone.
            # The suffix is now reporting detail only: the routing below no longer
            # reads it, so an older host's silence can no longer downgrade a
            # restartable mate to a steer.
            case "$remote_detail" in
              *' instr='*)
                remote_instr=${remote_detail##* instr=}
                remote_commit=${remote_detail%% instr=*}
                ;;
              *) remote_instr=""; remote_commit=$remote_detail ;;
            esac
            if [ -n "$remote_instr" ]; then
              echo "remote secondmate $id: updated on $SECONDMATE_REGISTRY_HOST ($remote_commit, instructions changed: $remote_instr)"
            else
              echo "remote secondmate $id: updated on $SECONDMATE_REGISTRY_HOST ($remote_commit)"
            fi
            claim_settled_remote_secondmate "$id"
            ;;
          current:*)
            echo "remote secondmate $id: already current on $SECONDMATE_REGISTRY_HOST (${remote_result#current: })"
            # Already on the target commit is a SUCCESSFUL update of that home,
            # so it earns the same restart as one that had to advance.
            claim_settled_remote_secondmate "$id"
            ;;
          *)
            echo "remote secondmate $id: skipped on $SECONDMATE_REGISTRY_HOST: malformed update result" >&2
            note_mate "$id" "skipped: malformed update result from $SECONDMATE_REGISTRY_HOST"
            ;;
        esac
      else
        echo "remote secondmate $id: skipped on $SECONDMATE_REGISTRY_HOST: ${remote_out%%$'\n'*}" >&2
        note_mate "$id" "skipped on $SECONDMATE_REGISTRY_HOST: ${remote_out%%$'\n'*}"
      fi
    elif [ -n "$secondmate_base" ]; then
      run_and_note_homes process_secondmate "$id" "$home" "" "$secondmate_base" yes
    fi
  done < "$SECONDMATES_MD"
fi

# --- caller action summary -------------------------------------------------

# claim_settled_secondmate puts each live settled mate in exactly one set, so the
# two lines below are disjoint by construction: no mate is ever restarted and
# then also steered about the instructions it just relaunched on.

echo "reread-firstmate: $reread_firstmate"
if [ -z "$TARGET_COMMIT" ]; then
  echo "restart-secondmates:${FF_RESTART_WINDOWS:- none}"
  echo "nudge-secondmates:${FF_STEER_WINDOWS:- none}"
  exit 0
fi

# --- named-commit run: finish every restart before reporting -----------------
# Both sets go to the restart command: it re-checks capability on its own argv,
# so a mate in the nudge set gets the re-read message there with the reason no
# restart was possible. Each outcome line it prints is recorded as it arrives,
# so an interrupted run leaves the mates still waiting recorded as pending.
record_restart_outcomes() {
  local line id
  while IFS= read -r line; do
    printf '%s\n' "$line"
    case "$line" in
      'restarted: '*|'nudged: '*|'unreached: '*)
        id=${line#*: }
        id=${id%%[ :]*}
        fleet_update_note "mate $id $line"
        ;;
    esac
  done
}
if [ -n "$FF_RESTART_WINDOWS$FF_STEER_WINDOWS" ]; then
  # The restart runs the scripts beside this one, never the checkout this run
  # moved, so an outer FM_ROOT_OVERRIDE must not leak into it.
  # shellcheck disable=SC2086 # one fm-<id> selector per word
  FM_HOME="$FM_HOME" FM_STATE_OVERRIDE="$STATE" FM_ROOT_OVERRIDE='' \
    "$SCRIPT_DIR/fm-secondmate-restart.sh" $FF_RESTART_WINDOWS $FF_STEER_WINDOWS 2>&1 \
    | record_restart_outcomes
fi
fleet_update_note "finished $(date -u +%Y-%m-%dT%H:%M:%SZ)"
rc=0
fleet_update_report || rc=$?
exit "$rc"
