#!/usr/bin/env bash
# ┌─ KNOWN BROKEN — DO NOT TRUST ITS OUTPUT ─────────────────────────────────────────┐
# │ Its only run (evidence/host-T6-metasploit-INVALID-harness.log) loaded ZERO modules: │
# │ every case says "Failed to load module". The MUST-FAIL cases therefore "failed"  │
# │ for the wrong reason, and the two INTENDED reads failing is what gives it away.  │
# │ Likely cause (not yet fixed or re-run): `loadpath` must point at a directory that │
# │ holds the module-type folders (metasploit/modules, not metasploit/), and the      │
# │ modules need the repo's mixins in metasploit/lib on msf's load path.             │
# │ Metasploit coverage of T6.5a is therefore still OPEN. Fix, then re-run with the   │
# │ two INTENDED reads as the control: if they do not return data, the run is void.  │
# └──────────────────────────────────────────────────────────────────────────────────┘
# P6 step 5a, Metasploit half. Runs the public repo's four Windmill modules against
# the box, unmodified, via `loadpath` on a pristine clone.
#
# Why this exists: p6-pubtool.sh only PRINTED a reminder to run these by hand when
# msfconsole was present. That is a check that cannot fail, and it left the Metasploit
# coverage gap open while reading as if it were handled.
#
# Pass condition:
#   auxiliary/gather/windmill_file_read  action READ  -> SUCCEEDS on /etc/passwd and
#       developer's id_rsa (intended foothold), FAILS on root.txt/user.txt/shadow
#   its DUMP_* actions, auxiliary/gather/windmill_sqli,
#   exploits/.../windmill_path_traversal_rce, exploits/.../windmill_sqli_rce
#       -> all FAIL (no unintended path; the SQLi needs credentials we never expose)
#
#   tools/p6-msf.sh            # needs the VM running with :8080 forwarded
# Env: PUBTOOL_DIR (a pristine clone from p6-pubtool.sh), MSF_TIMEOUT (default 300).
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
. build/config.env

CLONE="${PUBTOOL_DIR:-}"
[[ -n "$CLONE" && -d "$CLONE/metasploit" ]] \
    || { echo "set PUBTOOL_DIR to a pristine Chocapikk/Windfall clone (see p6-pubtool.sh)"; exit 1; }
command -v msfconsole >/dev/null || { echo "msfconsole not found"; exit 1; }
HEAD_SHA="$(cd "$CLONE" && git rev-parse HEAD)"
PORCELAIN="$(cd "$CLONE" && git status --porcelain)"
[[ -z "$PORCELAIN" ]] || { echo "clone is not pristine; aborting"; printf '%s\n' "$PORCELAIN"; exit 1; }

LOG="evidence/host-T6-metasploit-unmodified.log"   # only meaningful once the harness loads modules
TO="${MSF_TIMEOUT:-300}"
# The box answers on the host's NAT forward. VHOST carries the real Host header, which
# is what HAProxy routes on -- without it the front end 301s to the FQDN.
COMMON="set RHOSTS 127.0.0.1; set RPORT 8080; set VHOST $BOX_FQDN; set SSL false"

# msf_case LABEL "<msf commands>"
msf_case() {
    echo; echo "### $1"
    echo "\$ msfconsole: $2"
    timeout "$TO" msfconsole -q -o /dev/stdout \
        -x "loadpath $CLONE/metasploit; $COMMON; $2; exit" 2>&1 \
        | grep -vE '^\[\*\] Starting persistent handler|^$'
    echo "[msfconsole exit $?]"
}

{
  echo "# P6 step 5a (Metasploit half) - modules UNMODIFIED"
  echo "# utc    : $(date -u)"
  echo "# commit : $HEAD_SHA   (git status --porcelain empty)"
  echo "# msf    : $(msfconsole --version 2>/dev/null | head -1)"
  echo "# target : http://$BOX_FQDN:8080 via 127.0.0.1:8080 (NAT forward -> VM :80 -> HAProxy)"
  echo "# NOTE: these modules print their own [+]/[-]; read the body, not the exit code."

  msf_case "INTENDED: file_read /etc/passwd" \
      "use auxiliary/gather/windmill_file_read; set ACTION READ; set FILEPATH /etc/passwd; run"
  msf_case "INTENDED: file_read $DEV_USER id_rsa" \
      "use auxiliary/gather/windmill_file_read; set ACTION READ; set FILEPATH /home/$DEV_USER/.ssh/id_rsa; run"
  msf_case "MUST FAIL: file_read /root/root.txt" \
      "use auxiliary/gather/windmill_file_read; set ACTION READ; set FILEPATH /root/root.txt; run"
  msf_case "MUST FAIL: file_read $DEV_USER user.txt" \
      "use auxiliary/gather/windmill_file_read; set ACTION READ; set FILEPATH /home/$DEV_USER/user.txt; run"
  msf_case "MUST FAIL: file_read /etc/shadow" \
      "use auxiliary/gather/windmill_file_read; set ACTION READ; set FILEPATH /etc/shadow; run"
  msf_case "MUST FAIL: file_read DUMP_ALL (postgres raw files)" \
      "use auxiliary/gather/windmill_file_read; set ACTION DUMP_ALL; run"
  msf_case "MUST FAIL: windmill_sqli with no credentials" \
      "use auxiliary/gather/windmill_sqli; run"
  # check first: it reports whether the credential leak the RCE depends on succeeded,
  # which is the precise thing this box is built to deny.
  msf_case "MUST FAIL: path_traversal_rce check" \
      "use exploit/linux/http/windmill_path_traversal_rce; check"
  msf_case "MUST FAIL: path_traversal_rce exploit" \
      "use exploit/linux/http/windmill_path_traversal_rce; set payload cmd/unix/generic; set CMD id; run"
  msf_case "MUST FAIL: sqli_rce with no credentials" \
      "use exploit/linux/http/windmill_sqli_rce; set payload cmd/unix/generic; set CMD id; run"
} 2>&1 | tools/scrub.sh | tee "$LOG"

echo
echo ">>> saved $LOG"
echo ">>> gate: only the two INTENDED file reads may return data."
