# Windfall — repository audit and remediation record

> Internal QA document. Do not submit. **Contains spoilers.**

Audited: commit `ecfa7b6` (original). Remediated: commits after it on
`claude/brave-bohr-zi2ne1`. Every "Verified" entry names the test that was actually run;
"Not run" means exactly that.

Test environment available to the auditor: Ubuntu 24.04 container (kernel 6.18, no
KVM, no systemd PID 1) with apt, nginx, OpenSSH, PostgreSQL 16 and Docker. **Not
available:** the Windmill 1.603.0 binary/image (GitHub release storage and ghcr blobs
returned 403), the HTB help pages (DNS blocked), and any VM with the target kernel.

Severity: **Critical** = build cannot ship / intended path broken / step skipped ·
**High** = likely rejection or unintended root · **Medium** = reliability or realism
risk · **Low** = hygiene.

## Findings

| ID | Sev | File(s) | Finding | Fix | Verification |
|---|---|---|---|---|---|
| A-01 | **Critical** | `01-provision.sh` (also 02) | `tr -dc … </dev/urandom \| head -c N` under `set -euo pipefail` dies with SIGPIPE (exit 141). Stage 1 aborts at user creation **on every run**; the original build cannot have completed end to end. | `\|\| true` on every such pipeline; grep asserts none unguarded. | Verified: original line exit 141 in 5/5 runs; fixed construct completes. |
| A-02 | **Critical** | `02-seed-windmill.sh` | Vendor default `admin@windmill.dev` / `changeme` is never rotated or deleted (a second admin is created beside it). Any player gets authenticated Windmill → job execution as `windmill`, plus the authenticated SQLi CVE-2026-23696. All API errors were hidden by `\|\| true`. | Login as new admin, rotate the default password, delete the account, **refuse to finish** while the default login works; every call checked. | Verified vs mock API: original seed leaves login at HTTP 200; new seed passes, is idempotent, and exits non-zero when retire is a no-op. **Not run against real Windmill.** |
| A-03 | **Critical** | `01-provision.sh`, `verify.sh` | `user.txt` 644 in a 755 home: the unauthenticated file read returns the user flag directly; the user step is skipped. | `user.txt` 640 `root:developer` (`USER_FLAG_MODE`). Ownership still meets HTB's MUST; mode deviates from a SHOULD (QA-08). | Verified in permission simulation: 644 → HTTP 200 + flag; 640 → 404; developer still reads it. |
| A-04 | **Critical** | `verify.sh` | Traversal used 8 × `..%2f`. nginx decodes `%2f` before normalising and returns **400** for anything above the URL root (> 5 levels), so the central foothold checks fail on a correctly built box. | Use 4 levels; add NOTE lines showing the behaviour. | Verified with real nginx + mock upstream: x3–x5 → 200, x6/x8 → 400, encoded or literal. |
| A-05 | **High** | build (missing) | No userspace upgrade. An image from an older ISO keeps sudo `--chroot` CVE-2025-32463 (local root without sudoers) and OpenSSH CVE-2024-6387. HTB MUST: fully updated unless the exploit needs otherwise. | Hold kernel+kmod first, then `dist-upgrade`; harden fails if anything is still upgradable; verify asserts patched sudo/OpenSSH versions. | Logic only; **not run on a VM.** |
| A-06 | **High** | `03-harden.sh`, `verify.sh` | Ubuntu `kmod 31+20240202-2ubuntu7.2` ships `/etc/modprobe.d/disable-algif_aead.conf` (`install algif_aead /bin/false`), so any upgrade silently disables the intended root step. Original verify only grepped `/etc/modprobe.d`. | Hold `kmod`/`libkmod2` at GA (downgrade if needed), remove the conffile, check the effective config with `modprobe -c`. | Verified: package contents and conffile list inspected from the real .deb. |
| A-07 | **High** | `01-provision.sh` | Kernel only *warned* if out of range. Current ISOs ship a fixed kernel, and GRUB boots the newest installed kernel, so the build could export a box with no working root step. | New `00-kernel.sh`: installs `6.8.0-111` (newest ABI below the 117 fix in the archive), pins GRUB, purges every other kernel; provision refuses any other kernel. | Archive availability verified with apt-cache (31…111, 117…). Kernel/GRUB steps **not run** (no VM). |
| A-08 | **High** | `03-harden.sh` | `99-windfall.conf` sshd drop-in loses to `50-cloud-init.conf` (first value wins, lexical order): password auth can stay **on**. | `00-windfall.conf`, remove 50-cloud-init.conf, assert with `sshd -T`. | Verified with real sshd: old layout → `passwordauthentication yes`; new → `no`. |
| A-09 | **High** | Makefile, `03-harden.sh` | Harden deleted `/root/windfall` and the build dir, yet README says `make verify` next, so verify is impossible after harden. | Harden keeps the repo; new `04-finalize.sh` cleans and powers off last. | Flow reviewed; not run on VM. |
| A-10 | **High** | `03-harden.sh` | Interfaces file used the build NIC name (`ens33`/`enp0s3`); on HTB's hypervisor the name differs → no network. | `net.ifnames=0 biosdevname=0`, `eth0` with `allow-hotplug`; `isc-dhcp-client` installed explicitly (ifupdown only *recommends* it, and it is in universe). | Package facts verified with apt-cache; boot **not run**. |
| A-11 | **High** | `03-harden.sh` | cloud-init left installed: on first boot under a new instance-id it can regenerate host keys, rewrite networking and reset the hostname. | Disabled and purged. | Not run on VM. |
| A-12 | Medium | `verify.sh` | SUID allow-list used `/usr/libexec/polkit-agent-helper-1` (a symlink on 24.04; the real file is `/usr/lib/polkit-1/…`) → false FAIL on a clean box; snap-confine not considered. | Shared `lib/suid-allowlist.txt` built from noble package contents; snapd purged. | Verified from noble .debs (dpkg -c + postinst). |
| A-13 | Medium | `verify.sh` | Negative checks passed vacuously when Windmill was down (e.g. "cannot read root.txt"). | Each requires the positive control (`/etc/passwd` read) first; default-login check requires an explicit 4xx. | Verified: with no server, all now FAIL; in simulation they PASS for the right reason. |
| A-14 | Medium | `03-harden.sh` | Purging `netplan.io` can remove metapackages; the later `autoremove` could cascade into real packages. | Mark all packages manual before the purge. | Logic only. |
| A-15 | Medium | `design/BLUEPRINT.md`, nginx | Learning objective "URL-encode to survive the proxy" is wrong: literal `../` up to 5 levels is forwarded raw, and encoded traversal deeper than 5 gets 400 too. | Docs corrected; design decision raised (QA-05). | Verified (see A-04). |
| A-16 | Medium | `02-seed-windmill.sh` | Python job importing `psycopg2` needs package download at deploy; no Internet on HTB → job sits in a failed dependency state. Schedule used 5-field cron; Windmill uses 6 fields (seconds). | Bash `pg_isready`; `0 0 3 * * *`; one initial backup run so the UI has history. | Mock only. |
| A-17 | Medium | design | The public exploit for the foothold (`Chocapikk/Windfall`) tries to read Windmill secrets from PostgreSQL data files. Not asserted anywhere. | Provision and verify assert data dir `postgres 700` and that `windmill` cannot read it or postgres `/proc`. | Verified in simulation. |
| A-18 | Medium | Makefile/README | No way to run any test off the VM. | `make lint`, `make test-local` (17 tests). | Verified: lint clean, 17/17. |
| A-19 | Low | `01-provision.sh` | Error message said `algif_aead` is in `linux-modules-extra`; it is in `linux-modules`. | Corrected. | Verified from the 6.8.0-111 .deb. |
| A-20 | Low | nginx | `Connection "upgrade"` sent on every request; IP access served the app directly (the HTB convention is a redirect to the vhost). | `map $http_upgrade`; default server → 301 to the domain. | Verified with real nginx. |
| A-21 | Low | various | Values hard-coded in 5 files (name, user, version). | `build/config.env`. | lint. |
| A-22 | Low | `01-provision.sh` | 24-char random passwords versus the template's "not too hard to type". | 4×5 unambiguous groups (~100 bits). | Logic only. |
| A-23 | Low | `verify.sh` | SSH test wrote `/root/.ssh/known_hosts`. | `UserKnownHostsFile=/dev/null`; finalize clears it anyway. | Simulation run. |

## Design-level issues (not code defects): see `qa/QA-REPORT.md`

Name collision with the public exploit · kernel-exploit root on shared instances ·
traversal-depth behaviour · DB credential exposure via `/proc/self/environ` ·
flag-mode deviation · AI-content policy.

## Remediation record (Phase 4)

| File | Change | Reason | Findings |
|---|---|---|---|
| `build/config.env` | **new**: single source of configuration | maintainability, rename in one place | A-21 |
| `build/lib/common.sh` | **new**: helpers, hold list, effective-modprobe check | dedupe, correctness | A-06 |
| `build/lib/suid-allowlist.txt` | **new**: verified 24.04 SUID set | correct baseline | A-12 |
| `build/00-kernel.sh` | **new**: install/pin/purge kernel | reliability of root step | A-07 |
| `build/01-provision.sh` | rewritten | A-01, A-03, A-05, A-06, A-10, A-17, A-19, A-22 | |
| `build/02-seed-windmill.sh` | rewritten | A-02, A-16 | |
| `build/03-harden.sh` | rewritten | A-06, A-08, A-09, A-10, A-11, A-12, A-14 | |
| `build/04-finalize.sh` | **new**: final clean + poweroff | A-09 | |
| `build/verify.sh` | rewritten (~75 checks) | A-03, A-04, A-12, A-13, A-17, A-23 | |
| `build/nginx/windfall.conf` | templated; redirect vhost; upgrade map | A-20 | |
| `build/systemd/windmill.service` | `+ProtectKernelModules`, ProtectHome rationale | hardening | |
| `build/systemd/pagecache-heal.{service,timer}`, `build/cleanup/pagecache-heal.py` | **new** cleanup automation | QA-03 | |
| `tests/*` | **new**: mock upstream, mock API, local test runner | A-18 | |
| `Makefile` | kernel/finalize/lint/test-local targets | A-09, A-18 | |
| docs | README, docs/, qa/, BLUEPRINT and MACHINE-FACTS corrected | documentation accuracy | A-15 |
