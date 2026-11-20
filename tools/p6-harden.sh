#!/usr/bin/env bash
# P6 steps 3-7 (host side): harden -> reboot -> verify -> reboot -> verify -> snapshot.
#
# Run only after tools/p6-build.sh has printed "P6 BUILD COMPLETE". Split from the
# build driver on purpose: 03-harden.sh has never executed anywhere, so its first run
# is watched on its own rather than buried in a 40-minute build log.
#
# Verify must report "0 failed" on BOTH boots. That is the proof obligation for the
# allowed pre-harden failures I-13/I-14/I-15/I-17 (tools/preharden-allowed-fails.txt);
# if any still fails, those entries were wrong and the log says so.
#
# Does NOT finalize and does NOT run the public tool: step 5a needs a host-side clone
# and a hosts entry, which is a separate, owner-approved action (hard rule 9).
#   tools/p6-harden.sh
# Env: VM_NAME (default windfall), VM_KEY (default ~/.ssh/windfall_build).
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
VM="${VM_NAME:-windfall}"
export VM_KEY="${VM_KEY:-$HOME/.ssh/windfall_build}"
SSH=(ssh -p 2222 -i "$VM_KEY" -o BatchMode=yes -o ConnectTimeout=4 -o StrictHostKeyChecking=no builder@127.0.0.1)

wait_ssh() { local i; for i in $(seq 1 48); do sleep 5
    "${SSH[@]}" true 2>/dev/null && { echo ">>> ssh up after $((i*5))s"; return 0; }; done
    echo ">>> SSH DID NOT COME BACK"; return 1; }
step() { echo; echo "================= $* ================="; }
# Verify's own exit status is the gate; vm.sh preserves it. A non-zero exit means at
# least one check failed, and that must stop the run rather than be reported as fine.
settled() { # the VM must be past boot before verify runs: a 20s-old box fails checks
            # that would pass a minute later (session 3 produced a bogus 50/26 that way)
    local i up
    for i in $(seq 1 24); do
        up="$("${SSH[@]}" 'cut -d. -f1 /proc/uptime' 2>/dev/null)"
        [[ -n "$up" && "$up" -ge 90 ]] && { echo ">>> uptime ${up}s - settled"; return 0; }
        sleep 10
    done
    echo ">>> VM never reported 90s of uptime"; return 1
}

COMMIT="$(git rev-parse --short HEAD)"
[[ -z "$(git status --porcelain)" ]] || { echo "working tree is dirty; commit first"; exit 1; }
echo ">>> hardening the build made from commit $COMMIT"

step "P6.3 harden — FIRST EXECUTION ANYWHERE (I-13/14/15/17/21 all run for real here)"
tools/vm.sh p6-harden 'cd ~builder/windfall && bash build/03-harden.sh' || exit 1

step "P6.4 reboot 1 (NIC renaming and ifupdown only take effect on the next boot)"
tools/vm.sh -n 'reboot' >/dev/null 2>&1; wait_ssh || exit 1
settled || exit 1

step "P6.5 verify, boot 1 — must be 0 failed"
tools/vm.sh p6-verify-boot1 'cd ~builder/windfall && bash build/verify.sh' || {
    echo ">>> VERIFY FAILED ON BOOT 1 — stopping. Do not snapshot, do not weaken a check."
    exit 1; }

step "P6.6 reboot 2 — verify must be reproducible, not a one-off"
tools/vm.sh -n 'reboot' >/dev/null 2>&1; wait_ssh || exit 1
settled || exit 1

step "P6.6 verify, boot 2 — must be 0 failed again"
tools/vm.sh p6-verify-boot2 'cd ~builder/windfall && bash build/verify.sh' || {
    echo ">>> VERIFY FAILED ON BOOT 2 — stopping."; exit 1; }

step "P6.6 no failed units after two boots"
tools/vm.sh p6-failed-units 'systemctl --failed --no-pager; echo "---"; uname -r; hostname' || exit 1

step "P6.7 power off cleanly and snapshot hardened (NOT finalized)"
"${SSH[@]}" 'sudo systemctl poweroff' 2>/dev/null
for _ in $(seq 1 20); do sleep 3
  [[ "$(VBoxManage showvminfo "$VM" | awk '/^State/{print $2}')" == "powered" ]] && break; done
[[ "$(VBoxManage showvminfo "$VM" | awk '/^State/{print $2}')" == "powered" ]] \
  || { echo ">>> VM did not power off; refusing to snapshot a running VM"; exit 1; }
VBoxManage snapshot "$VM" take hardened \
  --description "Hardened, verified 0 failed on two boots, commit $COMMIT. NOT finalized: builder account and build repo still present. H5 clones this and finalizes the clone." \
  || exit 1
VBoxManage snapshot "$VM" list

echo; echo ">>> P6 HARDEN COMPLETE on $COMMIT — snapshot 'hardened' taken"
echo ">>> still outstanding: step 5a (unmodified public tool, needs a host clone + hosts entry)"
