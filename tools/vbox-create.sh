#!/usr/bin/env bash
# Create the Windfall BUILD VM in VirtualBox (host side). Untested in CI: needs VirtualBox 7.x.
#   tools/vbox-create.sh /path/to/ubuntu-24.04.x-live-server-amd64.iso
# Result: VM "windfall" (2 GB, 2 vCPU, 15 GB, ONE NIC = NAT with 127.0.0.1:2222->22,
# 127.0.0.1:8080->80), ISO attached. Then a HUMAN installs Ubuntu (see handoff/ROADMAP.md T3.2).
set -euo pipefail
ISO="${1:?usage: $0 ubuntu-24.04-live-server-amd64.iso}"
VM="${VM_NAME:-windfall}"
[[ -f "$ISO" ]] || { echo "ISO not found: $ISO"; exit 1; }
command -v VBoxManage >/dev/null || { echo "VBoxManage not found"; exit 1; }
VBoxManage showvminfo "$VM" &>/dev/null && { echo "VM $VM already exists"; exit 1; }

VBoxManage createvm --name "$VM" --ostype Ubuntu_64 --register
CFG="$(dirname "$(VBoxManage showvminfo "$VM" --machinereadable | sed -n 's/^CfgFile="\(.*\)"/\1/p')")"
VBoxManage modifyvm "$VM" --memory 2048 --cpus 2 --firmware bios --graphicscontroller vmsvga \
    --nic1 nat --nictype1 82540EM --cableconnected1 on \
    --natpf1 "ssh,tcp,127.0.0.1,2222,,22" --natpf1 "http,tcp,127.0.0.1,8080,,80"
VBoxManage modifyvm "$VM" --audio-enabled off 2>/dev/null || VBoxManage modifyvm "$VM" --audio none
VBoxManage createmedium disk --filename "$CFG/$VM.vdi" --size 15360 --format VDI
VBoxManage storagectl "$VM" --name SATA --add sata --controller IntelAhci
VBoxManage storageattach "$VM" --storagectl SATA --port 0 --device 0 --type hdd --medium "$CFG/$VM.vdi"
VBoxManage storagectl "$VM" --name IDE --add ide
VBoxManage storageattach "$VM" --storagectl IDE --port 0 --device 0 --type dvddrive --medium "$ISO"
VBoxManage showvminfo "$VM" | grep -E '^(Memory size|Number of CPUs|NIC 1)'
echo "Created $VM. Start it with: VBoxManage startvm $VM --type gui   (human installs Ubuntu)"
