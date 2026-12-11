# Sluice — build, deploy, reset, troubleshoot

> **Beginner-friendly Operator & Player Guide:** For step-by-step instructions on
> importing the OVA, configuring `vboxnet0`, connecting from Kali/Parrot, starting,
> stopping, resetting, and verifying connectivity, see
> [docs/OPERATOR-AND-PLAYER-GUIDE.md](OPERATOR-AND-PLAYER-GUIDE.md).

> Developer build reference. Internal document — do not submit to HTB.

## 1. Requirements

| | |
|---|---|
| Hypervisor | VMware Workstation or VirtualBox (HTB import formats) |
| Build VM | Ubuntu **24.04.x Server**, minimal install, **2 GB RAM, 2 vCPU, ≤ 15 GB disk** |
| Network during build | Internet (Ubuntu archive + github.com for the Windmill release binary) |
| Attacker VM | Any Linux (Kali/Parrot) on the same host-only network |

## 2. Build (on the build VM, as root)

Copy the repository to the VM, e.g. `/root/windfall-build` (on a minimized install,
which has no `rsync`, use `tar` over SSH: see handoff/ROADMAP.md T4.1). The commands
below use `make`; a minimized install has no `make` either, so run the equivalent
`sudo bash build/<NN>-<stage>.sh` instead, and don't install `make` on the build VM.

```bash
cd /root/windfall-build
sudo make kernel        # pass 1: installs and pins the target kernel
sudo reboot
sudo make kernel        # pass 2: removes every other kernel
sudo make provision     # COPY /root/.windfall-credentials OFF THE VM afterwards
sudo make seed
```

Take snapshot **`built`** now. Then harden, reboot and verify (below), take snapshot
**`hardened`**, and solve a *clone* of `hardened` yourself (§4) before finalizing,
so you play the configuration that ships. Then:

```bash
sudo make harden
sudo reboot
sudo make verify        # must end with "0 failed"
sudo make finalize      # wipes creds/logs/repo and powers off
```

Do not boot the VM again. Export it (File → Export Appliance / OVF) and keep a
snapshot named **`clean`** in your local copy.

Optional, before building: `make lint` and `make test-local` (needs root, haproxy,
openssh-server, jq, python3; safe in a throwaway container).

## 3. Start / stop / reset

| Action | How |
|---|---|
| Start | Power on. Services start at boot: `haproxy`, `windmill`, `postgresql`, `ssh`. Allow ~60 s for Windmill. |
| Stop | Power off from the hypervisor (do not log in). |
| **Reset (canonical)** | Revert to the **`clean`** snapshot. This is how HTB resets a machine. |
| Partial reset | A reboot clears in-memory state but **not** files players left on disk. Use the snapshot. |
| Re-test after changes | Revert to **`built`**, change, then `harden → reboot → verify → finalize` again. |

## 4. Reproduce the HTB player view locally

1. Put the box and your attacker VM on one **host-only** network (e.g. VirtualBox
   `vboxnet0`). No NAT on the box: HTB machines have no Internet.
2. Find the box IP from your DHCP server or an `nmap -sn` sweep. Do not log in to the box.
3. From the attacker VM, treat the box as an unknown HTB target: start from `nmap`.
4. Add whatever host name you discover to `/etc/hosts` on the attacker VM.

Players reach the box only on the ports and names HTB exposes. Your attacker VM sees
exactly what an HTB VPN user sees, with the differences in §6.

## 5. Troubleshooting

| Symptom | Check |
|---|---|
| `make provision` stops at the kernel check | Run `make kernel` twice with a reboot; `uname -r` must equal `TARGET_KERNEL` in `build/config.env`. |
| `make kernel` cannot install the kernel | `apt-cache policy linux-image-6.8.0-111-generic`. If the archive dropped it, set `TARGET_KERNEL` to the highest `6.8.0-<117` ABI that `apt-cache pkgnames linux-image-6.8.0-` lists. |
| Windmill binary download fails | Open the GitHub release page for the version in `config.env`, fix `WM_ASSET`. Then pin `WM_SHA256`. |
| `make seed` fails on an API call | It prints the HTTP status and body. Check the endpoint in Windmill's OpenAPI spec for that version (`/api/openapi.yaml` on the running instance) and fix the call. Do **not** add `|| true`. |
| `make seed` says the default login STILL works | Never ship. Change the password in the Windmill UI (user settings) and delete the account in instance settings, then re-run `make seed`. |
| Windmill not responding | `journalctl -u windmill -n 100`; `systemctl status postgresql`; memory: `systemctl show windmill -p MemoryCurrent`. |
| `verify` FAIL on listeners | `ss -tlnp` — something other than sshd/HAProxy is listening publicly. |
| `verify` FAIL on SUID allowlist | It prints the extra file. Find its package (`dpkg -S`) and remove it, or justify and add it to `build/lib/suid-allowlist.txt`. |
| No network after harden reboot | The box needs a DHCP server on its NIC; `ip a` should show `eth0`. Check `/etc/network/interfaces` and `systemctl status networking`. |
| UI shows a blank page via IP | Expected: IP access redirects to the box's domain. Add it to the attacker's `/etc/hosts`. |

## 6. Local vs HTB production — known differences

| Area | Local | HTB | Consequence |
|---|---|---|---|
| Hypervisor / NIC model | yours | HTB's | Handled by `eth0` naming; verify after import (HTB QA). |
| Instance sharing | single player | dedicated per-player (HTB Dedispawn, Jan 2026) | Each player gets an isolated instance; `ENABLE_PAGECACHE_HEAL=0` (H0.4). |
| Reset | your snapshot | HTB reverts on schedule / vote | Same mechanism. |
| Network | host-only | VPN, many players | Brute-force / scanning load is HTB's concern; nothing on the box rate-limits. |
| Flags | static from build | rotated by HTB | Irrelevant to the path. |
| Clock | host-synced | HTB-synced | Windmill schedules use UTC. |
| Outbound Internet | none (if host-only) | none | Players bring their own tools. |
