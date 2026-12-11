# Contributing: how Claude Code and Antigravity share this repository

GitHub (`Ravikiran022002/windfall`, **private**) is the single source of truth.
Two AI environments work here: **Claude Code** and **Antigravity** (Gemini: Neon,
Hydrogen). The repository owner reviews and merges. Neither AI merges its own work.

## Branches and baseline

| Ref | Role | Who writes to it |
|---|---|---|
| `main` | Stable. Changes arrive only through a reviewed, merged PR. | Owner (merge button) |
| `claude/brave-bohr-zi2ne1` | Current integration line (P6 work, ahead of `main`). PR #7 targets it. | Owner merges PRs into it |
| `antigravity/<topic>` | Antigravity's work, e.g. `antigravity/htb-machine-audit` | Antigravity only |
| `claude/<topic>` | Claude Code's work, e.g. `claude/review-pr7` | Claude Code only |
| tag `baseline/p6-hardened` → `f163983` | Last Claude-verified state before Antigravity's audit. The VM snapshot `hardened` was built from `build/` at `b48e524`, identical to `f163983`'s. | Never moved |

Each AI commits **only to its own branches**. To change the other's work, open your
own branch from theirs and send a PR into it. Do not push to it.

Planned order: `claude/review-pr7` → `antigravity/htb-machine-audit` → (PR #7) →
`claude/brave-bohr-zi2ne1` → a clean P6 rebuild from snapshot `base` passes → PR to `main`.
After that, start every new branch from `main`.

## Hard rules

- **Never** `git push --force` (or `--force-with-lease`), `git reset --hard` on shared
  work, `git clean -fd`, `git checkout -- .` or `git stash drop` without the owner's
  say-so. Never rewrite pushed history. Never delete someone else's branch.
- **Never merge your own PR**, and never auto-merge. The owner merges after review.
- **Never commit secrets**: flags, passwords, private keys, DB URLs, `/root/.windfall-*`
  contents. Real credentials live in `~/windfall-secrets/` (mode 700), outside the
  repository. Pipe every log through `tools/scrub.sh` before committing it.
- **No host-identifying data** in evidence: usernames, home paths, hostnames.
- **Keep the repository private** until HTB decides (Terms 2.6, 5.1(n)).
- **Do not change GitHub settings** (branch protection, visibility, collaborators).
  Branch protection is unavailable on this plan anyway (private repo, free tier), so
  these rules are enforced by discipline, not by GitHub.
- **HTB AI policy:** AI-generated documentation and write-ups are prohibited for
  submission. Docs in this repo are internal. The write-up (`H9`) and the end-to-end
  solve (`H5`) are the owner's alone; no AI performs the player solve or the root step.

## One working directory per environment

Both environments run on the same machine. **Never share a checkout.** A shared
directory means the branch you think you're on may have been switched by the other
environment. On 2026-12-11 Antigravity committed onto `claude/review-pr7` that way,
because Claude Code's session had left the directory on that branch.

Keep the existing directory for the owner, and give each AI its own **git worktree**
(same repository and history, separate files and checked-out branch):

```bash
cd /home/ravik/Desktop/C/HTB_Labs/Windfall
git worktree add ../Windfall-antigravity antigravity/htb-machine-audit   # Antigravity works only here
git worktree add ../Windfall-claude      claude/<topic>                  # Claude Code works only here
git worktree list                                                        # see which branch is where
```

A branch can be checked out in only one worktree at a time. Git then refuses to put
both environments on the same branch, so this mistake becomes impossible rather than
merely discouraged.

**If you commit on the wrong branch anyway:** copy the commit to your own branch with
`git cherry-pick <sha>`. Restore the other branch **only if** `git status -sb` shows it
was level with its `origin/` before your commit. If it had unpushed work, stop and tell
the owner; resetting it would destroy that work.

## Starting a session (both environments)

```bash
git branch --show-current                         # confirm the branch you are on is yours
git fetch --all --prune --tags                    # download everyone's latest work; changes no files
git status                                        # STOP if there are uncommitted changes you did not make
git log --oneline --graph --all -n 30             # see where every branch is
git switch -c <you>/<topic> origin/<base-branch>  # new branch from the agreed base
```

If `git status` shows changes you didn't make, **don't** discard or commit them.
Report them to the owner, because they may be another session's unfinished work.

## Reviewing the other environment's work

```bash
git fetch origin
git log --oneline origin/<base>..origin/<their-branch>     # which commits are new
git diff --stat origin/<base>...origin/<their-branch>      # which files changed
git diff origin/<base>...origin/<their-branch> -- build/   # read the code first
git show <commit>                                          # one commit in full
gh pr view <n> --comments                                  # the PR and its discussion
```

Verify claims yourself; don't trust them. Re-run the tests from a clean export, so
your own working tree can't contaminate the result:

```bash
d=$(mktemp -d); git archive <commit> | tar -x -C "$d"
docker run --rm -v "$d":/w -w /w windfall-test:latest bash -c 'make lint && make test-local'
```

A passing test proves nothing until you have seen it fail. For any new test, put the
defect back in a scratch copy and confirm the test goes red.

## Committing

- One logical change per commit. Stage named files (`git add <path>`), not `git add -A`,
  especially while a build is writing logs.
- **Message: a subject line plus a body.** The body says what was wrong, why it
  mattered, what changed, and the evidence (test counts, evidence file names). A
  subject line alone is not enough.
- Every number you quote (test counts, pass/fail) must come from a run of *that* commit.
- Before adding an issue to `handoff/PROGRESS.md`, check the highest existing ID:
  `grep -oE '^\| I-[0-9]+' handoff/PROGRESS.md | sort -t- -k2 -n | tail -1`.
  Never edit old Test-record rows; append a correction.

```bash
git add <files>
git commit                         # write subject + body
git push -u origin <you>/<topic>   # first push of the branch; plain `git push` afterwards
gh pr create --base <target> --head <you>/<topic> --title "..." --body-file <file>
```

## Recording test evidence

- VM-side: `tools/vm.sh <name> '<command>'` writes a scrubbed `evidence/<UTC>-<name>.log`.
- Host-side: pipe through `tools/scrub.sh` into `evidence/`.
- Commit evidence in the same PR as the change it proves, and name the file in the
  commit body and in `handoff/PROGRESS.md`.
- A run that failed for the wrong reason (for example, a harness that loaded nothing) is
  labelled `INVALID` in its file name and is **never** cited as a pass.

## VM changes

The image you export comes from **one uninterrupted scripted run** from snapshot `base`
(`tools/p6-build.sh`, then `tools/p6-harden.sh`). Fixes go into `build/`; never hand-patch
the VM you will export. Experiments on the build VM are fine if you restore the snapshot
afterwards and say so in the evidence.

## Avoiding conflicts

- Announce the files you're about to change in your PR description.
- Rebase your **own unpushed** work freely. Once pushed, add commits instead.
- If both environments need the same file, the second one branches from the first one's
  PR branch (a stacked PR) instead of editing in parallel.
