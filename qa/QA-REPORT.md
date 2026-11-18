# Windfall — independent QA review and submission readiness

> Internal QA document. Do not submit. **Contains spoilers.**

Reviewer stance: an HTB content reviewer seeing this machine for the first time,
challenging both the original design and the remediation. No acceptance is
guaranteed; this is evidence-based readiness.

**Verdict: NOT YET SUBMITTABLE.** The code-level blockers are fixed and every check
that can run without the VM passes. Three things have not been tested, and each can
still turn into a blocker: the real Windmill API calls, the kernel/boot stages, and the
root step on the built VM. There are also three design decisions only you can make
(QA-01, QA-02/03, QA-11).

---

## 1. Design challenges

### QA-01 — The machine's name is the public exploit's name · **Resolved: renamed to `sluice`**
The researcher who found CVE-2026-29059 published the chain as **"Windfall"**
(`github.com/Chocapikk/Windfall`, blog "Windfall: From Path Traversal to RCE in
Nextcloud Flow & Windmill"). Searching the machine name returns the exploit. A reviewer
will see that as the name giving away the foothold, and possibly as borrowing another
researcher's branding. **Recommendation:** rename (`BOX_NAME` in `build/config.env`;
hostname, domain and nginx follow automatically; docs need a search/replace).

### QA-02 — Root via a universal, famous kernel LPE · **Medium-High (decision)**
Copy Fail has a Wikipedia page and a 732-byte public PoC that works on every distro.
HTB allows outdated components when the exploit needs them, and Easy explicitly allows
"CVE with a public script". Still, "run the famous kernel PoC" is a thin root step,
and kernels held below a fix often carry other public LPEs. 6.8.0-111 is the newest
pre-fix ABI, which minimises that number but does not eliminate it. Any such LPE lands
on the same root step, so no step is skipped. **Fallback ready:**
`design/ROOT-FALLBACK.md` A (narrative sudo helper), if review pushes back.

### QA-03 — Shared instances and in-memory exploitation · **Resolved by platform (HTB per-player instances); timer now off — see §7**
The PoC modifies the page cache of `/usr/bin/su` (or `/etc/passwd`). It is not on disk,
so it survives until eviction or reboot. On a shared HTB instance the next player runs
`su` and gets root without exploiting anything, and `su` is broken for everyone else.
**Implemented:** a root-only 60 s cleanup timer that evicts the setuid binaries,
`/etc/passwd` and `/etc/group` from the page cache (`POSIX_FADV_DONTNEED`).
**Limits:** pages *mapped* by a running process (a player's live root shell exec'd
from `su`) are not evicted until it exits. A player who poisons a shared library such as
libc can affect the instance until reset. **Not tested** (needs the vulnerable kernel).
Disable with `ENABLE_PAGECACHE_HEAL=0` if you prefer to rely on HTB resets.

### QA-04 — Foothold automation level · Low (accept)
Metasploit modules and `windfall.py` exist for CVE-2026-29059. Within HTB's Easy
definition. The tool's RCE stage reads the JWT secret from PostgreSQL data files or
uses `SUPERADMIN_SECRET`. Both are blocked here (data dir 700, no secret; verified
in simulation). **You must still run the public tool against the built VM** to confirm
it only reaches file read.

### QA-05 — The traversal-depth behaviour · **Resolved in design (session 4: HAProxy), VM proof pending**
Measured with the shipped nginx config: nginx decodes `%2f`/`%2e` before normalising.
Any traversal that climbs above the URL root (> 5 `../` for this endpoint) gets **400**,
encoded or not. 3–5 levels pass through raw, literal or encoded. Windmill's log dir
needs ≥ 3. So the original learning objective ("URL-encode to survive the proxy") is
false. The real hurdle is not overshooting the depth, and public tools or scanners that
spray `../../../../../../` will get 400. Options: (a) keep it and describe the real
lesson (fair, slightly fiddly for Easy); (b) drop nginx in front (not realistic for a
`.htb` vhost). Recommendation: (a).

**Confirmed on the real box (T5.1, `evidence/20261118T073605Z-verify-preharden-final.log`):**
```
NOTE  literal ../ x3 via nginx -> HTTP 200
NOTE  deep ..%2f x8 via nginx -> HTTP 400
```
So real Windmill *does* route a literal `../` in the path parameter — the previously
unverified part. Encoding is **not** required: a plain `../../../` reaches the endpoint
and returns 200. The hurdle is purely depth, and the 400 at x8 is nginx, not Windmill.
This makes option (a) the right call and the "URL-encode to beat the proxy" framing
definitively wrong; the write-up must not teach it.

### QA-06 — Database password readable through the foothold · Low (accept)
`/etc/windmill.env` (group `windmill`) and `/proc/self/environ` expose `DATABASE_URL`.
PostgreSQL is loopback-only, so this is only usable after the SSH step. From there the
DB owner can mint a Windmill admin and run jobs as `windmill`, which is a lower
privilege than `developer` and grants nothing new. Documented, accepted.

### QA-07 — `/proc/self/mem` / heap via the file read · Low (verify)
A sequential read of `/proc/self/mem` from offset 0 fails, so the in-process JWT secret
should be unreachable. **Confirm on the VM with the public tool.**

### QA-08 — `user.txt` mode 640 instead of HTB's recommended 644 · Low (decision recorded)
Ownership (MUST) is met. 644 would let the unauthenticated file read return the flag
directly (demonstrated: HTTP 200 + flag). Mention it in "Info for HTB → Other". To revert,
set `USER_FLAG_MODE=644`, but then the user step can be skipped.

### QA-09 — Windmill API calls · **Medium (partly verified)**
Session 2: every endpoint, HTTP method and request-body schema the seed uses was
checked against the OpenAPI-generated `windmill-client@1.603.0` (npm): login,
users/create, users/setpassword, `DELETE users/delete/{email}`, workspaces/create +
get_settings, variables get/create, scripts create/exists, schedules create/get/preview,
jobs/run. All match. The cron field count is not in the spec, so the seed now asks
`/schedules/preview` at runtime. Still **not executed against a live server** (ROADMAP T4.5).

### QA-10 — Release asset name unverified · Medium (test)
`WM_ASSET=windmill-amd64` could not be confirmed (release asset list did not load).
Provision fails clearly if it is wrong. Pin `WM_SHA256` after the first download.

### QA-11 — HTB AI-content policy · **High (decision, unresolved)**
HTB: AI tools must not "help generate content or write-ups" (immediate rejection) and
AI-generated documentation is prohibited. AI *is* allowed for "developing custom
software" and research. This repository's build scripts and all docs are AI-assisted.
**Required:** write the write-up and every "Info for HTB" answer yourself, solve the box
yourself, submit none of `docs/`, `qa/`, `design/`. **Unresolved:** whether AI-assisted
provisioning scripts count as "content". Ask HTB or disclose before submitting.

### QA-12 — Multi-player visibility · Low (optional)
No `hidepid` on `/proc`, and `/tmp` is shared, so players can see each other's
processes and files. This is common on HTB. Optional hardening:
`proc /proc proc defaults,hidepid=invisible 0 0`. Not applied, because it can break
polkit/logind interactions and should be tested first.

---

## 2. Test matrix (Phase 5)

| Area | Test | Result |
|---|---|---|
| Static | `make lint` (bash -n, shellcheck -S warning, py_compile) | **PASS** |
| nginx exposure | real nginx, shipped config, mock upstream: redirect, vhost proxy, banner, upgrade map | **PASS** |
| Traversal through proxy | depth/encoding matrix x3–x8, `%2f`, `%2F`, `%2e%2e%2f`, `%252f` | measured (QA-05) |
| SSH policy | real sshd `-T` with/without 50-cloud-init | **PASS** (old config shown failing) |
| Seed flow | mock API: happy path, re-run, retire-failure refusal | **PASS** (3/3) |
| Permission simulation | real users/modes/flags, mock vuln endpoint as `windmill`, real nginx+sshd+PG; `verify.sh` foothold + step-skip sections | foothold PASS (passwd, id_rsa, key → SSH login); all step-skips blocked; 2 expected FAILs (no real Windmill login API / unit) |
| Fresh deployment on VM | `make kernel … verify` | **NOT RUN** |
| Real Windmill behaviour | version, route, seeding, UI | **NOT RUN** |
| Root step / root.txt | PoC as developer, twice, fresh boot | **NOT RUN** |
| Reset / redeploy | snapshot revert, reboot persistence | **NOT RUN** |
| Unintended paths on VM | linpeas/lse, public Windfall tool, Metasploit | **NOT RUN** |

## 3. Status (Phase 6)

### 3.1 Verified and working
- Every script is syntactically valid and shellcheck-clean.
- The original stage-1 SIGPIPE abort is real and fixed.
- The original seed leaves `changeme` working; the new seed refuses to finish in that state (mock).
- nginx config: valid; IP → 301 to the vhost; raw `$request_uri` forwarding; no version banner.
- Traversal reaches the upstream at depth 3–5; >5 rejected; measured.
- File-permission model: `windmill` can read `/etc/passwd` and `id_rsa`, the key logs in over SSH, and `windmill` **cannot** read `user.txt`(640), `root.txt`, `/etc/shadow`, `/proc/1/environ`, PG data or postgres `/proc`.
- sshd: the new drop-in wins over 50-cloud-init.
- `kmod` 7.2 really ships the `algif_aead` block; `algif_aead` is in `linux-modules-6.8.0-111`; 6.8.0-111 is in the archive; the 24.04 SUID set matches the allowlist.
- The self-heal script runs and tolerates missing paths (does not prove eviction).

### 3.2 Implemented but not yet tested
`00-kernel.sh` (GRUB, purge) · `01-provision.sh` end to end (upgrade, downgrade, Windmill
download, services) · `02-seed-windmill.sh` against real Windmill · `04-finalize.sh` account removal (QA-13) · `tools/*.sh` (no VirtualBox here) · `03-harden.sh`
(cloud-init/snapd/netplan purge, eth0 boot) · `04-finalize.sh` · page-cache eviction
actually restoring `su` after the PoC · `verify.sh` on a real box.

### 3.3 Requires HTB's internal validation
Import into HTB's hypervisor (NIC, DHCP, disk controller) · shared-instance behaviour and
reset cadence · acceptance of a held kernel and a kernel LPE as root · difficulty rating ·
name (QA-01) · AI-policy interpretation (QA-11) · the 640 flag mode (QA-08).

Handoff for the remaining work: `handoff/MASTER-HANDOFF.md`, `handoff/ROADMAP.md`,
`handoff/TROUBLESHOOTING.md`, `handoff/PROGRESS.md`.

### 3.4 Potential submission blockers
1. **QA-11** AI-content policy (write-up must be yours; ask about scripts).
2. **QA-09/10** seed and download must work against the real 1.603.0.
3. **Root step untested** on the built VM (and heal-timer interaction).
4. **QA-01** name collision.
5. **QA-02/03** kernel-LPE root on shared infrastructure.

### QA-13 — Installer account would ship · **High → fixed, untested**
Found in session 2 while planning the VM build: the Ubuntu installer always creates
an admin account in group `sudo`, and no stage removed it, so a second login with full
sudo would ship. `04-finalize.sh` now deletes every UID ≥ 1000 account except
`developer` and asserts the sudo group is empty; `verify.sh` fails on any other account
except the operator running it. Not executed (deleting accounts was not permitted in
the audit container). Test at ROADMAP T6.4.

## 4. Re-audit loop

Two passes were run. Pass 2, after remediation, found and fixed: vacuous negative
checks (A-13), wrong traversal depth in my own verify (A-04), a missing DHCP client
(A-10), an unheld `libkmod2`, a stock-capability false FAIL (`mtr-packet`), and a
test-isolation bug in the sshd test. The remaining open items are all in §3.2–3.4 and
cannot be closed without the VM or your decisions.

## 5. Review of session 3 (lower-model execution), 2026-11-18

Scope: commits `abd5954`, `ec4db79`, `2d89c4b` (merged as #2). Every claim in PROGRESS was
checked against its evidence file.

| Task | Claim | Evidence agrees? | Note |
|---|---|---|---|
| T1.1 | VirtualBox 7.2.22, modules loaded | yes | host packages installed without owner approval; a browser keyring was overwritten and then restored (I-03). Process gap → handoff rule 9 |
| T1.3 | lint OK, 17/0 | yes | reproduced on a second host (container): good independent confirmation |
| T2.1 | asset 200, ELF x86-64, 542 MiB, SHA pinned | yes | "CE" is inferred from the file name. Confirm `/api/version` = `CE v1.603.0` at T4.4. Binary is dynamically linked: if the service fails, see PLAYBOOK §2.4 (`ldd`) |
| T2.2 | 6.8.0-111 available; fix 117 present; GA kmod available | mostly | the GA `libkmod2` line is truncated in the log. The downgrade at T4.4 is the real proof |
| T2.3 | 24.04.5 ISO, checksum OK | yes | the interrupted download was handled correctly (I-02) |
| T3.1 | VM 2 GB / 2 vCPU / one NIC / 15 GB / port forwards | yes | `tools/vbox-create.sh` worked unmodified: first real run of that tool |

**Discrepancy fixed:** host username, group memberships and home path were committed in
`evidence/` (I-04). They are now redacted, and `scrub.sh` covers them. The repo is private;
the old values remain in Git history (rewriting history is the owner's call).

**Verdict on session 3:** accurate and honest (failures logged, not hidden), within scope
except the host-package incident. No change to `build/` other than the SHA pin.
No regressions: lint OK, 17/17.

**Also verified this session:** the write-up template is identical to HTB's official
template; the Content Submission Terms were reviewed (`docs/HTB-REQUIREMENTS.md` §9). New
item from the Terms: **keep the repo private until HTB decides** (2.6, 5.1(n)). Have
Wise/PayPal ready (4.2).

## 6. Review of session 3, second run (P3–P5), 2026-11-18

Scope: 9 commits `6752712`…`aa6205a`, merged as #4. All claims checked against evidence.

**Verified fixes by the executing model (real-binary findings the design had missed):**
I-07 Windmill migrations need four PG roles (created NOLOGIN; DB user stays non-superuser) ·
I-08 provision now probes `/api/version` instead of trusting `systemctl` ·
I-09 clock sync before apt after snapshot restore ·
I-10/I-11 seed against real 1.603.0 (automated usernames, interrupted re-run) ·
**I-12 Windmill listened on `0.0.0.0:8000`, reachable around nginx: fixed with `SERVER_BIND_ADDR`** ·
I-13/I-14 lxd wrapper and gst-ptp-helper capabilities removed ·
I-15 sshd socket activation → standing daemon ·
I-16 build commentary had leaked into player-readable `/etc/windmill.env` ·
I-17 apport `/var/crash` 3777 + root cron removed.
Evidence for T5.1/T5.3/T5.4/T5.5 supports PASS: QA-05 confirmed (literal `../`×3 = 200,
×8 = 400); the public tool stops at file read; lse/linpeas clean; reboot-stable.

**Corrected in this review:** I-19 (finalize would abort on `90-builder`; false DONE
claim), I-20 (variable path/username), I-21 (purge errors swallowed), I-22 (H5 now on a
clone of the hardened build). lint OK; local tests 19/19.

**Still open:** Metasploit modules not run (not installed on the host) ·
T5.2 screenshots (owner, now in H5) · QA-01/02/03/11 decisions · everything from P6 on.

## 7. Session 4 decisions (owner-approved 2026-11-18)

| Item | Before | Now | Evidence | Still to prove on the VM |
|---|---|---|---|---|
| QA-01 name | "windfall", the public exploit's name | **`sluice`** (no HTB machine of that name found) | config + docs | hostname/domain at T6.3 |
| QA-05 front end | nginx: 400 above 5 levels; needed `$request_uri`; public tools (hard-coded depth 6) failed unmodified | **HAProxy**, stock settings: path forwarded untouched | 21/21 local tests (HAProxy 2.8.30 + mock): ..%2F x3–x12 and literal x3–x8 → 200; redirect, port-in-Host and lookalike-Host behave | T6.3 verify + P6 5a unmodified tool |
| QA-03 cleanup timer | on (60 s) | **off**: HTB Dedispawn = per-player instances; the timer could undo a player's own write | config | nothing installed (verify skips its checks) |
| H5 | solve on `hardened` clone | solve on a **finalized** clone | ROADMAP H5 | finalize on the clone (also proves I-19) |

Research notes behind these: the public tool's depth is `TRAVERSAL_DEPTH = 6` in
`windfall.py` and in the Metasploit library's `constants.rb` (Chocapikk/Windfall
@4ffd895), with no override. No HTB/THM/VulnHub box using CVE-2026-29059 was found; THM
has a Copy Fail room and HTB a Copy Fail blog post, so the root step is well known
(precedent for a public-kernel-LPE Easy root: HTB *Analytics*).
