#!/usr/bin/env bash
# Import-and-boot test of the EXPORTED image, as HTB would receive it (host side).
#   tools/import-test.sh windfall.ova [hostonly-if]     (default vboxnet0)
# Checks from OUTSIDE only, with no login and no exploitation: DHCP lease, open ports,
# redirect, SSH auth methods, app up, survives reboot. Deletes the test VM at the end
# unless KEEP=1. Needs VirtualBox 7.x, nmap, curl, ssh. Untested in CI.
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
OVA="${1:?usage: $0 image.ova [hostonly-if]}"; HIF="${2:-vboxnet0}"
VM="windfall-importtest"; NET="${NET_CIDR:-192.168.56.0/24}"
. build/config.env
PASS=0; FAIL=0
t() { local d="$1"; shift; if "$@" >/dev/null 2>&1; then echo "PASS  $d"; PASS=$((PASS+1)); else echo "FAIL  $d"; FAIL=$((FAIL+1)); fi; }

VBoxManage showvminfo "$VM" &>/dev/null && { VBoxManage controlvm "$VM" poweroff 2>/dev/null; sleep 3; VBoxManage unregistervm "$VM" --delete; }
VBoxManage import "$OVA" --vsys 0 --vmname "$VM" >/dev/null || { echo "import failed"; exit 1; }
VBoxManage modifyvm "$VM" --nic1 hostonly --hostonlyadapter1 "$HIF" --macaddress1 auto
MAC="$(VBoxManage showvminfo "$VM" --machinereadable | sed -n 's/^macaddress1="\(.*\)"/\1/p' | sed 's/../&:/g; s/:$//' | tr 'A-F' 'a-f')"
t "imported VM has 2048 MB / 2 vCPU" bash -c "VBoxManage showvminfo $VM --machinereadable | grep -q '^memory=2048' && VBoxManage showvminfo $VM --machinereadable | grep -q '^cpus=2'"

boot_and_find() {
    VBoxManage startvm "$VM" --type headless >/dev/null
    IP=""
    for _ in $(seq 1 36); do   # up to 3 minutes
        sleep 5
        IP="$(nmap -sn -n "$NET" -oG - 2>/dev/null | awk '/Up$/{print $2}' | while read -r a; do
              ip neigh show "$a" 2>/dev/null | grep -qi "$MAC" && echo "$a"; done | head -1)"
        [[ -n "$IP" ]] && break
    done
}
boot_and_find
t "box obtained a DHCP lease on $HIF (MAC $MAC)" test -n "$IP"
[[ -z "$IP" ]] && { echo "No IP — see handoff/TROUBLESHOOTING.md §Networking"; exit 1; }
echo "box IP: $IP"
for _ in $(seq 1 24); do curl -s -o /dev/null -m 3 "http://$IP/" && break; sleep 5; done

check_box() {
    t "[$1] open TCP ports are exactly 22,80" bash -c "[[ \$(nmap -Pn -n -p- --min-rate 2000 $IP -oG - | grep -o '[0-9]*/open' | cut -d/ -f1 | sort -n | tr '\n' ,) == 22,80, ]]"
    t "[$1] http://IP/ redirects to http://$BOX_FQDN/" bash -c "curl -s -D - -o /dev/null http://$IP/ | grep -qi '^location: http://$BOX_FQDN/'"
    t "[$1] app answers on the vhost (/api/version)" bash -c "curl -sf -m 10 -H 'Host: $BOX_FQDN' http://$IP/api/version | grep -q '$WM_VERSION'"
    t "[$1] SSH offers publickey only" bash -c "ssh -o BatchMode=yes -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o PreferredAuthentications=none nobody@$IP 2>&1 | grep -q 'Permission denied (publickey)'"
}
check_box boot1
VBoxManage controlvm "$VM" acpipowerbutton; sleep 30; VBoxManage controlvm "$VM" poweroff 2>/dev/null; sleep 3
boot_and_find; for _ in $(seq 1 24); do curl -s -o /dev/null -m 3 "http://$IP/" && break; sleep 5; done
check_box boot2

[[ "${KEEP:-0}" == 1 ]] || { VBoxManage controlvm "$VM" poweroff 2>/dev/null; sleep 3; VBoxManage unregistervm "$VM" --delete; }
echo; echo "import test: $PASS passed / $FAIL failed"
[[ $FAIL -eq 0 ]]
