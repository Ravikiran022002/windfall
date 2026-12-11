# Sluice — Machine Operator & Player Interaction Guide

> **Internal lab documentation (do not submit to Hack The Box).**
> This guide is split into two completely separate sections:
> - **Part A (Machine Operator Guide):** For the person hosting, importing, starting, checking, and resetting the virtual machine.
> - **Part B (Player Guide — Spoiler-Free):** For the person attacking the machine from Kali Linux or Parrot OS, just like connecting to a live Hack The Box target.
> - **Part C (Start-to-Finish Demonstration):** A complete walkthrough of launching the target VM and verifying connectivity from an attacker VM (without spoiling or executing the exploitation path).

---

## How Running Sluice Locally Compares to Hack The Box

On Hack The Box, you download an OpenVPN `.ovpn` file, connect to HTB's private lab network, spawn a dedicated instance of the target machine (HTB Dedispawn), receive its IP address, and attack it from your Kali or Parrot machine.

Locally on your own computer, you reproduce that **exact same experience** using a **Host-Only virtual network** (no OpenVPN needed):

| Aspect | On Hack The Box | Locally (This Guide) |
|---|---|---|
| Network | HTB OpenVPN tunnel (`tun0`) | VirtualBox Host-Only (`vboxnet0`) or VMware (`vmnet1`) |
| Target Internet access | None (isolated) | None (Host-Only adapter only; no NAT) |
| Target IP address | Shown on the HTB machine page | Assigned by Host-Only DHCP (found via `nmap` or `arp-scan`) |
| Resetting the box | Clicking "Reset" on HTB | Reverting to the `clean` VM snapshot |
| Player view | Only exposed network ports | Identical — only exposed network ports |

---

# Part A: Machine Operator Guide

Use this section if you are **setting up, running, checking, or resetting** the Sluice VM.

## A1. Prerequisites & Required Software

Before starting, make sure your host computer has:

1. **Hypervisor (pick one):**
   - **Oracle VirtualBox 7.0+** (recommended — this project is built and tested on VirtualBox 7.2)
   - **VMware Workstation Pro / Player** (also supports `.ova` import)
2. **Host hardware:**
   - **RAM:** At least 8 GB total on your host (2 GB for Sluice + 2–4 GB for Kali/Parrot + host OS)
   - **CPU:** Hardware virtualization enabled (`VT-x` / `AMD-V` in BIOS/UEFI); 2 vCPUs for Sluice
   - **Disk space:** ~20 GB free (15 GB virtual disk for Sluice + space for snapshots)
3. **Attacker VM:** A separate Kali Linux or Parrot OS VM (or a Linux host on the same Host-Only network) with `nmap`, `curl`, `ssh`, and a web browser.
4. **Target VM source (one of these):**
   - **Exported appliance:** `sluice.ova` (created in Phase 7 after finalization), **or**
   - **Local pre-export test clone:** A finalized clone of the `hardened` snapshot of the local `windfall` build VM (for personal H5 testing before exporting).

---

## A2. Step 1 — Create the Isolated Host-Only Network (`vboxnet0`)

VirtualBox does not create a Host-Only network by default. You only need to do this **once** on your host machine.

### Using the Command Line (Recommended)

Run these commands on your **host computer** (not inside a VM):

```bash
# 1. Create the Host-Only interface (usually named vboxnet0)
VBoxManage hostonlyif create

# 2. Assign the host gateway IP 192.168.56.1/24 to vboxnet0
VBoxManage hostonlyif ipconfig vboxnet0 --ip 192.168.56.1 --netmask 255.255.255.0

# 3. Ensure a DHCP server is enabled on vboxnet0 so Sluice gets an IP automatically at boot
#    (VirtualBox usually pre-creates HostInterfaceNetworking-vboxnet0, so fall back to modify)
VBoxManage dhcpserver add \
  --interface=vboxnet0 \
  --server-ip=192.168.56.100 \
  --netmask=255.255.255.0 \
  --lower-ip=192.168.56.101 \
  --upper-ip=192.168.56.254 \
  --enable \
|| VBoxManage dhcpserver modify \
  --interface=vboxnet0 \
  --server-ip=192.168.56.100 \
  --netmask=255.255.255.0 \
  --lower-ip=192.168.56.101 \
  --upper-ip=192.168.56.254 \
  --enable
```

**What these commands do:**
- `hostonlyif create` creates a private virtual switch (`vboxnet0`) visible only to your host and VMs attached to it.
- `ipconfig` gives your host the address `192.168.56.1` on that switch.
- `dhcpserver add ... || dhcpserver modify ...` enables VirtualBox's built-in DHCP server (`192.168.56.101`–`192.168.56.254`). Because VirtualBox commonly pre-creates `HostInterfaceNetworking-vboxnet0` even before `vboxnet0` exists, `add` may report that the server already exists; the `|| modify` fallback updates and enables it cleanly.

**Verify it worked:**
```bash
VBoxManage list hostonlyifs
VBoxManage list dhcpservers
```
**Expected output:** `Name: vboxnet0`, `IPAddress: 192.168.56.1`, `Status: Up`, and a DHCP server entry with `Enabled: Yes`.

*(If you prefer the VirtualBox GUI: open **File → Tools → Network Manager → Host-only Networks → Create**, set IPv4 Address `192.168.56.1` / Mask `255.255.255.0`, and check **Enable Server** under the **DHCP Server** tab.)*

*(VMware Workstation users: `vmnet1` is already configured as Host-Only with DHCP by default. Verify under **Edit → Virtual Network Editor**.)*

---

## A3. Step 2 — Import & Configure the Target VM

### Option 1: Importing `sluice.ova` (Standard Deployment)

**Via CLI:**
```bash
# Import the OVA into VirtualBox as a VM named "sluice"
VBoxManage import /path/to/sluice.ova --vsys 0 --vmname sluice

# Verify hardware settings match HTB limits (2048 MB RAM, 2 CPUs, 1 NIC)
VBoxManage showvminfo sluice | grep -E 'Memory size|Number of CPUs|NIC '

# Attach Adapter 1 to the isolated Host-Only network (vboxnet0) — NO NAT
VBoxManage modifyvm sluice --nic1 hostonly --hostonlyadapter1 vboxnet0

# Ensure Adapters 2–8 are disabled
for n in 2 3 4 5 6 7 8; do
  VBoxManage modifyvm sluice --nic"$n" none
done

# Take a "clean" snapshot BEFORE ever booting the VM (used for resets)
VBoxManage snapshot sluice take clean \
  --description "Pristine imported state for clean resets"
```

**Via VirtualBox GUI:**
1. Click **File → Import Appliance**, choose `sluice.ova`, and click **Finish**.
2. Select `sluice` → **Settings → System**: confirm **2048 MB RAM** and **2 CPUs**.
3. Go to **Settings → Network → Adapter 1**: set **Attached to: Host-only Adapter** and **Name: `vboxnet0`**. Confirm Adapters 2–4 are unchecked.
4. Click **Snapshots → Take** and name it `clean` **before starting the VM**.

### Option 2: Testing Locally Before Export (Cloning `hardened`)

If you are the author testing before exporting `sluice.ova` (gate H5), clone the `hardened` snapshot so you never modify your build VM:

```bash
# 1. Clone the powered-off "hardened" snapshot
VBoxManage clonevm windfall --snapshot hardened --name sluice-solve --register

# 2. Finalize the clone (removes builder account, build repo, and logs)
#    (Follow handoff/ROADMAP.md H5.1: start with NAT, run 04-finalize.sh, wait for poweroff)

# 3. Remove build port forwards and switch NIC 1 to Host-Only (vboxnet0)
VBoxManage modifyvm sluice-solve --natpf1 delete ssh || true
VBoxManage modifyvm sluice-solve --natpf1 delete http || true
VBoxManage modifyvm sluice-solve --nic1 hostonly --hostonlyadapter1 vboxnet0

# 4. Take a "clean" snapshot BEFORE playing
VBoxManage snapshot sluice-solve take clean \
  --description "Finalized clone ready for clean play and reset"
```

---

## A4. Starting, Stopping, Restarting, and Resetting the Machine

Replace `sluice` with `sluice-solve` if you are using a local test clone.

### Start the Machine (Headless — Just Like HTB)
```bash
VBoxManage startvm sluice --type headless
```
- **What it does:** Boots Sluice in the background without opening a console window (so you aren't tempted to log in locally).
- **Expected output:** `Waiting for VM "sluice" to power on... VM "sluice" has been successfully started.`
- **Wait ~60 seconds** for Linux, PostgreSQL, Windmill, HAProxy, and SSH to finish starting.

### Check Running Status
```bash
VBoxManage list runningvms
```
- **Expected output:** `"sluice" {<uuid>}`

### Graceful Stop (Power Off)
```bash
VBoxManage controlvm sluice acpipowerbutton
```
- **What it does:** Sends a clean shutdown signal to Ubuntu. Wait ~15 seconds and verify it is no longer listed in `VBoxManage list runningvms`.
- **If it hangs or is unresponsive (hard power off):**
  ```bash
  VBoxManage controlvm sluice poweroff
  ```
- **Warning:** Do **not** use "Save the machine state" (`savestate`) when resetting or handing the VM to another player — saved state preserves dirty RAM and disk files.

### Restart (Reboot Only — Clears RAM, Keeps Disk Changes)
```bash
VBoxManage controlvm sluice reset
```
- **When to use:** To test reboot persistence or recover in-memory state (for example, after running a kernel privilege-escalation step). Wait ~60 seconds after reset for services to come back up.

### Complete Reset (Canonical — Restores Pristine State for Another Player)

A reboot alone does **not** remove files, SSH keys, or changes a player wrote to disk. To give yourself or another person a 100% fresh lab:

```bash
# 1. Power off the VM if it is running
VBoxManage controlvm sluice poweroff 2>/dev/null || true

# 2. Revert to the pristine "clean" snapshot
VBoxManage snapshot sluice restore clean

# 3. Boot fresh
VBoxManage startvm sluice --type headless
```
- **Expected output:** `Restoring snapshot 'clean' ... 100%` followed by `VM "sluice" has been successfully started.`

---

## A5. Finding the Target IP & Verifying Health (Without Logging In)

Never log in to the VM console to check its IP or services — check everything externally from your host or attacker VM.

### Step 1: Find the Target IP Address

**Method 1 — From VirtualBox DHCP leases (fastest, host side):**
```bash
VBoxManage dhcpserver findlease --interface=vboxnet0 \
  --mac-address="$(VBoxManage showvminfo sluice --machinereadable | awk -F'"' '/^macaddress1=/{print $2}')"
```
Look for the `IP Address:` line (e.g., `192.168.56.101`).

**Method 2 — Network ping sweep (works on VirtualBox and VMware):**
```bash
nmap -sn 192.168.56.0/24
```
Look for a live host other than `.1` (your host) and `.100` (VirtualBox DHCP server) — typically `192.168.56.101` or `192.168.56.102`.

### Step 2: Operator Pre-Flight Health Check

Wait ~60 seconds after booting, then run these three commands from your host (replacing `<TARGET_IP>` with the IP you found):

```bash
# 1. Confirm ONLY TCP ports 22 and 80 are exposed externally
nmap -Pn -p- --min-rate 1000 <TARGET_IP>

# 2. Confirm HTTP on bare IP redirects (301) to http://sluice.htb/
curl -sI http://<TARGET_IP>/

# 3. Confirm the web application responds through the vhost header
curl -sI -H "Host: sluice.htb" http://<TARGET_IP>/
```

**What healthy output looks like:**
1. `nmap` reports **only** `22/tcp open ssh` and `80/tcp open http` (no port 8000, no port 5432, no other open ports).
2. `curl -sI http://<TARGET_IP>/` returns `HTTP/1.1 301 Moved Permanently` with `location: http://sluice.htb/`.
3. `curl -sI -H "Host: sluice.htb" http://<TARGET_IP>/` returns `HTTP/1.1 200 OK` (not `503 Service Unavailable`).

If all three pass, the machine is healthy and ready for the player!

---

# Part B: Player Guide (100% Spoiler-Free)

Use this section if you are **playing the machine** from Kali Linux or Parrot OS. No vulnerabilities, credentials, or internal services are disclosed here.

## B1. Connecting Your Kali Linux or Parrot OS VM

Unlike Hack The Box (where you run `sudo openvpn lab.ovpn`), a local lab connects your attacker VM directly to the target's Host-Only virtual network.

### Configure Your Attacker VM's Network Adapters
1. Shut down your Kali or Parrot VM.
2. Open its VM settings in VirtualBox (or VMware):
   - **Adapter 1:** Leave as **NAT** (optional, if you want Internet access on Kali/Parrot to download wordlists or tools).
   - **Adapter 2:** Enable it and set **Attached to: Host-only Adapter**, **Name: `vboxnet0`** (VMware: **Host-only / `vmnet1`**).
3. Boot Kali or Parrot and verify you have an IP in the `192.168.56.0/24` subnet:
   ```bash
   ip -br a
   ```
   **Expected output:** One interface (e.g., `eth1` or `enp0s8`) showing `UP` with an address like `192.168.56.102/24`.

*(Note: You do **not** need OpenVPN when playing locally. If you are currently connected to an HTB VPN, disconnect it first so routes don't conflict.)*

---

## B2. Discovering the Target IP & Verifying Connectivity

From your Kali or Parrot terminal:

```bash
# Discover live hosts on the Host-Only subnet
sudo arp-scan --interface=eth1 --localnet
# (Alternative if you don't have arp-scan:)
nmap -sn 192.168.56.0/24
```

Ignore `.1` (host), `.100` (DHCP server), and your own Kali/Parrot IP. The remaining IP is your target (e.g., `192.168.56.101`).

Verify basic reachability:
```bash
ping -c 3 <TARGET_IP>
```
**Expected output:** `3 packets transmitted, 3 received, 0% packet loss`.

---

## B3. Discovering & Interacting with Exposed Services

Start just like any Hack The Box machine:

```bash
# Scan TCP ports and fingerprint service versions
nmap -sC -sV -p- --min-rate 1000 <TARGET_IP>
```

When you probe port 80 (via `curl -I http://<TARGET_IP>/` or your browser), you will see a redirect to a `.htb` hostname. Add that hostname to `/etc/hosts` on your Kali/Parrot VM:

```bash
# Replace <TARGET_IP> and <discovered-hostname> with what you observed
echo "<TARGET_IP>  <discovered-hostname>" | sudo tee -a /etc/hosts
```

Verify name resolution and open the web application in Firefox/Chromium:
```bash
curl -I http://<discovered-hostname>/
```
From this point on, you have the exact same starting point as a live Hack The Box Easy Linux machine. Your goal is to obtain `user.txt` and `root.txt`.

---

## B4. Requesting a Reset During Play

If you accidentally break a service or want to start fresh from zero:
- Ask the operator (or follow **Part A, §A4 Complete Reset**) to revert the VM to the `clean` snapshot and boot it again.
- After a reset, check whether the target's DHCP IP changed (`nmap -sn 192.168.56.0/24`) and update `/etc/hosts` if needed.

---

# Part C: Complete Start-to-Finish Launch & Connection Demonstration (Illustrative)

This demonstration shows the **exact command sequence** for starting the target VM on the host and connecting to it from a separate Kali/Parrot attacker VM — stopping cleanly at service readiness (no exploitation steps).

> **Note:** The `Example output:` blocks below are **illustrative** (not live captures from this host, where `vboxnet0` has not yet been created). Your imported VM will have a freshly generated UUID and may receive a different IP in `192.168.56.101`–`254`.

### 1. On the Host (Operator)

```bash
# Restore clean snapshot and boot Sluice headless
VBoxManage controlvm sluice poweroff 2>/dev/null || true
VBoxManage snapshot sluice restore clean
VBoxManage startvm sluice --type headless
# Example output:
#   Restoring snapshot 'clean' (...)
#   0%...10%...20%...30%...40%...50%...60%...70%...80%...90%...100%
#   Waiting for VM "sluice" to power on...
#   VM "sluice" has been successfully started.

# Wait ~60 seconds for boot + services
sleep 60

# Verify VM is running
VBoxManage list runningvms
# Example output:
#   "sluice" {<imported-vm-uuid>}
```

### 2. On Kali Linux / Parrot OS (Player)

```bash
# Step 1: Confirm attacker VM is on the 192.168.56.0/24 Host-Only network
ip -br a
# Example output:
#   lo     UNKNOWN  127.0.0.1/8
#   eth0   UP       10.0.2.15/24        (NAT - Internet)
#   eth1   UP       192.168.56.102/24   (Host-Only - Lab)

# Step 2: Discover the target IP
nmap -sn 192.168.56.0/24
# Example output:
#   Nmap scan report for 192.168.56.1
#   Nmap scan report for 192.168.56.100
#   Nmap scan report for 192.168.56.101   <-- Target VM
#   Nmap scan report for 192.168.56.102   <-- Attacker VM

# Step 3: Verify exposed ports
nmap -Pn -p 22,80 192.168.56.101
# Example output:
#   PORT   STATE SERVICE
#   22/tcp open  ssh
#   80/tcp open  http

# Step 4: Probe HTTP and observe the .htb redirect
curl -sI http://192.168.56.101/
# Example output:
#   HTTP/1.1 301 Moved Permanently
#   content-length: 0
#   location: http://sluice.htb/

# Step 5: Map the discovered hostname in /etc/hosts
echo "192.168.56.101  sluice.htb" | sudo tee -a /etc/hosts

# Step 6: Verify the web app loads over the vhost
curl -sI http://sluice.htb/
# Example output:
#   HTTP/1.1 200 OK
#   ...
```

At this point, opening `http://sluice.htb/` in your browser displays the application sign-in page, and the lab is ready to play.

---

# Part D: Common Errors & Troubleshooting

| Symptom | Likely Cause | Diagnostic Command | How to Fix |
|---|---|---|---|
| **Target gets no IP address** (`nmap -sn` shows only `.1`, `.100`, and attacker) | VirtualBox Host-Only DHCP server is disabled or missing, or target NIC is not on `vboxnet0` | `VBoxManage list dhcpservers` and `VBoxManage showvminfo sluice \| grep "NIC 1"` | Enable DHCP on `vboxnet0` (Part A, §A2), confirm NIC 1 is `hostonly` on `vboxnet0`, then reboot Sluice. |
| **HTTP returns `503 Service Unavailable`** | The VM just booted and the backend web service is still initializing (takes ~30–60 s on 2 GB RAM) | Wait 30 s and retry `curl -sI -H "Host: sluice.htb" http://<TARGET_IP>/` | Wait a full 60 s after boot. If still 503 after 2 minutes, revert to `clean` snapshot and restart. |
| **Browser says "Server Not Found" for `sluice.htb`** | `/etc/hosts` entry is missing, has a typo, or points to an old IP after a reset | `grep sluice /etc/hosts` and `ping -c 1 sluice.htb` | Update `/etc/hosts` on Kali/Parrot with the current `<TARGET_IP> sluice.htb`. |
| **Browser redirects in a loop or shows blank page on bare IP** | Accessing `http://<TARGET_IP>/` without `/etc/hosts` configured | `curl -sI http://<TARGET_IP>/` | Expected behavior! Bare IP returns `301` → `http://sluice.htb/`. Add `sluice.htb` to `/etc/hosts` and browse to `http://sluice.htb/`. |
| **`VBoxManage startvm` fails with VT-x / KVM conflict** | Another hypervisor (KVM/QEMU) is holding hardware virtualization on Linux | `lsmod \| grep kvm` | Stop running KVM/QEMU VMs (`sudo modprobe -r kvm_intel` or `kvm_amd`) before starting VirtualBox. |
| **Attacker VM cannot ping target** | Attacker VM is only on NAT (`10.0.2.0/24`) and has no `vboxnet0` adapter | `ip -br a` on Kali/Parrot | Add Adapter 2 as Host-Only (`vboxnet0`) on Kali/Parrot (Part B, §B1) and bring it up (`sudo dhclient eth1`). |
| **VM stuck in `aborted` state** | Host crashed or VM was killed abruptly | `VBoxManage showvminfo sluice \| grep State` | Run the Complete Reset sequence (`snapshot sluice restore clean`, then `startvm --type headless`). |
