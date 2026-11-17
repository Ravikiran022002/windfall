# Machine facts — reference sheet

**This is not your write-up and must not be pasted into one.**

HTB prohibits AI-generated content and write-ups and states that using AI tooling to
produce them leads to immediate rejection. The line this repository draws:

- **Build configuration** — the scripts under `build/`, the service definitions, and
  the design reasoning in `design/` — is engineering work on the machine itself.
- **The write-up** — the narrative, the walkthrough, the screenshots, the prose in
  every section of `Machine-Writeup-Template.md` — **you must write yourself**, from
  your own solve of your own box, in your own words.

What follows is a factual index of what the build scripts configure, so that when you
write the "Info for HTB" section you are describing your machine accurately rather
than from memory. Read it, verify each line against the running VM, and then write
the document in your own words.

---

## Identity

| Field | Value |
|---|---|
| Machine name | Windfall |
| Hostname | `windfall` |
| Domain | `windfall.htb` |
| Base OS | Ubuntu 24.04.x LTS Server (minimal) |
| Kernel | `6.8.0-<ABI>-generic`, ABI **< 117**, held via `apt-mark hold` |
| Resources | 2 GB RAM, 2 vCPU, ≤ 15 GB disk |
| Locale / TZ | `en_US.UTF-8` / UTC |
| Export format | VMware Workstation or VirtualBox |

## Accounts

| Account | Shell | Home | Notes |
|---|---|---|---|
| `root` | `/bin/bash` | `/root` | Password set by `01-provision.sh`, 24 random alphanumerics. No SSH login. |
| `developer` | `/bin/bash` | `/home/developer` | Owns `user.txt`. SSH key-only. In no privileged group. |
| `windmill` | `/usr/sbin/nologin` | `/home/windmill` | System account running the vulnerable service. |

Passwords and flags are written to `/root/.windfall-credentials` by
`01-provision.sh` and **deleted from the image** by `03-harden.sh`. Copy them off the
VM before hardening — you need them for the submission form and the write-up's
"Access" table.

Windmill's application admin (`admin@windfall.htb`) gets a random password cached at
`/root/.windfall-wm-admin`, also removed during hardening.

## Flags

| Flag | Path | Owner | Mode |
|---|---|---|---|
| user | `/home/developer/user.txt` | `root:developer` | `644` |
| root | `/root/root.txt` | `root:root` | `640` |

Both are 32 lowercase hex characters (MD5 format) with no `HTB{}` wrapper. Generated
once by `01-provision.sh` and cached at `/root/.windfall-flags` so reprovisioning
cannot rotate them.

## Key processes

| Service | Unit | User | Bind | Role |
|---|---|---|---|---|
| nginx | `nginx.service` | `www-data` | `0.0.0.0:80` | Only public HTTP listener; reverse proxy for `windfall.htb`. |
| Windmill | `windmill.service` | `windmill` | `127.0.0.1:8000` | **Intentionally vulnerable version 1.603.0** (CVE-2026-29059). |
| PostgreSQL | `postgresql.service` | `postgres` | `127.0.0.1:5432` | Windmill's datastore. Not on the attack path. |
| OpenSSH | `ssh.service` | `root` | `0.0.0.0:22` | Key-only, `PermitRootLogin no`. |

Windmill is a stock upstream release binary at `/usr/local/bin/windmill` — no custom
or modified binaries ship on this machine, and there is no source code to attach.
Its configuration is `/etc/windmill.env` (`640 root:windmill`).

`windmill.service` is hardened with `NoNewPrivileges=true`, `ProtectSystem=full`,
`RestrictSUIDSGID=true`, `MemoryMax=1200M`, `CPUQuota=150%`.

## Automation

No cron jobs and no systemd timers are added by the build.

The only automation is inside Windmill: a schedule on `f/ops/workspace_backup`
firing nightly at 03:00 UTC, which tars `/srv/workspace` into `/tmp`. Its source is
in `build/02-seed-windmill.sh` — attach that script to your submission. Two further
seeded jobs (`f/ops/db_health`, `f/ops/disk_report`) exist as workspace content and
are not scheduled.

None of the seeded jobs contain credentials, and none are on the attack path.

## Firewall

**No custom firewall rules.** Services are confined by bind address rather than by
packet filtering: Windmill and PostgreSQL listen on loopback only, so 22 and 80 are
the sole externally reachable ports. `ufw` and `nftables` carry stock configuration.

State this explicitly in the "Firewall Rules" section rather than leaving it blank.

## Docker

**None.** Docker is not installed. Windmill runs natively under systemd. Say so in
the "Docker" section — an empty section reads as an oversight.

## Networking

`/etc/network/interfaces` with `ifupdown`, DHCP on the primary interface. `netplan.io`
is purged and `/etc/netplan` removed, per the HTB requirement.

## Things to flag to HTB staff in "Other"

1. **The kernel is deliberately held below 6.8.0-117** because CVE-2026-31431 is the
   intended root step. Ubuntu's advisory gives 6.8.0-117.117 as the fix. Unattended
   upgrades are disabled to keep it there.
2. **The nginx `proxy_pass` uses an explicit `$request_uri`** so the raw request line
   reaches Windmill. Without it nginx normalises the traversal and the CVE is
   unreachable through the proxy. There is a comment saying so in the config.
3. **`/home/developer/.ssh/id_rsa` is mode 644 on purpose** — it is the single
   planted misconfiguration and the reason the file-read CVE leads anywhere.
4. **The Copy Fail PoC alters the page cache of a setuid binary** for the life of the
   instance. Reboot restores it. Relevant if instances are ever shared.

## Screenshots to capture before you harden

The review team assesses realism and story, not just the technical path, and the
template asks for screenshots of visual elements. Capture these while the box is
still in a working build state:

- Windmill sign-in page at `http://windfall.htb`
- Logged-in workspace showing the three seeded jobs and the nightly schedule
- The version visible in the UI, and `/api/version` output
- The traversal returning `/etc/passwd` and the private key
- `uname -r`, the PoC running, `id` showing `uid=0`, and both flags

## Pre-submission gate

Run `sudo bash build/verify.sh`. Every check maps to a stated HTB requirement or to a
defect that breaks the intended path. Do not submit with a single FAIL, and work
through the manual checklist it prints at the end.
