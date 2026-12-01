#!/usr/bin/env bash
# Append one validated, timestamped status event.
# A paused event must name when its wait clears with `until <YYYY-MM-DDTHH:MMZ>`
# (UTC) in its body, read by fm-classify-lib.sh's status_paused_until: an
# undated wait was rechecked only every four hours, which hid a stalled CI wait.
# The body is only the text: one that starts with an [at=...] stamp, starts
# with a status verb followed by an [at=...] stamp (a whole copied line such as
# "blocked [at=<epoch>]: why"), or carries a [key=...] field is refused,
# because the writer writes the verb, key, and stamp into the head.
# Usage: fm-status-write.sh <status-file> <verb> [--key <slug>] [--corr <16-hex>] [--until <YYYY-MM-DD>] -- <body>
set -eu

usage() { echo "Usage: fm-status-write.sh <status-file> <verb> [--key <slug>] [--corr <16-hex>] [--until <YYYY-MM-DD>] -- <body>" >&2; exit 2; }
[ "$#" -ge 4 ] || usage
status_file=$1 verb=$2
shift 2
key='' corr='' until=''
while [ "${1:-}" != -- ]; do
  case "${1:-}" in
    --key) [ "$#" -ge 3 ] || usage; key=$2; shift 2 ;;
    --corr) [ "$#" -ge 3 ] || usage; corr=$2; shift 2 ;;
    --until) [ "$#" -ge 3 ] || usage; until=$2; shift 2 ;;
    *) usage ;;
  esac
done
[ "$#" -eq 2 ] || usage
shift
body=$1
[ -n "$body" ] || { echo 'error: status body must not be empty' >&2; exit 2; }
# The writer owns the head: a stamp or key typed into the body lands after the
# colon, where readers see a second stamp or a key the head does not carry.
trimmed=${body#"${body%%[![:space:]]*}"}
case "$trimmed" in
  '[at='*) echo 'error: the body starts with an [at=...] stamp; the writer stamps the time itself, so pass only the text' >&2; exit 2 ;;
esac
for v in working needs-decision blocked 'done' failed note "${FM_CLASSIFY_PAUSED_VERB:-paused}" "${FM_CLASSIFY_RESOLVE_VERB:-resolved}" captain-held; do
  case "$trimmed" in
    "$v [at="*|"$v ["*"] [at="*) echo "error: the body starts with a whole status head ('$v [at=...'); pass the verb as the verb argument and only the text after the colon as the body" >&2; exit 2 ;;
  esac
done
case "$body" in
  *'[key='*) echo 'error: the body carries a [key=...] field; pass the key with --key <slug> so it lands in the head' >&2; exit 2 ;;
esac
case "$verb" in
  working|needs-decision|blocked|done|failed|note|"${FM_CLASSIFY_PAUSED_VERB:-paused}"|"${FM_CLASSIFY_RESOLVE_VERB:-resolved}"|captain-held) ;;
  *) echo "error: invalid status verb '$verb'" >&2; exit 2 ;;
esac
if [ -n "$key" ]; then
  case "$key" in ''|*[!A-Za-z0-9._-]*) echo "error: invalid status key '$key'" >&2; exit 2 ;; esac
fi
if [ -n "$corr" ]; then
  case "$corr" in [a-fA-F0-9][a-fA-F0-9][a-fA-F0-9][a-fA-F0-9][a-fA-F0-9][a-fA-F0-9][a-fA-F0-9][a-fA-F0-9][a-fA-F0-9][a-fA-F0-9][a-fA-F0-9][a-fA-F0-9][a-fA-F0-9][a-fA-F0-9][a-fA-F0-9][a-fA-F0-9]) ;; *) echo 'error: corr must be 16 hex characters' >&2; exit 2 ;; esac
fi
if [ -n "$until" ]; then
  case "$until" in [0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]) ;; *) echo 'error: until must be YYYY-MM-DD' >&2; exit 2 ;; esac
fi
if [ "$verb" = "${FM_CLASSIFY_PAUSED_VERB:-paused}" ]; then
  # shellcheck source=bin/fm-classify-lib.sh
  . "$(dirname "$0")/fm-classify-lib.sh"
  status_paused_until "$verb: ${body//[[:space:]]/ }" >/dev/null \
    || { echo "error: every $verb event must name when its wait clears: until <YYYY-MM-DDTHH:MMZ> (UTC)" >&2; exit 2; }
fi
case "$status_file" in '') usage ;; esac
if [ -e "$status_file" ] || [ -L "$status_file" ]; then
  [ -f "$status_file" ] && [ ! -L "$status_file" ] || { echo 'error: status path must be a regular non-symlink file' >&2; exit 1; }
else
  mkdir -p "$(dirname "$status_file")"
fi
python3 - "$status_file" "$verb" "$key" "$corr" "$until" "$body" <<'PY'
import fcntl
import os
import re
import sys
import time

path, verb, key, corr, until, body = sys.argv[1:]
body = re.sub(r"[\s\x00-\x1f\x7f]+", " ", body).strip()
if not body:
    raise SystemExit("error: status body must not be empty")
head = verb
if key:
    head += f" [key={key}]"
if corr:
    head += f" [corr={corr.lower()}]"
if until:
    head += f" [until={until}]"
line = f"{head} [at={int(time.time())}]: {body}\n".encode()
flags = os.O_WRONLY | os.O_CREAT | os.O_APPEND
if hasattr(os, "O_NOFOLLOW"):
    flags |= os.O_NOFOLLOW
fd = os.open(path, flags, 0o600)
try:
    fcntl.flock(fd, fcntl.LOCK_EX)
    view = memoryview(line)
    while view:
        written = os.write(fd, view)
        view = view[written:]
finally:
    os.close(fd)
PY
