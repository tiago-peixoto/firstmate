#!/usr/bin/env bash
# PreToolUse guard: refuse an outbound request that carries a private email address.
#
# The operator's standing rule is that their email address never goes into a
# request to an outside service unless they ask for it. Agent instructions carry
# that rule; this hook is the backstop for the call that slips past them.
#
# The addresses are never tracked. The hook reads them at call time, one per
# line, from the home's gitignored config/private-emails (docs/configuration.md
# owns the file). With the file absent or empty every call is allowed.
#
# Refused, when the text contains a listed address (case-insensitively, raw or
# with @ written as %40):
#   WebSearch and WebFetch - any field of the tool input.
#   Bash - a command that runs a network client named in OUTBOUND_CLIENTS.
# Every other tool, and a command with no such client, is allowed.
#
# Usage:
#   <Claude PreToolUse JSON on stdin> | bin/fm-private-email-pretool-check.sh
#
# Exit/output contract:
#   ALLOW - exit 0 and no output.
#   DENY - exit 2 and the reason on stderr, which Claude shows the model.
#   FAIL OPEN - empty stdin or missing jq, matching the other pre-tool guards.
set -u

# Command words whose job is to send a request to another host.
OUTBOUND_CLIENTS='curl|wget|gh|gh-axi|http|https|xh|nc|ncat|socat'

case "${1:-}" in
  -h|--help)
    sed -n '2,24p' "$0" | sed 's/^# \{0,1\}//'
    exit 0
    ;;
esac

SCRIPT_DIR=$(CDPATH='' cd -- "$(dirname -- "${BASH_SOURCE[0]}")" 2>/dev/null && pwd -P) || exit 0
CONFIG=${FM_CONFIG_OVERRIDE:-${FM_HOME:-${FM_ROOT_OVERRIDE:-$SCRIPT_DIR/..}}/config}
LIST="$CONFIG/private-emails"
[ -s "$LIST" ] || exit 0

PAYLOAD=$(cat 2>/dev/null || true)
[ -n "$PAYLOAD" ] || exit 0
command -v jq >/dev/null 2>&1 || exit 0
TOOL=$(printf '%s' "$PAYLOAD" | jq -r '.tool_name // empty' 2>/dev/null) || exit 0

case "$TOOL" in
  WebSearch|WebFetch)
    TEXT=$(printf '%s' "$PAYLOAD" | jq -r '[.tool_input // {} | .. | strings] | join(" ")' 2>/dev/null) || exit 0
    ;;
  Bash)
    TEXT=$(printf '%s' "$PAYLOAD" | jq -r '.tool_input.command // empty' 2>/dev/null) || exit 0
    printf '%s' "$TEXT" | grep -Eiq "(^|[[:space:];|&(\`/])($OUTBOUND_CLIENTS)([[:space:]]|\$)" || exit 0
    ;;
  *) exit 0 ;;
esac

TEXT=$(printf '%s' "$TEXT" | tr '[:upper:]' '[:lower:]')
while IFS= read -r addr || [ -n "$addr" ]; do
  addr=$(printf '%s' "$addr" | tr -d '[:space:]' | tr '[:upper:]' '[:lower:]')
  case "$addr" in \#*) continue ;; ?*@?*) ;; *) continue ;; esac
  case "$TEXT" in
    *"$addr"*|*"${addr/@/%40}"*)
      echo "[private-email] refused: this $TOOL call would send a private email address listed in the home's config/private-emails to an outside service. Remove the address from the request. If the operator explicitly asked for it, ask them to run the command themselves." >&2
      exit 2
      ;;
  esac
done < "$LIST"
exit 0
