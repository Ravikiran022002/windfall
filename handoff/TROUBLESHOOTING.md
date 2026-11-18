# Windfall — troubleshooting playbook

> Internal. Do not submit. For the executing model. Section numbers are referenced
> from ROADMAP.md.

## §0 Protocol — mandatory for every failure

1. **Capture**: save the full command, exit code and output (`tools/vm.sh` does this)
   plus the relevant logs (`journalctl -u <unit> -n 200 --no-pager`,
   `journalctl -u haproxy -n 100`, `dmesg | tail -50`) into `evidence/`, then pipe through
   `tools/scrub.sh`.
2. **Root cause**: state a hypothesis *and the observation that confirms it* before
   changing anything. Reading the failing script line and the failing command's own
   error message is the first step, every time.
3. **Inspect**: related config, package versions (`dpkg -l <pkg>`), service state
   (`systemctl status`), file modes (`stat -c '%U:%G %a %n'`), disk (`df -h`), memory
   (`free -m`).
4. **Research** unfamiliar errors in primary sources: Ubuntu manpages and Launchpad,
   Windmill docs/OpenAPI (`/api/openapi.yaml` on the running server), the HAProxy configuration manual.
5. **Choose the safest fix**: the smallest change that keeps the design invariants
   (MASTER-HANDOFF §5). Prefer fixing the script over hand-patching the VM.
6. **Implement** in the repo, commit `fix: <what> (<issue-id>)`.
7. **Re-test**: the failed step, then `make lint`, `make test-local` (21/21), and
   from `base` if the change affects build output.
8. **Document** in `handoff/PROGRESS.md` → Issue log: ID, symptom, root cause, fix,
   commit, evidence file, regression result.

**Three-strike rule:** if the same fix idea fails twice, stop applying variations.
Write down what is known, then either escalate (§13) or try a materially different
hypothesis.
**Forbidden:** `|| true` on a check, deleting or weakening a verify check, editing
the VM by hand and exporting it, reporting PASS without an evidence file, committing
secrets.

---

## §1 Dependency installation failures

| Symptom | Diagnose | Recover |
|---|---|---|
| `apt-get update` fails / `Temporary failure resolving` | `resolvectl status; ping -c1 archive.ubuntu.com; ip r` | NAT NIC connected? `VBoxManage showvminfo windfall \| grep 'NIC 1'`; `--cableconnected1 on`; after harden, check `/etc/network/interfaces` and `systemctl status networking`. |
| `E: Could not get lock /var/lib/dpkg/lock-frontend` | `ps aux \| grep -E 'apt\|dpkg\|unattended'` | Wait for it to finish, or `systemctl stop unattended-upgrades` (00-kernel disables it). Never delete lock files while dpkg runs. |
| `dpkg was interrupted` | — | `dpkg --configure -a`, then re-run the stage. |
| `held packages were changed` / `--allow-change-held-packages` prompt | `apt-mark showhold` | Intended: kernel/kmod must not change. Find which command wanted to change them. Do not pass `--allow-change-held-packages` except in 00-kernel pass 2's purge (already handled with unhold). |
| kmod downgrade fails (`kmod=31+20240202-2ubuntu7` not found) | `apt-cache policy kmod libkmod2` | The GA version lives in the `noble` (release) pocket. Check that `/etc/apt/sources.list.d/ubuntu.sources` lists `noble`. |
| needrestart dialog hangs | — | `NEEDRESTART_MODE=a` is exported by common.sh. Check the script sources `lib/common.sh`. |
| `apt-get -s dist-upgrade` in harden lists packages | the list is printed | A package update came out since provision. `apt-get dist-upgrade` on the VM, then **add nothing to holds**. Rebuild from `base` for the final image. |

## §2 Pre-flight / kernel / binary

**§2.1 Running kernel ≠ target after pass 1 + reboot**
`grep GRUB_DEFAULT /etc/default/grub; grep -n "with Linux" /boot/grub/grub.cfg | head; ls /boot`.
Causes: the title string differs (HWE flavours), or the console menu was used. Fix the
`ENTRY` string to match grub.cfg exactly. As an alternative, use the menuentry id
(`gnulinux-advanced-<uuid>>gnulinux-6.8.0-111-generic-advanced-<uuid>`).

**§2.2 Target kernel not in the archive** → `apt-cache pkgnames linux-image-6.8.0- | sort -V`.
Choose the highest `6.8.0-N-generic` with N < 117 that has `linux-modules-6.8.0-N-generic`.
Update `TARGET_KERNEL` and `docs/ARCHITECTURE.md`, and record the change in the issue log.
None available → escalate (§13): the root step would need Launchpad packages or a fallback.

**§2.3 No CE amd64 release asset** → extract from the official image on the host:
```bash
docker pull ghcr.io/windmill-labs/windmill:1.603.0
docker run --rm --entrypoint sh ghcr.io/windmill-labs/windmill:1.603.0 -c 'command -v windmill; ls -la /usr/src/app 2>/dev/null'
CID=$(docker create ghcr.io/windmill-labs/windmill:1.603.0); docker cp "$CID:<path printed above>" ./windmill-1.603.0; docker rm "$CID"
```
Then add a provision branch that installs from a local file (e.g. `WM_LOCAL=/root/windmill-1.603.0`)
instead of downloading, and pin `WM_SHA256`. State the provenance in MACHINE-FACTS.
Never use a non-official build.

**§2.4 Binary will not start** (`windmill.service` restart loop): `journalctl -u windmill -n 100`;
`ldd /usr/local/bin/windmill | grep 'not found'` → install the missing libs (e.g. `libssl3t64`);
`file /usr/local/bin/windmill` (an HTML page means a wrong download).

## §3 Build stage errors

| Stage / message | Meaning | Action |
|---|---|---|
| 01 `Running X, expected 6.8.0-111-generic` | stage 0 not done | ROADMAP T4.2–T4.3 |
| 01 `algif_aead is still blocked by:` | a modprobe rule remains | `modprobe -c \| grep algif`; find the file with `grep -rl algif_aead /etc/modprobe.d /usr/lib/modprobe.d /run/modprobe.d`; if it is package-owned (`dpkg -S`), solve it via the kmod hold, not deletion. |
| 01 `… is not postgres 700` | PG data dir mode changed | `chmod 700 "$PGDATA"`, then find who changed it. |
| 01 Windmill download failed | asset/URL | §2.3 |
| 01 SIGPIPE-like silent exit (status 141) | new unguarded `tr \| head` | `grep -rn urandom build/ \| grep -v '\|\| true'` must be empty. |
| 03 `SUID files not in the allowlist` | a package added a SUID binary | `dpkg -S <file>`; remove the package if unneeded; otherwise justify it and add it to `lib/suid-allowlist.txt` (record why). |
| 03 `sshd still allows passwords` | another drop-in or Match block | `sshd -T \| grep -i passwordauth`; `grep -rn PasswordAuthentication /etc/ssh/`. |
| 03 `Packages still upgradable` | archive moved | §1 last row |
| 04 `Accounts still present` | userdel failed | `userdel -f -r <u>` manually inside finalize's flow; check `who`, `loginctl`. Rebuild if unsure. |

## §4 VM, hypervisor and networking

**§4.1 Host-only network for import tests** (VirtualBox 7, Linux/Windows host):
```bash
VBoxManage list hostonlyifs | grep -E '^Name|IPAddress'
VBoxManage hostonlyif create                       # creates vboxnet0 if none
VBoxManage hostonlyif ipconfig vboxnet0 --ip 192.168.56.1 --netmask 255.255.255.0
VBoxManage dhcpserver add --interface=vboxnet0 --server-ip=192.168.56.100 --netmask=255.255.255.0 --lower-ip=192.168.56.101 --upper-ip=192.168.56.254 --enable
```
macOS hosts with VirtualBox 7 use `VBoxManage hostonlynet add --name hn0 --netmask 255.255.255.0 --lower-ip 192.168.56.101 --upper-ip 192.168.56.254 --enable` and `--nic1 hostonlynet --host-only-net1 hn0`.

**§4.2 No network after the harden reboot** (SSH via 2222 dead): open the VM console
(the GUI is acceptable here, but this VM is then not exportable; rebuild from `base`). `ip -br a` → is
the NIC `eth0`? If it is `enp0s3`, `net.ifnames=0` is missing from `/proc/cmdline` (grub
not updated). If it is `eth0` with no IP: `systemctl status networking`, `command -v dhclient`,
`/etc/network/interfaces`. Two NICs make the second one `eth1`, which is unconfigured
(design: one NIC only).

**§4.3 Import test: no DHCP lease** → is the DHCP server enabled on the host-only if
(`VBoxManage list dhcpservers`)? Run `nmap -sn 192.168.56.0/24` manually; check the
MAC in `VBoxManage showvminfo windfall-importtest --machinereadable | grep macaddress1`.

**§4.4 VMware instead of VirtualBox**: create the VM by hand (2 GB, 2 vCPU, 15 GB,
one NIC, NAT); SSH via the VM's NAT IP instead of the port forward (set `VM_SSH`,
`VM_PORT=22`). Export as OVF (File → Export to OVF). Import test: import the OVF as a new
VM on a host-only network and run the curl/nmap/ssh checks from `tools/import-test.sh`
by hand.

**§4.5 Snapshot restore refuses**: the VM must be powered off:
`VBoxManage controlvm windfall poweroff`.

## §5 Service startup failures

| Unit | Diagnose | Typical root cause → fix |
|---|---|---|
| windmill | `journalctl -u windmill -n 200`; `systemctl show windmill -p MemoryCurrent,NRestarts` | DB auth (`DATABASE_URL` vs `ALTER ROLE` password) → re-run provision; port in use (`ss -tlnp \| grep 8000`); OOM (`dmesg \| grep -i oom`) → check RAM = 2048 MB and `MemoryMax` |
| postgresql | `pg_lsclusters`; `journalctl -u postgresql@16-main` | disk full (`df -h`); a bad `listen_addresses` line |
| haproxy | `haproxy -c -f /etc/haproxy/haproxy.cfg`; `journalctl -u haproxy` | placeholder not substituted (`grep __ /etc/haproxy/haproxy.cfg`); port 80 taken by a leftover nginx (`ss -ltnp \| grep :80`) |
| ssh | `sshd -t`; `journalctl -u ssh` | drop-in syntax |
| pagecache-heal | `systemctl status pagecache-heal.service`; `journalctl -u pagecache-heal` | targets file missing → re-run provision §10 |

**§5.3 Seed API failures** (first real-Windmill run). The script prints `METHOD PATH -> HTTP code` and the body.
- 401 on calls after login → token format: `curl -s -XPOST …/api/auth/login -d …` must print a bare token string (quotes are stripped).
- 404 on `get_settings`/`exists` → the endpoint behaves differently. Compare with `curl -s http://127.0.0.1:8000/api/openapi.yaml | grep -n '<path>'`.
- 400 on `scripts/create` → read the body; check the `schema` object and `kind`.
- 400 on `schedules/create` → check the chosen cron form; try `cron_version:"v2"` via preview.
- `STILL logs in` → never ship. Check whether `setpassword` and `delete` returned 2xx; if delete is refused because the user is the last superadmin, check that the new admin has `super_admin:true` (`GET /api/users/whoami` with the new token).
- Each fix: update `tests/mock_windmill_api.py` to match the observed real behaviour, so `make test-local` keeps guarding it.

## §6 Permission and authentication

| Symptom | Check | Fix |
|---|---|---|
| verify: `stolen key logs in over SSH` FAIL | `ssh -v -i key developer@127.0.0.1`; `/var/log/auth.log` | `authorized_keys` mode/owner; `StrictModes` rejects group-writable home (home must be 755, not 775) |
| verify: `traversal reads … id_rsa` FAIL | `sudo -u windmill cat /home/developer/.ssh/id_rsa` | modes 755/755/644 per provision §5 |
| `developer can read user.txt` FAIL | `stat /home/developer/user.txt` | `root:developer 640` |
| `/etc/windmill.env` unreadable by service | `stat` | `root:windmill 640` |

## §7 Intended-path failures (white-box; never "fix" by weakening the design)

| Symptom | Diagnose | Fix |
|---|---|---|
| `traversal reads /etc/passwd` FAIL but `/api/version` OK | `curl -sv -H 'Host: sluice.htb' 'http://127.0.0.1/api/w/default/jobs_u/get_log_file/..%2f..%2f..%2f..%2fetc%2fpasswd'`, then the same directly on `http://127.0.0.1:8000` | 503 → Windmill down (§5). 400 → a `normalize-uri` or `http-request deny` rule crept into haproxy.cfg; remove it. Works on :8000 but not :80 → proxy config. 404 on both → Windmill's log base dir differs: find it with `journalctl -u windmill` (needs ≥ 3 levels). Do **not** change the intended chain without escalation. |
| version ≠ 1.603.0 | `/usr/local/bin/windmill --version` | wrong binary → §2.3 |
| root-step prerequisites FAIL (verify "Privilege escalation") | `uname -r; modprobe -c \| grep algif; apt-mark showhold; dpkg -l kmod` | §2.1, §3 row 2, §1 |
| Human reports the root PoC fails | `dmesg`, `lsmod \| grep algif`, `grep -i aead /proc/crypto`; run `modprobe algif_aead` as root to see the error | autoload blocked → modprobe config; module missing → linux-modules; kernel ≥ 117 → §2.1. Unprivileged `socket(AF_ALG)` blocked? `sysctl -a 2>/dev/null \| grep -i alg` |
| Heal test fails (`su` still gives root after 90 s with no root shells) | `systemctl list-timers \| grep heal`; `journalctl -u pagecache-heal`; `lsof /usr/bin/su` | a process still maps su → expected limit; none → eviction ineffective → escalate (QA-03), consider HTB reset note only |

## §8 Flags

| Symptom | Fix |
|---|---|
| Format FAIL | must match `^[0-9a-f]{32}$` with a newline at the end. Regenerate: delete `/root/.windfall-flags`, then re-run provision (new values; update the off-repo creds file). |
| Owner/mode FAIL | provision §6; never 644 for user.txt (QA-08) unless H0 says so. |
| Flags differ between builds | expected for a fresh `base` build; HTB rotates flags anyway. Record the final values off-repo only. |

## §9 Unintended attack paths

1. Reproduce and record the exact path (commands, evidence file).
2. Classify it: **step skip** (reaches a flag or a higher user without the intended step) = blocker; **parallel route to the same step** = document it, and fix it if cheap; **no gain** = document it.
3. Fix at the cause (permission, package, config) in the build scripts, and add a `verify.sh` check that fails on the old state. Prove that the check fails before the fix and passes after it.
4. If the fix would change the intended chain (version, the 644 key, proxy behaviour, the kernel) → escalate (§13) with options.

## §10 Environment inconsistencies and config conflicts

- Host vs VM time skew breaks apt (`Release file … is not valid yet`) → `timedatectl`; VirtualBox time sync.
- The repo on the VM is stale vs the host → always `rsync` (T4.1) before each stage; `git rev-parse HEAD` is printed in your evidence header (add `git -C ~/windfall-src rev-parse HEAD` on the host).
- Two sources of truth: values belong in `build/config.env` only. If you find a hard-coded value in a script, move it there.
- sshd drop-ins from the installer conflict → handled in harden; for new ones, see `sshd -T`. HAProxy has a single config file: `haproxy -c`.

## §11 Regression failures

- `make test-local` drops below 21/21 after a change → `git stash`, re-run to confirm the baseline, then `git stash pop` and bisect your change. A test may only be changed when **real** Windmill/HAProxy behaviour was observed to differ, with evidence cited in the commit.
- `verify.sh` PASS count drops between two builds → `diff <(grep -E 'PASS|FAIL' old.log) <(grep -E 'PASS|FAIL' new.log)`.

## §12 Docker (only for host-side tests and §2.3)

`docker info` fails → start the daemon. Docker Hub `429` → retry later or `docker login`.
ghcr blob `403` → network policy; download on a different network. Docker is never used on the box.

## §13 Escalation (to the human) — only these

Root-step kernel unavailable · real Windmill behaviour forces a change to the intended
chain · an unintended step-skip without a design-preserving fix · HTB policy questions
(H0) · H5 results. Format: one paragraph with the problem, the evidence file, the options
with consequences, and your recommendation.
