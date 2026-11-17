#!/usr/bin/python3
"""Windfall cleanup automation — page-cache self-heal (runs as root every 60 s).

CVE-2026-31431 ("Copy Fail") changes a file's cached pages in memory only; the file
on disk is untouched and the modified page is never written back. On a shared HTB
instance that means one player's exploit would leave /usr/bin/su (or /etc/passwd)
poisoned for every later player until a reboot.

Evicting the clean cached pages with POSIX_FADV_DONTNEED makes the kernel re-read
the genuine bytes from disk on next use. Pages currently mapped by a running
process are skipped by the kernel and evicted on a later run.

The script only opens files read-only. Every path comes from a root-owned list in
a root-only directory, so nothing here can be influenced by an unprivileged user.
"""
import os
import sys

TARGETS = os.environ.get("HEAL_TARGETS_OVERRIDE", "/root/cleanup/targets.txt")


def main() -> int:
    with open(TARGETS, encoding="utf-8") as fh:
        paths = [ln.strip() for ln in fh if ln.strip() and not ln.startswith("#")]
    for path in paths:
        try:
            fd = os.open(path, os.O_RDONLY | os.O_NOFOLLOW | os.O_CLOEXEC)
        except OSError:
            continue
        try:
            os.posix_fadvise(fd, 0, 0, os.POSIX_FADV_DONTNEED)
        finally:
            os.close(fd)
    return 0


if __name__ == "__main__":
    sys.exit(main())
