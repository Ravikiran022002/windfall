#!/usr/bin/env bash
# Run a command on the build VM over SSH and keep a log as evidence (host side).
#   tools/vm.sh <evidence-name> '<command run with sudo on the VM>'
#   tools/vm.sh -n '<command>'          # no evidence file
# Env: VM_SSH (default "builder@127.0.0.1"), VM_PORT (default 2222), VM_KEY (optional).
# Logs go to evidence/<UTC timestamp>-<name>.log, scrubbed of flag-shaped strings.
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
NAME="$1"; shift; CMD="$*"
SSHOPTS=(-p "${VM_PORT:-2222}" -o StrictHostKeyChecking=accept-new -o ServerAliveInterval=15)
[[ -n "${VM_KEY:-}" ]] && SSHOPTS+=(-i "$VM_KEY")
if [[ "$NAME" == "-n" ]]; then
    ssh "${SSHOPTS[@]}" "${VM_SSH:-builder@127.0.0.1}" "sudo bash -lc $(printf %q "$CMD")"; exit $?
fi
mkdir -p evidence
LOG="evidence/$(date -u +%Y%m%dT%H%M%SZ)-$NAME.log"
# The header must also be scrubbed: it is written directly, not through the pipe below.
# The host's hostname is deliberately not recorded at all (handoff rule 10); the VM
# target is what matters for evidence.
{ echo "# vm  : ${VM_SSH:-builder@127.0.0.1}:${VM_PORT:-2222}"
  echo "# cmd : $CMD"; echo "# utc : $(date -u)"; } | tools/scrub.sh > "$LOG"
ssh "${SSHOPTS[@]}" "${VM_SSH:-builder@127.0.0.1}" "sudo bash -lc $(printf %q "$CMD")" 2>&1 \
  | sed -u 's/\x1b\[[0-9;]*m//g' | tools/scrub.sh | tee -a "$LOG"
RC=${PIPESTATUS[0]}
echo "# exit: $RC" >> "$LOG"; echo "[evidence] $LOG (exit $RC)"
exit "$RC"
