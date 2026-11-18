# Windfall — next-step roadmap (execution order)

> Internal. Do not submit. Spoiler level: names the components; the solve itself is
> reserved for the human (gate H5). Read `handoff/MASTER-HANDOFF.md` first.

Notation: **[M]** = executing model · **[H]** = human (the owner) · **[M→H]** = model
prepares, human acts. Every task has an ID; record its status and evidence in
`handoff/PROGRESS.md`. Do not start a task until its prerequisites are DONE.

```
H0 decisions ─┐
P1 host prep ─┼─► P2 pre-flight facts ─► P3 VM creation (H install) ─► P4 build ─► P5 white-box QA
              │                                                               │
              │                                         snapshot "built" ◄────┘
              │                                                │
              │                     H5 human solve on a CLONE of "hardened" (after P6 harden+verify)
              │                                                │
              └────────────────► P6 final fresh build from "base" ─► harden ─► verify ─► finalize
                                                                │
                                                 P7 export + import test ─► P8 reports ─► H9 write-up & submit
```

**Golden rule:** the image you export is produced by one uninterrupted run of the
scripts from the `base` snapshot (P6), never by patching a VM that was used for
testing. Any change to `build/` after P6 starts means P6 starts again.

---

## H0 — Human decisions (non-blocking for P1–P5; blocking for P6)

| ID | Decision | Default if no answer by P6 | Where it lands |
|---|---|---|---|
| H0.1 | Keep the name "Windfall"? (QA-01: it is the public exploit's name) | **DECIDED 2026-11-18: renamed to `sluice`** (R1 done in session 4) | `BOX_NAME` in `build/config.env` |
| H0.2 | AI-assisted build scripts: ask HTB or disclose? (QA-11) | Human's responsibility; flagged as blocker | nothing in repo |
| H0.3 | Root step stays the kernel LPE (QA-02) | Keep | — |
| H0.4 | Keep the page-cache self-heal timer (QA-03) | **DECIDED 2026-11-18: off** (`ENABLE_PAGECACHE_HEAL=0`; HTB instances are per player) | `build/config.env` |
| H0.5 | Front end nginx → HAProxy (QA-05) | **DECIDED 2026-11-18: HAProxy** (public tools work unmodified) | `build/haproxy/haproxy.cfg` |

## P1 — Host preparation [M]

**T1.1 Verify host tooling**
- Run: `VBoxManage --version; nmap --version | head -1; ssh -V; git --version; shellcheck --version | head -2; jq --version; python3 --version`
- Expected: VirtualBox ≥ 7.0, all present.
- Fail → install via the host package manager (PLAYBOOK §1). VMware instead of VirtualBox → PLAYBOOK §4.4.

**T1.2 Get the repo on the work branch**
- Run: `git clone <repo> && cd windfall && git checkout claude/brave-bohr-zi2ne1 && git log --oneline | head -5`
- Expected: HEAD includes "Validate seed API against windmill-client 1.603.0".

**T1.3 Baseline static checks** (prereq T1.2)
- Run: `make lint`. Expected last line: `lint OK`.
- Run `make test-local` **only inside a disposable Linux VM/container** (it edits `/etc/ssh/sshd_config.d`, runs HAProxy). Needs root + haproxy, openssh-server, jq, python3.
- Expected: `local tests: 21 passed / 0 failed`. (17 originally; +I-11 in session 3; +I-18 and HAProxy tests in session 4.)
- Pass criterion = the baseline. Any later change must keep every test passing (21/21 since session 4) and lint OK.

## P2 — Pre-flight external facts [M] (prereq P1)

**T2.1 Windmill release asset** (closes QA-10)
- Run: `curl -sIL -o /dev/null -w '%{http_code} %{size_download} %{url_effective}\n' https://github.com/windmill-labs/windmill/releases/download/v1.603.0/windmill-amd64`
- Expected: `200`. Then download it once on the host: `curl -fL -o /tmp/wm https://…/windmill-amd64 && sha256sum /tmp/wm && file /tmp/wm` → an ELF 64-bit x86-64 executable larger than 50 MB.
- Set `WM_SHA256="<hash>"` in `build/config.env`. Commit `checkpoint: pin windmill sha256`.
- If 404 → list assets: `curl -s https://api.github.com/repos/windmill-labs/windmill/releases/tags/v1.603.0 | jq -r '.assets[].name'`. Pick the **community-edition linux x86_64** binary (not `-ee`), set `WM_ASSET`. No such asset → PLAYBOOK §2.3 (extract from the official image).

**T2.2 Target kernel still published**
- Run (any Ubuntu 24.04 container/VM): `apt-get update -qq && apt-cache policy linux-image-6.8.0-111-generic linux-modules-6.8.0-111-generic`
- Expected: a Candidate version `6.8.0-111.111`.
- Gone → PLAYBOOK §2.2: choose the highest available `6.8.0-N` with N < 117, update `TARGET_KERNEL`, and record why.

**T2.3 Ubuntu ISO**
- Download `ubuntu-24.04.x-live-server-amd64.iso` from releases.ubuntu.com and verify it against `SHA256SUMS` from the same directory.
- Expected: `OK`.

## P3 — Build VM creation [M→H] (prereq P2)

**T3.1 [M] Create VM**: `tools/vbox-create.sh ~/Downloads/ubuntu-24.04.x-live-server-amd64.iso`
- Expected: prints `Memory size: 2048MB`, `Number of CPUs: 2`, NIC 1 NAT with the 2 rules.
- The VM must have **exactly one NIC**. Never add a second one (PLAYBOOK §4.2).

**T3.2 [H] Install Ubuntu** (`VBoxManage startvm windfall --type gui`). Choices:
- Language English, keyboard US · **Ubuntu Server (minimized)** · DHCP on the single NIC
- Disk: use entire disk, **no LVM** (simpler resizing; LVM is also acceptable)
- Profile: name `builder`, server name `windfall`, a password of your choice (this account is deleted at finalize)
- **Install OpenSSH server: yes** · featured snaps: none · reboot, remove ISO
- Then from the host: `ssh -p 2222 builder@127.0.0.1` works, and `sudo -n true` works after `sudo -v`.
- Optional: put the host's public key in `~builder/.ssh/authorized_keys` and set `VM_KEY`. Do not use passwordless sudo; type it per session, or use `sudo -v` with a timestamp.

**T3.2a [M] Acceptance check of the owner's install** (before the snapshot; nothing is changed):
```bash
tools/vm.sh T3.2a-accept 'lsb_release -ds; uname -r; nproc; free -m | awk "/Mem/{print \$2}"; \
  lsblk -dno SIZE /dev/sda; ip -br link | grep -v "^lo"; id builder; systemctl is-active ssh; \
  (snap list 2>&1 | head -3); ls /etc/netplan; apt-get -s dist-upgrade | grep -c "^Inst"'
```
Expected: `Ubuntu 24.04.x LTS`; `nproc` = 2; memory ≈ 1900–2000 MB; disk 15G; **exactly
one** non-loopback link (e.g. `enp0s3`); `builder` in group `sudo`; ssh `active`. Any
kernel is fine at this point (stage 0 replaces it). Snaps present: fine (harden removes
snapd). Pending upgrades: fine (provision upgrades).
Fail: two links → remove the extra NIC in VirtualBox; RAM/CPU wrong → fix it in the VM
settings (powered off); `builder` missing → use the account the owner created and set
`VM_SSH=<that-user>@127.0.0.1` (finalize deletes it either way).

**T3.3 [M] Snapshot `base`**: `VBoxManage controlvm windfall acpipowerbutton; sleep 20; VBoxManage snapshot windfall take base; VBoxManage startvm windfall --type headless`

## P4 — Build [M] (prereq P3; all output via `tools/vm.sh` so evidence is kept)

> **Minimized-install note (I-05, session 3).** "Ubuntu Server (minimized)" ships
> neither `rsync` nor `make`, so the two forms below replace the originals. Do **not**
> install those packages on the VM: `base` is already snapshotted, and anything added
> there lands in the exported image. Every `make <stage>` target is only
> `bash build/<NN>-<stage>.sh` plus a root check, and `tools/vm.sh` already runs as
> root, so calling the script directly is equivalent.

**T4.1 Copy the repo** (instead of `rsync`; same delete-then-copy semantics) →
```bash
tar -czf - --exclude=.git --exclude=evidence --exclude=__pycache__ . \
  | ssh -p 2222 -i ~/.ssh/windfall_build builder@127.0.0.1 \
    'rm -rf ~/windfall && mkdir -p ~/windfall && tar -xzf - -C ~/windfall && echo COPY_OK'
```

**T4.2 Kernel pass 1** → `tools/vm.sh kernel-pass1 'cd ~builder/windfall && bash build/00-kernel.sh'`
- Expected: `GRUB will boot 6.8.0-111-generic` and `Reboot now`.
- Then `tools/vm.sh -n 'reboot'`, wait about 60 s until `ssh` answers.

**T4.3 Kernel pass 2** → `tools/vm.sh kernel-pass2 'cd ~builder/windfall && bash build/00-kernel.sh && uname -r && ls /boot/vmlinuz-*'`
- Expected: `Only 6.8.0-111-generic is installed`, `uname -r` = `6.8.0-111-generic`, exactly one vmlinuz.
- Reboot once more and re-check `uname -r` (proves GRUB_DEFAULT=0 still boots it).

**T4.4 Provision** → `tools/vm.sh provision 'cd ~builder/windfall && bash build/01-provision.sh'`
- Expected: ends with `Stage 1 complete.`; contains `algif_aead is loadable`, `PostgreSQL ready`, `Windmill 'CE v1.603.0' answering`, `HAProxy serving sluice.htb on :80`, and `matches pinned SHA-256` (T2.1 done). With `ENABLE_PAGECACHE_HEAL=0` there is **no** `pagecache-heal` line; that is expected.
- Then copy creds **off-repo**: `ssh -p 2222 builder@127.0.0.1 'sudo cat /root/.windfall-credentials' > ~/windfall-secrets/credentials.txt && chmod 600 ~/windfall-secrets/credentials.txt`. **Never** inside the repo, never into evidence/.

**T4.5 Seed** → `tools/vm.sh seed 'cd ~builder/windfall && bash build/02-seed-windmill.sh'`
- Expected: `schedule cron: …`, `Vendor default login rejected (HTTP 4xx)`, `Seed self-check passed`, `Stage 2 complete.`
- This is the **first run against real Windmill** (QA-09). On any API failure → PLAYBOOK §5.3. Fix the script, never the check.

**T4.6 Re-run idempotency** → run T4.4 and T4.5 again. Expected: both complete; flags unchanged (compare `sha256sum /home/developer/user.txt` before/after); seed prints "already present"/"already exists".

**T4.7 Snapshot `built`** (powered off, as in T3.3).

## P5 — White-box QA on `built` [M] (prereq P4)

**T5.1 Pre-harden verify** → `tools/vm.sh verify-preharden 'cd ~builder/windfall && bash build/verify.sh'`
- Then run: `tools/check-preharden.sh evidence/<that log>` → must end `0 unexpected` (exit 0). The allowed list is `tools/preharden-allowed-fails.txt`: checks that only harden + reboot can satisfy. Never add an entry to that list just to make a run pass; an entry needs a reason that harden/reboot fixes it.
- **Any other FAIL is a defect** → PLAYBOOK, fix, rebuild from `base` (P4 again).
- Record both NOTE lines (literal `../` x3 result; deep x8 = 400). Literal x3 = 200 means encoding is not needed: update QA-05 with the fact.

**T5.2 Windmill UI realism** → open `http://127.0.0.1:8080/` with Host `sluice.htb` (add `127.0.0.1 sluice.htb` to the host's hosts file and browse `http://sluice.htb:8080/`). Log in with the admin from `/root/.windfall-wm-admin`.
- Expected: workspace "Ops Automation", 3 scripts, 1 schedule, ≥ 1 completed run of `workspace_backup`, **no** failed dependency jobs, no placeholder text. Screenshot to `~/windfall-secrets/screens/` (not the repo).

**T5.3 Public-tool unintended-path check** (QA-04, QA-07)
- Clone `https://github.com/Chocapikk/Windfall` on the host into a scratch dir outside the repo. Read its README and usage, and run it against `http://sluice.htb:8080`.
- Run the Metasploit modules for CVE-2026-29059 / CVE-2026-23696 if available (`msfconsole -q -x 'search windmill; exit'`).
- **Pass:** at most arbitrary file read. No token, no RCE, no flag.
- **Fail:** anything more → PLAYBOOK §9 (unintended path). Stop and escalate if the fix would alter the intended chain.

**T5.4 Local enumeration as developer (white-box)**
- On the VM: `sudo -u developer -i` (white-box access, not exploitation). Run linpeas and lse (copy them in with `scp`) and save their output to evidence.
- Expected findings: kernel version (intended), readable `id_rsa` (intended). Anything else that leads to root or to another user → PLAYBOOK §9.
- Delete the tools afterwards.

**T5.5 Reboot stability** → reboot `built`, wait 90 s, `bash build/verify.sh` → same result as T5.1. `systemctl --failed` → 0 units.

## P6 — Final fresh build up to `hardened` [M] (prereq H0.*, all fixes committed)

> **Order changed in session 4.** The owner's solve (H5) now runs on a clone of the
> **hardened** final build, not on pre-harden `built`. Otherwise no human ever plays
> the configuration that ships: harden changes SSH, packages, cron, network naming and
> services. It also saves one full rebuild.

1. `VBoxManage snapshot windfall restore base` (VM powered off) → start.
2. Repeat T4.1–T4.5 on the final commit. Record the commit hash.
3. `tools/vm.sh harden 'cd ~builder/windfall && bash build/03-harden.sh'` → expect `Stage 3 complete`.
4. Reboot. The VM keeps NAT + port forwards; eth0 = the single NIC, so SSH still works.
5. `tools/vm.sh verify-final 'cd ~builder/windfall && bash build/verify.sh'` → **`0 failed`**. The only allowed NOTE is the operator note. It now includes `public-tool depth 6 (..%2F x6) works` and `literal ../ (no encoding) also works`.
5a. **Public tool, unmodified (re-does T5.3 honestly).** On the host, in a fresh clone of `Chocapikk/Windfall` with **no edits** (record `git rev-parse HEAD` and `git status --porcelain` = empty): run `-r /etc/passwd`, `-r /home/developer/.ssh/id_rsa`, `-r /root/root.txt`, `-r /home/developer/user.txt`, `-c id`, `--leak-postgres`, `--dump-all` against `http://sluice.htb:8080` (add `127.0.0.1 sluice.htb` to the host's hosts file). Pass: the first two succeed; everything else fails. Save as `evidence/host-T6-pubtool-unmodified.log`. If Metasploit is installed, also run `auxiliary/gather/windmill_file_read` and `exploit/linux/http/windmill_path_traversal_rce` from the repo's `metasploit/` directory; otherwise record "not run".
6. Second reboot → `bash build/verify.sh` again → `0 failed`.
7. Power off cleanly. `VBoxManage snapshot windfall take hardened`. **Do not finalize yet.**

## H5 — Human solve and root-step test [H] (prereq P6, on a FINALIZED CLONE of `hardened`)

The clone is finalized first, so the owner plays **exactly** the image that will ship:
no `builder` account, no passwordless-sudo drop-in, no build files.

```bash
VBoxManage clonevm windfall --snapshot hardened --name sluice-solve --register
VBoxManage startvm sluice-solve --type headless          # still NAT + 2222/8080 forwards (original VM must be off)
# wait for ssh on 2222, then finalize the CLONE (it powers itself off):
tools/vm.sh -n 'cd ~builder/windfall && printf "FINALIZE\n" | bash build/04-finalize.sh'
VBoxManage modifyvm sluice-solve --natpf1 delete ssh --natpf1 delete http --nic1 hostonly --hostonlyadapter1 vboxnet0
VBoxManage startvm sluice-solve --type headless
```
(Create `vboxnet0` first: PLAYBOOK §4.1.) Find the box with `nmap -sn 192.168.56.0/24`
and play it from the attacker machine. Never log in to it. A finalize that aborts on the
clone is a real defect: fix it in `build/04-finalize.sh` before touching the original.

- [H] From an attacker VM: nmap → web → foothold → user.txt → root step → root.txt. Take screenshots. The model must not do this (HTB: AI must not solve the machine for you).
- [H] Root step twice on one boot; then reboot and once more.
- [H] **Reset test (QA-03):** after a root step, **reboot** the clone. In a new SSH session as developer, run `su` → it must prompt for a password (the in-memory change is gone). The cleanup timer is off, so do not expect it to recover without a reboot.
- [H] Screenshots of the Windmill UI (T5.2's remaining part) can be taken on this clone.
- [H] Report the results to the model (pass/fail per item). The model records them; it never invents them.
- Delete the clone afterwards: `VBoxManage unregistervm sluice-solve --delete`.
- **If H5 needs any fix:** fix it in `build/`, then P6 again from `base`, then H5 again.

## P6b — Finalize [M] (prereq H5 PASS)

1. `VBoxManage snapshot windfall restore hardened` → start (still NAT + port forwards).
2. `tools/vm.sh -n 'cd ~builder/windfall && printf "FINALIZE\n" | bash build/04-finalize.sh'`. The connection drops at poweroff, which is expected. If finalize aborts (e.g. "Unexpected rule in /etc/sudoers.d"), the VM is still up: read the message, fix `04-finalize.sh`, restore `hardened`, retry.
3. `VBoxManage showvminfo windfall | grep State` → `powered off`. **Do not start it again.**

## P7 — Export and import test [M]

1. Remove build-only settings: `VBoxManage modifyvm windfall --natpf1 delete ssh --natpf1 delete http`, `VBoxManage storageattach windfall --storagectl IDE --port 0 --device 0 --medium emptydrive`.
1a. Rename the VM so the exported appliance carries the machine's name: `VBoxManage modifyvm windfall --name sluice` (powered off). Use `sluice` in the commands below.
2. `VBoxManage export sluice --output ~/windfall-secrets/sluice.ova --ovf20 --manifest` → `sha256sum` it.
3. `tools/import-test.sh ~/windfall-secrets/sluice.ova vboxnet0` → `import test: 10 passed / 0 failed` (create the host-only network first: PLAYBOOK §4.1).
4. Keep `sluice` powered off; take snapshot `clean-final`.

## P8 — Reports [M]

- Update `qa/QA-REPORT.md` §2/§3 with the evidence file names from P4–P7 and H5 results. Move items from "not tested" to "verified" **only** with evidence.
- Update `handoff/PROGRESS.md` (every ID DONE or explicitly BLOCKED with reason).
- `make lint` → OK; commit `checkpoint: final QA`; push.

## H9 — Human: write-up and submission

Write `Machine-Writeup-Template.md` yourself (HTB AI policy). Use `submission/MACHINE-FACTS.md`
only to check facts. Submit two links (VM, write-up), as `qa/SUBMISSION-CHECKLIST.md` §F says.

---

## R1 — Rename procedure (DONE in session 4: windfall → sluice; kept for a further rename)

1. `build/config.env`: `BOX_NAME="<newname>"` (lowercase, letters only).
2. `grep -rIl -i windfall --exclude-dir=.git . ` → update docs, `submission/MACHINE-FACTS.md`, and README titles. **Leave** references to the public tool `Chocapikk/Windfall` (that is the real tool's name), the repository name, `~/windfall` paths and historical records (evidence, issue log).
3. `make lint && make test-local` → all pass (21/21). Commit `checkpoint: rename to <newname>`.
4. P6 from `base` (the hostname is set by provision).
