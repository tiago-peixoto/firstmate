#!/usr/bin/env bash
# fm-secondmate-report.sh - optional helper to append a correlated parent report.
#
# A secondmate answering a marked from-firstmate request must report on the
# parent status channel with the request's corr=<id> token. This helper makes
# that easy, but correctness must not depend on using it: a plain echo of a
# status line that includes the same corr token is equally valid
# (bin/fm-pending-reply-lib.sh).
#
# The write destination is mechanical: this helper never takes a status path.
# It resolves the parent channel through fm_parent_channel_destination
# (bin/fm-parent-channel-lib.sh): a local mate writes the parent home's
# state/<id>.status, and a remote mate writes this home's
# state/parent-replies.status. Call it from the secondmate home with FM_HOME
# set to that home.
#
# The verb says the request was answered, not that the work behind it is
# finished. With config/reply-child-state present in this home, --task <child>
# names the child task the request concerns: the helper
# reads that child's current state through bin/fm-crew-state.sh in this home and
# appends it to the line as "child=<id> child-state=<verdict>", which the parent
# records beside the request outcome (bin/fm-pending-reply-lib.sh). A child
# that cannot be read has the verdict unknown. Without --task naming a plain
# task id, the line carries no marker and the parent records unknown.
# Without config/reply-child-state, the helper emits its original line with no child marker
# and accepts only the original arguments. The parent opts in separately to
# recording the result (docs/configuration.md).
#
# A needs-decision report for a corr that already has an open keyed
# needs-decision on the channel, such as a captain hold held with that corr,
# writes nothing and names that decision's key, so one request stays one parent
# decision. A keyless report already folds onto its own retries.
#
# Usage:
#   fm-secondmate-report.sh [--task <child>] <verb> <corr_id> <note...>
#   fm-secondmate-report.sh [--task <child>] --doc <verb> <corr_id> <doc-path> <note...>
#
# Examples:
#   fm-secondmate-report.sh done abcdef0123456789 "audit clean"
#   fm-secondmate-report.sh --task repack-panels done abcdef0123456789 "spinner fix verified"
#   fm-secondmate-report.sh --doc done abcdef0123456789 data/x/report.md "see report"
set -eu

CALLER_FM_HOME=${FM_HOME:-}
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=bin/fm-pending-reply-lib.sh
. "$SCRIPT_DIR/fm-pending-reply-lib.sh"
# shellcheck source=bin/fm-parent-channel-lib.sh
. "$SCRIPT_DIR/fm-parent-channel-lib.sh"

CHILD_RESULTS=0
TASK_USAGE=
if fm_pending_reply_child_result_enabled "$CALLER_FM_HOME"; then
  CHILD_RESULTS=1
  TASK_USAGE='[--task <child>] '
fi

usage() {
  cat <<EOF >&2
Usage:
  fm-secondmate-report.sh ${TASK_USAGE}<verb> <corr_id> <note...>
  fm-secondmate-report.sh ${TASK_USAGE}--doc <verb> <corr_id> <doc-path> <note...>
EOF
  exit 2
}

DOC_MODE=0
CHILD=
if [ "$CHILD_RESULTS" = 1 ]; then
  while [ $# -gt 0 ]; do
    case "$1" in
      --doc) DOC_MODE=1; shift ;;
      --task)
        [ $# -ge 2 ] && [ -n "$2" ] || usage
        CHILD=$2
        shift 2
        ;;
      *) break ;;
    esac
  done
elif [ "${1:-}" = "--doc" ]; then
  DOC_MODE=1
  shift
fi

[ $# -ge 2 ] || usage
VERB=$1
CORR=$2
shift 2
if [ "$DOC_MODE" = 1 ]; then
  [ $# -ge 1 ] && [ -n "$1" ] || usage
else
  [ $# -ge 1 ] && [ -n "$*" ] || usage
fi

case "$CORR" in
  corr=*) CORR=${CORR#corr=} ;;
esac
case "$CORR" in
  [a-fA-F0-9][a-fA-F0-9][a-fA-F0-9][a-fA-F0-9][a-fA-F0-9][a-fA-F0-9][a-fA-F0-9][a-fA-F0-9][a-fA-F0-9][a-fA-F0-9][a-fA-F0-9][a-fA-F0-9][a-fA-F0-9][a-fA-F0-9][a-fA-F0-9][a-fA-F0-9]) ;;
  *)
    echo "error: corr_id must be 16 hex characters (got '$CORR')" >&2
    exit 1
    ;;
esac

HOME_DIR=$CALLER_FM_HOME
case "$HOME_DIR" in
  '')
    echo "error: FM_HOME is required so the helper can resolve the parent channel" >&2
    exit 1
    ;;
esac
STATE_DIR="${FM_STATE_OVERRIDE:-$HOME_DIR/state}"

DESTINATION=
DEST_RC=0
DESTINATION=$(fm_parent_channel_destination "$HOME_DIR" "$STATE_DIR") || DEST_RC=$?
if [ "$DEST_RC" -ne 0 ] || [ -z "$DESTINATION" ]; then
  echo "error: cannot resolve the parent channel from this home (not a seeded secondmate?)" >&2
  exit 1
fi
mkdir -p "$(dirname "$DESTINATION")" 2>/dev/null || true
if [ ! -d "$(dirname "$DESTINATION")" ]; then
  echo "error: cannot create parent directory for status file '$DESTINATION'" >&2
  exit 1
fi

# A captain hold registered for this request (bin/fm-captain-hold.sh hold --corr)
# already is its correlated needs-decision; a second line would open a second
# parent decision that the hold's answer never closes.
if [ "$VERB" = needs-decision ]; then
  OPEN_KEY=$(fm_parent_channel_open_corr_key "$DESTINATION" "$CORR")
  if [ -n "$OPEN_KEY" ] && [ "$OPEN_KEY" != default ]; then
    echo "corr=$CORR is already the open parent decision [key=$OPEN_KEY]; not reported again"
    exit 0
  fi
fi

# The child's state is read last, immediately before the line is written.
CHILD_MARKER=
if fm_pending_reply_child_id_valid "$CHILD"; then
  CHILD_STATE=unknown
  CHILD_RAW=$(FM_HOME="$HOME_DIR" "$SCRIPT_DIR/fm-crew-state.sh" "$CHILD" 2>/dev/null | head -1) || true
  case "$CHILD_RAW" in
    'state: '*) CHILD_STATE=${CHILD_RAW#state: }; CHILD_STATE=${CHILD_STATE%% *} ;;
  esac
  CHILD_MARKER=" $(fm_pending_reply_child_marker "$CHILD" "$CHILD_STATE")"
fi

if [ "$DOC_MODE" = 1 ]; then
  DOC_PATH=$1
  shift
  NOTE=$*
  if [ -n "$NOTE" ]; then
    BODY="$NOTE ($DOC_PATH via-helper$CHILD_MARKER)"
  else
    BODY="$DOC_PATH (via-helper$CHILD_MARKER)"
  fi
else
  BODY="$* (via-helper$CHILD_MARKER)"
fi
"$SCRIPT_DIR/fm-status-write.sh" "$DESTINATION" "$VERB" --corr "$CORR" -- "$BODY"
dest_state=${DESTINATION%/*}
dest_cfg="${dest_state%/*}/config"
# shellcheck source=bin/fm-watch-doorbell.sh
. "$SCRIPT_DIR/fm-watch-doorbell.sh"
fm_watcher_ring_doorbell "$dest_state" "$dest_cfg" >/dev/null 2>&1 || true
