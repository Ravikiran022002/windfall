# Windfall — HTB machine build

Easy-difficulty Linux machine for Hack The Box. Ubuntu 24.04, self-hosted Windmill,
two-step path: unauthenticated path traversal to a stolen SSH key, then a kernel LPE.

Full design reasoning is in [design/BLUEPRINT.md](design/BLUEPRINT.md).

## Layout

```
build/                  Build tooling — runs on the build VM, never ships in the image
  01-provision.sh       Services, users, SSH key, flags
  02-seed-windmill.sh   Realistic workspace content; rotates default credentials
  03-harden.sh          Closes unintended paths, cleans the image (destructive, last)
  verify.sh             Pre-submission verification suite
  nginx/windfall.conf
  systemd/windmill.service
design/
  BLUEPRINT.md          Concept, attack path, difficulty justification, exclusions
  ROOT-FALLBACK.md      Replacement root steps if the kernel must be patched
submission/
  Machine-Writeup-Template.md   Official HTB template, unmodified — you fill this in
  MACHINE-FACTS.md              Factual index of what the build configures
Makefile
```

## Build

Start from a **minimal Ubuntu 24.04.x Server** install with a kernel in the
`6.8.0-<117` range. Set the VM to 2 GB RAM, 2 vCPU, 15 GB disk before you begin.

```bash
sudo make provision     # stage 1
sudo make seed          # stage 2
#   -> now solve the box yourself, end to end, and take your screenshots
sudo make harden        # stage 3 — destructive, removes credentials from the image
sudo make verify        # must report 0 failures
sudo poweroff           # export without logging in again
```

Copy `/root/.windfall-credentials` off the VM before hardening. It is deleted from
the image and the passwords are not recoverable afterwards.

## Documentation

HTB prohibits AI-generated content and write-ups; using AI tooling to produce them
results in immediate rejection.

`submission/Machine-Writeup-Template.md` is HTB's own template, downloaded unmodified
from [hackthebox/public-templates](https://github.com/hackthebox/public-templates).
**Write every section of it yourself**, from your own solve, in your own words.
`submission/MACHINE-FACTS.md` is a reference sheet describing what the build scripts
configure — check your facts against it, do not copy from it.

Submit two separate links: one for the VM image, one for the write-up.

## References

- [Machine Submission Requirements](https://help.hackthebox.com/en/articles/5307061-machine-submission-requirements)
- [Machine Submission Process](https://help.hackthebox.com/en/articles/5188378-machine-submission-process)
- [CVE-2026-29059](https://osv.dev/vulnerability/CVE-2026-29059) — GHSA-24fr-44f8-fqwg, Windmill < 1.603.3
- [CVE-2026-31431](https://ubuntu.com/blog/copy-fail-vulnerability-fixes-available) — Copy Fail, fixed on Noble at 6.8.0-117.117
