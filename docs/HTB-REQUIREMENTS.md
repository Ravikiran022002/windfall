# HTB machine submission requirements — research notes

> **Internal reference. Do not submit.** HTB prohibits AI-generated documentation and
> write-ups (see §8). This file was prepared with AI assistance as build/QA material.

Researched 2026-11-17; Terms and template added 2026-11-18 (§9, §10). **Limitation:** `help.hackthebox.com`, `www.hackthebox.com` and
`forum.hackthebox.com` could not be fetched from the research environment (DNS blocked).
Requirements below come from search-engine extracts of those official pages, plus the
HTB template in this repo. Re-read the live pages before submitting; anything marked
**unconfirmed** must be checked by hand.

Sources:
[Machine Submission Requirements](https://help.hackthebox.com/en/articles/5307061-machine-submission-requirements) ·
[Machine Submission Process](https://help.hackthebox.com/en/articles/5188378-machine-submission-process) ·
[Building your first HTB Machine](https://www.hackthebox.com/blog/building-your-first-htb-machine) ·
[Write-up template](https://github.com/hackthebox/public-templates) ·
[Platform rules](https://help.hackthebox.com/en/articles/12325897-hack-the-box-platform-rules)

Legend: **MUST** = stated as mandatory · **SHOULD** = stated as recommended ·
**PRACTICE** = community/reviewer practice, not found in an official extract.

## 1. Platform and image

| Requirement | Level | Windfall | Evidence |
|---|---|---|---|
| Recent OS: Windows 10/11, Server 2025, **Ubuntu 24/26, Debian 13** | MUST | Ubuntu 24.04 | requirements page extract |
| Fully updated, **unless an exploit needs an older version** | MUST | Userspace upgraded; kernel + kmod held for the intended root step | same |
| Linux: **≤ 2 GB RAM, ≤ 2 CPU** (exceptions on request) | MUST | 2 GB / 2 vCPU | same |
| Export as **VMware Workstation or VirtualBox**; avoid Hyper-V | MUST | OVA/VMX | same |
| Hostname **matches the machine name exactly** | MUST | `windfall` | same |
| Web apps on a **`.htb` domain** | MUST | `windfall.htb` | search extract |
| Username matches home directory name | MUST | `developer`, `windmill` | flag section extract |
| `en_US` locale | PRACTICE (unconfirmed) | set | repo's original notes |
| `/etc/network/interfaces` instead of netplan; DHCP | PRACTICE (unconfirmed) | ifupdown on `eth0` | repo's original notes |
| History files → `/dev/null`, root-owned | PRACTICE (unconfirmed) | done | repo's original notes |

## 2. Flags

| Requirement | Level | Windfall |
|---|---|---|
| Linux flags at `/home/<user>/user.txt` and `/root/root.txt` | MUST | yes |
| `user.txt` owned `root:<user>` | MUST | `root:developer` |
| `root.txt` owned `root:root` | MUST | yes |
| `user.txt` mode **644** | SHOULD | **640 — deliberate deviation** (see qa/QA-REPORT.md QA-08) |
| `root.txt` mode 640 | SHOULD | 640 |
| MD5 format (32 hex). HTB rotates flags; values do not matter | MUST | yes |

## 3. Realism and design

- Realistic scenario; any exploited code exists on the box for a logical reason. **MUST**
- No unrealistic artefacts: hint/TODO files, cryptic clues, placeholder text. **MUST** (rejection reason)
- Heavy brute force, "one-shot" exploitation and oversized machines are common rejection reasons. **PRACTICE** (forum checklist extract)
- Sudo/permission abuse must make sense in the narrative. **PRACTICE**

## 4. Difficulty (HTB blog guidance)

| Rating | Typical steps | Description |
|---|---|---|
| Easy | 2–3 | CVE with script/Metasploit without modification, clear path, no binary exploitation |
| Medium | ~3 | more research/chaining |
| Hard | 3–5 | custom exploitation |

Submitting a machine as Easy that plays as Medium or Hard draws unfavourable reviews.

## 5. Automation / cleanup

Describe **all** automation, with copies of the scripts (cron jobs, scheduled tasks). **MUST**.
The template explicitly lists "clean up" as a valid reason for automation.
Windfall automation: Windmill's nightly backup job, and the page-cache self-heal timer.

## 6. Submission package

- Two separate links: one for the VM, one for the write-up. **MUST** (combined = incomplete)
- Full walkthrough of the intended path, every command copy-pasteable, with screenshots of visual elements. **MUST**
- Credentials for all users, or at least root and the `user.txt` user. **MUST**
- Important running processes, intentionally vulnerable versions, custom firewall rules, Docker usage, source of any custom binaries. **MUST**

## 7. What is likely to cause rejection

Placeholder/hint artefacts · unintended shortcuts · instability · wrong hostname or
domain · resources over the limit · incomplete write-up · combined links ·
AI-generated documentation (§8).

## 8. AI-generated content — read this before submitting

From the requirements page (search extract): creators **must not use automated AI tools
to help generate content or write-ups**; doing so leads to **immediate rejection**;
**AI-generated documentation is strictly prohibited**; AI must not solve the machine for
you. AI **is** allowed as a supplementary tool for *developing websites and custom
software* and for *research on the structure and design* of content.

What that means for this repository:

| Artefact | Status |
|---|---|
| Write-up (`submission/Machine-Writeup-Template.md`) and the "Info for HTB" answers | **Must be written by you, from your own solve.** Nothing in this repo may be pasted in. |
| `docs/`, `qa/`, `design/`, `submission/MACHINE-FACTS.md` | Internal build/QA material. **Do not submit.** |
| `build/` scripts | AI-assisted *software*. Probably within "developing custom software", but the wording "help generate content" is ambiguous. **Unresolved, see QA-11:** ask HTB staff, or disclose, before submitting. |
| Solving the box | **You must solve it yourself** (Phase 7). |

## 9. Content Submission Terms and Conditions (official PDF, supplied by the owner 2026-11-18)

Read in full from HTB's "Content Submission Terms and Conditions" (Hack The Box Ltd).
Submitting accepts these terms. Clauses that touch this project:

| Clause | What it says | Impact on Windfall |
|---|---|---|
| 3.5 / 3.6 | You are the **sole author**; co-authors must waive moral rights | AI-assisted build scripts (QA-11): confirm with HTB that this is acceptable before you submit |
| 5.1(k) | Content is **your original work**, not copied wholly or substantially from another source | The name "Windfall" is the public exploit's name (QA-01). The CVE and public PoCs are fine to *use*; do not ship third-party exploit code on the box |
| 5.1(i)/(j) | No infringement of third-party IP | Windmill is shipped as an unmodified upstream binary under its own licence, which is the normal practice for HTB machines running OSS. State it in "Key processes" |
| 5.1(m) | No harmful software that could affect HTB's or third-party systems | The box makes no outbound connections; the cleanup timer only touches local page cache |
| 2.6, 5.1(n) | Until HTB accepts or rejects: **do not use the content elsewhere or let third parties use it** | Keep this repository **private** (it is private as of 2026-11-18). Do not publish the build, the write-up or the QA docs |
| 2.3(b) | HTB may request modifications, at your cost | Keep the build reproducible (`make` stages from `base`) so changes are cheap |
| 4.2 | Outside US/EU/UK, payment **only via Wise or PayPal** in your name; otherwise the content is deemed rejected | Have a Wise or PayPal account in your own name before you submit |
| 5.1(c) | You are 18 or older | — |
| 9.4 | Do not use HTB's name or trademarks without consent | Internal docs only; do not publish them |

## 10. Write-up template — verified

`submission/Machine-Writeup-Template.md` is **byte-identical** (ignoring CR) to
`Machine/Machine-Writeup-Template.md` in `github.com/hackthebox/public-templates` at
commit `310e89d` (2026-10-14), checked 2026-11-18. The upstream repo also has
`Machine/examples/RE.md`, an example write-up, for style reference.
