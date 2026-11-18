# Sluice — HTB machine build

(Repository name `windfall` is historical; the machine was renamed from "Windfall"
because that is the name of the public exploit for its foothold CVE — QA-01.)

Easy Linux machine for Hack The Box. Ubuntu 24.04, a self-hosted workflow-automation
app behind HAProxy, two steps to root. This README is spoiler-light; the solution is
only in `design/BLUEPRINT.md` and `qa/`.

> **Next steps:** give `handoff/MASTER-HANDOFF.md` to the executing model; track work
> in `handoff/PROGRESS.md`.

> **Status: not yet submittable.** Code-level blockers are fixed and the off-VM
> tests pass; the VM build, the real application and the root step have not been
> tested yet. See [qa/QA-REPORT.md](qa/QA-REPORT.md) §3 for what is verified,
> untested, needs HTB validation, or may block submission.

> **HTB AI policy:** AI-generated documentation and write-ups lead to immediate
> rejection. Everything in `docs/`, `qa/`, `design/` and `submission/MACHINE-FACTS.md`
> is internal and AI-assisted. **Do not submit it.** Write the write-up yourself,
> from your own solve.

## Quick start (on an Ubuntu 24.04 Server VM, 2 GB / 2 vCPU)

```bash
sudo make kernel && sudo reboot      # then: sudo make kernel  (second pass)
sudo make provision                  # copy /root/.windfall-credentials off the VM
sudo make seed
#   snapshot "built", then solve the box yourself from an attacker VM
sudo make harden && sudo reboot
sudo make verify                     # must report 0 failed
sudo make finalize                   # wipes creds/logs/repo, powers off -> export
```

"Ubuntu Server (minimized)" has no `make` (or `rsync`). Do not install them on the
build VM; run the stage scripts directly instead: `sudo bash build/00-kernel.sh`,
`… 01-provision.sh`, `… 02-seed-windmill.sh`, `… 03-harden.sh`, `… verify.sh`,
`… 04-finalize.sh`. Each `make` target is only that call plus a root check.

Full instructions, reset and troubleshooting: [docs/DEPLOYMENT.md](docs/DEPLOYMENT.md).
Anywhere, before building: `make lint` and `sudo make test-local`.

## Layout

```
build/
  config.env              All tunables (name, versions, kernel, flag modes)
  00-kernel.sh            Install + pin the target kernel (2 passes)
  01-provision.sh         Packages, users, key, flags, PostgreSQL, Windmill, HAProxy
  02-seed-windmill.sh     Workspace content; retires the vendor default admin
  03-harden.sh            Close unintended paths, SSH, network, history
  04-finalize.sh          Remove creds/logs/repo, power off (last step)
  verify.sh               ~75 pre-submission checks through player-facing interfaces
  lib/                    Shared helpers, SUID allow-list
  haproxy/ systemd/ cleanup/
tests/                    Off-VM tests (mock upstream, mock API, runner)
tools/                    Host side: VirtualBox VM creation, ssh+evidence runner, import test, scrubber
handoff/                  Execution handoff: master prompt, roadmap, playbook, progress tracker
evidence/                 Scrubbed logs from VM runs (created by tools/vm.sh)
docs/
  HTB-REQUIREMENTS.md     Phase 1 research: MUST / SHOULD, sources, AI policy
  ARCHITECTURE.md         Components, accounts, automation, invariants
  DEPLOYMENT.md           Build, start/stop/reset, local repro, troubleshooting
design/                   SPOILERS: blueprint (intended path), root-step fallbacks
qa/                       SPOILERS: audit + change record, QA report, checklist
submission/
  Machine-Writeup-Template.md   Official HTB template, unmodified. You fill this in.
  MACHINE-FACTS.md              Fact sheet to check your write-up against. Do not copy.
```

## References

- [HTB Machine Submission Requirements](https://help.hackthebox.com/en/articles/5307061-machine-submission-requirements) ·
  [Process](https://help.hackthebox.com/en/articles/5188378-machine-submission-process) ·
  [Write-up template](https://github.com/hackthebox/public-templates)
- Component advisories (spoilers): see `design/BLUEPRINT.md`.
