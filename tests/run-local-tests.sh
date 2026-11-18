#!/usr/bin/env bash
# Windfall — off-VM tests. Needs root, nginx, openssh-server, curl, jq, python3.
# Runs in a disposable container/VM; it starts nginx on 18080 and mocks on 18000/18001.
#
# What this proves:   nginx forwarding of the encoded traversal, the Host redirect,
#                     sshd drop-in precedence, seed-script control flow (incl. the
#                     refusal to finish while the vendor default login works), and
#                     that the self-heal script runs.
# What it cannot:     anything about the real Windmill binary, the kernel exploit,
#                     or the built VM. Those are covered by build/verify.sh on the VM.

set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
W="$(mktemp -d)"; trap 'kill $(jobs -p) 2>/dev/null; nginx -p "$W" -c "$W/nginx.conf" -s stop 2>/dev/null; rm -rf "$W"' EXIT
PASS=0; FAIL=0
t() { local d="$1"; shift; if "$@" >/dev/null 2>&1; then echo "PASS  $d"; PASS=$((PASS+1)); else echo "FAIL  $d"; FAIL=$((FAIL+1)); fi; }

. build/config.env

# ── nginx ────────────────────────────────────────────────────────────────────
mkdir -p /tmp/windmill/logs "$W/logs"
python3 tests/mock_upstream.py 18000 2>"$W/upstream.log" &
sed "s/__BOX_FQDN__/$BOX_FQDN/g; s/__WM_PORT__/18000/g; s/listen 80/listen 18080/g" \
    build/nginx/windfall.conf > "$W/site.conf"
cat > "$W/nginx.conf" <<NG
pid $W/nginx.pid; error_log $W/logs/error.log;
events {}
http { access_log $W/logs/access.log; include $W/site.conf; }
NG
t "nginx -t accepts the shipped config" nginx -t -p "$W" -c "$W/nginx.conf"
nginx -p "$W" -c "$W/nginx.conf"; sleep 1
U="http://127.0.0.1:18080"; HH="Host: $BOX_FQDN"; LF="$U/api/w/default/jobs_u/get_log_file"
t "IP access -> 301 to http://$BOX_FQDN/" bash -c "curl -s -D - -o /dev/null $U/ | grep -qi '^location: http://$BOX_FQDN/'"
t "redirect keeps the request path"       bash -c "curl -s -D - -o /dev/null $U/api/version | grep -qi '^location: http://$BOX_FQDN/api/version'"
t "$BOX_FQDN is proxied"                  bash -c "curl -sf -H '$HH' $U/api/version | grep -q 1.603.0"
t "encoded ..%2f traversal reaches upstream raw and reads /etc/passwd" \
    bash -c "curl -sf -H '$HH' '$LF/..%2f..%2f..%2f..%2fetc%2fpasswd' | grep -q '^root:'"
t "upstream received the undecoded ..%2f" grep -q 'get_log_file/..%2f' "$W/upstream.log"
# Observed nginx behaviour (documented in qa/QA-REPORT.md QA-05): a literal ../ that
# stays inside the URL root is forwarded RAW via $request_uri; one that climbs above
# it is rejected with 400. So encoding is NOT strictly required by the proxy.
t "literal ../ x6+ (climbs above URL root) is rejected 400 by nginx" \
    bash -c "[[ \$(curl -s --path-as-is -o /dev/null -w '%{http_code}' -H '$HH' '$LF/../../../../../../etc/passwd') == 400 ]]"
t "ENCODED ..%2f x6 is ALSO rejected 400 (nginx decodes %2f before normalising)" \
    bash -c "[[ \$(curl -s -o /dev/null -w '%{http_code}' -H '$HH' '$LF/..%2f..%2f..%2f..%2f..%2f..%2fetc%2fpasswd') == 400 ]]"
t "literal ../ x3 is forwarded raw to upstream (encoding not required)" \
    bash -c "curl -s --path-as-is -H '$HH' '$LF/../../../etc/passwd' >/dev/null; grep -q 'get_log_file/\.\./\.\./\.\./etc/passwd' '$W/upstream.log'"
t "no 'Server: nginx/<version>' banner"   bash -c "! curl -s -D - -o /dev/null -H '$HH' $U/ | grep -qi '^server: nginx/'"
t "websocket upgrade header forwarded only on request" \
    bash -c "curl -s -o /dev/null -H '$HH' -H 'Upgrade: websocket' -H 'Connection: Upgrade' $U/api/version"

# ── sshd drop-in precedence ──────────────────────────────────────────────────
if command -v sshd >/dev/null; then
    mkdir -p /run/sshd /etc/ssh/sshd_config.d; ssh-keygen -A >/dev/null 2>&1
    BK="$W/sshd.d.bak"; cp -a /etc/ssh/sshd_config.d "$BK"; rm -f /etc/ssh/sshd_config.d/*.conf
    echo 'PasswordAuthentication yes' > /etc/ssh/sshd_config.d/50-cloud-init.conf
    printf 'PasswordAuthentication no\nPermitRootLogin no\n' > /etc/ssh/sshd_config.d/99-windfall.conf
    t "[regression demo] old 99- drop-in LOSES to 50-cloud-init" bash -c "sshd -T | grep -qx 'passwordauthentication yes'"
    rm -f /etc/ssh/sshd_config.d/99-windfall.conf
    sed -n '/^cat > \/etc\/ssh\/sshd_config.d\/00-windfall.conf/,/^EOF/p' build/03-harden.sh | sed '1d;$d' \
        > /etc/ssh/sshd_config.d/00-windfall.conf
    t "new 00- drop-in wins even with 50-cloud-init present" bash -c "sshd -T | grep -qx 'passwordauthentication no' && sshd -T | grep -qx 'permitrootlogin no'"
    rm -rf /etc/ssh/sshd_config.d; mv "$BK" /etc/ssh/sshd_config.d
fi

# ── seed script against the mock API ────────────────────────────────────────
python3 tests/mock_windmill_api.py 18001 & sleep 1
export WM_API_OVERRIDE="http://127.0.0.1:18001/api" WM_ADMIN_CACHE="$W/wm-admin"
t "seed completes against a cooperative API"   bash build/02-seed-windmill.sh
t "seed is re-runnable (idempotent)"           bash build/02-seed-windmill.sh
t "seed leaves the workspace username 'admin' (I-18)" \
    bash -c "bash build/02-seed-windmill.sh 2>&1 | grep -q \"Workspace username is 'admin'\""
python3 tests/mock_windmill_api.py 18002 --broken-retire & sleep 1
rm -f "$W/wm-admin"
WM_API_OVERRIDE="http://127.0.0.1:18002/api" bash build/02-seed-windmill.sh > "$W/neg.log" 2>&1; rc=$?
t "seed REFUSES to finish if changeme still logs in" bash -c "[[ $rc -ne 0 ]] && grep -q 'STILL logs in' '$W/neg.log'"

# I-11 regression. The idempotency test above re-runs against a COOPERATIVE mock, so
# the second run takes the cached-password branch and never retries /users/create.
# The uncovered case is a run that died after creating the admin but before retiring
# the vendor login: the vendor login still works, the admin already exists, and the
# cache is present. The re-run must get PAST user creation and fail only at the
# retire check — not abort with "Could not create".
python3 tests/mock_windmill_api.py 18003 --broken-retire & sleep 1
WM_API_OVERRIDE="http://127.0.0.1:18003/api" WM_ADMIN_CACHE="$W/wm-admin-i11" \
    bash build/02-seed-windmill.sh > "$W/i11a.log" 2>&1
WM_API_OVERRIDE="http://127.0.0.1:18003/api" WM_ADMIN_CACHE="$W/wm-admin-i11" \
    bash build/02-seed-windmill.sh > "$W/i11b.log" 2>&1
t "seed re-runs after an interrupted first run (I-11)" \
    bash -c "grep -q 'already exists from an interrupted run' '$W/i11b.log' \
             && ! grep -q 'Could not create' '$W/i11b.log' \
             && grep -q 'STILL logs in' '$W/i11b.log'"

# ── self-heal script ─────────────────────────────────────────────────────────
printf '# c\n/usr/bin/su\n/etc/passwd\n/nonexistent\n' > "$W/targets"
t "pagecache-heal runs and tolerates missing paths" env HEAL_TARGETS_OVERRIDE="$W/targets" python3 build/cleanup/pagecache-heal.py

echo; echo "local tests: $PASS passed / $FAIL failed"
[[ $FAIL -eq 0 ]]
