# Windfall — Design Blueprint

> **SPOILERS — full intended path.** Keep away from anyone testing the box blind.
> Corrected 2026-11-17 after audit; see `qa/AUDIT-REPORT.md` and `qa/QA-REPORT.md`.

Internal design document. This is **not** the HTB submission write-up; see
`submission/` for that. Nothing in this file ships on the machine image.

| | |
|---|---|
| **Name** | Windfall (hostname `windfall`, domain `windfall.htb`) |
| **Difficulty** | Easy |
| **OS** | Ubuntu 24.04.x LTS Server |
| **Kernel** | 6.8.0-111-generic (newest ABI below the 117 fix), sole installed kernel, held |
| **Resources** | 2 GB RAM / 2 vCPU / 15 GB disk |
| **Foothold** | CVE-2026-29059 — unauthenticated path traversal in Windmill `get_log_file` |
| **Root** | CVE-2026-31431 — "Copy Fail" Linux kernel LPE via `algif_aead` |
| **Steps** | 2 |

---

## Scenario

A small ops team self-hosts Windmill, an open-source workflow automation platform,
to run their scheduled maintenance jobs. It sits behind nginx on `windfall.htb`.
The instance is a few point releases behind and still on 1.603.0.

One of the developers previously loosened the permissions on their home directory
while debugging a job that could not read a file, and never reverted it. Their SSH
private key is world-readable. Because the Windmill service account can read every
file the OS lets it read, an unauthenticated file-read bug in the application is
enough to walk out with that key.

The host itself is behind on kernel updates, so once an attacker has any local
account they can take root with a public, deterministic kernel exploit.

Every component exists for a reason a real team would recognise: Windmill because
the team automates ops work, PostgreSQL because Windmill requires it, nginx because
the app is served on a domain, the developer account because someone writes the
jobs. Nothing is on the box purely to be exploited.

---

## Learning objectives

1. Fingerprinting a self-hosted application to an exact version and researching it.
2. Recognising and exploiting a path traversal against a REST endpoint behind a
   reverse proxy, including calibrating the traversal depth: nginx rejects (400) any
   path that climbs above the URL root, so over-long `../` chains fail.
3. Turning arbitrary file read into authenticated access via credential material on
   disk.
4. Local kernel enumeration and applying a public LPE.

None of these require binary exploitation, reverse engineering, or scripting beyond
`curl` — matching HTB's Easy definition.

---

## Attack path

### Step 1 — Enumeration

`nmap` shows only 22 and 80. Port 80 serves the Windmill sign-in page; the player
adds `windfall.htb` to their hosts file. The version is available from the
application's own unauthenticated endpoint:

```
GET /api/version  ->  v1.603.0
```

The Windmill UI also renders the version in its footer. There is **no** synthetic
`X-Powered-By` banner: an invented header that the real product does not emit is
exactly the kind of artifact that reads as a lab prop.

Researching "Windmill 1.603.0" reaches GHSA-24fr-44f8-fqwg / CVE-2026-29059
directly — the advisory names the endpoint and states that no authentication is
needed, so there is nothing to guess.

### Step 2 — Foothold

```
GET /api/w/{workspace}/jobs_u/get_log_file/{filename}
```

`filename` is concatenated into a path without sanitisation. The seeded workspace id
is `default`, so the player does not have to enumerate a workspace name.

nginx sits in front and forwards `$request_uri` unmodified, a common real-world
configuration for apps that do their own routing. **Correction (measured):** nginx
decodes `%2f`/`%2e` before normalising, so encoding does *not* bypass it. Any
traversal deeper than the URL root (> 5 levels here) gets HTTP 400 whether encoded
or literal; 3–5 levels are forwarded raw either way (Windmill's log dir needs ≥ 3).
The small piece of technique is therefore depth calibration, not encoding.
Whether real Windmill accepts a *literal* `../` in the parameter is unverified.

`/etc/passwd` confirms the primitive and reveals `developer`. `~/.ssh/id_rsa` is the
obvious next read and it is mode 644, so the service account can read it. SSH in,
collect `user.txt` (mode 640 `root:developer`, so the file read alone cannot
return it).

### Step 3 — Root

`uname -r` shows 6.8.0-111, below ABI 117. Ubuntu's advisory for CVE-2026-31431
gives 6.8.0-117.117 as the fixed version, so the box is in range. `algif_aead` is
loadable and not blacklisted. The public PoC performs a controlled 4-byte write into
the page cache of a setuid binary and returns a root shell. It is deterministic —
no race, no offset leak — so it does not flake on a shared platform.

---

## Difficulty justification

HTB defines Easy as roughly 2–3 steps, exploitation of a CVE with existing public
tooling, a clear path, no binary exploitation, and at most basic scripting.

Windfall is **two** meaningful steps. The foothold is a documented CVE reachable
with a single `curl`, found by reading the version off the app's own API. The root
step is a public PoC selected by reading `uname -r`. The only technique the player
must supply themselves is a correctly sized traversal through the proxy, which is
standard and widely documented. There is no custom binary, no cracking, no brute force, and no fuzzing
beyond an initial port scan.

It is not *trivial*: the player still has to fingerprint a product they may not know,
find the right advisory, work out why the proxy rejects an over-long payload, and
correctly identify the kernel as in range. That is the right shape for Easy.

---

## The one intentional misconfiguration

`/home/developer` is 755 and `/home/developer/.ssh/id_rsa` is 644. (The held kernel
and `kmod` are intentional *outdated components*, not misconfigurations.)

This is deliberate and it is the only planted weakness. Without it the CVE reads
files but reaches nothing that advances the path, and the box has no foothold.
Over-permissive home directories after someone debugs a permissions problem is one
of the most common real findings on Linux estates.

**No hint file is planted.** An earlier draft shipped a `notes.txt` reading "ran
chmod -R 755 like an idiot" — HTB explicitly lists exposed TODO files as an
unrealistic artifact, and reading `~/.ssh/id_rsa` after obtaining arbitrary read is
standard practice that needs no prompting. The justification belongs in this
document, not on the machine.

---

## Deliberately excluded

**Docker.** An earlier design ran Windmill in a container and bind-mounted
`/etc/passwd` and all of `/home` into it read-only, because otherwise the traversal
reached nothing outside the container. Nobody mounts `/etc/passwd` into a container;
a reviewer would read it as a contrivance built to make the exploit work. Running
the application natively under systemd is both more realistic and simpler, and it
removes the mounts entirely.

**The vulnerability shim.** An earlier design intercepted the vulnerable route in
nginx and served it from a 27-line Python `SimpleHTTPRequestHandler` that emulated
the traversal. Presenting a hand-written stand-in as CVE-2026-29059 would be
misrepresenting the machine to reviewers, it fails the moment anyone compares
behaviour against the real advisory, and wrapping Windmill that way sits badly with
its licence. The genuine 1.603.0 build is vulnerable; the real thing is used.

**`SUPERADMIN_SECRET`.** Placing a Windmill superadmin token in the service
environment makes it recoverable through `/proc/self/environ` with the same CVE,
which opens a second route: token → authenticated job execution → shell as
`windmill` → same key. That is a parallel solution, not a bonus. Windmill's admin
account is created with a random password that is never written to the machine.

**Windmill's first-run credentials.** `admin@windmill.dev` / `changeme` is rotated
during seeding. Left in place it is a trivially guessable path to authenticated code
execution that bypasses the intended foothold entirely.

**Planted database credentials.** Seeded job scripts reference platform variables
rather than inlining a PostgreSQL password. The database is loopback-only and is not
on the attack path in either direction.

---

## Unintended-path analysis

| Vector | Status |
|---|---|
| `sudo -l` as developer | No sudoers entry exists. Developer is in no privileged group. |
| SUID / capabilities | Ubuntu 24.04 base set only; `verify.sh` diffs against it. |
| Cron / timers | No cron. One root-only cleanup timer (`pagecache-heal`, no user input). Windmill's in-process scheduler runs the backup as `windmill`. |
| Backup job input | `/srv/workspace` is developer-controlled, but `tar -C … .` uses no wildcard and runs as `windmill` — no privilege to gain. |
| Traversal reading `user.txt` | Blocked: `user.txt` is 640 `root:developer`. At HTB's suggested 644 it was readable (demonstrated). |
| Public exploit (`Chocapikk/Windfall`) RCE stage | Needs `SUPERADMIN_SECRET` (absent) or PostgreSQL data files (700 `postgres`). Must still be run against the VM. |
| DB password via `/proc/self/environ` | Readable; DB is loopback-only. Post-SSH it gives Windmill-as-`windmill`, below `developer`. Accepted. |
| Vendor default Windmill login | Deleted at seed; seed refuses to finish otherwise; verify asserts 4xx. |
| Other kernel LPEs | Possible on any held kernel; 6.8.0-111 minimises them. Same root step, no skip. |
| Windmill authenticated code execution | Requires the admin password, which is not on the box. |
| Windmill service account | `nologin`, `NoNewPrivileges=true`, `ProtectSystem=full`. Compromising it yields file read, which the CVE already gives. |
| PostgreSQL | Loopback-only, random password, no `COPY TO PROGRAM` route from outside. |
| Password cracking | No hash is reachable pre-root. Both account passwords are 24 random alphanumerics — uncrackable by design, and never required. |
| Docker / LXD group | Docker is not installed; group membership is stripped and asserted. |
| Writable service files | `windmill.service`, `/etc/windmill.env` and the nginx config are root-owned. |
| Traversal writing files | The endpoint is read-only; there is no write primitive. |
| Traversal reading `root.txt` | `root.txt` is `640 root:root`; the `windmill` account cannot read it. **Verify this after any permission change** — it is the one way the CVE could skip the entire root step. |

`verify.sh` now asserts every "cannot read" row through nginx, each with a positive
control so a dead service cannot make it pass.

---

## Stability notes for a shared platform

- Two long-lived services plus PostgreSQL. `windmill.service` carries `MemoryMax=1200M`
  and `CPUQuota=150%` so a runaway job cannot exhaust a 2 GB instance.
- One scheduled job, nightly at 03:00 UTC, writing a small tarball to `/tmp`. Chosen
  over the previous hourly schedule to avoid log churn and disk growth on
  long-running instances.
- The Copy Fail PoC writes 4 bytes into the page cache of a setuid binary. That
  change is in-memory and would persist for the life of the instance, so a second
  player could run `su` and be root. Mitigation: a root-only cleanup timer evicts the
  setuid binaries, `/etc/passwd` and `/etc/group` from the page cache every 60 s.
  Pages mapped by a still-running process are evicted only after it exits. Note
  this to HTB staff (QA-03).
- No firewall rules to drift: services are bound to loopback by configuration.
- Networking is ifupdown on `eth0` (classic NIC naming), so the interfaces file is
  valid on any hypervisor; cloud-init is removed so a new instance-id changes nothing.
- No outbound network dependency at runtime. The player supplies the PoC themselves.

---

## Kernel hold and patchability

The intended root step needs an unpatched 6.8.0 kernel, and HTB permits an outdated
component where an exploit requires it. `00-kernel.sh` installs 6.8.0-111, makes it
the only kernel and holds it; `kmod`/`libkmod2` are held at the Noble GA version
because `kmod 31+20240202-2ubuntu7.2` ships `/etc/modprobe.d/disable-algif_aead.conf`.
All other packages are fully upgraded. `verify.sh` asserts all of this.

If HTB later needs the kernel patched, the box degrades to a *foothold-only* machine
rather than breaking: everything up to `user.txt` is independent of the kernel. Two
replacement root steps that fit the existing story, in preference order, are recorded
in `design/ROOT-FALLBACK.md`.
