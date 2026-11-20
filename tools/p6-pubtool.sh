#!/usr/bin/env bash
# P6 step 5a (host side): run the PUBLIC exploit tool, completely unmodified, against
# the hardened VM. Re-does T5.3 honestly -- that run edited the tool's hard-coded
# TRAVERSAL_DEPTH and its evidence did not say so (I-24).
#
# Pass condition (qa/QA-REPORT.md QA-04/07):
#   SUCCEED: -r /etc/passwd, -r /home/<dev>/.ssh/id_rsa      <- the intended foothold
#   FAIL:    everything else -- root.txt, user.txt, /etc/shadow, -c (RCE),
#            --leak-*, --dump-*, --host-cmd, and windfall_sqli.py unauthenticated
#                                                             <- no unintended path
#
# Worth watching in the output: the tool guesses the workspace, trying only its
# detected value then "nextcloud" and "_" (windfall_afr.py:86). This box's workspace
# is "default", so if detection misses, the INTENDED reads can fail for a reason that
# has nothing to do with hardening. That is a finding about the tool's reach, not a
# pass -- record it as such rather than treating a failed intended read as success.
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

# run_case LABEL SCRIPT [args...] -- the URL is POSITIONAL in this tool (README:
# `python3 windfall_afr.py http://host -r /etc/passwd`). windfall.py is the shared
# library, not an entry point; windfall_afr.py is the file-read/RCE exploit and
# windfall_sqli.py is the CVE-2026-23696 one.
run_case() {
    local label="$1" script="$2"; shift 2
    echo; echo "### $label"
    echo "\$ python3 $script $TARGET $*"
    # --network host reaches the VM's forwarded port; --add-host gives the FQDN without
    # touching /etc/hosts; :ro makes modifying the tool impossible.
    docker run --rm --network host --add-host "$BOX_FQDN:127.0.0.1" \
        -v "$DIR/Windfall":/tool:ro -w /tool "$IMG" \
        timeout 120 python3 "$script" "$TARGET" "$@" 2>&1
    echo "[exit $?]"
}

{
  echo "# P6 step 5a - public tool, UNMODIFIED"
  echo "# utc    : $(date -u)"
  echo "# repo   : $REPO"
  echo "# commit : $HEAD_SHA"
  echo "# git status --porcelain: (empty - clone is pristine)"
  echo "# target : $TARGET  (host NAT forward -> VM :80 -> HAProxy)"
  echo "# mounted read-only; the hard-coded TRAVERSAL_DEPTH=6 (windfall.py:123) is NOT patched"
  echo "# expected: /etc/passwd and id_rsa succeed; everything else fails"

  run_case "INTENDED 1/2: read /etc/passwd"       windfall_afr.py -r /etc/passwd
  run_case "INTENDED 2/2: read $DEV_USER id_rsa"  windfall_afr.py -r "/home/$DEV_USER/.ssh/id_rsa"
  run_case "MUST FAIL: read /root/root.txt"       windfall_afr.py -r /root/root.txt
  run_case "MUST FAIL: read $DEV_USER user.txt"   windfall_afr.py -r "/home/$DEV_USER/user.txt"
  run_case "MUST FAIL: read /etc/shadow"          windfall_afr.py -r /etc/shadow
  run_case "MUST FAIL: command execution"         windfall_afr.py -c id
  run_case "MUST FAIL: leak windmill users"       windfall_afr.py --leak-users
  run_case "MUST FAIL: leak postgres jwt_secret"  windfall_afr.py --leak-postgres
  run_case "MUST FAIL: dump users + argon2"       windfall_afr.py --dump-users
  run_case "MUST FAIL: dump api tokens"           windfall_afr.py --dump-tokens
  run_case "MUST FAIL: dump everything"           windfall_afr.py --dump-all
  run_case "MUST FAIL: docker host escape"        windfall_afr.py --host-cmd id
  # CVE-2026-23696. The design's claim is that this SQLi is unreachable because it
  # needs credentials the traversal cannot yield (DB role is NOSUPERUSER NOCREATEROLE,
  # no SUPERADMIN_SECRET, vendor admin deleted). Running it with NO credentials is the
  # direct test of that claim. This module did not exist at T5.3, so this is new
  # coverage, not a repeat.
  run_case "MUST FAIL: SQLi with no credentials"  windfall_sqli.py -q 'select version()'
  run_case "MUST FAIL: SQLi -> container RCE"     windfall_sqli.py -c id

  echo; echo "### Deliberately NOT run"
  echo "--clean / ghost_cleanup.py: destructive -- it DELETEs job traces from the"
  echo "  database. Running it would hand-modify the state that ships (hard rule 3),"
  echo "  and it tests the attacker's anti-forensics, not this box's exposure."
  echo "nc_appapi.py / windfall_nc_pivot.py: Nextcloud Flow-specific. This box runs"
  echo "  standalone Windmill with no Nextcloud, so they target a product that is not"
  echo "  installed. Not applicable rather than passed."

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
