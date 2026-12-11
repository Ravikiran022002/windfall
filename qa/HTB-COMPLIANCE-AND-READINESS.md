# Sluice — HTB Compliance Matrix & Machine Readiness Assessment

> **Internal QA document (do not submit to Hack The Box).**
> **Assessment Date:** 2026-12-11
> **Auditors:** Neon (Architecture, HTB Requirements & Design) and Hydrogen (Implementation, Scripts & Verification)
> **Branch / Commit Reviewed:** `antigravity/htb-machine-audit` (branched off Claude Code's `claude/brave-bohr-zi2ne1` @ `f163983`, with Hydrogen fixes in `4f4514c`)
> **Overall Verdict:** **NOT YET HTB-READY** — High technical quality and strong Easy-box design, but blocked by (1) mandatory clean P6 VM rebuild after stripping shipped config spoilers (HIGH-1), (2) human end-to-end solve & root verification (`H5`), (3) HTB AI-policy clarification (`H0.2` / QA-11), (4) finalize/export/import testing (`T6.4`, `P7`), and (5) human-authored write-up (`H9`).

---

## 1. Requirement-by-Requirement HTB Compliance Matrix

**Primary Authoritative Sources (verified 2026-12-11):**
- `[5307061]` HTB Help Center — *Machine Submission Requirements*: `https://help.hackthebox.com/en/articles/5307061-machine-submission-requirements`
- `[5188378]` HTB Help Center — *Machine Submission Process*: `https://help.hackthebox.com/en/articles/5188378-machine-submission-process`
- `[12325897]` HTB Help Center — *Platform Rules / AUP*: `https://help.hackthebox.com/en/articles/12325897-hack-the-box-platform-rules`
- `[BLOG]` HTB Blog — *Building your first HTB Machine*: `https://www.hackthebox.com/blog/building-your-first-htb-machine`
- `[TMPL]` Official Templates Repo: `https://github.com/hackthebox/public-templates`

| # | Requirement | Level | Source | Verified | Status | Implementation / Evidence |
|---|---|---|---|---|---|---|
| 1 | Supported OS: Ubuntu 24/26 or Debian 13 | **MUST** | `[5307061]` | 2026-12-11 | **PASS** | Ubuntu 24.04.5 LTS (`evidence/20261118T030631Z-T3.2a-accept.log`) |
| 2 | OS fully updated unless older version required for exploit | **MUST** | `[5307061]` | 2026-12-11 | **PASS** | Userspace fully upgraded; only kernel `6.8.0-111-generic` + GA `kmod`/`libkmod2` held for CVE-2026-31431 (`p6-harden.log`) |
| 3 | Linux RAM ≤ 2 GB, CPU ≤ 2 vCPU | **MUST** | `[5307061]` | 2026-12-11 | **PASS** | 2048 MB RAM, 2 vCPUs (`VBoxManage showvminfo windfall`, `host-T3.1-vbox-create.log`) |
| 4 | Linux HDD ≤ 20 GB | **MUST** | `[5307061]` | 2026-12-11 | **PASS** | 15360 MB (15 GB) VDI; total-size guard added to `build/verify.sh` (`4f4514c`) |
| 5 | Hypervisor export: *"VMware Workstation, VirtualBox or ESXi are fine"* (avoid Hyper-V) | **MUST** | `[5188378]`, `[5307061]` | 2026-12-11 | **PENDING** | VirtualBox 7.2 VM ready; export (`T7.2`) and import test (`T7.3`) not yet run |
| 6 | Hostname matches machine name exactly | **MUST** | `[5307061]` | 2026-12-11 | **PASS** | `BOX_NAME="sluice"` (`build/config.env`); verified on boot1/boot2 (`p6-verify-boot2.log`) |
| 7 | Web apps on a `.htb` domain | **MUST** | `[5307061]` | 2026-12-11 | **PASS** | `sluice.htb`; bare IP / wrong Host → 301 redirect (`p6-verify-boot2.log`) |
| 8 | Username matches home directory name | **MUST** | `[5307061]` | 2026-12-11 | **PASS** | `developer` → `/home/developer`; `windmill` → `/home/windmill` (`getent passwd windmill`) |
| 9 | Locale & keyboard set to English (US) | **MUST** | `[5307061]` | 2026-12-11 | **PASS** | `en_US.UTF-8` (`build/01-provision.sh`, `verify.sh:42`, `p6-verify-boot2.log`) |
| 10 | History files → `/dev/null` and `root`-owned | **MUST** | `[5307061]` | 2026-12-11 | **PASS (rebuild needed)** | 9 history files shared via `HISTORY_FILES` in `common.sh` (`4f4514c`); needs clean P6 rebuild + `04-finalize.sh` proof |
| 11 | `/etc/network/interfaces` and `netplan` purged (Best Practices) | **SHOULD** | `[5307061]` | 2026-12-11 | **PASS** | `ifupdown` on `eth0`, `netplan.io` & `/etc/netplan` removed (`p6-verify-boot2.log`) |
| 11b | IP addressing: *"The Machine should have a static IP of your choosing, along with instructions for the changes needed on publishing."* | **SHOULD** | `[5188378]` | 2026-12-11 | **OPEN — owner to confirm with HTB** | Currently configured for DHCP on `eth0`; owner to ask HTB whether DHCP is acceptable or static IP is required |
| 12 | Flag format: 32-hex MD5; paths `/home/<user>/user.txt` & `/root/root.txt`; ownership `root:<user>` & `root:root` | **MUST** | `[5307061]` | 2026-12-11 | **PASS** | Verified on two boots (`p6-verify-boot2.log`) |
| 13 | Flag modes: `user.txt` `644` (*"can change depending on intended exploitation"*), `root.txt` `640` | **SHOULD** | `[5307061]` | 2026-12-11 | **PASS (documented deviation)** | `user.txt` is `640 root:developer` to prevent unauthenticated file-read step skip; permitted by HTB caveat |
| 14 | Realistic web app & environment; NO placeholder/hint/meta-commentary artifacts | **MUST** | `[5307061]` | 2026-12-11 | **FAIL on current snapshot / FIXED across PR #7 + PR #8** | **HIGH-1** (`windmill.service` & `haproxy.cfg` spoilers fixed in `4f4514c`; regex bug fixed in PR #8 `c312851`) + **F-2** (`root@windfall` SSH host keys fixed in PR #8 `00af3e7`); **requires clean P6 rebuild from `base`** |
| 15 | No installer/build account or build artifacts on shipped VM | **MUST** | `[5307061]` | 2026-12-11 | **UNTESTED** | `build/04-finalize.sh` hardened in `4f4514c`, but has **never been executed on a VM** (`T6.4`) |
| 16 | Intended attack path works end-to-end & reproducible | **MUST** | `[5307061]` | 2026-12-11 | **PARTIAL** | Foothold verified (`T6.5a`); **root exploit (CVE-2026-31431) never executed end-to-end** (`H5` owner gate) |
| 17 | No unintended shortcuts / privilege escalations | **MUST** | `[5307061]` | 2026-12-11 | **PARTIAL** | `Chocapikk/Windfall` & `windfall_sqli.py` blocked (`T6.5a`); linpeas/lse clean (`T5.4`); **Metasploit module test never ran** (`p6-msf.sh` loaded 0 modules) |
| 18 | No AI-generated write-up / documentation; AI policy compliance | **MUST** | `[5307061]`, `[12325897]` | 2026-12-11 | **BLOCKED (H0.2 / H9)** | Write-up must be 100% human-written (`H9.1`). Build-script AI assistance (`QA-11`) must be clarified with `submissions@hackthebox.com` |
| 19 | Two separate submission links (VM + editable write-up with screenshots, creds, processes, automation) | **MUST** | `[5188378]`, `[TMPL]` | 2026-12-11 | **PENDING (H9.2)** | Template present (`submission/Machine-Writeup-Template.md`); GUI screenshots & write-up pending owner |
| 20 | Easy difficulty calibration (2–3 steps, unmodified public tools, no binary exploitation) | **GUIDELINE** | `[BLOG]` | 2026-12-11 | **PASS** | 2 clean steps; HAProxy allows unmodified `Chocapikk/Windfall` depth 6 (`T6.5a`) |

---

## 2. Machine Quality & Lab-Design Assessment

| Dimension | Rating | Assessment |
|---|---|---|
| **Realism** | **Strong (4.5/5)** | Genuine native Windmill 1.603.0 + PostgreSQL 16 + HAProxy + seeded Ops workspace (`workspace_backup`, `db_health`, `disk_report`) with real completed job history. Zero Docker-socket crutches or fake hint files (once HIGH-1 rebuild is done). |
| **Originality** | **Strong (4/5)** | Foothold (`CVE-2026-29059` on Windmill) is fresh and uncommon on HTB/THM. Root (`CVE-2026-31431` Copy Fail) is well-known, which slightly lowers originality (QA-02), though acceptable for an Easy box. |
| **Attack-Chain Coherence** | **Strong (4.5/5)** | Clear 2-step progression: port 80 → 301 `sluice.htb` → Windmill version `/api/version` → file read → `/etc/passwd` + `/home/developer/.ssh/id_rsa` → SSH → `uname -r` → Copy Fail → root. Every clue is naturally discoverable. |
| **Difficulty Progression** | **On Target (Easy)** | Switching from nginx to HAProxy resolved the Easy-calibration issue so unmodified public tooling works cleanly. |
| **Security & Isolation** | **Strong (4/5)** | Loopback-only Windmill (`127.0.0.1:8000`) and PostgreSQL (`127.0.0.1:5432`), non-superuser DB role, `user.txt` 640, no `SUPERADMIN_SECRET`, vendor default admin deleted, minimal SUID/capabilities. |
| **Stability & Reproducibility** | **Good (pending H5 & P7)** | Verified `82/0` across two consecutive reboots (`T6.3`), `0` failed systemd units, idempotent provision+seed (`T4.6`). Stability under the actual kernel exploit (`H5.2`) and after OVA import (`T7.3`) remains to be proven. |
| **Player Experience** | **Good (pending HIGH-1 rebuild)** | Once HIGH-1 is rebuilt out of the image, players get a clean, fair, frustration-free Easy Linux box without artificial dead ends. |

---

## 3. Prioritized List of Outstanding Issues

1. **[P0 — BLOCKER] Rebuild snapshot `hardened` cleanly from `base` after HIGH-1 fix (`4f4514c`)**
   - The current `hardened` snapshot (`a728b8d6`) was built from commit `b48e524` and still contains HTB/CVE spoilers in `/etc/systemd/system/windmill.service` and `/etc/haproxy/haproxy.cfg`. Must re-run P6 (`tools/p6-build.sh` → `tools/p6-harden.sh`) once all code changes are merged.
2. **[P0 — BLOCKER] Resolve HTB AI Policy (`H0.2` / QA-11) & Static IP vs DHCP (`U-1`)**
   - Email `submissions@hackthebox.com` to confirm (a) whether AI-assisted provisioning scripts (`build/*.sh`) are permitted under the "custom software" clause when the machine design, human solve (`H5`), and human write-up (`H9`) are completed by the author, and (b) whether DHCP on `eth0` is acceptable or if a static IP with change instructions (`5188378`) is required.
3. **[P0 — BLOCKER] Human End-to-End Solve & Kernel Exploit Verification (`H5.1`–`H5.3`)**
   - Create `vboxnet0` (Host-Only + DHCP), clone and finalize the newly rebuilt `hardened` snapshot, and personally execute the full path (foothold → `user.txt` → Copy Fail root ×2 same boot + ×1 after reboot → verify `su` resets after reboot). Also capture browser screenshots (`T5.2`).
4. **[P1 — REQUIRED] Execute & Verify `04-finalize.sh` (`T6.4`) and P7 OVA Export + Import Test (`T7.1`–`T7.3`)**
   - `build/04-finalize.sh` has never run on a VM yet. Run P6b finalize, strip build-only VM settings, rename VM `windfall` → `sluice`, export `sluice.ova` + SHA-256, and pass `tools/import-test.sh` (10/10 across 2 boots).
5. **[P1 — REQUIRED] Human Write-Up & Two-Link Submission (`H9.1`–`H9.2`)**
   - Write `submission/Machine-Writeup-Template.md` 100% by hand from the human solve. Submit two separate private links (OVA + write-up). Keep repository private until HTB decides.
6. **[P2 — COVERAGE GAP] Untracked `tools/p6-msf.sh` Failed (`Loaded 0 modules`)**
   - Metasploit unmodified-module testing never actually executed because `loadpath` and `set`/`use` ordering in `tools/p6-msf.sh` failed. Fix or consciously document as an accepted gap (the Python `Chocapikk/Windfall` tool already tested both CVEs in `T6.5a`).
7. **[P2 — DESIGN DECISION] Confirm Kernel LPE vs Fallback A (`H0.3` / QA-02)**
   - Default is to keep Copy Fail (`CVE-2026-31431`), with `design/ROOT-FALLBACK.md` Fallback A ready if HTB reviewers push back on holding the kernel and `kmod`.
