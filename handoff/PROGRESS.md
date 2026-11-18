# Windfall — progress tracker

> Update this file after every task. Status: `TODO` · `DOING` · `DONE` · `BLOCKED(<reason>)`.
> A task is DONE only when its "Evidence" cell names a file in `evidence/` (or, for
> [H] tasks, the human's reported result with the date). No evidence = not DONE.

## Completed before handoff (session 1–2, Opus)

| ID | What | Evidence |
|---|---|---|
| S-01 | Audit of original repo, 23 findings | `qa/AUDIT-REPORT.md` |
| S-02 | Remediation (build scripts rewritten, kernel/finalize stages, heal timer) | commits `0e04212`, `abe188a` |
| S-03 | `make lint` clean; `make test-local` 17/17 | session log; reproducible |
| S-04 | Permission simulation of foothold and step-skips | `qa/QA-REPORT.md` §2 |
| S-05 | Seed API endpoints/bodies checked against `windmill-client@1.603.0` | `qa/QA-REPORT.md` QA-09 |
| S-06 | Cron form chosen via `/schedules/preview` at runtime | commit `e5d4f2c` |
| S-07 | Installer account removal at finalize + verify checks (**untested**) | commit `e5d4f2c` |
| S-08 | Host tooling `tools/*.sh` (**untested** on VirtualBox; `scrub.sh` and `check-preharden.sh` self-tested) | commit after `e5d4f2c` |

## Remaining tasks

| ID | Task | Owner | Prereq | Status | Evidence / result |
|---|---|---|---|---|---|
| H0.1 | Name decision (QA-01) | H | — | TODO | |
| H0.2 | AI-policy question to HTB (QA-11) | H | — | TODO | |
| H0.3 | Root step kept (QA-02) | H | — | TODO (default keep) | |
| H0.4 | Heal timer kept (QA-03) | H | — | TODO (default keep) | |
| T1.1 | Host tooling present | M | — | DONE | `evidence/host-T1.1-tooling.log` → **VirtualBox 7.2.22r175245** (≥7.0); vboxdrv/vboxnetflt/vboxnetadp built for host kernel `7.1.13+parrot7-amd64` and loaded, `vboxdrv` active+enabled. nmap/ssh/git/python3/rsync/curl/docker present. `jq`+`shellcheck` deliberately not on host — unused by `tools/`, supplied by the `windfall-test` container. Host: Parrot 7.4 (Debian 13.6), VT-x on 16 threads, 108 GB free. See I-03 |
| T1.2 | Repo on work branch | M | T1.1 | DONE | branch head `714ab79` merged to `main` (PR #1, `652ce83`); trees identical; session-3 work committed on `claude/brave-bohr-zi2ne1` per handoff rule 7 |
| T1.3 | Baseline lint + test-local 17/17 | M | T1.2 | DONE | `evidence/host-T1.3-lint.log`, `evidence/host-T1.3-test-local.log` → lint OK, 17/0. **C1 PASS** |
| T2.1 | Windmill asset confirmed, SHA-256 pinned | M | T1.3 | DONE | `evidence/host-T2.1-windmill-asset.log` → HTTP 200, 542 MiB x86-64 ELF, `WM_SHA256` pinned to `fa993d89…05115`; regression `evidence/host-T2.1-regression-after-sha-pin.log` 17/0 |
| T2.2 | Kernel 6.8.0-111 available | M | T1.3 | DONE | `evidence/host-T2.2-kernel-availability.log` → image+modules Candidate `6.8.0-111.111` in noble-updates; `6.8.0-117` (the fix) confirmed present; GA `kmod 31+20240202-2ubuntu7` still in noble/main (hold is satisfiable) |
| T2.3 | ISO downloaded + checksum OK | M | — | DONE | `evidence/host-T2.3-ubuntu-iso.log` → `ubuntu-24.04.5-live-server-amd64.iso`, 4080486400 B, `sha256sum -c` = **OK** (`97f3d7ff…e0fd8`). At `~/Downloads/`, off-repo. Resumed once after a transient reset (I-02) |
| T3.1 | VM created (tools/vbox-create.sh) | M | T2.* | DONE | `evidence/host-T3.1-vbox-create.log` → VM `windfall` UUID `ff5872af-…d186d`; **Memory 2048MB, CPUs 2**, NIC 1 NAT + both rules (2222→22, 8080→80), NICs 2–8 disabled (one-NIC invariant holds), 15 GB VDI, ISO on IDE. State: powered off. First real run of `tools/vbox-create.sh` — script worked unmodified |
| T3.2 | Ubuntu installed, SSH 2222 works | H | T3.1 | DONE (owner-reported 2026-11-18) | owner: "installed VM and added Ubuntu"; acceptance → T3.2a |
| T3.2a | Acceptance check of the install (ROADMAP T3.2a) | M | T3.2 | DONE | `evidence/20261118T030631Z-T3.2a-accept.log` → **all criteria met**: `Ubuntu 24.04.5 LTS`, `nproc`=2, 1967 MB, disk 15G, exactly one non-loopback link (`enp0s3`), `builder` in group `sudo` (27), ssh `active`. Kernel was `6.8.0-149-generic` (stage 0 replaces it); no snaps installed (minimized confirmed); `50-cloud-init.yaml` present (harden removes netplan/cloud-init); 22 pending upgrades (provision upgrades) |
| T3.3 | Snapshot `base` | M | T3.2 | DONE | VirtualBox snapshot `base` UUID `2688edf4-184e-4a3a-9f59-419f30fbac1c`, taken from a cleanly powered-off VM. Includes the `builder` key + `/etc/sudoers.d/90-builder` so P6 can rebuild unattended; `04-finalize.sh` deletes both and aborts if any `ALL` rule survives |
| T4.1 | Repo copied to VM | M | T3.3 | DONE | `tar` over SSH (not `rsync`: absent on minimized install, see I-05); `COPY_OK`, `WM_SHA256` and `TARGET_KERNEL` verified present on the VM |
| T4.2 | Kernel pass 1 + reboot | M | T4.1 | DOING | first execution of `00-kernel.sh` anywhere |
| T4.3 | Kernel pass 2, single kernel, survives reboot | M | T4.2 | TODO | |
| T4.4 | Provision complete; creds copied off-repo | M | T4.3 | TODO | |
| T4.5 | Seed complete against real Windmill (QA-09) | M | T4.4 | TODO | |
| T4.6 | Provision + seed idempotent | M | T4.5 | TODO | |
| T4.7 | Snapshot `built` | M | T4.6 | TODO | |
| T5.1 | Pre-harden verify, only allowed FAILs; NOTE values recorded (QA-05) | M | T4.7 | TODO | |
| T5.2 | UI realism check + screenshots (off-repo) | M | T4.7 | TODO | |
| T5.3 | Public tool + Metasploit stop at file read (QA-04/07) | M | T4.7 | TODO | |
| T5.4 | linpeas/lse as developer: nothing unintended | M | T4.7 | TODO | |
| T5.5 | Reboot stability, `systemctl --failed` = 0 | M | T4.7 | TODO | |
| H5.1 | Human solve on clone (foothold → user → root) | H | T5.* | TODO | |
| H5.2 | Root step ×2 same boot, ×1 after reboot | H | H5.1 | TODO | |
| H5.3 | Heal test: `su` prompts normally after 90 s | H | H5.2 | TODO | |
| R1 | Rename (only if H0.1 = rename) | M | H0.1 | TODO / N/A | |
| T6.1 | Fresh build from `base` on final commit `<hash>` | M | H0.*, H5.*, R1 | TODO | |
| T6.2 | Harden complete | M | T6.1 | TODO | |
| T6.3 | Post-reboot verify **0 failed** (×2 boots) | M | T6.2 | TODO | |
| T6.4 | Finalize: accounts removed, powered off | M | T6.3 | TODO | |
| T7.1 | Build-only VM settings removed | M | T6.4 | TODO | |
| T7.2 | OVA exported + sha256 | M | T7.1 | TODO | |
| T7.3 | Import test 10/10 (two boots) | M | T7.2 | TODO | |
| T8.1 | QA-REPORT and PROGRESS updated with evidence | M | T7.3 | TODO | |
| H9.1 | Write-up written by human | H | T8.1 | TODO | |
| H9.2 | Submitted (two links) | H | H9.1 | TODO | |

## Review of session 3 (Opus, 2026-11-18)

Session 3's claims match its evidence. Corrections applied: host username and home path
redacted from `host-T1.1` and `host-T3.1` logs; `tools/scrub.sh` now redacts host
identifiers; new hard rules 9–10 in MASTER-HANDOFF (host changes need approval; no host
PII). Evidence gaps to close later, not blockers: (a) the CE-vs-EE claim for
`windmill-amd64` rests on the file name, so confirm `/api/version` starts with `CE` at T4.4;
(b) the GA `libkmod2` version line is cut off in `host-T2.2`, so the downgrade at T4.4 proves it.
Details: `qa/QA-REPORT.md` §5.

## Test record

Append one row per test run. Never edit old rows.

| UTC time | Commit | Test | Result (pass/fail counts) | Evidence | Δ vs previous |
|---|---|---|---|---|---|
| 2026-11-17 | e5d4f2c+ | make lint | OK | session | baseline |
| 2026-11-17 | e5d4f2c+ | make test-local | 17/0 | session | baseline |
| 2026-11-17T14:06Z | 652ce83 | make lint (session 3, in `windfall-test` container) | OK | `host-T1.3-lint.log` | same as baseline |
| 2026-11-17T14:06Z | 652ce83 | make test-local (session 3, container) | 17 passed / 0 failed | `host-T1.3-test-local.log` | same as baseline — baseline reproduced on a second host |
| 2026-11-17T14:07Z | 652ce83+sha-pin | make lint + make test-local | OK; 17 passed / 0 failed | `host-T2.1-regression-after-sha-pin.log` | no change after pinning `WM_SHA256` |

## Issue log

| ID | Found in | Symptom | Root cause | Fix (commit) | Verification | Status |
|---|---|---|---|---|---|---|
| I-01 | design review, session 2 | Installer admin account (sudo) would ship on image | No build step removed it | finalize removes UID≥1000 except developer; verify checks (e5d4f2c) | lint only; **VM test pending (T6.4)** | OPEN-untested |
| I-02 | T2.3, session 3 | ISO download aborted at 1769/3891 MiB, `curl: (56) Recv failure: Connection reset by peer`; sha256 then mismatched | Incomplete file (1855897600 of 4080486400 B) from a transient host-network reset — not a corrupt mirror or a repo defect | none needed (environmental); re-fetched with `curl -C - --retry 10 --retry-all-errors` | Final size == Content-Length and `sha256sum -c` = OK (`host-T2.3-ubuntu-iso.log`) | CLOSED |
| I-04 | session 3 review | Host username, group list and home path committed in evidence | Host-side logs were not scrubbed; scrub.sh only covered secrets | scrub.sh redacts `/home/<user>` + `$USER`; existing logs re-scrubbed; handoff rule 10 | grep for the username across the repo = 0 hits | CLOSED |
| I-05 | T4.1/T4.2, session 3 | `rsync: command not found` then `make: command not found` on the VM | "Ubuntu Server (minimized)" ships neither package. The roadmap assumed both | Did **not** install them: `base` was already snapshotted and anything added there would land in the exported image. T4.1 now uses `tar` over SSH (same delete-then-copy semantics); every `make <stage>` becomes `bash build/<NN>-<stage>.sh`, which is exactly what the target ran (plus a root check that `vm.sh` already satisfies). ROADMAP P4/P6 updated | `COPY_OK` + pinned vars present on the VM; stage runs now execute. Image stays free of `make`/`rsync` | CLOSED |
| I-06 | T3.2a, session 3 | Every `tools/vm.sh` evidence log began `# host: <hostname>` | The header is written straight to the log, bypassing the `scrub.sh` pipe that handles the command output | Header now piped through `scrub.sh`, and the host hostname is no longer recorded at all (rule 10); the VM target is kept | Re-audited all of `evidence/`: clean. lint OK, 17/17 after the change | CLOSED |
| I-07 | T4.4, session 3 | `windmill.service` crash-looped through all of stage 1; `/api/version` empty, nginx 502. `Error migrating db: while executing migration 20221211192539: role "windmill_admin" does not exist` | Windmill 1.603.0's startup migrations GRANT/REVOKE/ALTER four PG roles but never create them (`windmill_user`, `windmill_admin`, `custom_instance_user`, `ducklake_user`); provision created only the `$DB_USER` login role | `postgres` pre-creates all four NOLOGIN and grants `$DB_USER` ADMIN OPTION so its own GRANT/REVOKE succeed; `windmill_admin` gets BYPASSRLS. `$DB_USER` stays NOSUPERUSER NOCREATEROLE — a superuser DB role would give the foothold RCE via `COPY PROGRAM` (unintended path). Commit `1e4400b` | Roles created → migrations completed → `/api/version` = `CE v1.603.0`; then re-proven from a clean `base` rebuild. lint OK, 17/17 | CLOSED |
| I-08 | T4.4, session 3 | Stage 1 printed "Windmill v1.603.0 running" while the service was dead — the check could not fail | `systemctl enable --now` returns once systemd forks the unit, and the unit sets `Restart=always`, so a crash loop satisfied an unconditional `ok()`. This is why I-07 stayed hidden behind a "successful" stage | Replaced with a real probe: polls `/api/version` up to 120 s, asserts the reported version matches `WM_VERSION`, asserts the build is not Enterprise, and fails with service state + journal tail. Commit `1e4400b` | The probe now fails on a dead Windmill and passed on a healthy one. Also closes review gap (a): CE confirmed from the server, not the asset filename | CLOSED |
| I-09 | T4.4 rebuild, session 3 | Provision exited 100 right after a `base` restore: `Release file for .../noble-security/InRelease is not valid yet (invalid for another 44min 38s)` | Clock skew, not a mirror problem. A VM booted from a restored snapshot starts with a stale clock; `systemd-timesyncd` steps it a moment later, and apt ran inside that window. **P6 restores `base` and builds immediately, so this race sits on the mandated final-build path** | Added `wait_for_clock_sync()` to `build/lib/common.sh`, called before every `apt-get update` (stages 0, 1, 3). Waits up to 120 s for `NTPSynchronized=yes`, restarts timesyncd once, then warns rather than failing (an air-gapped rebuild may have a correct RTC and no NTP) | Clock confirmed skewed at failure time and synced after; provision re-run past the apt stage. lint OK, 17/17 | CLOSED |
| I-03 | T1.1, session 3 | `VBoxManage` absent; `virtualbox*` has no candidate in Parrot 7.4 repos | VirtualBox is not packaged in Parrot. Two follow-on errors during the fix: (a) repo line written as `https://virtualbox.org` instead of `https://download.virtualbox.org/virtualbox/debian`, so apt got an HTML page → `Clearsigned file isn't valid, got 'NOSPLIT'`, and the keyring filename in the line (`oracle-virtualbox-2016.gpg`) did not match the one the key command wrote (`oracle-vbox-2016.gpg`); (b) collateral: `/usr/share/keyrings/brave-browser-archive-keyring.gpg` was overwritten with brave.com HTML, breaking an unrelated repo | Verified both real keys by fingerprint (Oracle `B9F8D658…2980AECF`, Brave `DBF1A116…20038257`), restored both keyrings and wrote the correct repo URL; installed `virtualbox-7.2` 7.2.22-175245~Debian~trixie | `VBoxManage --version` = 7.2.22r175245; DKMS modules built for kernel `7.1.13+parrot7-amd64` and loaded; `apt-get update` clean on both repos (`host-T1.1-tooling.log`) | CLOSED |
