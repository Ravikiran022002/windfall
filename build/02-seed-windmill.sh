#!/usr/bin/env bash
# Windfall — Stage 2: seed Windmill with realistic workspace content
#
# Design constraints enforced here:
#   * The first-run account admin@windmill.dev / changeme is rotated AND deleted,
#     and the script refuses to finish while that login still works. (The original
#     build created a second admin but left changeme in place: authenticated RCE as
#     'windmill' for anyone who tried the vendor default, and the authenticated
#     CVE-2026-23696 SQLi on top.)
#   * No credential is placed in seeded script bodies.
#   * Workspace id is 'default' so the vulnerable endpoint path needs no guessing.
#   * Every API call is checked. Nothing is silently ignored.
#
# Endpoints, methods and request bodies were checked against the OpenAPI-generated
# windmill-client@1.603.0 (npm) — see qa/QA-REPORT.md QA-09. They have NOT yet been
# executed against a live 1.603.0 server. On any failure the script stops and prints
# the HTTP status and response body.

set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib/common.sh
. "$SCRIPT_DIR/lib/common.sh"

API="${WM_API_OVERRIDE:-http://127.0.0.1:${WM_PORT}/api}"
WS="$WM_WORKSPACE"
DEFAULT_EMAIL="admin@windmill.dev"
DEFAULT_PASS="changeme"
ADMIN_CACHE="${WM_ADMIN_CACHE:-/root/.windfall-wm-admin}"   # override only for tests

# api METHOD PATH [JSON] — prints the body; aborts with diagnostics on non-2xx.
TOKEN=""
api() {
    local method="$1" path="$2" data="${3:-}" out code
    local -a args=(-s -o /dev/stdout -w '\n%{http_code}' -X "$method" "$API$path")
    [[ -n "$TOKEN" ]] && args+=(-H "Authorization: Bearer $TOKEN")
    [[ -n "$data" ]]  && args+=(-H 'Content-Type: application/json' -d "$data")
    out="$(curl "${args[@]}")" || fail "curl failed: $method $path"
    code="$(tail -n1 <<< "$out")"
    out="$(sed '$d' <<< "$out")"
    if [[ ! "$code" =~ ^2 ]]; then
        echo -e "${RED}[-]${NC} $method $path -> HTTP $code" >&2
        echo "$out" | head -c 600 >&2; echo >&2
        return 1
    fi
    printf '%s' "$out"
}

login() {  # login EMAIL PASSWORD -> token on stdout, or non-zero
    local body
    body="$(jq -nc --arg e "$1" --arg p "$2" '{email:$e,password:$p}')"
    TOKEN="" api POST /auth/login "$body" 2>/dev/null | tr -d '"'
}

# Anything that writes to the job queue, with a bounded retry on ONE transient
# signature (I-23). Windmill answers /api/version before its v2 schema setup has
# finished, and a write that lands in that window dies with:
#   SqlErr: null value in column "__job_kind" of relation "v2_job_queue"
#           violates not-null constraint @jobs.rs
# Proven transient: the identical request returned 200 about a minute later. Earlier
# builds hid it because repeated failed seed runs gave the schema time to settle, so
# this only shows on a clean first run — exactly what P6 is.
# Deliberately narrow: any other error fails on the first attempt, so this cannot
# mask a genuine API or payload fault.
api_queue() {  # api_queue METHOD PATH [BODY]  -> stdout on success
    local m="$1" p="$2" b="${3:-}" i out
    for i in $(seq 1 30); do          # up to ~60 s
        if out="$(api "$m" "$p" "$b" 2>&1)"; then printf '%s' "$out"; return 0; fi
        grep -qE '__job_kind|v2_job_queue|SqlErr' <<< "$out" \
            || { printf '%s\n' "$out" >&2; return 1; }
        # stderr, not stdout: callers use `api_queue ... >/dev/null` to discard the
        # response body, which would otherwise swallow this notice and make a real
        # retry invisible in the build log.
        [[ $i -eq 1 ]] && info "  job queue not ready yet (Windmill still finishing its schema); retrying" >&2
        sleep 2
    done
    printf '%s\n' "$out" >&2
    return 1
}

login_code() {  # HTTP status of a login attempt
    curl -s -o /dev/null -w '%{http_code}' -X POST "$API/auth/login" \
        -H 'Content-Type: application/json' \
        -d "$(jq -nc --arg e "$1" --arg p "$2" '{email:$e,password:$p}')"
}

# ─── Wait for the API ─────────────────────────────────────────────────────────
info "Waiting for the Windmill API..."
for i in $(seq 1 60); do
    curl -sf "$API/version" &>/dev/null && break
    [[ $i -eq 60 ]] && fail "Windmill API did not come up within 120s"
    sleep 2
done
VERSION="$(curl -sf "$API/version")"
ok "Windmill responding: $VERSION"
grep -q "${WM_VERSION//./\\.}" <<< "$VERSION" || fail "Expected v$WM_VERSION. Got: $VERSION"

# ─── 1. New superadmin ────────────────────────────────────────────────────────
ADMIN_PASS="$(tr -dc 'A-Za-z0-9' </dev/urandom | head -c 28 || true)"
if TOKEN="$(login "$DEFAULT_EMAIL" "$DEFAULT_PASS")" && [[ -n "$TOKEN" ]]; then
    info "First-run login works — creating $WM_ADMIN_EMAIL..."
    # A working vendor login does NOT imply the admin is absent (I-11): a run that
    # died between creating the admin and retiring the vendor login lands here
    # again, and /users/create then returns
    #   HTTP 400 "an account with the email ... already exists".
    # Only that specific error is tolerated, and only with a cached password —
    # anything else must still fail loudly. api() reports errors on stderr.
    CREATE_ERR=""
    if ! CREATE_ERR="$(api POST /users/create "$(jq -nc --arg e "$WM_ADMIN_EMAIL" --arg p "$ADMIN_PASS" \
        '{email:$e,password:$p,super_admin:true,name:"Ops Admin"}')" 2>&1 >/dev/null)"; then
        if grep -qi 'already exists' <<< "$CREATE_ERR" && [[ -s "$ADMIN_CACHE" ]]; then
            ADMIN_PASS="$(cat "$ADMIN_CACHE")"
            warn "$WM_ADMIN_EMAIL already exists from an interrupted run; reusing the cached password"
        elif grep -qi 'already exists' <<< "$CREATE_ERR"; then
            fail "$WM_ADMIN_EMAIL exists but $ADMIN_CACHE is missing, so its password is unknown. Rebuild from the 'base' snapshot."
        else
            fail "Could not create $WM_ADMIN_EMAIL: $CREATE_ERR"
        fi
    fi
    DEFAULT_TOKEN="$TOKEN"
elif [[ -f "$ADMIN_CACHE" ]]; then
    warn "First-run login already disabled; re-using cached admin password"
    ADMIN_PASS="$(cat "$ADMIN_CACHE")"
    DEFAULT_TOKEN=""
else
    fail "Neither the first-run login nor a cached admin password works"
fi
echo "$ADMIN_PASS" > "$ADMIN_CACHE"
chmod 600 "$ADMIN_CACHE"

TOKEN="$(login "$WM_ADMIN_EMAIL" "$ADMIN_PASS")" || fail "Cannot log in as $WM_ADMIN_EMAIL"
[[ -n "$TOKEN" ]] || fail "Empty token for $WM_ADMIN_EMAIL"
ok "Logged in as $WM_ADMIN_EMAIL"

# ─── 2. Workspace ─────────────────────────────────────────────────────────────
if api GET "/w/$WS/workspaces/get_settings" >/dev/null 2>&1; then
    ok "Workspace '$WS' already exists"
else
    # Windmill 1.603.0 ships automate_username_creation=true, and in that mode
    # /workspaces/create REJECTS an explicit username (I-10):
    #   HTTP 400 "username is not allowed when username creation is automated"
    # With automation disabled the username is required instead, so ask the
    # instance rather than assuming. Anything other than an explicit "false" is
    # treated as automated, which is both the shipped default and the safe guess.
    AUTO_USERNAME="$(api GET /settings/global/automate_username_creation 2>/dev/null | tr -d '"' || true)"
    if [[ "$AUTO_USERNAME" == "false" ]]; then
        WS_BODY="$(jq -nc --arg id "$WS" '{id:$id,name:"Ops Automation",username:"admin"}')"
    else
        WS_BODY="$(jq -nc --arg id "$WS" '{id:$id,name:"Ops Automation"}')"
    fi
    api POST /workspaces/create "$WS_BODY" >/dev/null \
        || fail "Could not create workspace '$WS'"
    ok "Workspace '$WS' created (automate_username_creation=${AUTO_USERNAME:-unset})"
fi

# ─── 3. Variables (referenced by jobs, never inlined) ─────────────────────────
# Folder-owned (f/ops), like the scripts that use it. A u/<user>/ path would depend
# on the username Windmill assigns, which is 'admin2' until the rename below (I-18).
if ! api GET "/w/$WS/variables/get/f/ops/backup_host" >/dev/null 2>&1; then
    api POST "/w/$WS/variables/create" "$(jq -nc --arg h "backup01.$BOX_FQDN" \
        '{path:"f/ops/backup_host",value:$h,is_secret:false,
          description:"Destination host for nightly workspace backups"}')" >/dev/null \
        || fail "Could not create variable"
fi
ok "Variables present"

# ─── 4. Scripts ───────────────────────────────────────────────────────────────
# All bash: Windmill resolves Python imports by downloading packages at deploy time,
# and the box has no outbound network on HTB, so a Python job would sit in a failed
# dependency state — the kind of broken artifact reviewers notice.
seed_script() {
    local path="$1" summary="$2" desc="$3" content="$4"
    if api GET "/w/$WS/scripts/exists/p/$path" 2>/dev/null | grep -q true; then
        info "  $path already present"; return
    fi
    api POST "/w/$WS/scripts/create" "$(jq -nc --arg p "$path" --arg s "$summary" \
        --arg d "$desc" --arg c "$content" \
        '{path:$p,summary:$s,description:$d,content:$c,language:"bash",
          is_template:false,kind:"script",schema:{"$schema":"https://json-schema.org/draft/2020-12/schema",type:"object",properties:{},required:[]}}')" \
        >/dev/null || fail "Could not create $path"
    info "  seeded $path"
}

seed_script "f/ops/workspace_backup" "Nightly workspace backup" \
    "Archives the shared developer workspace for pickup by the backup host." \
'set -euo pipefail
STAMP=$(date +%Y%m%d)
tar czf "/tmp/workspace-${STAMP}.tar.gz" -C /srv/workspace .
# keep a week of archives
find /tmp -maxdepth 1 -name "workspace-*.tar.gz" -mtime +7 -delete
echo "archive built: /tmp/workspace-${STAMP}.tar.gz"'

seed_script "f/ops/db_health" "PostgreSQL health check" \
    "Confirms the automation database is accepting connections." \
'pg_isready -h 127.0.0.1 -p 5432'

seed_script "f/ops/disk_report" "Disk usage report" \
    "Collects filesystem usage across the automation host." \
'df -h --output=source,pcent,target -x tmpfs -x devtmpfs'

# ─── 5. Schedule ──────────────────────────────────────────────────────────────
if ! api GET "/w/$WS/schedules/get/f/ops/workspace_backup" >/dev/null 2>&1; then
    # The 1.603.0 OpenAPI spec does not state the cron field count. Ask the server:
    # use the first expression whose preview fires at 03:00 UTC.
    CRON=""
    for c in "0 0 3 * * *" "0 3 * * *"; do
        PREV="$(api POST /schedules/preview "$(jq -nc --arg s "$c" '{schedule:$s,timezone:"UTC"}')" 2>/dev/null || true)"
        if jq -e '.[0] | test("T03:00:00")' <<< "$PREV" >/dev/null 2>&1; then CRON="$c"; break; fi
    done
    [[ -n "$CRON" ]] || fail "Windmill accepted no 03:00 UTC cron form (preview: ${PREV:-none})"
    # enabled:true makes Windmill enqueue the next occurrence immediately, so this
    # touches the job queue (I-23).
    api_queue POST "/w/$WS/schedules/create" "$(jq -nc --arg c "$CRON" \
        '{path:"f/ops/workspace_backup",schedule:$c,timezone:"UTC",
          script_path:"f/ops/workspace_backup",is_flow:false,args:{},enabled:true}')" \
        >/dev/null || fail "Could not create schedule"
    info "  schedule cron: $CRON"
fi
ok "Nightly schedule present (03:00 UTC)"

# Run the backup once so the workspace has real job history instead of an empty list.
api_queue POST "/w/$WS/jobs/run/p/f/ops/workspace_backup" '{}' >/dev/null \
    && ok "Ran f/ops/workspace_backup once" || warn "Could not trigger a first backup run"

# ─── 6. Retire the first-run account ──────────────────────────────────────────
info "Retiring $DEFAULT_EMAIL..."
if [[ -n "${DEFAULT_TOKEN:-}" ]]; then
    # Rotate first, so the account is useless even if the delete below is refused.
    TOKEN="$DEFAULT_TOKEN" api POST /users/setpassword \
        "$(jq -nc --arg p "$(tr -dc 'A-Za-z0-9' </dev/urandom | head -c 32 || true)" '{password:$p}')" \
        >/dev/null || warn "setpassword refused — relying on delete"
fi
api DELETE "/users/delete/$DEFAULT_EMAIL" >/dev/null 2>&1 \
    && ok "Deleted $DEFAULT_EMAIL" || warn "Delete of $DEFAULT_EMAIL refused (may already be gone)"

CODE="$(login_code "$DEFAULT_EMAIL" "$DEFAULT_PASS")"
[[ ! "$CODE" =~ ^2 ]] || fail "$DEFAULT_EMAIL / $DEFAULT_PASS STILL logs in (HTTP $CODE). Do not ship."
ok "Vendor default login rejected (HTTP $CODE)"

# Windmill derives usernames from the email local-part. Ours was created while the
# vendor account still held 'admin', so it became 'admin2' — visible all over the UI
# as the author of every job (I-18). The vendor account is gone now; take the name back.
CUR_USER="$(api GET "/w/$WS/users/list" 2>/dev/null \
    | jq -r --arg e "$WM_ADMIN_EMAIL" '.[] | select(.email==$e) | .username' 2>/dev/null || true)"
if [[ "$CUR_USER" == "admin" ]]; then
    ok "Workspace username is 'admin'"
elif api POST "/users/rename/$WM_ADMIN_EMAIL" '{"new_username":"admin"}' >/dev/null; then
    ok "Renamed workspace username '${CUR_USER:-?}' -> 'admin'"
else
    warn "Could not rename '${CUR_USER:-?}' to 'admin' (cosmetic; jobs show the old name)"
fi

# ─── 7. Self-check ────────────────────────────────────────────────────────────
for p in f/ops/workspace_backup f/ops/db_health f/ops/disk_report; do
    api GET "/w/$WS/scripts/exists/p/$p" | grep -q true || fail "$p missing after seeding"
done
ok "Seed self-check passed"

echo ""
ok "Stage 2 complete. Admin password cached at /root/.windfall-wm-admin (removed by finalize)."
echo "  Next: solve the box end to end yourself, then: sudo make harden"
