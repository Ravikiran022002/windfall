#!/usr/bin/env bash
# Off-VM tests. Needs root, haproxy, openssh-server, curl, jq, python3.
# Runs in a disposable container/VM; it starts HAProxy on 18080 and mocks on 18000-18003.
#
# What this proves:   the HAProxy front end (vhost redirect, untouched path forwarding
#                     at any traversal depth, incl. the public tools' depth 6), sshd
#                     drop-in precedence, seed-script control flow (incl. the refusal to
#                     finish while the vendor default login works), and that the
#                     self-heal script runs.
# What it cannot:     anything about the real Windmill binary, the kernel exploit,
#                     or the built VM. Those are covered by build/verify.sh on the VM.

set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
W="$(mktemp -d)"; trap 'kill $(jobs -p) 2>/dev/null; [[ -f "$W/hap.pid" ]] && kill "$(cat "$W/hap.pid")" 2>/dev/null; rm -rf "$W"' EXIT
PASS=0; FAIL=0
t() { local d="$1"; shift; if "$@" >/dev/null 2>&1; then echo "PASS  $d"; PASS=$((PASS+1)); else echo "FAIL  $d"; FAIL=$((FAIL+1)); fi; }

. build/config.env

# ── HAProxy front end ────────────────────────────────────────────────────────
mkdir -p /tmp/windmill/logs
python3 tests/mock_upstream.py 18000 2>"$W/upstream.log" &
# Same file the box uses; only the bind port, chroot/user and log target differ.
sed "s/__BOX_FQDN__/$BOX_FQDN/g; s/__WM_PORT__/18000/g; s/bind :80/bind 127.0.0.1:18080/; \
     s#^    chroot .*##; s#^    user .*##; s#^    group .*##; s#^    daemon##; \
     s#log /dev/log local0 warning#log stdout format raw local0 warning#" \
    build/haproxy/haproxy.cfg > "$W/haproxy.cfg"
t "haproxy -c accepts the shipped config" haproxy -c -q -f "$W/haproxy.cfg"
haproxy -f "$W/haproxy.cfg" -D -p "$W/hap.pid"; sleep 1
U="http://127.0.0.1:18080"; HH="Host: $BOX_FQDN"; LF="$U/api/w/default/jobs_u/get_log_file"
t "IP access -> 301 to http://$BOX_FQDN/" bash -c "curl -s -D - -o /dev/null $U/ | grep -qi '^location: http://$BOX_FQDN/'"
t "redirect keeps the request path"       bash -c "curl -s -D - -o /dev/null $U/api/version | grep -qi '^location: http://$BOX_FQDN/api/version'"
t "lookalike Host (evil.$BOX_FQDN) is redirected, not proxied" \
    bash -c "[[ \$(curl -s -o /dev/null -w '%{http_code}' -H 'Host: evil.$BOX_FQDN' $U/api/version) == 301 ]]"
t "$BOX_FQDN is proxied"                  bash -c "curl -sf -H '$HH' $U/api/version | grep -q 1.603.0"
t "$BOX_FQDN:8080 (port in Host) is proxied" bash -c "curl -sf -H 'Host: $BOX_FQDN:8080' $U/api/version | grep -q 1.603.0"
t "encoded ..%2f traversal reaches upstream raw and reads /etc/passwd" \
    bash -c "curl -sf -H '$HH' '$LF/..%2f..%2f..%2f..%2fetc%2fpasswd' | grep -q '^root:'"
t "upstream received the undecoded ..%2f" grep -q 'get_log_file/..%2f' "$W/upstream.log"
# QA-05: the public tools (windfall.py, Metasploit) hard-code depth 6 and encode with
# quote(safe=""), i.e. ..%2F x6. nginx answered 400 to that; HAProxy must not.
t "public-tool request (..%2F x6) is forwarded and reads /etc/passwd" \
    bash -c "curl -sf -H '$HH' '$LF/..%2F..%2F..%2F..%2F..%2F..%2Fetc%2Fpasswd' | grep -q '^root:'"
t "deep traversal (..%2F x12) is forwarded too" \
    bash -c "curl -sf -H '$HH' '$LF/$(printf '..%%2F%.0s' $(seq 12))etc%2Fpasswd' | grep -q '^root:'"
t "literal ../ x6 is forwarded raw (no proxy normalisation)" \
    bash -c "curl -s --path-as-is -H '$HH' '$LF/../../../../../../etc/passwd' >/dev/null; grep -q 'get_log_file/\.\./\.\./\.\./\.\./\.\./\.\./etc/passwd' '$W/upstream.log'"
# The mock upstream sends its own "Server: BaseHTTP/..." header; HAProxy must not add
# or replace it with anything identifying itself (it never does by default).
t "proxy adds no identifying header"     bash -c "! curl -s -D - -o /dev/null -H '$HH' $U/api/version | grep -qiE '^(server|via|x-powered-by):.*haproxy'"
t "websocket upgrade request is accepted" \
    bash -c "curl -s -o /dev/null -H '$HH' -H 'Upgrade: websocket' -H 'Connection: Upgrade' $U/api/version"

# ── sshd drop-in precedence ──────────────────────────────────────────────────
if command -v sshd >/dev/null; then
    mkdir -p /run/sshd /etc/ssh/sshd_config.d; ssh-keygen -A >/dev/null 2>&1
    BK="$W/sshd.d.bak"; cp -a /etc/ssh/sshd_config.d "$BK"; rm -f /etc/ssh/sshd_config.d/*.conf
    echo 'PasswordAuthentication yes' > /etc/ssh/sshd_config.d/50-cloud-init.conf
    printf 'PasswordAuthentication no\nPermitRootLogin no\n' > /etc/ssh/sshd_config.d/99-old.conf
    t "[regression demo] old 99- drop-in LOSES to 50-cloud-init" bash -c "sshd -T | grep -qx 'passwordauthentication yes'"
    rm -f /etc/ssh/sshd_config.d/99-old.conf
    sed -n '/^cat > \/etc\/ssh\/sshd_config.d\/00-hardening.conf/,/^EOF/p' build/03-harden.sh | sed '1d;$d' \
        > /etc/ssh/sshd_config.d/00-hardening.conf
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

# I-25 regression. Windmill answers /api/version before its v2 schema has settled, and
# a job-queue write in that window dies with a "__job_kind ... not-null" SqlErr. Only
# a clean first run hits it, so the mock simulates the cold queue for the first two
# such writes (schedules/create, then jobs/run). The seed must retry and still finish.
python3 tests/mock_windmill_api.py 18004 --queue-cold 2 & sleep 1
WM_API_OVERRIDE="http://127.0.0.1:18004/api" WM_ADMIN_CACHE="$W/wm-admin-i23" \
    bash build/02-seed-windmill.sh > "$W/i23.log" 2>&1
t "seed retries a cold job queue and completes (I-25)" \
    bash -c "grep -q 'job queue not ready yet' '$W/i23.log' \
             && grep -q 'Nightly schedule present' '$W/i23.log' \
             && grep -q 'Stage 2 complete' '$W/i23.log'"

# ── listener check (I-26) ────────────────────────────────────────────────────
# harden's "is sshd listening?" test was `ss -ltnH | grep -q ':22$'`, which can
# never match because each line continues with the peer column. It aborted the
# first real harden run while sshd was listening perfectly well. The fixtures
# below are REAL `ss -ltnH` output captured from the box, so the parsing is tested
# against the format that actually broke rather than an idealised one.
# The function and the fixtures must be EXPORTED: `t` runs each case in a fresh
# `bash -c`, so without this the function is simply undefined there -- and the three
# negative cases below would then "pass" because the command does not exist rather
# than because the check works. (That happened while writing these tests.)
# shellcheck source=../build/lib/common.sh
. build/lib/common.sh
export -f wildcard_listener_on
export WILDCARD='LISTEN 0      128          0.0.0.0:22        0.0.0.0:*
LISTEN 0      128             [::]:22           [::]:*'
export LOOPBACK='LISTEN 0      128        127.0.0.1:22        0.0.0.0:*'
t "[regression demo] the old ':22\$' expression misses a real listener" \
    bash -c "! grep -q ':22\$' <<< \"\$WILDCARD\""
t "wildcard_listener_on accepts a real 0.0.0.0:22 listener" \
    bash -c "wildcard_listener_on 22 <<< \"\$WILDCARD\""
t "wildcard_listener_on accepts an IPv6-only [::]:22 listener" \
    bash -c "wildcard_listener_on 22 <<< 'LISTEN 0 128 [::]:22 [::]:*'"
# A loopback-only sshd passes a naive port test and still ships an unreachable box.
t "wildcard_listener_on REJECTS a loopback-only listener" \
    bash -c "! wildcard_listener_on 22 <<< \"\$LOOPBACK\""
t "wildcard_listener_on REJECTS no listener at all" \
    bash -c "! wildcard_listener_on 22 <<< 'LISTEN 0 128 0.0.0.0:80 0.0.0.0:*'"
t "wildcard_listener_on does not confuse :122 with :22" \
    bash -c "! wildcard_listener_on 22 <<< 'LISTEN 0 128 0.0.0.0:122 0.0.0.0:*'"

# ── self-heal script ─────────────────────────────────────────────────────────
printf '# c\n/usr/bin/su\n/etc/passwd\n/nonexistent\n' > "$W/targets"
t "pagecache-heal runs and tolerates missing paths" env HEAL_TARGETS_OVERRIDE="$W/targets" python3 build/cleanup/pagecache-heal.py

# ── shipped config cleanliness & finalize REPO_DIR guard ─────────────────────
t "windmill.service contains no HTB/CVE/build commentary" \
    bash -c "! grep -qiE 'HTB|CVE|intended|01-provision|config\.env|I-[0-9]{2}' build/systemd/windmill.service"
t "haproxy.cfg contains no HTB/CVE/build commentary" \
    bash -c "! grep -qiE 'HTB|CVE|intended|01-provision|config\.env|I-[0-9]{2}' build/haproxy/haproxy.cfg"

export -f safe_repo_dir
t "safe_repo_dir rejects /"                    bash -c "! safe_repo_dir /"
t "safe_repo_dir rejects /root"                bash -c "! safe_repo_dir /root"
t "safe_repo_dir rejects /home"                bash -c "! safe_repo_dir /home"
t "safe_repo_dir rejects /home/builder"        bash -c "! safe_repo_dir /home/builder"
t "safe_repo_dir rejects /home/builder/"       bash -c "! safe_repo_dir /home/builder/"
t "safe_repo_dir allows /home/builder/windfall" bash -c "safe_repo_dir /home/builder/windfall"

# ── spoiler check against the RENDERED configs (what the box ships) ──────────
# The two tests above grep the TEMPLATES, where __BOX_FQDN__ hides the domain. On a
# built box provision renders it to $BOX_FQDN, and verify's first spoiler regex (a
# bare case-insensitive "HTB") matched "sluice.htb" -- failing every correct build.
# Render exactly as 01-provision.sh does, then run the same function verify runs.
export -f no_build_spoilers; export BOX_FQDN
sed "s/__BOX_FQDN__/$BOX_FQDN/g; s/__WM_PORT__/$WM_PORT/g" build/haproxy/haproxy.cfg > "$W/r-haproxy.cfg"
cp build/systemd/windmill.service "$W/r-windmill.service"
sed -n '/^cat > \/etc\/ssh\/sshd_config.d\/00-hardening.conf/,/^EOF/p' build/03-harden.sh | sed '1d;$d' > "$W/r-sshd.conf"
t "[regression demo] the first spoiler regex flags the rendered proxy config" \
    bash -c "grep -qiE 'HTB|CVE|intended|01-provision|config\.env|I-[0-9]{2}' '$W/r-haproxy.cfg'"
t "no_build_spoilers passes the rendered haproxy/windmill/sshd configs" \
    no_build_spoilers "$W/r-haproxy.cfg" "$W/r-windmill.service" "$W/r-sshd.conf"
# It must still catch real commentary, including on a line that also names the box.
{ cat "$W/r-haproxy.cfg"; echo "    # the intended path reads /home/developer on $BOX_FQDN"; } > "$W/r-spoiled.cfg"
t "no_build_spoilers still catches commentary next to the FQDN" \
    bash -c "! no_build_spoilers '$W/r-spoiled.cfg'"
t "no_build_spoilers still catches an 'HTB instance' comment" \
    bash -c "! no_build_spoilers <(echo '# ceiling for a 2 GB / 2 CPU HTB instance')"
t "no_build_spoilers treats a missing file as a failure, not as clean" \
    bash -c "! no_build_spoilers '$W/r-haproxy.cfg' '$W/does-not-exist'"

echo; echo "local tests: $PASS passed / $FAIL failed"
[[ $FAIL -eq 0 ]]
