#!/usr/bin/env bash
# P6 steps 1-2 (host side): fresh build from the `base` snapshot on the current commit.
#
# Stops BEFORE harden so that stage can be watched on its own. Lives in tools/ rather
# than a scratch dir so it survives session cleanup and is reviewable.
#   tools/p6-build.sh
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
copy() { tar -czf - --exclude=.git --exclude=evidence --exclude=__pycache__ . \
    | "${SSH[@]}" 'rm -rf ~/windfall && mkdir -p ~/windfall && tar -xzf - -C ~/windfall && echo COPY_OK'; }

COMMIT="$(git rev-parse --short HEAD)"
# Only the SOURCE has to be committed. evidence/ is this script's own OUTPUT, so
# including it made the check self-defeating: p6-build.sh writes logs as it runs, so
# by the time p6-harden.sh started the tree was guaranteed dirty and it refused to
# harden a perfectly good build.
[[ -z "$(git status --porcelain -- ':!evidence')" ]] \
    || { echo "source tree is dirty (evidence/ excluded); commit first"; git status --short -- ':!evidence'; exit 1; }

step "P6.1 restore base — the exported image must come from ONE clean run (commit $COMMIT)"
VBoxManage controlvm "$VM" poweroff 2>/dev/null
for _ in $(seq 1 12); do sleep 3
  [[ "$(VBoxManage showvminfo "$VM" | awk '/^State/{print $2}')" == "powered" ]] && break; done
VBoxManage snapshot "$VM" restore base || exit 1
VBoxManage startvm "$VM" --type headless || exit 1
wait_ssh || exit 1
echo ">>> clean base check (expect pre-downgrade kernel, no developer, services inactive):"
"${SSH[@]}" 'uname -r; id developer 2>&1 | head -1; systemctl is-active windmill haproxy 2>&1 | tr "\n" " "; echo'

step "P6.2 copy repo"
copy || exit 1
# Stamp the provenance on the VM (.git is not copied). p6-harden.sh reads this so the
# snapshot records the commit the image was BUILT from, even if the branch moves on
# during the build. Outside build/, so it does not affect the tree checksum.
"${SSH[@]}" "printf '%s\n' '$COMMIT' > ~/windfall/.build-commit" || exit 1
"${SSH[@]}" 'grep -E "^BOX_NAME|^ENABLE_PAGECACHE_HEAL" ~/windfall/build/config.env'

step "P6.2 kernel pass 1"
tools/vm.sh p6-kernel1 'cd ~builder/windfall && bash build/00-kernel.sh' || exit 1
tools/vm.sh -n 'reboot' >/dev/null 2>&1; wait_ssh || exit 1

step "P6.2 kernel pass 2"
tools/vm.sh p6-kernel2 'cd ~builder/windfall && bash build/00-kernel.sh && uname -r && ls /boot/vmlinuz-* | wc -l' || exit 1
tools/vm.sh -n 'reboot' >/dev/null 2>&1; wait_ssh || exit 1

step "P6.2 provision"
tools/vm.sh p6-provision 'cd ~builder/windfall && bash build/01-provision.sh' || exit 1

step "P6.2 credentials off the VM (never into the repo)"
mkdir -p ~/windfall-secrets && chmod 700 ~/windfall-secrets
"${SSH[@]}" 'sudo cat /root/.windfall-credentials' > ~/windfall-secrets/credentials.txt \
  && chmod 600 ~/windfall-secrets/credentials.txt \
  && echo ">>> credentials stored off-repo ($(wc -l < ~/windfall-secrets/credentials.txt) lines, mode 600)"

step "P6.2 seed (first clean run with the I-25 queue retry)"
tools/vm.sh p6-seed 'cd ~builder/windfall && bash build/02-seed-windmill.sh' || exit 1

step "P6.2 pre-harden sanity"
tools/vm.sh p6-preharden-sanity 'hostname; curl -s -m5 -H "Host: sluice.htb" http://127.0.0.1/api/version; echo;
echo "--- front end ---"; systemctl is-active haproxy; echo "nginx installed: $(dpkg -s nginx-common 2>/dev/null | grep -c "^Status: install ok installed")";
echo "--- heal timer must be ABSENT (ENABLE_PAGECACHE_HEAL=0) ---"; systemctl list-timers --all --no-pager | grep -c pagecache-heal;
echo "--- listeners ---"; ss -ltnH | awk "{print \$4}" | sort -u' || exit 1

echo; echo ">>> P6 BUILD COMPLETE on $COMMIT — ready for harden"
