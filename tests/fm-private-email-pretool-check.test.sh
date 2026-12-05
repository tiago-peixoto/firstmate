#!/usr/bin/env bash
# Behavior tests for the private-email PreToolUse guard
# (bin/fm-private-email-pretool-check.sh). Every case runs the PreToolUse hooks
# a settings file wires for that tool, the way Claude runs them: the tracked
# .claude/settings.json in a primary session, and the per-worker settings
# bin/fm-spawn.sh writes for a Claude worker.
set -u

# shellcheck source=tests/fixtures.sh
. "$(dirname "${BASH_SOURCE[0]}")/fixtures.sh"

TMP_ROOT=$(fm_test_tmproot fm-private-email-pretool-check)
ADDR='Captain.Private@example.invalid'

make_home() {  # <name> [address-list] -> home dir
  local home="$TMP_ROOT/$1"
  mkdir -p "$home/config"
  [ "$#" -lt 2 ] || printf '%s\n' "$2" > "$home/config/private-emails"
  printf '%s\n' "$home"
}

SETTINGS="$ROOT/.claude/settings.json"
TASK_ID=''

# Run the guard's PreToolUse commands in $SETTINGS whose matcher selects the
# payload's tool, with FM_TASK_ID set only when $TASK_ID is. The other tracked
# guards are left out so their own refusals cannot stand in for this one. Prints the first refusal's
# stderr and returns 2, or returns 0 when every hook allowed the call.
run_hooks() {  # <home> <payload-json>
  local home=$1 payload=$2 tool cmd err rc
  tool=$(printf '%s' "$payload" | jq -r '.tool_name')
  err="$TMP_ROOT/err"
  while IFS= read -r cmd; do
    rc=0
    printf '%s' "$payload" | env -u FM_TASK_ID CLAUDE_PROJECT_DIR="$ROOT" FM_HOME="$home" \
      ${TASK_ID:+FM_TASK_ID="$TASK_ID"} bash -c "$cmd" >/dev/null 2>"$err" || rc=$?
    if [ "$rc" -eq 2 ]; then cat "$err"; return 2; fi
  done < <(jq -r --arg t "$tool" '.hooks.PreToolUse[]
      | select(.matcher as $m | $t | test("^(" + $m + ")$"))
      | .hooks[].command | select(test("fm-private-email-pretool-check"))' "$SETTINGS")
  return 0
}

bash_payload() { jq -cn --arg c "$1" '{tool_name:"Bash",tool_input:{command:$c}}'; }

expect_refused() {  # <home> <payload> <label>
  local out rc=0
  out=$(run_hooks "$1" "$2") || rc=$?
  [ "$rc" -eq 2 ] || fail "$3 was allowed"
  printf '%s' "$out" | grep -Fiq 'example.invalid' && fail "$3: the refusal repeated the address"
  printf '%s' "$out" | grep -Fq 'private-email' || fail "$3: the refusal did not name the guard: $out"
}

expect_allowed() {  # <home> <payload> <label>
  local rc=0
  run_hooks "$1" "$2" >/dev/null || rc=$?
  [ "$rc" -eq 0 ] || fail "$3 was refused"
}

test_outbound_calls_carrying_a_listed_address_are_refused() {
  local home
  home=$(make_home refused "$(printf '# the operator\n%s\n' "$ADDR")")
  expect_refused "$home" "$(bash_payload "curl -s 'https://api.example.com/?q=captain.private@example.invalid'")" "curl with the address"
  expect_refused "$home" "$(bash_payload "gh api search/users -f q=captain.private%40example.invalid")" "gh api with the address URL-encoded"
  expect_refused "$home" "$(bash_payload "cd /tmp && /usr/bin/wget https://x.example/CAPTAIN.PRIVATE@EXAMPLE.INVALID")" "wget by path with the address in capitals"
  expect_refused "$home" "$(jq -cn --arg q "who is $ADDR" '{tool_name:"WebSearch",tool_input:{query:$q}}')" "a web search"
  expect_refused "$home" "$(jq -cn --arg u "https://x.example/?e=$ADDR" '{tool_name:"WebFetch",tool_input:{url:$u,prompt:"summarize"}}')" "a web fetch"
  pass "search, web fetch, and curl, wget or gh api commands carrying a listed address are refused without echoing it"
}

test_local_or_address_free_calls_are_allowed() {
  local home
  home=$(make_home allowed "$ADDR")
  expect_allowed "$home" "$(bash_payload "git log --author=$ADDR")" "a local git command with the address"
  expect_allowed "$home" "$(bash_payload "echo https://x.example/ $ADDR")" "a URL that is not a client command"
  expect_allowed "$home" "$(bash_payload "curl -s https://api.example.com/status")" "curl without the address"
  expect_allowed "$home" "$(jq -cn --arg p "/tmp/$ADDR" '{tool_name:"Read",tool_input:{file_path:$p}}')" "a local file read"
  pass "local commands, address-free requests and other tools are allowed"
}

test_no_configured_address_allows_everything() {
  local home
  home=$(make_home unconfigured)
  expect_allowed "$home" "$(bash_payload "curl https://x.example/?e=$ADDR")" "curl with no list"
  home=$(make_home empty '')
  expect_allowed "$home" "$(jq -cn --arg q "$ADDR" '{tool_name:"WebSearch",tool_input:{query:$q}}')" "a search with an empty list"
  pass "with no configured address every call is allowed"
}

# The tracked copy belongs to the primary session only, as every tracked hook
# does; a Claude worker carries its own copy in the settings spawn writes.
test_worker_sessions_use_the_spawned_copy() {
  local home case_dir proj wt fakebin out id=email-worker
  home=$(make_home tracked-in-worker "$ADDR")
  TASK_ID=$id
  expect_allowed "$home" "$(bash_payload "curl https://x.example/?e=$ADDR")" "the tracked copy in a worker session"

  case_dir="$TMP_ROOT/spawned"; home="$case_dir/home"; proj="$case_dir/project"; wt="$case_dir/wt"
  fakebin=$(make_spawn_fakebin "$case_dir/fake" claude)
  fm_test_spawn_home "$home" claude
  fm_git_worktree "$proj" "$wt" "wt-email"
  fm_test_spawn_brief "$home" "$id"
  out=$(fm_test_run_spawn "$home" "$wt" "$fakebin" "$id" "$proj" --mode no-mistakes --yolo off) \
    || fail "claude spawn failed: $out"
  printf '%s\n' "$ADDR" > "$home/config/private-emails"
  SETTINGS="$wt/.claude/settings.local.json"
  expect_refused "$TMP_ROOT/elsewhere" "$(bash_payload "curl https://x.example/?e=$ADDR")" "curl in a spawned Claude worker"
  expect_allowed "$TMP_ROOT/elsewhere" "$(bash_payload "curl https://x.example/status")" "an address-free curl in a spawned Claude worker"
  SETTINGS="$ROOT/.claude/settings.json"; TASK_ID=''
  pass "a Claude worker is guarded by the copy spawn writes, reading its home's list, while the tracked copy stays inert there"
}

fm_test_run \
  test_outbound_calls_carrying_a_listed_address_are_refused \
  test_local_or_address_free_calls_are_allowed \
  test_no_configured_address_allows_everything \
  test_worker_sessions_use_the_spawned_copy
