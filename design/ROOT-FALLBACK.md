# Root-step fallbacks

The intended root step is CVE-2026-31431 (Copy Fail) against a held 6.8.0 kernel.
This file exists so that if HTB requires the kernel patched — during review, or later
in the machine's life — the box can keep its root step without a redesign.

Everything up to and including `user.txt` is kernel-independent, so the worst case is
a foothold-only machine, never a broken one.

Neither fallback is deployed by the build scripts. Each would need its own pass
through `verify.sh` plus a fresh unintended-path review before use.

---

## Fallback A — sudo rule on the log-collection helper *(preferred)*

**Story.** The team needs job logs from `/home/windmill/logs`, which is owned by the
service account. Rather than adding the developer to a group, ops wrote a small
collector and gave the developer a narrow `sudo` rule to run it. The helper is
root-owned and not writable by the developer — the flaw is in what it does, not in
who owns it.

```
developer ALL=(root) NOPASSWD: /usr/local/sbin/collect-job-logs
```

The helper archives a caller-supplied directory with `tar`. The escalation is
`tar`'s `--checkpoint-action` behaviour reached through an argument the helper passes
through unquoted, which is a well-documented GTFOBins technique.

**Why it fits.** HTB is explicit that sudo abuse has to make sense in the narrative,
and a log-collection helper for a service account's private directory does. It stays
Easy: `sudo -l` is the first thing anyone runs, and the technique is documented.

**Risks to re-check.** The helper must be `root:root 755` and live outside any
developer-writable path. The sudo rule must name an absolute path with no wildcard.
Confirm the developer cannot influence the archive's source directory in a way that
also grants arbitrary write.

## Fallback B — writable systemd unit for the collector

Ship the collector as a root-run `systemd` timer whose unit file is group-writable by
a group the developer belongs to, so the developer can edit `ExecStart` and wait for
the next fire.

**Weaker than A.** The permission is arbitrary in a way A's is not — there is no good
reason for a developer's group to own a unit file — and it introduces a wait, which
is poor play experience. Use only if A cannot be made to work.

---

## If neither is used

Ship the box as foothold-only and tell HTB staff so during review. Machines with a
single meaningful step are usually rated Very Easy rather than Easy, so expect a
difficulty change rather than a rejection.
