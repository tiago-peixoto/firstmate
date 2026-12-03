#!/usr/bin/env bash
# Drives the real bin/fm-park.sh gate (target and base commit) against a
# disposable home whose gh is a stub serving a synthetic GraphQL answer, and
# the merge guard's check reading (github_checks_not_green) on the same rollup.
set -u
WT=$1; BASE=$2
T=$(mktemp -d "${TMPDIR:-/tmp}/park-ev.XXXXXX"); trap 'rm -rf "$T"' EXIT
mkdir -p "$T/base"; git -C "$WT" archive "$BASE" bin | tar -x -C "$T/base"
# Reuse the repo test harness's world builder (everything before the first test).
sed -n '1,/^test_github_gate_clean_and_each_unclean_condition()/p' "$WT/tests/fm-park.test.sh" | sed '$d' \
  | sed "s#\$(dirname \"\${BASH_SOURCE\[0\]}\")#$WT/tests#" > "$T/harness.sh"
. "$T/harness.sh"
w=$(make_world ev https://github.com/example/repo/pull/7)
gate() { PARK=$1/bin/fm-park.sh; out=$(run_park "$w" gate lane 2>&1); rc=$?; printf '%s (exit %s)' "$(echo "$out" | sed "s/head=[0-9a-f]*/head=<sha>/" | tr '\n' ';')" "$rc"; }
F='{__typename:"CheckRun",name:"Full suite",status:"COMPLETED",conclusion:"FAILURE",startedAt:"2026-01-01T00:00:00Z",completedAt:"2026-01-01T00:01:00Z"}'
L='{__typename:"CheckRun",name:"Lint",status:"COMPLETED",conclusion:"SUCCESS",startedAt:"2026-01-01T00:00:00Z",completedAt:"2026-01-01T00:01:00Z"}'
later() { echo "{__typename:\"CheckRun\",name:\"Full suite\",$1}"; }
run() {  # <label> <jq-array> [rollup-state]
  local ctx; ctx=$(jq -nc "$2")
  gh_fixture "$w/gh.1.json" mss=CLEAN "rollup=\"${3:-FAILURE}\"" "contexts=$ctx"
  echo "### $1"
  echo "rollup.state=${3:-FAILURE} mergeStateStatus=CLEAN contexts:"; echo "$ctx" | jq -c '.[]' | sed 's/^/    /'
  echo "  gate @target : $(gate "$WT")"
  echo "  gate @base   : $(gate "$T/base")"
  red=$(bash -c '. "$1/bin/fm-pr-lib.sh"; github_checks_not_green "$2"' _ "$WT" "{\"statusCheckRollup\":$ctx}"); rc=$?
  echo "  merge guard github_checks_not_green @target: exit $rc, not green: [$(echo "$red" | paste -sd, -)]"
  echo
}
run "1. failed run then LATER SUCCESS on same head" "[$F,$(later 'status:"COMPLETED",conclusion:"SUCCESS",startedAt:"2026-01-01T00:02:00Z",completedAt:"2026-01-01T00:03:00Z"'),$L]"
run "2a. later run FAILS" "[$F,$(later 'status:"COMPLETED",conclusion:"FAILURE",startedAt:"2026-01-01T00:02:00Z",completedAt:"2026-01-01T00:03:00Z"'),$L]"
run "2b. later run IN_PROGRESS" "[$F,$(later 'status:"IN_PROGRESS",conclusion:null,startedAt:"2026-01-01T00:02:00Z",completedAt:null'),$L]"
run "2c. later run QUEUED" "[$F,$(later 'status:"QUEUED",conclusion:null,startedAt:null,completedAt:null'),$L]"
run "2d. green run UNDATED" "[$F,$(later 'status:"COMPLETED",conclusion:"SUCCESS",startedAt:null,completedAt:"2026-01-01T00:03:00Z"'),$L]"
run "2e. green run TIED with failed run start" "[$F,$(later 'status:"COMPLETED",conclusion:"SUCCESS",startedAt:"2026-01-01T00:00:00Z",completedAt:"2026-01-01T00:03:00Z"'),$L]"
run "2f. adversarial: green run started BEFORE the failed run (latest is red)" "[$(later 'status:"COMPLETED",conclusion:"SUCCESS",startedAt:"2025-12-31T23:00:00Z",completedAt:"2025-12-31T23:01:00Z"'),$F,$L]"
run "2g. adversarial: a DIFFERENT check (Lint) is red beside a superseded Full suite" "[$F,$(later 'status:"COMPLETED",conclusion:"SUCCESS",startedAt:"2026-01-01T00:02:00Z",completedAt:"2026-01-01T00:03:00Z"'),$(echo "$L" | sed 's/SUCCESS/FAILURE/')]"
run "control: single green check, rollup SUCCESS" "[$L]" SUCCESS
