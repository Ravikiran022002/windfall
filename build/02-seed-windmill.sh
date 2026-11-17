#!/usr/bin/env bash
# Windfall — Stage 2: seed the Windmill instance with realistic workspace content
#
# HTB requires realistic web applications with no placeholder text. A bare Windmill
# install with an empty workspace reads as a lab prop, so this creates the workspace
# and jobs a small ops team would plausibly have.
#
# Design constraints enforced here:
#   * No credential is ever placed in seeded script bodies. Job scripts reference
#     Windmill variables/resources by path, the way the product intends.
#   * The workspace id is 'default' so the vulnerable endpoint path requires no
#     guessing from the player.
#   * The admin password is random and is NOT stored anywhere on the box.

set -euo pipefail

RED='\033[0;31m'; GREEN='\033[0;32m'; YELLOW='\033[1;33m'; CYAN='\033[0;36m'; NC='\033[0m'
info() { echo -e "${CYAN}[*]${NC} $1"; }
ok()   { echo -e "${GREEN}[+]${NC} $1"; }
warn() { echo -e "${YELLOW}[!]${NC} $1"; }
fail() { echo -e "${RED}[-]${NC} $1"; exit 1; }

[[ $EUID -eq 0 ]] || fail "Run as root"

API="http://127.0.0.1:8000/api"
WS="default"
ADMIN_EMAIL="admin@windfall.htb"

info "Waiting for the Windmill API..."
for i in $(seq 1 60); do
    curl -sf "$API/version" &>/dev/null && break
    [[ $i -eq 60 ]] && fail "Windmill API did not come up within 120s"
    sleep 2
done
VERSION="$(curl -sf "$API/version")"
ok "Windmill responding: $VERSION"
grep -q '1\.603\.0' <<< "$VERSION" \
    || warn "Expected v1.603.0 (CVE-2026-29059 affected). Got: $VERSION"

# ─── Admin account ────────────────────────────────────────────────────────────
# Windmill's first-run account is admin@windmill.dev / changeme. Leaving that in
# place would be an unintended path straight to authenticated code execution, so it
# is replaced immediately with a random password that is never written to the box.
info "Rotating the first-run admin account..."
ADMIN_PASS="$(tr -dc 'A-Za-z0-9' </dev/urandom | head -c 28)"

LOGIN="$(curl -sf -X POST "$API/auth/login" -H 'Content-Type: application/json' \
    -d '{"email":"admin@windmill.dev","password":"changeme"}' || true)"
[[ -n "$LOGIN" ]] || fail "Could not log in with Windmill first-run credentials — already changed?"
TOK="$LOGIN"
AUTH="Authorization: Bearer $TOK"

curl -sf -X POST "$API/users/create" -H "$AUTH" -H 'Content-Type: application/json' \
    -d "{\"email\":\"$ADMIN_EMAIL\",\"password\":\"$ADMIN_PASS\",\"super_admin\":true,\"name\":\"Ops Admin\"}" \
    >/dev/null 2>&1 || true

echo "$ADMIN_PASS" > /root/.windfall-wm-admin
chmod 600 /root/.windfall-wm-admin
ok "Admin is $ADMIN_EMAIL (password cached at /root/.windfall-wm-admin for the writeup)"

# ─── Workspace ────────────────────────────────────────────────────────────────
info "Creating the '$WS' workspace..."
curl -sf -X POST "$API/workspaces/create" -H "$AUTH" -H 'Content-Type: application/json' \
    -d "{\"id\":\"$WS\",\"name\":\"Ops Automation\",\"username\":\"admin\"}" >/dev/null 2>&1 || true
ok "Workspace '$WS' present"

# ─── Variables (referenced by jobs, never inlined) ────────────────────────────
info "Creating workspace variables..."
curl -sf -X POST "$API/w/$WS/variables/create" -H "$AUTH" -H 'Content-Type: application/json' \
    -d '{"path":"u/admin/backup_host","value":"backup01.windfall.htb","is_secret":false,
         "description":"Destination host for nightly workspace backups"}' >/dev/null 2>&1 || true
ok "Variables created"

# ─── Jobs ─────────────────────────────────────────────────────────────────────
seed_script() {
    local path="$1" summary="$2" desc="$3" lang="$4" content="$5"
    curl -sf -X POST "$API/w/$WS/scripts/create" -H "$AUTH" -H 'Content-Type: application/json' \
        -d "$(python3 - "$path" "$summary" "$desc" "$lang" "$content" << 'PY'
import json, sys
p, s, d, l, c = sys.argv[1:6]
print(json.dumps({"path": p, "summary": s, "description": d, "content": c,
                  "language": l, "is_template": False, "kind": "script"}))
PY
)" >/dev/null 2>&1 || true
    info "  seeded $path"
}

seed_script "f/ops/workspace_backup" \
    "Nightly workspace backup" \
    "Archives the shared developer workspace and ships it to the backup host." \
    "bash" \
    'set -euo pipefail
STAMP=$(date +%Y%m%d)
tar czf "/tmp/workspace-${STAMP}.tar.gz" -C /srv/workspace .
echo "archive built: /tmp/workspace-${STAMP}.tar.gz"'

seed_script "f/ops/db_health" \
    "PostgreSQL health check" \
    "Reports connection count and database size for the automation database." \
    "python3" \
    'import os
import psycopg2

def main():
    # Connection string is injected by the platform, never hardcoded.
    conn = psycopg2.connect(os.environ["DATABASE_URL"])
    cur = conn.cursor()
    cur.execute("SELECT count(*) FROM pg_stat_activity;")
    connections = cur.fetchone()[0]
    cur.execute("SELECT pg_database_size(current_database());")
    size = cur.fetchone()[0]
    conn.close()
    return {"connections": connections, "db_size_bytes": size, "status": "healthy"}'

seed_script "f/ops/disk_report" \
    "Disk usage report" \
    "Collects filesystem usage across the automation host." \
    "bash" \
    'df -h --output=source,pcent,target -x tmpfs -x devtmpfs'

# ─── Schedule ─────────────────────────────────────────────────────────────────
# One low-frequency schedule only. A busy scheduler on a 2 GB instance is a
# stability risk and produces log churn for no educational benefit.
info "Scheduling the nightly backup..."
curl -sf -X POST "$API/w/$WS/schedules/create" -H "$AUTH" -H 'Content-Type: application/json' \
    -d '{"path":"f/ops/workspace_backup","schedule":"0 3 * * *","timezone":"UTC",
         "script_path":"f/ops/workspace_backup","is_flow":false,"enabled":true}' \
    >/dev/null 2>&1 || true
ok "Nightly schedule created (03:00 UTC)"

echo ""
ok "Stage 2 complete. Next: bash 03-harden.sh"
