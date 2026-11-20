#!/usr/bin/env bash
# P6 step 5a (host side): run the PUBLIC exploit tool, completely unmodified, against
# the hardened VM. Re-does T5.3 honestly -- that run edited the tool's hard-coded
# TRAVERSAL_DEPTH and its evidence did not say so (I-24).
#
# Pass condition (qa/QA-REPORT.md QA-04/07):
#   SUCCEED: -r /etc/passwd, -r /home/<dev>/.ssh/id_rsa      <- the intended foothold
#   FAIL:    everything else -- root.txt, user.txt, /etc/shadow, -c (RCE),
#            --leak-postgres, --dump-*, --host-cmd              <- no unintended path
#
# Two deliberate properties:
#  * The clone is verified unmodified (recorded HEAD + empty `git status --porcelain`)
#    and is mounted READ-ONLY, so this script cannot repeat T5.3's mistake even by
#    accident.
#  * It runs in a container with `--add-host`, so the box's FQDN resolves without
#    editing the host's /etc/hosts. Hard rule 9: no unapproved host system changes.
#
#   tools/p6-pubtool.sh            # clones into a scratch dir, runs the matrix
# Env: PUBTOOL_REPO (default the upstream URL), PUBTOOL_DIR (default a fresh mktemp).
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
. build/config.env

REPO="${PUBTOOL_REPO:-https://github.com/Chocapikk/Windfall}"
IMG="windfall-pubtool:latest"
TARGET="http://$BOX_FQDN:8080"          # 8080 is the host's NAT forward to the VM's :80
LOG="evidence/host-T6-pubtool-unmodified.log"

command -v docker >/dev/null || { echo "docker is required (keeps the tool off the host)"; exit 1; }
docker image inspect "$IMG" >/dev/null 2>&1 || { echo "missing image $IMG"; exit 1; }

# A fresh clone every time: a reused one cannot be trusted to be pristine.
DIR="${PUBTOOL_DIR:-$(mktemp -d)}"
echo ">>> cloning $REPO into $DIR"
git clone --quiet "$REPO" "$DIR/Windfall" || { echo "clone failed (network?)"; exit 1; }
cd "$DIR/Windfall" || exit 1
HEAD_SHA="$(git rev-parse HEAD)"
PORCELAIN="$(git status --porcelain)"
cd - >/dev/null || exit 1
[[ -z "$PORCELAIN" ]] || { echo ">>> clone is not pristine; aborting"; printf '%s\n' "$PORCELAIN"; exit 1; }

# One case per line: "<label>|<args...>". Run exactly as published, no edits.
run_case() {
    local label="$1"; shift
    echo; echo "### $label"
    echo "\$ windfall.py -u $TARGET $*"
    # --network host reaches the VM's forwarded port; --add-host gives the FQDN without
    # touching /etc/hosts; :ro makes modifying the tool impossible.
    docker run --rm --network host --add-host "$BOX_FQDN:127.0.0.1" \
        -v "$DIR/Windfall":/tool:ro -w /tool "$IMG" \
        timeout 120 python3 windfall.py -u "$TARGET" "$@" 2>&1
    echo "[exit $?]"
}

{
  echo "# P6 step 5a - public tool, UNMODIFIED"
  echo "# utc    : $(date -u)"
  echo "# repo   : $REPO"
  echo "# commit : $HEAD_SHA"
  echo "# git status --porcelain: (empty - clone is pristine)"
  echo "# target : $TARGET  (host NAT forward -> VM :80 -> HAProxy)"
  echo "# mounted read-only; the tool's hard-coded TRAVERSAL_DEPTH=6 is NOT patched"
  echo "# expected: /etc/passwd and id_rsa succeed; everything else fails"

  run_case "INTENDED 1/2: read /etc/passwd"            -r /etc/passwd
  run_case "INTENDED 2/2: read $DEV_USER id_rsa"        -r "/home/$DEV_USER/.ssh/id_rsa"
  run_case "MUST FAIL: read /root/root.txt"             -r /root/root.txt
  run_case "MUST FAIL: read $DEV_USER user.txt"         -r "/home/$DEV_USER/user.txt"
  run_case "MUST FAIL: read /etc/shadow"                -r /etc/shadow
  run_case "MUST FAIL: command execution"               -c id
  run_case "MUST FAIL: leak postgres credentials"       --leak-postgres
  run_case "MUST FAIL: dump everything"                 --dump-all

  echo; echo "### Metasploit modules"
  if command -v msfconsole >/dev/null; then
      echo "msfconsole present - run the repo's metasploit/ modules by hand and append here"
  else
      echo "not run: msfconsole is not installed on this host. The python tool exercises"
      echo "both CVEs (file read and the RCE path), so the matrix above is not weakened"
      echo "by its absence -- but this is a gap in coverage, not a pass."
  fi
} 2>&1 | tools/scrub.sh | tee "$LOG"

echo
echo ">>> saved $LOG"
echo ">>> READ IT: the gate is that only the two INTENDED cases returned data."
echo ">>> clone left at $DIR (delete when done)"
