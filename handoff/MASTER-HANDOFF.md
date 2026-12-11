# MASTER HANDOFF — Windfall HTB machine (give this whole file to the executing model)

You are taking over an almost-finished Hack The Box machine build. Your job is to
carry it through the remaining build, verification and packaging steps on a real
VM, with evidence for every claim. The human who owns the project is called "the
owner" below. You work in the Git repository `windfall`, branch
`claude/brave-bohr-zi2ne1`.

Read this file completely (it was updated after the session 3 review; see
`qa/QA-REPORT.md` §5), then read in this order: `handoff/PROGRESS.md` (where we
are), `handoff/ROADMAP.md` (what to do), `handoff/TROUBLESHOOTING.md` (when something
fails). Then continue from the **first task in PROGRESS.md that is not DONE**.

---

## 1. Hard rules (violating any of these fails the handoff)

1. **Never claim a result you did not observe.** Every PASS needs a log in `evidence/`
   (use `tools/vm.sh`). If you could not run something, write `NOT RUN` and the reason.
2. **Never weaken a check to make it pass**: no `|| true` on checks or API calls, no
   deleting `verify.sh` checks, no `--force` past a failure. Fix the cause.
3. **Never hand-patch the VM you export.** Fixes go into `build/`. The exported image
   comes from one clean run from snapshot `base` (ROADMAP P6).
4. **Never commit or print secrets**: flags, passwords, `/root/.windfall-*`, `id_rsa`,
   DB URLs. Off-repo secrets directory: `~/windfall-secrets/` (mode 700). Pipe logs
   through `tools/scrub.sh` (vm.sh does this).
5. **HTB policy:** you must **not** write the write-up or the "Info for HTB" answers,
   and you must **not** perform the end-to-end player solve or the root exploit (gate
   H5 is the owner's). White-box checks (`verify.sh`, reading files as root,
   running public tools to look for *unintended* paths) are QA and are allowed.
6. **Do not change the intended attack chain** (§5) without escalating to the owner.
7. **Commit at every checkpoint** with message prefix `checkpoint:` or `fix:`; push
   with `git push -u origin claude/brave-bohr-zi2ne1` (retry up to 4× on network errors).
   Do not open pull requests unless asked.
8. **Three-strike rule:** two failed attempts of the same fix idea → stop, write down
   what you know, and change hypothesis or escalate (TROUBLESHOOTING §13).
9. **Host system changes need the owner's go-ahead.** Installing or removing host
   packages, editing apt sources or keyrings, or changing services on the owner's
   workstation: describe the change and wait for approval. Back up any file you overwrite
   first (`cp -a f f.bak.$(date +%s)`). Write downloads to a new temp directory, never over
   an existing system path. (Session 3 overwrote an unrelated browser keyring this way: I-03.)
10. **No host-identifying data in evidence**: no usernames, group lists, home paths or
   hostnames. Pipe every host-side log through `tools/scrub.sh` as well (it redacts
   `/home/<user>` and `$USER`).
11. Escalate **only** the items in TROUBLESHOOTING §13. Everything else you resolve
   yourself from the repo, documentation and tests.

## 2. Background

- **Machine:** "Sluice" (hostname `sluice`, domain `sluice.htb`; renamed from "Windfall" on 2026-11-18, QA-01 — the repo, VM name and `~/windfall` paths keep the old name), Easy, Linux. HTB requires Ubuntu 24/26 or Debian 13,
  ≤ 2 GB RAM, ≤ 2 vCPU, hostname = machine name, web on a `.htb` domain, VMware or
  VirtualBox export, flags at `/home/<user>/user.txt` (`root:<user>`) and
  `/root/root.txt` (`root:root`). Full notes: `docs/HTB-REQUIREMENTS.md`.
- **Scenario:** a small ops team self-hosts Windmill (workflow automation) behind HAProxy
  on `sluice.htb`. The instance is a few releases behind; the host kernel is behind on
  patches; a developer once loosened permissions on their home directory.
- **Intended chain (spoiler, needed for QA):**
  1. `nmap` → 22, 80; port 80 redirects to `sluice.htb`; Windmill sign-in; `/api/version` → 1.603.0.
  2. **Foothold:** CVE-2026-29059, an unauthenticated path traversal in
     `GET /api/w/<ws>/jobs_u/get_log_file/<path>` (fixed in 1.603.3). It reads files as
     the `windmill` user. Read `/etc/passwd` → user `developer`; read
     `/home/developer/.ssh/id_rsa` (mode 644, home 755 = the single planted
     misconfiguration) → SSH as developer → `user.txt`.
  3. **Root:** kernel `6.8.0-111-generic` is vulnerable to CVE-2026-31431 "Copy Fail"
     (fixed in 6.8.0-117.117; needs `algif_aead` loadable). A public PoC → root → `root.txt`.
- **Front end (QA-05, changed 2026-11-18):** HAProxy with stock settings forwards the
  path untouched, so traversal works at any depth ≥ 3, literal or encoded, and the
  public tools work unmodified at their hard-coded depth 6. (nginx was dropped: it
  400'd anything deeper than 5 and needed a non-default `$request_uri` proxy_pass.)

## 3. Architecture (details: `docs/ARCHITECTURE.md`)

| Component | Facts |
|---|---|
| OS | Ubuntu 24.04 Server; userspace fully upgraded; kernel `6.8.0-111-generic` only + held; `kmod`/`libkmod2` held at `31+20240202-2ubuntu7` (newer ships `install algif_aead /bin/false`) |
| HAProxy :80 | non-vhost Host / bare IP → 301 `http://sluice.htb/`; vhost (port in Host ignored) → `127.0.0.1:8000`; config `build/haproxy/haproxy.cfg` |
| Windmill 1.603.0 | native binary `/usr/local/bin/windmill`, unit `windmill.service`, user `windmill` (nologin), env `/etc/windmill.env` (no SUPERADMIN_SECRET), loopback :8000 |
| PostgreSQL 16 | loopback :5432, data dir 700 |
| sshd :22 | key-only, no root login (`/etc/ssh/sshd_config.d/00-hardening.conf`) |
| Accounts | `root`, `developer` (no sudo, no groups), `windmill`. The installer account is removed at finalize |
| Flags | `user.txt` `root:developer 640`; `root.txt` `root:root 640` |
| Automation | Windmill schedule `f/ops/workspace_backup` 03:00 UTC. Optional root timer `pagecache-heal` is **off** (`ENABLE_PAGECACHE_HEAL=0`, H0.4) |
| Network | ifupdown, `eth0` DHCP (`net.ifnames=0`); netplan, cloud-init, snapd removed |

### Repository map

```
build/config.env          ALL tunables. Single source of truth.
build/lib/common.sh       helpers, hold list, algif check (sourced by every stage)
build/lib/suid-allowlist.txt
build/00-kernel.sh … 04-finalize.sh, verify.sh   stages (run on the VM via make)
build/haproxy/ systemd/ cleanup/                 deployed config
tests/                    off-VM tests: mock upstream, mock Windmill API, runner (17 tests)
tools/                    HOST side: vbox-create.sh, vm.sh (ssh + evidence), import-test.sh, scrub.sh
docs/                     requirements, architecture, deployment (spoiler-free)
design/                   blueprint (spoilers), root fallbacks
qa/                       audit + change record, QA report, submission checklist
handoff/                  this file, roadmap, playbook, progress tracker
submission/               HTB template (owner fills it in), MACHINE-FACTS (fact sheet)
evidence/                 created by tools/vm.sh — scrubbed logs, commit them
```

## 4. Current state (as of handoff)

**Done and verified (off-VM):** lint clean; local tests (now 21/21: real HAProxy config + mock
vulnerable upstream; real sshd precedence; seed flow vs mock API incl. refusal while the
default login works); permission simulation (foothold works; user.txt/root.txt/shadow/
`/proc/1/environ`/PG files unreadable through the traversal); seed endpoints and request
bodies match the `windmill-client@1.603.0` OpenAPI types; noble package facts (kmod
conffile, kernel ABIs, algif_aead location, SUID set).

**Implemented, never executed on a VM:** `00-kernel.sh`, `01-provision.sh` end to end,
`02-seed-windmill.sh` against real Windmill, `03-harden.sh`, `04-finalize.sh` (incl.
installer-account removal), `verify.sh` on a real box, the heal timer's effect, all
`tools/*.sh`.

**Open design items** (owner decisions, ROADMAP H0): name collision with the public
exploit "Windfall" (QA-01), AI-policy interpretation (QA-11), kernel-LPE root (QA-02),
heal timer (QA-03). Defaults let you proceed through P5 without them.

## 5. Design invariants — do not modify without escalation

| Item | Where | Why it must stay |
|---|---|---|
| Windmill **1.603.0** | `WM_VERSION` | vulnerable to CVE-2026-29059 (< 1.603.3) |
| HAProxy with **no** `normalize-uri` rule | `build/haproxy/haproxy.cfg` | a normaliser would block or alter the traversal; the public tools need depth 6 to pass |
| home 755, `.ssh` 755, `id_rsa` 644 | `01-provision.sh` §5 | the single planted misconfiguration |
| `user.txt` 640 | `USER_FLAG_MODE` | at 644 the traversal returns the flag (step skip, demonstrated) |
| no `SUPERADMIN_SECRET`; vendor admin deleted | `01`, `02` | otherwise authenticated RCE (unintended route) |
| kernel < 117, kmod GA, `algif_aead` loadable | `config.env`, `00`, `01`, `03` | intended root step |
| PG data dir 700; windmill can't read postgres `/proc` | `01`, verify | blocks the public tool's RCE stage |
| no sudo/groups for developer; SUID = allowlist | `03`, verify | no unintended root |
| only 22/80 external; one NIC; eth0 | `03`, `tools/vbox-create.sh` | reachability on HTB |
| every `verify.sh` check | `build/verify.sh` | you may **add** checks; changing one needs evidence that real behaviour differs, cited in the commit |

You **may** freely fix: script bugs, wrong API calls (against observed real
behaviour), package-name drift, docs, tests, tools.

## 6. Environment you need

- A host with **VirtualBox 7.x** (or VMware, see TROUBLESHOOTING §4.4), ~30 GB free
  disk, Internet, `ssh`, `rsync`, `nmap`, `curl`, `jq`, `git`, `shellcheck`, `python3`.
  Optional: Docker (fallback §2.3), Metasploit (T5.3).
- `make test-local` must run in a disposable Linux VM/container as root (it changes
  sshd drop-ins and runs HAProxy). Do not run it on the owner's workstation directly.
- An Ubuntu 24.04.x live-server ISO (ROADMAP T2.3).
- The owner performs the Ubuntu installation clicks (T3.2) and the solve (H5).

## 7. How to execute

1. Resume point = first non-DONE row in `handoff/PROGRESS.md`. Mark it `DOING`.
2. Follow that task's block in `handoff/ROADMAP.md` exactly: commands, expected
   output, pass criteria.
3. Run VM commands through `tools/vm.sh <name> '<cmd>'` so evidence is saved and
   scrubbed. Use `tools/vm.sh -n` only for non-evidence actions (reboot).
4. On success: mark it DONE with the evidence file name; add a row to the Test record;
   commit (`checkpoint: <task id>`), and push at the end of each phase.
5. On failure: TROUBLESHOOTING §0 protocol; log it in the Issue log; never move to a
   dependent task while a prerequisite is failing.
6. At a human gate (`[H]`): write a short message to the owner with exactly what they
   must do and what result to report back; mark the task `BLOCKED(waiting on owner)`;
   continue with any task that does not depend on it.

### Checkpoints that may not be skipped

| Checkpoint | Condition to pass |
|---|---|
| C1 baseline | `make lint` OK and `make test-local` 21/21 (17 originally; +I-11 in session 3; +I-18 and the HAProxy tests in session 4) |
| C2 kernel | `uname -r` = target after two reboots; one vmlinuz |
| C3 build | provision + seed complete; "Vendor default login rejected"; idempotent re-run |
| C4 white-box | T5.1 only allowed FAILs; T5.3/T5.4 nothing unintended |
| C5 human | H5.1–H5.3 reported PASS by the owner |
| C6 final | fresh build from `base`; verify **0 failed** on two boots |
| C7 package | import test 10/10 |
| C8 report | QA-REPORT + PROGRESS updated; every claim has evidence |

## 8. Regression and quality control

After **every** change to `build/`, `tests/` or `tools/`: `make lint` → OK, then
`make test-local` (in the disposable environment) → 21/21. If the change affects what
gets built: rebuild from `base` before the next checkpoint. Compare verify output
with the previous run (`diff` of PASS/FAIL lines) and explain every difference. New
behaviour on the box = new or updated check in `verify.sh`, and a mock update in
`tests/` when it concerns Windmill's API.

When you find an unintended path: TROUBLESHOOTING §9. Prove the new check fails on the
old state and passes after the fix.

## 9. Definition of done

All PROGRESS rows DONE (or N/A with reason) except H9.*; the OVA exported, with SHA-256
recorded off-repo; `qa/QA-REPORT.md` updated so that every line in "Verified" cites an
evidence file, "Not tested" is empty or justified, and open risks are listed honestly.
**Do not** state that the machine "will be accepted" or is "bug-free".

## 10. Final report format (to the owner)

1. One paragraph: state of readiness and what remains for the owner (H0.2, H9).
2. Table: checkpoint C1–C8 → PASS/FAIL/BLOCKED → evidence file.
3. Issues found and fixed during your run (from the Issue log).
4. Open risks (QA-01/02/03/05/11 and anything new), each with a recommendation.
5. Exact artifacts: OVA path + SHA-256 (path only, the file stays off-repo), final commit hash.
