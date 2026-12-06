#!/usr/bin/env bash
# Usage: make-variant.sh <git-rev> <slow|shortidle> <out-file-in-tests/>
# Writes a copy of tests/fm-remote-job.test.sh from <git-rev> that stops after
# the idle-rate case and injects one condition into the disposable fixture:
#   slow      - every shimmed tool except sleep takes +0.25 s until 2.5 s after
#               the worker is ready, which stretches the worker's first sweep.
#   shortidle - the fixture's copy of the worker idles 0.05 s instead of 1 s
#               (the busy-poll regression the case exists to catch).
set -eu
rev=$1 mode=$2 out=$3
git show "$rev:tests/fm-remote-job.test.sh" | awk -v mode="$mode" '
  { print }
  mode == "slow" && /^  chmod \+x "\$QUIET_SHIM\/\$QUIET_TOOL"$/ {
    print "  [ \"$QUIET_TOOL\" = sleep ] || sed -i \"2i [ ! -e $TMP_ROOT/quiet-slow ] || /bin/sleep 0.25\" \"$QUIET_SHIM/$QUIET_TOOL\""
    print "  : > \"$TMP_ROOT/quiet-slow\""
  }
  mode == "shortidle" && /^QUIET_TOUCHED=/ {
    print "sed -i \"s/^WORKER_IDLE_WAIT_SECONDS=1$/WORKER_IDLE_WAIT_SECONDS=0.05/\" \"$REMOTE_ROOT/bin/fm-remote-job-worker.sh\""
    print "grep -qx WORKER_IDLE_WAIT_SECONDS=0.05 \"$REMOTE_ROOT/bin/fm-remote-job-worker.sh\" || fail \"variant: mutation did not apply\""
  }
  mode == "slow" && /^quiet_wait_ready "\$QUIET_STATE" idle-rate$/ {
    print "( /bin/sleep 2.5; /bin/rm -f \"$TMP_ROOT/quiet-slow\" ) &"
  }
  /^pass "an idle worker sleeps out a second between passes instead of busy-polling"$/ {
    print "exit 0"
  }
' > "$out"
chmod +x "$out"
