#!/usr/bin/env bash
# Compare a pre-harden verify log against the allowed-FAIL list (ROADMAP T5.1).
#   tools/check-preharden.sh evidence/<...>-verify-preharden.log
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
LOG="${1:?usage: $0 verify-log}"
mapfile -t FAILS < <(sed 's/\x1b\[[0-9;]*m//g' "$LOG" | sed -n 's/^ *FAIL  //p' | sed 's/ *$//' | sort -u)
UNEXPECTED=0
for f in "${FAILS[@]}"; do
    if grep -vE '^#|^$' tools/preharden-allowed-fails.txt | grep -qxF -- "$f"; then
        echo "allowed     $f"
    else
        echo "UNEXPECTED  $f"; UNEXPECTED=$((UNEXPECTED+1))
    fi
done
echo "pre-harden: ${#FAILS[@]} FAIL lines, $UNEXPECTED unexpected"
[[ $UNEXPECTED -eq 0 ]]
