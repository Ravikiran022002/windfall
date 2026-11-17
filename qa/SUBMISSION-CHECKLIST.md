# Windfall — HTB submission checklist

> Internal. Do not submit. Tick each box yourself, on the real VM.

## A. Decisions (before the final build)
- [ ] QA-01 machine name decided (rename = `BOX_NAME` in `build/config.env` + docs search/replace)
- [ ] QA-02 root step kept as kernel LPE, or ROOT-FALLBACK A implemented and re-audited
- [ ] QA-03 page-cache self-heal kept (`ENABLE_PAGECACHE_HEAL`)
- [ ] QA-05 traversal-depth behaviour accepted
- [ ] QA-08 `user.txt` 640 accepted (mention in "Other")
- [ ] QA-11 asked HTB / decided on disclosure of AI-assisted build scripts

## B. Build (docs/DEPLOYMENT.md §2)
- [ ] VM: Ubuntu 24.04 Server minimal, 2 GB RAM, 2 vCPU, ≤ 15 GB disk
- [ ] `make kernel` ×2 with reboot · `uname -r` = `6.8.0-111-generic`
- [ ] `make provision` · Windmill SHA-256 pinned in `config.env` · `/root/.windfall-credentials` copied off
- [ ] `make seed` completed with "Vendor default login rejected"
- [ ] Snapshot `built`

## C. Your own solve (from a separate attacker VM, start from nmap)
- [ ] Only 22 and 80 open; IP redirects to the domain
- [ ] Foothold works with the public advisory alone · user.txt as `developer`
- [ ] Root step works as `developer` · root.txt
- [ ] Root step works a **second** time on the same boot (after ≥ 60 s), and after a reboot
- [ ] A fresh `developer` login ≥ 60 s after the root step: `su` asks for a password normally
- [ ] Screenshots: sign-in page, workspace with 3 jobs + schedule + run history, version, each step

## D. Unintended-path hunt (as a reviewer)
- [ ] Public `Chocapikk/Windfall` tool and Metasploit module: stop at file read, no RCE
- [ ] File read cannot return user.txt, root.txt, shadow, `/proc/1/environ`, PG files
- [ ] `admin@windmill.dev:changeme` rejected; no self-signup; no public apps
- [ ] linpeas + lse as `developer`: nothing beyond the intended items
- [ ] As `developer`: `sudo -l` empty; no writable service/unit/timer; no interesting SUID/caps
- [ ] DB creds from the file read only lead to Windmill-as-`windmill` (no gain over `developer`)

## E. Harden and package
- [ ] `make harden` → reboot → `make verify`: **0 failed**; NOTE lines recorded
- [ ] `make finalize` → VM powered off, not booted again
- [ ] Exported as OVA (VirtualBox) or VMX/OVF (VMware); import tested on a second host; DHCP works
- [ ] Import test: services up within ~60 s, flags intact, hostname correct

## F. Documentation (your own words — HTB AI policy)
- [ ] `submission/Machine-Writeup-Template.md` written by you from your solve; all commands copy-pasteable
- [ ] Info for HTB: credentials (root + developer) from your saved creds file
- [ ] Key processes: nginx, Windmill 1.603.0 (**intentionally vulnerable**), PostgreSQL, sshd
- [ ] Automation: Windmill nightly backup (attach `02-seed-windmill.sh`), page-cache self-heal (attach `.py`, `.service`, `.timer`)
- [ ] Firewall: none (bind-address confinement); Docker: none
- [ ] Other: held kernel + kmod and why; `$request_uri` proxy; id_rsa 644; user.txt 640; shared-instance note
- [ ] Two separate links: VM image, write-up
