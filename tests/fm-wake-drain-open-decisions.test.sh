#!/usr/bin/env bash
# tests/fm-wake-drain-open-decisions.test.sh - behavior tests for the OPEN
# DECISIONS section bin/fm-wake-drain.sh prints on every drain (including the
# empty-queue fast path). The section is pure wiring around
# fm-classify-lib.sh's status_open_decisions fold (the ONE authoritative
# open/resolved statement); these tests exercise the real drain script over
# crafted status logs and assert on its printed output, not on the fold's own
# source text.
set -u

# shellcheck source=tests/wake-helpers.sh
. "$(dirname "${BASH_SOURCE[0]}")/wake-helpers.sh"

DRAIN="$ROOT/bin/fm-wake-drain.sh"

TMP_ROOT=$(fm_test_tmproot fm-wake-drain-open-decisions-tests)

test_buried_decision_still_surfaces() {
  local dir state out
  dir=$(make_case buried)
  state="$dir/state"
  out="$dir/drain.out"
  # The needs-decision line sits under later routine and unrelated-key lines,
  # exactly the burial scenario the fix targets: last-line-only reads would
  # show "resolved [key=other]" and hide the still-open api-shape decision.
  printf 'needs-decision [key=api-shape]: pick REST or RPC\n' > "$state/task1.status"
  printf 'working: continuing other work\n' >> "$state/task1.status"
  printf 'resolved [key=other]: unrelated decision closed\n' >> "$state/task1.status"

  FM_STATE_OVERRIDE="$state" "$DRAIN" > "$out" || fail "drain failed on a buried decision"

  grep -F 'OPEN DECISIONS' "$out" >/dev/null || fail "buried decision produced no OPEN DECISIONS section"
  grep -F 'task1' "$out" | grep -F '[key=api-shape]' | grep -F 'pick REST or RPC' >/dev/null \
    || fail "buried needs-decision was not surfaced with its task, key, and note"
  grep -F "close one by answering it: bin/fm-send.sh <task> --resolve-key <key>" "$out" >/dev/null \
    || fail "open section is missing the answerer-closes hint"
  pass "a needs-decision buried under later routine/other-key lines still reports as open"
}

test_explicit_resolution_closes_it() {
  local dir state out
  dir=$(make_case resolved)
  state="$dir/state"
  out="$dir/drain.out"
  printf 'needs-decision [key=api-shape]: pick REST or RPC\n' > "$state/task2.status"
  printf 'resolved [key=api-shape]: went with REST\n' >> "$state/task2.status"
  printf 'done: shipped\n' >> "$state/task2.status"

  FM_STATE_OVERRIDE="$state" "$DRAIN" > "$out" || fail "drain failed after an explicit resolution"

  if grep -F 'OPEN DECISIONS' "$out" >/dev/null; then
    fail "an explicitly resolved decision still printed as open: $(cat "$out")"
  fi
  pass "an explicit resolved [key=X] closes the keyed decision"
}

test_reserved_key_namespace_is_owned_by_its_library() {
  local dir state out
  dir=$(make_case reserved-key)
  state="$dir/state"
  out="$dir/drain.out"
  # `pending-reply-<id>` names a decision bin/fm-pending-reply-lib.sh raises and
  # is the only writer that closes it. Every writer reaches this same stream - a
  # local mate appends into it directly, and a remote mate's lines are mirrored
  # into it verbatim - so another writer must not be able to take that key over
  # or clear it just by naming it.
  printf 'blocked [key=pending-reply-abcdef0123456789]: pending-reply-missed: task=ios pending-reply-id=abcdef0123456789 request=ship it\n' > "$state/task9.status"
  printf 'blocked [key=pending-reply-abcdef0123456789]: shipping is blocked on infra\n' >> "$state/task9.status"
  printf 'resolved [key=pending-reply-abcdef0123456789]: all good now\n' >> "$state/task9.status"

  FM_STATE_OVERRIDE="$state" "$DRAIN" > "$out" || fail "drain failed on reserved-key lines"

  grep -F 'pending-reply-id=abcdef0123456789' "$out" >/dev/null \
    || fail "a foreign resolution cleared a reserved decision it does not own: $(cat "$out")"
  if grep -F 'shipping is blocked on infra' "$out" >/dev/null; then
    fail "a foreign line took over a reserved decision key: $(cat "$out")"
  fi

  # The owner's own resolution, which speaks that namespace's vocabulary, closes it.
  printf 'resolved [key=pending-reply-abcdef0123456789]: pending-reply-resolved: task=ios pending-reply-id=abcdef0123456789 via=status\n' >> "$state/task9.status"
  FM_STATE_OVERRIDE="$state" "$DRAIN" > "$out" || fail "drain failed after the owner closed its decision"
  if grep -F 'OPEN DECISIONS' "$out" >/dev/null; then
    fail "the owner's own resolution did not close its reserved decision: $(cat "$out")"
  fi
  pass "a reserved decision key can only be opened or closed by its owning library"
}

test_later_unrelated_terminal_line_does_not_close_it() {
  local dir state out
  dir=$(make_case unrelated-terminal)
  state="$dir/state"
  out="$dir/drain.out"
  # A later done: with no matching [key=...] token opens/closes only the
  # "default" key; it must never clear the still-open api-shape decision.
  printf 'needs-decision [key=api-shape]: pick REST or RPC\n' > "$state/task3.status"
  printf 'done: unrelated later milestone\n' >> "$state/task3.status"

  FM_STATE_OVERRIDE="$state" "$DRAIN" > "$out" || fail "drain failed after an unrelated terminal line"

  grep -F 'task3' "$out" | grep -F '[key=api-shape]' | grep -F 'pick REST or RPC' >/dev/null \
    || fail "a later unrelated terminal line incorrectly cleared the open decision"
  pass "a later unrelated terminal line never clears an open decision"
}

test_no_open_decisions_prints_nothing() {
  local dir state out
  dir=$(make_case none-open)
  state="$dir/state"
  out="$dir/drain.out"
  printf 'working: on it\n' > "$state/task4.status"
  printf 'resolved: shipped clean\n' > "$state/task5.status"

  FM_STATE_OVERRIDE="$state" "$DRAIN" > "$out" || fail "drain failed with no open decisions"

  if grep -F 'OPEN DECISIONS' "$out" >/dev/null; then
    fail "the empty case printed an OPEN DECISIONS section: $(cat "$out")"
  fi
  [ ! -s "$out" ] || fail "the empty case with no queued wakes was not silent: $(cat "$out")"
  pass "no open decisions across the fleet prints nothing"
}

test_open_decision_surfaces_even_with_an_unrelated_queued_wake() {
  local dir state out
  dir=$(make_case fleet-wide)
  state="$dir/state"
  out="$dir/drain.out"
  # task6 has a buried, still-open decision but generates NO new queue record
  # this turn; task7 is what actually wakes the drain. The fleet-wide scan
  # must still catch task6's decision alongside task7's own raw row.
  printf 'needs-decision [key=migration]: pick the rollout plan\n' > "$state/task6.status"
  printf 'working: continuing\n' >> "$state/task6.status"
  printf 'blocked: waiting on credentials\n' > "$state/task7.status"
  append_wake "$state" signal task7.status "blocked: waiting on credentials" \
    || fail "queueing the unrelated wake failed"

  FM_STATE_OVERRIDE="$state" "$DRAIN" > "$out" || fail "drain failed with a mixed fleet"

  grep "$(printf '\tsignal\ttask7.status\t')" "$out" >/dev/null || fail "task7's own raw row is missing"
  grep -F 'task6' "$out" | grep -F '[key=migration]' >/dev/null \
    || fail "task6's buried decision was not surfaced even though only task7 queued a wake"
  pass "the open-decision section is fleet-wide, not scoped to this drain's own queued records"
}

test_buried_decision_surfaces_on_the_empty_queue_fast_path() {
  local dir state out
  dir=$(make_case empty-queue-fast-path)
  state="$dir/state"
  out="$dir/drain.out"
  # No wake is queued at all (the empty-queue exit), but the decision is still
  # open on disk - session-start relies on exactly this path.
  printf 'needs-decision [key=api-shape]: pick REST or RPC\n' > "$state/task8.status"
  printf 'working: continuing\n' >> "$state/task8.status"

  FM_STATE_OVERRIDE="$state" "$DRAIN" > "$out" || fail "empty-queue drain failed"

  grep -F 'task8' "$out" | grep -F '[key=api-shape]' >/dev/null \
    || fail "the empty-queue fast path did not surface a still-open decision"
  pass "a buried open decision surfaces even when the wake queue itself is empty"
}

test_status_symlink_is_not_followed() {
  local dir state out
  dir=$(make_case status-symlink)
  state="$dir/state"
  out="$dir/drain.out"
  mkdir -p "$dir/outside"
  printf 'needs-decision [key=local]: keep this visible\n' > "$state/local.status"
  printf 'needs-decision [key=foreign]: do not expose this\n' > "$dir/outside/foreign.status"
  ln -s ../outside/foreign.status "$state/linked.status"

  FM_STATE_OVERRIDE="$state" "$DRAIN" > "$out" || fail "drain failed with a symlinked status file"

  grep -F 'local [key=local] needs-decision: keep this visible' "$out" >/dev/null \
    || fail "the valid local decision did not surface alongside a rejected status symlink"
  if grep -F 'do not expose this' "$out" >/dev/null; then
    fail "the fleet scan followed a status symlink outside the state directory"
  fi
  pass "the fleet-wide decision scan does not follow status symlinks"
}

# The per-item cut now comes from bin/fm-line-cap-lib.sh, shared with the
# session-start digest's status tails so one truncation marker means the same
# thing wherever an agent meets it. This pins the drain's own end of that
# contract: the lede survives, the marker appears, and the item still fits the
# section's per-item budget including the newline it is charged for.
test_over_long_decision_note_is_capped_with_a_marker() {
  local dir state out line longest
  dir=$(make_case long-note)
  state="$dir/state"
  out="$dir/drain.out"
  {
    printf 'needs-decision [key=api-shape]: pick REST or RPC'
    awk 'BEGIN { while (i++ < 200) printf " and-then-some" }'
    printf '\n'
  } > "$state/task-long.status"

  FM_STATE_OVERRIDE="$state" "$DRAIN" > "$out" || fail "drain failed on an over-long decision note"

  line=$(grep -F 'task-long' "$out")
  case "$line" in
    'task-long [key=api-shape] needs-decision: pick REST or RPC'*' [truncated]') : ;;
    *) fail "an over-long decision note was not capped with its lede intact: $line" ;;
  esac
  longest=${#line}
  [ "$longest" -le 219 ] || fail "a capped decision item ran $longest characters past its per-item budget"
  grep -F 'content truncated. Read and reconcile the full set: bin/fm-wake-drain.sh --open-decisions' "$out" >/dev/null \
    || fail "content truncation omitted the full reader"

  printf 'needs-decision [key=short]: brief enough to keep whole\n' > "$state/task-short.status"
  FM_STATE_OVERRIDE="$state" "$DRAIN" > "$out" || fail "drain failed on a short decision note"
  grep -F 'task-short [key=short] needs-decision: brief enough to keep whole' "$out" >/dev/null \
    || fail "a decision note already under the cap was altered"
  if grep -F 'brief enough to keep whole [truncated]' "$out" >/dev/null; then
    fail "a decision note already under the cap was marked truncated"
  fi

  pass "an over-long open decision is cut to its per-item budget with the shared truncation marker"
}

test_full_reader_preserves_all_decisions_without_consuming_wakes() {
  local dir state i note expected out
  dir=$(make_case full-reader)
  state="$dir/state"
  expected="$dir/expected"
  out="$dir/full.out"
  printf 'kind=secondmate\n' > "$state/many.meta"
  for i in $(seq 1 96); do
    note="Question $i? $(printf 'Context %.0s' {1..40})END-$i"
    printf 'needs-decision [key=call-%s]: %s\n' "$i" "$note" >> "$state/many.status"
    printf 'many [key=call-%s] needs-decision: %s\n' "$i" "$note" >> "$expected"
  done
  printf 'note: Context that still needs presentation.\n' >> "$state/many.status"
  append_wake "$state" check fixture 'Handle this separately.' || fail "could not queue fixture"
  cp "$state/.wake-queue" "$dir/queue-before"
  FM_STATE_OVERRIDE="$state" "$DRAIN" --open-decisions > "$out" || fail "full reader failed"
  [ "$(wc -l < "$out" | tr -d ' ')" = 96 ] || fail "full reader did not return all 96 decisions"
  LC_ALL=C sort "$expected" > "$dir/expected-sorted"
  LC_ALL=C sort "$out" > "$dir/actual-sorted"
  cmp -s "$dir/expected-sorted" "$dir/actual-sorted" || fail "full reader lost keys or note content"
  cmp -s "$dir/queue-before" "$state/.wake-queue" || fail "full reader consumed queued wakes"
  [ ! -e "$state/.main-eligible-rows" ] || fail "full reader claimed queued wakes"
  FM_STATE_OVERRIDE="$state" "$DRAIN" > "$dir/drain.out" 2> "$dir/drain.err" || fail "drain failed"
  grep -F 'many note: Context that still needs presentation.' "$dir/drain.out" >/dev/null \
    || fail "full reader consumed an unread status presentation"
  grep -E '^OPEN DECISIONS: .*omitted.*bin/fm-wake-drain.sh --open-decisions' "$dir/drain.out" >/dev/null \
    || fail "omission notice did not name the full reader"
  grep -E '^WAKE_ACK_REQUIRED: .*open-decisions=96.*--ack-through 1 ' "$dir/drain.err" >/dev/null \
    || fail "queued acknowledgement did not carry the complete count"
  pass "the full reader preserves 96 decisions without consuming or claiming wakes"
}

test_empty_queue_recovery_counts_all_decisions() {
  local dir state i
  dir=$(make_case empty-recovery-count)
  state="$dir/state"
  for i in $(seq 1 96); do
    printf 'needs-decision [key=call-%s]: Choose option %s.\n' "$i" "$i" >> "$state/many.status"
  done
  FM_STATE_OVERRIDE="$state" bash -c '. "$1"; fm_recovery_marker_publish "$STATE/.watcher-down" downtime' \
    _ "$ROOT/bin/fm-wake-lib.sh" || fail "could not publish recovery"
  FM_STATE_OVERRIDE="$state" "$DRAIN" > "$dir/out" 2> "$dir/err" || fail "empty recovery drain failed"
  grep -E '^WAKE_ACK_REQUIRED: .*open-decisions=96.*--ack-through 0 ' "$dir/err" >/dev/null \
    || fail "empty-queue acknowledgement did not carry the complete count"
  pass "empty-queue recovery names all 96 open decisions on the acknowledgement line"
}

test_count_distinguishes_empty_from_failed_read() {
  local dir state reader
  dir=$(make_case count-read-failure)
  state="$dir/state"
  reader="$dir/identity-reader"
  append_wake "$state" check fixture 'Handle this separately.' || fail "could not queue fixture"
  FM_STATE_OVERRIDE="$state" "$DRAIN" > "$dir/out" 2> "$dir/err" || fail "empty decision drain failed"
  grep -E '^WAKE_ACK_REQUIRED: .*open-decisions=0 ' "$dir/err" >/dev/null || fail "empty set was not counted as zero"
  printf 'needs-decision [key=route-check]: Choose the route.\n' > "$state/task.status"
  printf '#!/usr/bin/env bash\nexit 1\n' > "$reader"
  chmod +x "$reader"
  FM_STATUS_IDENTITY_READER="$reader" FM_STATE_OVERRIDE="$state" "$DRAIN" > "$dir/out" 2> "$dir/err" \
    || fail "drain did not preserve its wake after presentation failure"
  grep -E '^WAKE_ACK_REQUIRED: .*open-decisions=unknown ' "$dir/err" >/dev/null || fail "failed read claimed a known count"
  FM_STATE_OVERRIDE="$state" "$DRAIN" --open-decisions > "$dir/full" || fail "full reader failed after recovery"
  grep -Fx 'task [key=route-check] needs-decision: Choose the route.' "$dir/full" >/dev/null \
    || fail "full reader lost the canonical routing key"
  printf 'resolved [key=route-check]: Take the north route.\n' >> "$state/task.status"
  FM_STATE_OVERRIDE="$state" "$DRAIN" --open-decisions > "$dir/full" || fail "full reader failed after resolution"
  [ ! -s "$dir/full" ] || fail "full reader retained a resolved routing key"
  pass "empty, unreadable, and resolved decision sets remain distinct"
}

test_full_reader_refuses_an_unreadable_status_log() {
  local dir state
  dir=$(make_case full-reader-unreadable)
  state="$dir/state"
  printf 'needs-decision [key=visible]: Keep this one.\n' > "$state/alpha.status"
  printf 'needs-decision [key=hidden]: Do not lose this one.\n' > "$state/beta.status"
  chmod 000 "$state/beta.status"
  if FM_STATE_OVERRIDE="$state" "$DRAIN" --open-decisions > "$dir/full" 2> "$dir/err"; then
    chmod 600 "$state/beta.status"
    fail "full reader reported success while beta.status was unreadable: $(cat "$dir/full")"
  fi
  chmod 600 "$state/beta.status"
  grep -F "$state/beta.status" "$dir/err" >/dev/null \
    || fail "full reader failure did not name the unreadable log: $(cat "$dir/err")"
  FM_STATE_OVERRIDE="$state" "$DRAIN" --open-decisions > "$dir/full" || fail "full reader failed once every log was readable"
  grep -Fx 'beta [key=hidden] needs-decision: Do not lose this one.' "$dir/full" >/dev/null \
    || fail "full reader lost the decision from the restored log"
  pass "the full reader fails and names a status log it cannot read instead of omitting its decisions"
}

test_fold_read_failure_leaves_the_count_unknown() {
  local dir state reader
  dir=$(make_case fold-read-failure)
  state="$dir/state"
  reader="$dir/fold-only-failing-reader"
  printf 'needs-decision [key=one]: Choose the first.\n' > "$state/task.status"
  FM_STATE_OVERRIDE="$state" "$DRAIN" > "$dir/out" 2> "$dir/err" || fail "bootstrap drain failed"
  printf 'needs-decision [key=two]: Choose the second.\n' >> "$state/task.status"
  # Every other presentation read succeeds; only the open-decisions fold's own
  # read fails, which its cursor's .read.<pid> scratch sibling identifies.
  cat > "$reader" <<'SH'
#!/usr/bin/env bash
for scratch in "${1%/*}"/.*.open-decisions-cursor.read.*; do
  [ -e "$scratch" ] && exit 1
done
exec perl -e 'open my $f, "<", $ARGV[0] or exit 1; seek $f, $ARGV[1], 0 or exit 1; defined(read $f, my $b, $ARGV[2]) or exit 1; print $b or exit 1' "$1" "$2" "$3"
SH
  chmod +x "$reader"
  append_wake "$state" check fixture 'Handle this separately.' || fail "could not queue fixture"
  cp "$state/.wake-queue" "$dir/queue-before"
  FM_STATUS_SPAN_READER="$reader" FM_STATE_OVERRIDE="$state" "$DRAIN" > "$dir/out" 2> "$dir/err" \
    || fail "drain failed under a fold read failure"
  grep -E '^WAKE_ACK_REQUIRED: .*open-decisions=unknown ' "$dir/err" >/dev/null \
    || fail "a failed fold read produced a counted acknowledgement: $(grep WAKE_ACK_REQUIRED "$dir/err")"
  cmp -s "$dir/queue-before" "$state/.wake-queue" || fail "the failed fold read consumed the queued wake"
  FM_STATE_OVERRIDE="$state" "$DRAIN" > "$dir/out" 2> "$dir/err" || fail "drain failed after the fold read recovered"
  grep -E '^WAKE_ACK_REQUIRED: .*open-decisions=2 ' "$dir/err" >/dev/null \
    || fail "the recovered fold did not count both open decisions: $(grep WAKE_ACK_REQUIRED "$dir/err")"
  pass "a failed open-decisions fold read leaves the acknowledgement count unknown"
}

test_unreadable_status_log_leaves_the_count_unknown() {
  local dir state rc
  dir=$(make_case unreadable-log-count)
  state="$dir/state"
  printf 'needs-decision [key=visible]: Keep this one.\n' > "$state/alpha.status"
  printf 'needs-decision [key=hidden]: Do not lose this one.\n' > "$state/beta.status"
  chmod 000 "$state/beta.status"
  append_wake "$state" check fixture 'Handle this separately.' || fail "could not queue fixture"
  FM_STATE_OVERRIDE="$state" "$DRAIN" > "$dir/out" 2> "$dir/err"
  rc=$?
  chmod 600 "$state/beta.status"
  [ "$rc" -eq 0 ] || fail "drain failed with an unreadable status log: $(cat "$dir/err")"
  grep -Fx 'alpha [key=visible] needs-decision: Keep this one.' "$dir/out" >/dev/null \
    || fail "an unreadable log hid the readable log's decision from the listing: $(cat "$dir/out")"
  grep -E '^WAKE_ACK_REQUIRED: .*open-decisions=unknown ' "$dir/err" >/dev/null \
    || fail "a skipped status log still produced a counted acknowledgement: $(grep WAKE_ACK_REQUIRED "$dir/err")"
  FM_STATE_OVERRIDE="$state" "$DRAIN" > "$dir/out" 2> "$dir/err" || fail "drain failed once every log was readable"
  grep -E '^WAKE_ACK_REQUIRED: .*open-decisions=2 ' "$dir/err" >/dev/null \
    || fail "the restored log's decision was not counted: $(grep WAKE_ACK_REQUIRED "$dir/err")"
  pass "a status log the drain cannot read leaves the acknowledgement count unknown while the other logs still list"
}

# The printed acknowledgement command from a drain's stderr.
ack_command_from() {  # <drain-stderr-file>
  sed -n 's/.* run \(bin\/fm-wake-drain.sh --ack-through [0-9]* --recovery-generation [^ ]*\)$/\1/p' "$1" | tail -1
}

# Acknowledging a needs-decision wake whose key is neither resolved nor held
# would leave the decision only in chat, so the drain refuses and consumes
# nothing; a resolution or a captain hold on the task then lets it through.
test_ack_refuses_an_unhandled_needs_decision() {
  local dir state ack args rc
  dir=$(make_case ack-unhandled-decision)
  state="$dir/state"
  mkdir -p "$dir/data"
  printf 'needs-decision [key=api-shape]: pick REST or RPC\n' > "$state/task1.status"
  append_wake "$state" signal task1.status 'needs-decision [key=api-shape]: pick REST or RPC' \
    || fail "queueing the decision wake failed"
  FM_HOME="$dir" FM_STATE_OVERRIDE="$state" "$DRAIN" > "$dir/out" 2> "$dir/err" || fail "drain failed"
  ack=$(ack_command_from "$dir/err")
  [ -n "$ack" ] || fail "the drain printed no acknowledgement command: $(cat "$dir/err")"
  read -r -a args <<<"${ack#bin/fm-wake-drain.sh }"
  FM_HOME="$dir" FM_STATE_OVERRIDE="$state" "$DRAIN" "${args[@]}" > "$dir/ack.out" 2> "$dir/ack.err"; rc=$?
  [ "$rc" -ne 0 ] || fail "the acknowledgement of an unhandled decision must be refused: $(cat "$dir/ack.err")"
  assert_contains "$(cat "$dir/ack.err")" 'task1 [key=api-shape] needs a decision that is not resolved or held' "the refusal must name the task and key"
  assert_contains "$(cat "$dir/ack.err")" 'bin/fm-send.sh task1 --resolve-key api-shape' "the refusal must name the answer path"
  grep -F "$(printf '\tsignal\ttask1.status\t')" "$state/.wake-queue" >/dev/null \
    || fail "a refused acknowledgement must leave the wake row queued"

  printf 'resolved [key=api-shape]: went with REST\n' >> "$state/task1.status"
  FM_HOME="$dir" FM_STATE_OVERRIDE="$state" "$DRAIN" "${args[@]}" > "$dir/ack.out" 2> "$dir/ack.err" \
    || fail "a resolved decision must be acknowledgeable: $(cat "$dir/ack.err")"
  if grep -F "$(printf '\tsignal\ttask1.status\t')" "$state/.wake-queue" >/dev/null 2>&1; then
    fail "the acknowledged wake row was not consumed"
  fi
  pass "drain: acknowledging an unresolved, unheld needs-decision wake is refused, and a resolution lets it through"
}

test_ack_accepts_a_needs_decision_held_for_the_captain() {
  local dir state ack args
  command -v tasks-axi >/dev/null 2>&1 || { echo "skip: tasks-axi not found"; return 0; }
  dir=$(make_case ack-held-decision)
  state="$dir/state"
  mkdir -p "$dir/data" "$dir/config"
  fm_test_tasks_toml "$dir/.tasks.toml"
  printf '## In flight\n\n## Queued\n\n## Done\n' > "$dir/data/backlog.md"
  printf 'needs-decision [key=api-shape]: pick REST or RPC\n' > "$state/task2.status"
  append_wake "$state" signal task2.status 'needs-decision [key=api-shape]: pick REST or RPC' \
    || fail "queueing the decision wake failed"
  FM_HOME="$dir" FM_STATE_OVERRIDE="$state" "$DRAIN" > "$dir/out" 2> "$dir/err" || fail "drain failed"
  ack=$(ack_command_from "$dir/err")
  read -r -a args <<<"${ack#bin/fm-wake-drain.sh }"
  FM_HOME="$dir" FM_STATE_OVERRIDE="$state" FM_DATA_OVERRIDE="$dir/data" FM_CONFIG_OVERRIDE="$dir/config" \
    "$ROOT/bin/fm-captain-hold.sh" hold task2 --title "Pick the API shape" --reason "REST or RPC" --repo sample >/dev/null \
    || fail "could not hold the decision's task for the captain"
  FM_HOME="$dir" FM_STATE_OVERRIDE="$state" "$DRAIN" "${args[@]}" > "$dir/ack.out" 2> "$dir/ack.err" \
    || fail "a decision held for the captain must be acknowledgeable: $(cat "$dir/ack.err")"
  pass "drain: a needs-decision whose task is held for the captain can be acknowledged"
}

# The task-id lookup fails first, so the key lookup must decide on its own.
test_ack_accepts_a_needs_decision_held_under_its_key() {
  local dir state ack args
  command -v tasks-axi >/dev/null 2>&1 || { echo "skip: tasks-axi not found"; return 0; }
  dir=$(make_case ack-key-held-decision)
  state="$dir/state"
  mkdir -p "$dir/data" "$dir/config"
  fm_test_tasks_toml "$dir/.tasks.toml"
  printf '## In flight\n\n## Queued\n\n## Done\n' > "$dir/data/backlog.md"
  printf 'needs-decision [key=api-shape]: pick REST or RPC\n' > "$state/task3.status"
  append_wake "$state" signal task3.status 'needs-decision [key=api-shape]: pick REST or RPC' \
    || fail "queueing the decision wake failed"
  FM_HOME="$dir" FM_STATE_OVERRIDE="$state" "$DRAIN" > "$dir/out" 2> "$dir/err" || fail "drain failed"
  ack=$(ack_command_from "$dir/err")
  read -r -a args <<<"${ack#bin/fm-wake-drain.sh }"
  FM_HOME="$dir" FM_STATE_OVERRIDE="$state" FM_DATA_OVERRIDE="$dir/data" FM_CONFIG_OVERRIDE="$dir/config" \
    "$ROOT/bin/fm-captain-hold.sh" hold api-shape --title "Pick the API shape" --reason "REST or RPC" --repo sample >/dev/null \
    || fail "could not hold the decision's key for the captain"
  FM_HOME="$dir" FM_STATE_OVERRIDE="$state" "$DRAIN" "${args[@]}" > "$dir/ack.out" 2> "$dir/ack.err" \
    || fail "a decision held under its key must be acknowledgeable: $(cat "$dir/ack.err")"
  pass "drain: a needs-decision held under its key but not its task can be acknowledged"
}

# A second mate holds its calls in its own backlog, which main cannot read, so
# main sees the hold only as the line `fm-captain-hold.sh hold` publishes on
# the mate's parent channel. <route> is local or remote.
make_held_secondmate_case() {  # <case-name> <mate-id> <route>
  local dir mate=$2 route=$3 home
  dir=$(make_case "$1")
  home="$dir/mate-home"
  mkdir -p "$dir/data" "$dir/config" "$home/state" "$home/data" "$home/config"
  fm_test_tasks_toml "$dir/.tasks.toml"
  fm_test_tasks_toml "$home/.tasks.toml"
  printf '## In flight\n\n## Queued\n\n## Done\n' > "$dir/data/backlog.md"
  printf '## In flight\n\n## Queued\n\n## Done\n' > "$home/data/backlog.md"
  printf 'kind=secondmate\n' > "$dir/state/$mate.meta"
  if [ "$route" = local ]; then
    printf 'schema=fm-secondmate-parent.v1\nroute=local\nparent_home=%s\n' "$dir" > "$home/.fm-secondmate-parent"
  else
    printf 'schema=fm-secondmate-parent.v1\nroute=remote\n' > "$home/.fm-secondmate-parent"
  fi
  printf '%s\n' "$mate" > "$home/.fm-secondmate-home"
  FM_HOME="$home" FM_STATE_OVERRIDE="$home/state" FM_DATA_OVERRIDE="$home/data" FM_CONFIG_OVERRIDE="$home/config" \
    "$ROOT/bin/fm-captain-hold.sh" hold x --title "Pick the API shape" --reason "REST or RPC" --repo sample >/dev/null \
    || fail "the second mate could not hold task x in its own backlog"
  # The remote status mirror copies the mate's channel into main's stream.
  [ "$route" = local ] || cat "$home/state/parent-replies.status" >> "$dir/state/$mate.status"
  grep -F 'needs-decision [key=captain-hold-x-1]' "$dir/state/$mate.status" >/dev/null \
    || fail "the mate's hold did not reach main's view of its channel: $(cat "$dir/state/$mate.status" 2>&1)"
  append_wake "$dir/state" signal "$mate.status" 'needs-decision [key=captain-hold-x-1]' \
    || fail "queueing the decision wake failed"
  printf '%s' "$dir"
}

ack_held_secondmate_decision() {  # <case-name> <mate-id> <route>
  local dir state ack args
  command -v tasks-axi >/dev/null 2>&1 || { echo "skip: tasks-axi not found"; return 0; }
  dir=$(make_held_secondmate_case "$@") || return 1
  state="$dir/state"
  FM_HOME="$dir" FM_STATE_OVERRIDE="$state" "$DRAIN" > "$dir/out" 2> "$dir/err" || fail "drain failed"
  ack=$(ack_command_from "$dir/err")
  [ -n "$ack" ] || fail "the drain printed no acknowledgement command: $(cat "$dir/err")"
  read -r -a args <<<"${ack#bin/fm-wake-drain.sh }"
  FM_HOME="$dir" FM_STATE_OVERRIDE="$state" "$DRAIN" "${args[@]}" > "$dir/ack.out" 2> "$dir/ack.err" \
    || fail "a decision the $3 second mate holds in its own backlog must be acknowledgeable: $(cat "$dir/ack.err")"
  pass "drain: a needs-decision a $3 second mate holds for the captain in its own home can be acknowledged"
}

test_ack_accepts_a_decision_a_local_secondmate_holds() {
  ack_held_secondmate_decision ack-local-mate-held mate1 local
}

test_ack_accepts_a_decision_a_remote_secondmate_holds() {
  ack_held_secondmate_decision ack-remote-mate-held mate2 remote
}

# Only a second mate's channel carries another home's holds: a worker's own
# line shaped like one is still main's to hold or answer.
test_ack_refuses_a_worker_line_shaped_like_a_mate_hold() {
  local dir state ack args rc
  dir=$(make_case ack-worker-hold-shape)
  state="$dir/state"
  mkdir -p "$dir/data"
  printf 'kind=ship\n' > "$state/task4.meta"
  printf 'needs-decision [key=captain-hold-x-1]: captain hold x: REST or RPC\n' > "$state/task4.status"
  append_wake "$state" signal task4.status 'needs-decision [key=captain-hold-x-1]' \
    || fail "queueing the decision wake failed"
  FM_HOME="$dir" FM_STATE_OVERRIDE="$state" "$DRAIN" > "$dir/out" 2> "$dir/err" || fail "drain failed"
  ack=$(ack_command_from "$dir/err")
  read -r -a args <<<"${ack#bin/fm-wake-drain.sh }"
  FM_HOME="$dir" FM_STATE_OVERRIDE="$state" "$DRAIN" "${args[@]}" > "$dir/ack.out" 2> "$dir/ack.err"; rc=$?
  [ "$rc" -ne 0 ] || fail "a worker's hold-shaped decision must still be refused: $(cat "$dir/ack.err")"
  assert_contains "$(cat "$dir/ack.err")" 'task4 [key=captain-hold-x-1]' "the refusal must name the worker's key"
  pass "drain: a worker's own line shaped like a second mate's hold is still refused"
}

test_full_reader_preserves_all_decisions_without_consuming_wakes
test_full_reader_refuses_an_unreadable_status_log
test_unreadable_status_log_leaves_the_count_unknown
test_empty_queue_recovery_counts_all_decisions
test_count_distinguishes_empty_from_failed_read
test_fold_read_failure_leaves_the_count_unknown
test_buried_decision_still_surfaces
test_over_long_decision_note_is_capped_with_a_marker
test_explicit_resolution_closes_it
test_later_unrelated_terminal_line_does_not_close_it
test_reserved_key_namespace_is_owned_by_its_library
test_no_open_decisions_prints_nothing
test_open_decision_surfaces_even_with_an_unrelated_queued_wake
test_buried_decision_surfaces_on_the_empty_queue_fast_path
test_status_symlink_is_not_followed
test_ack_refuses_an_unhandled_needs_decision
test_ack_accepts_a_needs_decision_held_for_the_captain
test_ack_accepts_a_needs_decision_held_under_its_key
test_ack_accepts_a_decision_a_local_secondmate_holds
test_ack_accepts_a_decision_a_remote_secondmate_holds
test_ack_refuses_a_worker_line_shaped_like_a_mate_hold
