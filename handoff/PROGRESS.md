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
| T1.1 | Host tooling present | M | — | TODO | |
| T1.2 | Repo on work branch | M | T1.1 | TODO | |
| T1.3 | Baseline lint + test-local 17/17 | M | T1.2 | TODO | |
| T2.1 | Windmill asset confirmed, SHA-256 pinned | M | T1.3 | TODO | |
| T2.2 | Kernel 6.8.0-111 available | M | T1.3 | TODO | |
| T2.3 | ISO downloaded + checksum OK | M | — | TODO | |
| T3.1 | VM created (tools/vbox-create.sh) | M | T2.* | TODO | |
| T3.2 | Ubuntu installed, SSH 2222 works | H | T3.1 | TODO | |
| T3.3 | Snapshot `base` | M | T3.2 | TODO | |
| T4.1 | Repo rsynced to VM | M | T3.3 | TODO | |
| T4.2 | Kernel pass 1 + reboot | M | T4.1 | TODO | |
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

## Test record

Append one row per test run. Never edit old rows.

| UTC time | Commit | Test | Result (pass/fail counts) | Evidence | Δ vs previous |
|---|---|---|---|---|---|
| 2026-11-17 | e5d4f2c+ | make lint | OK | session | baseline |
| 2026-11-17 | e5d4f2c+ | make test-local | 17/0 | session | baseline |

## Issue log

| ID | Found in | Symptom | Root cause | Fix (commit) | Verification | Status |
|---|---|---|---|---|---|---|
| I-01 | design review, session 2 | Installer admin account (sudo) would ship on image | No build step removed it | finalize removes UID≥1000 except developer; verify checks (e5d4f2c) | lint only; **VM test pending (T6.4)** | OPEN-untested |
