#!/usr/bin/env bash
# Live driver for issue 8689. Runs the REAL parent-side scripts
# (bin/fm-remote-secondmate-relaunch.sh, bin/fm-secondmate-restart.sh,
# bin/fm-remote-inherit-push.sh) and the REAL receiver (bin/fm-remote-inherit.sh)
# against disposable parent and remote homes. Stand-ins: the SSH wire (FM_SSH_BIN
# hop that runs the remote command on this machine) and the host-side
# fm-remote-secondmate-control.sh verbs (no real agent is stopped or started).
# Usage: drive.sh <code-root> <label>
set -u
CODE=$1; LABEL=$2
W=$(mktemp -d "${TMPDIR:-/tmp}/fm-8689.XXXXXX"); trap 'rm -rf -- "$W"' EXIT
P="$W/parent"; R="$W/remote-home"; LOG="$W/hop.log"
"$CODE/bin/fm-lab-home.sh" create "$P" >/dev/null || exit 9; mkdir -p "$R/config" "$R/data" "$W/bin"
sha() { [ -e "$1" ] && sha256sum "$1" | cut -c1-12 || echo ABSENT; }

cat > "$W/bin/hop" <<'SH'
#!/usr/bin/env bash
set -u
while [ "$#" -gt 0 ]; do case "$1" in -o) shift 2 ;; --) shift; break ;; *) exit 90 ;; esac; done
shift 2
dec() { printf '%s' "$1" | base64 --decode; }
root=$(dec "$2"); home=$(dec "$3")
a=(); while IFS= read -r -d '' x; do a+=("$x"); done < <(dec "$4")
printf '%s\n' "${a[*]:0:3}" >> "$HOP_LOG"
sha() { [ -e "$1" ] && sha256sum "$1" | cut -c1-12 || echo ABSENT; }
if [ "${a[0]}" = fm-remote-inherit.sh ]; then
  case "${HOP_PUSH:-ok}" in
    refuse) echo 'error: receiver refused the transfer' >&2; exit 1 ;;
    unreachable) exit 255 ;;
  esac
  exec env FM_HOME="$home" bash "$root/bin/fm-remote-inherit.sh" "${a[@]:1}"
fi
payload=$(cat)
case "${a[1]}" in
  send-stdin)
    corr=$(printf '%s' "$payload" | grep -oE 'corr=[0-9a-f]{16}' | head -1)
    [ -z "$corr" ] || printf 'done [%s]: open records written down\n' "$corr" >> "$HOP_STATUS" ;;
  relaunch)
    # What a replacement agent would read from the remote home at launch time.
    printf 'AT-RELAUNCH captain-shared=%s crew-dispatch=%s\n' \
      "$(sha "$home/data/captain-shared.md")" "$(sha "$home/config/crew-dispatch.json")" >> "$HOP_LOG"
    [ "${HOP_RELAUNCH:-ok}" != refuse ] || { echo 'error: host refused the relaunch' >&2; exit 1; }
    printf 'relaunched %s harness=%s\nschema=fm-remote-secondmate-control.v1\nbackend=herdr\ntarget=fm-remote:w1:p1\nherdr_session=fm-remote\nharness=%s\nmodel=%s\neffort=%s\n' \
      "${a[2]}" "${a[3]}" "${a[3]}" "${a[4]}" "${a[5]}" ;;
esac
exit 0
SH
chmod +x "$W/bin/hop"

printf -- '- ios - iOS delivery (host: remote-mac; root: %s; home: %s; scope: iOS; projects: alpha; added 2026-08-01)\n' "$CODE" "$R" > "$P/data/secondmates.md"
meta() { printf '%s\n' window=remote:ios endpoint_task_id=ios "worktree=$R" "project=$CODE" harness=claude kind=secondmate mode=secondmate yolo=off model=default effort=default "home=$R" projects=alpha remote_host=remote-mac "remote_root=$CODE" remote_backend=herdr remote_herdr_session=fm-remote remote_target=fm-remote:w1:p1 > "$P/state/ios.meta"; }
shared() { printf '%s\n' '# Shared captain preferences' 'main-authoritative; read-only in secondmate homes and must not be edited there.' 'Ask the main firstmate through marked status or a document pointer.' "- $1" > "$P/data/captain-shared.md"; }
E=(env -u NO_MISTAKES_GATE -u FM_GATE_REFUSE_BYPASS -u FM_ROOT_OVERRIDE -u FM_STATE_OVERRIDE -u FM_DATA_OVERRIDE -u FM_CONFIG_OVERRIDE -u FM_PROJECTS_OVERRIDE FM_HOME="$P" FM_SSH_BIN="$W/bin/hop" HOP_LOG="$LOG" HOP_STATUS="$P/state/ios.status")
relaunch() { "${E[@]}" HOP_PUSH="${HOP_PUSH:-ok}" HOP_RELAUNCH="${HOP_RELAUNCH:-ok}" "$CODE/bin/fm-remote-secondmate-relaunch.sh" "$@" 2>&1; echo "exit=$?"; }
state() { echo "parent: captain-shared=$(sha "$P/data/captain-shared.md") crew-dispatch=$(sha "$P/config/crew-dispatch.json")"; echo "remote: captain-shared=$(sha "$R/data/captain-shared.md") crew-dispatch=$(sha "$R/config/crew-dispatch.json")"; }
hop() { echo "hop log:"; sed 's/^/  /' "$LOG"; : > "$LOG"; }
marker() { local m="$P/state/.secondmate-nudge-pending/ios.pending"; if [ -e "$m" ]; then echo "reread marker: $(tr '\n' ' ' < "$m" | cut -c1-200)"; else echo "reread marker: none"; fi; }
: > "$LOG"
echo "=== code under test: $LABEL ($(cd "$CODE" && git rev-parse --short HEAD 2>/dev/null || echo archive)) ==="

echo; echo "--- S1 relaunch after the parent edits inherited material ---"
meta; shared 'prefer the changed shared line'; printf '{"profiles":{"changed":{}}}\n' > "$P/config/crew-dispatch.json"
# Items the push policy must keep on the parent machine.
printf 'SECRET_TOKEN=do-not-send\n' > "$P/.env"; printf 'personal\n' > "$P/config/claude-account"
printf 'codex\n' > "$P/config/secondmate-harness"; printf '2\n' > "$P/config/project-capacity"
printf 'private notes\n' > "$P/data/captain.md"; mkdir -p "$P/config/credentials"; printf 'k\n' > "$P/config/credentials/token"
relaunch ios claude claude-opus-5-5 medium; state; hop; marker
grep -E '^(harness|model|effort)=' "$P/state/ios.meta" | tr '\n' ' '; echo

echo; echo "--- S2 nothing outside the declared allowlist reached the remote home ---"
(cd "$R" && find . -type f ! -name '.*' ! -path './state/*' | sort)
for f in .env config/claude-account config/secondmate-harness config/project-capacity data/captain.md config/credentials/token; do
  [ -e "$R/$f" ] && echo "LEAKED: $f" || echo "kept local: $f"; done

echo; echo "--- S2b a symlink at an allowlisted path pointing at a credential ---"
meta; rm -f "$P/config/crew-harness"; ln -s "$P/.env" "$P/config/crew-harness"
relaunch ios claude default default; echo "remote config/crew-harness: $(sha "$R/config/crew-harness")"
grep -rl 'do-not-send' "$R" 2>/dev/null | sed 's/^/LEAKED secret into: /' || true; echo "secret grep in remote home done"
rm -f "$P/config/crew-harness"; hop

for mode in refuse unreachable; do
  echo; echo "--- S3 push fails ($mode), relaunch succeeds ---"
  meta; shared "line the failed push ($mode) could not deliver"
  HOP_PUSH=$mode relaunch ios codex default default; state; hop; marker
  grep -E '^harness=' "$P/state/ios.meta"
done

echo; echo "--- S4 push changes the home, then the host refuses the relaunch ---"
meta; shared 'line the still-running agent has not read'
HOP_RELAUNCH=refuse relaunch ios claude default default; state; hop; marker
grep -E '^harness=' "$P/state/ios.meta"

echo; echo "--- S4b push changes nothing, then the host refuses the relaunch ---"
rm -rf "$P/state/.secondmate-nudge-pending"; meta
HOP_RELAUNCH=refuse relaunch ios claude default default; hop; marker

echo; echo "--- S5 push fails AND the host refuses the relaunch ---"
meta; HOP_PUSH=refuse HOP_RELAUNCH=refuse relaunch ios claude default default; hop

echo; echo "--- S6 fm-secondmate-restart.sh on the remote mate ---"
rm -rf "$P/state/.secondmate-nudge-pending"; meta; shared 'line edited before the fleet restart'; : > "$P/state/ios.status"
restart() { "${E[@]}" HOP_PUSH="${HOP_PUSH:-ok}" HOP_RELAUNCH="${HOP_RELAUNCH:-ok}" FM_SPAWN_NO_GUARD=1 FM_SECONDMATE_PERSIST_POLL=1 FM_SECONDMATE_PERSIST_WAIT=30 "$CODE/bin/fm-secondmate-restart.sh" "$@" 2>&1; echo "exit=$?"; }
restart ios; state; hop
echo; echo "--- S6b restart with a failed push ---"
meta; shared 'line the restart push could not deliver'
HOP_PUSH=refuse restart ios; state; hop
echo; echo "--- S6c restart with a failed push and a refused relaunch ---"
meta; HOP_PUSH=refuse HOP_RELAUNCH=refuse restart ios; hop
