# Machine facts — reference sheet

**This is not your write-up and must not be pasted into one.**

HTB prohibits AI-generated content, documentation and write-ups, and states that using
AI tooling to produce them leads to immediate rejection (see `docs/HTB-REQUIREMENTS.md`
§8). This sheet is an AI-assisted factual index of what the build configures. Use it
to check facts against your running VM, then write every section of
`Machine-Writeup-Template.md` yourself, from your own solve, in your own words.

---

## Identity

| Field | Value |
|---|---|
| Machine name / hostname | `windfall` (see QA-01 before keeping this name) |
| Domain | `windfall.htb` (IP access → 301 to the domain) |
| Base OS | Ubuntu 24.04.x LTS Server (minimal), userspace fully upgraded at build |
| Kernel | `6.8.0-111-generic`, the only installed kernel, `apt-mark hold` |
| Also held | `kmod`, `libkmod2` at `31+20240202-2ubuntu7` (newer ships an `algif_aead` block) |
| Resources | 2 GB RAM, 2 vCPU, ≤ 15 GB disk |
| Locale / TZ | `en_US.UTF-8` / UTC |
| Network | ifupdown, `eth0` DHCP, classic NIC names; netplan, cloud-init, snapd removed |
| Export format | VMware Workstation or VirtualBox |

## Accounts

| Account | Shell | Home | Notes |
|---|---|---|---|
| `root` | `/bin/bash` | `/root` | Passphrase set by `01-provision.sh`. No SSH login. |
| `developer` | `/bin/bash` | `/home/developer` | Owns `user.txt`. SSH key-only. No sudo, no privileged group. |
| `windmill` | `/usr/sbin/nologin` | `/home/windmill` | System account running the vulnerable service. |

Passwords and flags: `/root/.windfall-credentials`, written by provision and **deleted
by `make finalize`**. Copy it off first. Windmill app admin `admin@windfall.htb`
(random password, `/root/.windfall-wm-admin`, also deleted). The vendor default
`admin@windmill.dev` is deleted.

## Flags

| Flag | Path | Owner | Mode |
|---|---|---|---|
| user | `/home/developer/user.txt` | `root:developer` | `640` (HTB suggests 644 — see QA-08) |
| root | `/root/root.txt` | `root:root` | `640` |

32 lowercase hex characters, generated once and cached so reprovisioning keeps them.

## Key processes

| Service | Unit | User | Bind | Role |
|---|---|---|---|---|
| nginx | `nginx.service` | `www-data` | `0.0.0.0:80` | Only public HTTP listener; vhost `windfall.htb`, reverse proxy with raw `$request_uri`. |
| Windmill | `windmill.service` | `windmill` | `127.0.0.1:8000` | **Intentionally vulnerable 1.603.0** (CVE-2026-29059). Stock upstream binary, no source to attach. |
| PostgreSQL 16 | `postgresql.service` | `postgres` | `127.0.0.1:5432` | Windmill's datastore. Not on the attack path. |
| OpenSSH | `ssh.service` | `root` | `0.0.0.0:22` | Key-only, `PermitRootLogin no` (drop-in `00-windfall.conf`). |

`windmill.service`: `NoNewPrivileges`, `PrivateTmp`, `ProtectSystem=full`,
`ProtectKernelModules`, `RestrictSUIDSGID`, `MemoryMax=1200M`, `CPUQuota=150%`.
Config `/etc/windmill.env` (`640 root:windmill`), no `SUPERADMIN_SECRET`.

## Automation (describe both; attach the sources)

1. **Windmill schedule** `f/ops/workspace_backup`, 03:00 UTC daily, runs as `windmill`:
   tars `/srv/workspace` into Windmill's private `/tmp`, keeps 7 days. Realism only.
   Unscheduled jobs `f/ops/db_health` and `f/ops/disk_report` exist as workspace content.
   Source: `build/02-seed-windmill.sh`.
2. **Cleanup timer** `pagecache-heal.timer`, every 60 s, root: evicts setuid binaries,
   `/etc/passwd` and `/etc/group` from the page cache so one player's in-memory exploit
   write does not persist for others. Source: `build/cleanup/pagecache-heal.py`,
   `build/systemd/pagecache-heal.{service,timer}`.

No cron jobs.

## Firewall · Docker

**No custom firewall rules.** Services are confined by bind address. **No Docker.**

## Things to flag to HTB staff in "Other"

1. Kernel deliberately held at 6.8.0-111 (CVE-2026-31431 fixed in 6.8.0-117.117); `kmod`
   held because its update disables `algif_aead`; all else fully updated.
2. nginx forwards `$request_uri` so the raw request reaches Windmill. nginx still
   rejects traversals that climb above the URL root (400).
3. `/home/developer/.ssh/id_rsa` is 644 on purpose: the single planted misconfiguration.
4. `user.txt` is 640, not 644, so the file read cannot return it directly.
5. The root step changes the page cache of a setuid binary; the cleanup timer reverts
   it within ~60 s once no process maps it. Reboot or reset fully restores it.

## Screenshots to capture before hardening

Sign-in page · workspace with three jobs, the schedule and a completed run · version
in the UI and `/api/version` · each exploitation step and both flags.
