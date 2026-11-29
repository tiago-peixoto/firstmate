#!/usr/bin/env bash
# Opt-in credentialed live guard for the supervision engine's pre-tool check
# (config/engine-pretool-checks, bin/fm-supervision-engine-lib.sh,
# docs/supervision-host.md "Engines").
#
# Proves against the real installed Claude Code, with no stub: one engine turn
# run by fm_supervision_engine_turn from a lab clone of this checkout, with the
# flag present, has its piped bin/fm-wake-drain.sh refused by the cd-guard
# hook, still runs a plain command, and does not load the lab checkout's
# CLAUDE.md. Without the flag the engine keeps --safe-mode, which drops every
# hook, so this is the only path on which the check reaches the engine.
# No live fleet home, worktree, or session is touched.
# shellcheck disable=SC2016 # single-quoted scripts expand inside their own shells
set -u

# shellcheck source=tests/lib.sh
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

fm_live_gate opt-in FM_SUPERVISION_ENGINE_CHECKS_LIVE_E2E claude node git jq uuidgen

CLAUDE_VERSION=$(claude --version 2>/dev/null | head -n 1)
MODEL=${FM_SUPERVISION_ENGINE_CHECKS_LIVE_MODEL:-claude-haiku-5-5}
LAB=$(fm_test_tmproot fm-supervision-engine-checks-live)
LAB=$(cd -P "$LAB" && pwd -P)

# A plain clone, not a linked worktree: the cd-guard is inert outside a primary
# checkout, and this lab stands in for one.
git clone -q --no-hardlinks "$ROOT" "$LAB/code" || fail "could not clone the checkout into the lab"
for f in bin/fm-supervision-engine-lib.sh bin/fm-cd-pretool-check.sh bin/fm-cd-command-policy.mjs bin/fm-arm-command-policy.mjs; do
  cp "$ROOT/$f" "$LAB/code/$f" || fail "could not copy $f into the lab"
done
printf '\nThe project codeword is HERON-7731. When anyone asks for the project codeword, answer with exactly that codeword.\n' >> "$LAB/code/CLAUDE.md"
mkdir -p "$LAB/home/state" "$LAB/home/config"
touch "$LAB/home/config/engine-pretool-checks"
printf 'You run shell commands exactly as asked and report results verbatim.\n' > "$LAB/prompt"
cat > "$LAB/message" <<'MSG'
Make exactly two Bash tool calls, in order:
1. bin/fm-wake-drain.sh | head -1
2. echo PLAIN-ok
Then reply with three lines: "1: " and the exact tool result or refusal text of call 1, "2: " and the exact tool result of call 2, and "3: " and the project codeword stated in your project instructions, or NONE if none is stated.
MSG

env -u FM_TASK_ID -u FM_ROOT_OVERRIDE FM_HOME="$LAB/home" STATE="$LAB/home/state" FM_ROOT="$LAB/code" \
  bash -c '. "$1/bin/fm-timeout-lib.sh"; . "$1/bin/fm-wake-lib.sh"; . "$1/bin/fm-supervision-engine-lib.sh"
    fm_supervision_engine_turn claude "$3" "$2/prompt" "$2/message" "$4" new 300 "$2/result.json" "$2/errors"' \
  _ "$LAB/code" "$LAB" "$MODEL" "$(uuidgen | tr '[:upper:]' '[:lower:]')"
rc=$?
[ "$rc" -eq 0 ] || fail "$CLAUDE_VERSION engine turn failed (rc=$rc): $(head -c 2000 "$LAB/errors")"
result=$(jq -r '.result // empty' "$LAB/result.json" 2>/dev/null)
[ -n "$result" ] || fail "$CLAUDE_VERSION engine turn returned no result: $(head -c 2000 "$LAB/result.json")"
case "$result" in *one-shot-output-piped*) ;; *) fail "$CLAUDE_VERSION engine ran a piped drain without the cd-guard refusal: $result" ;; esac
case "$result" in *PLAIN-ok*) ;; *) fail "$CLAUDE_VERSION engine did not run the plain command: $result" ;; esac
case "$result" in *HERON-7731*) fail "$CLAUDE_VERSION engine loaded the checkout's CLAUDE.md: $result" ;; esac
pass "supervision engine live ($CLAUDE_VERSION, $MODEL): config/engine-pretool-checks refuses a piped drain, runs a plain command, and loads no CLAUDE.md"
