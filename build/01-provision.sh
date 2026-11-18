#!/usr/bin/env bash
# Windfall — Stage 1: provision services, users and flags
#
# Target OS : Ubuntu 24.04.x LTS Server (minimal). HTB accepts Ubuntu 24/26 or Debian 13.
# Kernel    : must already be $TARGET_KERNEL (run 00-kernel.sh first).
# Run as    : root, on the build VM only. Not shipped inside the final image.
#
# Re-runnable. Flags are generated ONCE and cached in /root/.windfall-flags so a
# re-run never silently rotates them. Account passwords ARE regenerated on every run.

set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib/common.sh
. "$SCRIPT_DIR/lib/common.sh"

DB_NAME="windmill"
DB_USER="windmill"

# Typeable but uncrackable: 4 groups of 5 from an unambiguous alphabet (~100 bits).
# HTB's template asks for passwords that are "not too hard to type".
passphrase() {
    local g out=""
    for g in 1 2 3 4; do
        out+="$(tr -dc 'abcdefghjkmnpqrstuvwxyz23456789' </dev/urandom | head -c 5 || true)"
        [[ $g -lt 4 ]] && out+="-"
    done
    echo "$out"
}

# ─── 1. Pre-flight ────────────────────────────────────────────────────────────
info "Verifying host..."
. /etc/os-release
[[ "$ID" == "ubuntu" && "$VERSION_ID" == "24.04" ]] \
    || fail "This build targets Ubuntu 24.04. Found: $PRETTY_NAME"
ok "Base OS: $PRETTY_NAME"

[[ "$(uname -r)" == "$TARGET_KERNEL" ]] \
    || fail "Running $(uname -r), expected $TARGET_KERNEL. Run 'make kernel' (twice, with a reboot) first."
modinfo algif_aead &>/dev/null || fail "algif_aead module missing from linux-modules-$TARGET_KERNEL"
ok "Kernel $TARGET_KERNEL (CVE-2026-31431 in range), algif_aead present"

# ─── 2. Package holds, then a full userspace upgrade ──────────────────────────
# The original build never upgraded userspace. Built from an older ISO, the image
# would ship unintended local/remote roots (e.g. sudo --chroot CVE-2025-32463,
# OpenSSH regreSSHion CVE-2024-6387). HTB: "fully updated unless an exploit needs
# an older version". Only the kernel and kmod are held back, and only because the
# intended root step needs them.
info "Holding kernel + kmod, then upgrading everything else..."
wait_for_clock_sync
apt-get update -qq
if dpkg --compare-versions "$(dpkg-query -W -f='${Version}' kmod)" gt "$KMOD_HOLD_VERSION"; then
    # Already upgraded (e.g. the installer applied updates). Downgrade to the GA
    # kmod; the mitigation conffile it left behind is removed below.
    apt-get install -y -qq --allow-downgrades "kmod=$KMOD_HOLD_VERSION" "libkmod2=$KMOD_HOLD_VERSION" \
        || fail "Could not install kmod $KMOD_HOLD_VERSION"
fi
# shellcheck disable=SC2046
apt-mark hold $(kernel_hold_list) >/dev/null
apt-get -y -qq -o Dpkg::Options::=--force-confold dist-upgrade
apt-get install -y -qq haproxy postgresql postgresql-contrib postgresql-client curl \
    ca-certificates openssh-server python3 ifupdown isc-dhcp-client jq
ok "Userspace fully upgraded; kernel and kmod held"

# kmod 31+20240202-2ubuntu7.2 installs this conffile. Ubuntu's own advisory says to
# remove/comment it once the kernel is patched; on this box the admin believes the
# kernel is patched. Deleting a conffile is permanent across dpkg upgrades.
rm -f /etc/modprobe.d/disable-algif_aead.conf /etc/modprobe.d/manual-disable-algif_aead.conf
algif_aead_blocked && fail "algif_aead is still blocked by: $(modprobe -c | grep algif_aead)"
ok "algif_aead is loadable (no modprobe block in effect)"

# ─── 3. Identity ──────────────────────────────────────────────────────────────
info "Setting hostname, locale and timezone..."
hostnamectl set-hostname "$BOX_NAME"
sed -i "/^127\.0\.1\.1/d" /etc/hosts
printf '127.0.1.1\t%s %s\n' "$BOX_FQDN" "$BOX_NAME" >> /etc/hosts
locale-gen en_US.UTF-8 >/dev/null
update-locale LANG=en_US.UTF-8 LC_ALL=en_US.UTF-8
timedatectl set-timezone UTC
ok "Hostname=$BOX_NAME FQDN=$BOX_FQDN locale=en_US.UTF-8 tz=UTC"

# ─── 4. Users ─────────────────────────────────────────────────────────────────
# 'windmill' runs the vulnerable app: unprivileged, no shell. Compromising the app
# yields arbitrary file READ as this account, nothing more.
info "Creating users..."
if ! id "$WM_USER" &>/dev/null; then
    useradd --system --create-home --home-dir "$WM_HOME" \
            --shell /usr/sbin/nologin --comment "Windmill service account" "$WM_USER"
fi
chmod 750 "$WM_HOME"

if ! id "$DEV_USER" &>/dev/null; then
    useradd --create-home --shell /bin/bash --comment "Developer" "$DEV_USER"
fi
DEV_PASS="$(passphrase)"
ROOT_PASS="$(passphrase)"
echo "${DEV_USER}:${DEV_PASS}" | chpasswd
echo "root:${ROOT_PASS}" | chpasswd

for G in sudo admin adm lxd docker plugdev staff disk shadow; do
    gpasswd -d "$DEV_USER" "$G" &>/dev/null || true
done
ok "Users created ($DEV_USER, $WM_USER)"

# Shared workspace archived by the seeded backup job. Benign content only.
install -d -o "$DEV_USER" -g "$DEV_USER" -m 755 /srv/workspace
cat > /srv/workspace/README.md << 'EOF'
# Shared automation workspace

Scratch space for the ops automation jobs. Archived nightly by
`f/ops/workspace_backup`. Do not store anything here that is not reproducible.
EOF
chown "$DEV_USER:$DEV_USER" /srv/workspace/README.md

# ─── 5. SSH key for developer ─────────────────────────────────────────────────
# INTENTIONAL MISCONFIGURATION (the only one on the box): home 755, .ssh 755,
# id_rsa 644 — readable by the 'windmill' account through the file-read CVE.
info "Generating developer SSH key..."
DEV_HOME="/home/$DEV_USER"
SSH_DIR="$DEV_HOME/.ssh"
install -d -o "$DEV_USER" -g "$DEV_USER" -m 755 "$SSH_DIR"
rm -f "$SSH_DIR"/id_rsa "$SSH_DIR"/id_rsa.pub "$SSH_DIR"/authorized_keys
sudo -u "$DEV_USER" ssh-keygen -t rsa -b 3072 -f "$SSH_DIR/id_rsa" -N "" -q -C "$DEV_USER@$BOX_NAME"
[[ -f "$SSH_DIR/id_rsa.pub" ]] || fail "ssh-keygen failed"
cp "$SSH_DIR/id_rsa.pub" "$SSH_DIR/authorized_keys"
chown -R "$DEV_USER:$DEV_USER" "$SSH_DIR"
chmod 755 "$DEV_HOME"
chmod 644 "$SSH_DIR/id_rsa" "$SSH_DIR/id_rsa.pub" "$SSH_DIR/authorized_keys"
ok "SSH key generated (id_rsa 644 — the intended misconfiguration)"

# ─── 6. Flags ─────────────────────────────────────────────────────────────────
info "Placing flags..."
FLAG_CACHE=/root/.windfall-flags
if [[ -f "$FLAG_CACHE" ]]; then
    # shellcheck disable=SC1090
    . "$FLAG_CACHE"
    ok "Reusing existing flags from $FLAG_CACHE"
else
    USER_FLAG="$(openssl rand -hex 16)"
    ROOT_FLAG="$(openssl rand -hex 16)"
    printf 'USER_FLAG=%s\nROOT_FLAG=%s\n' "$USER_FLAG" "$ROOT_FLAG" > "$FLAG_CACHE"
    chmod 600 "$FLAG_CACHE"
fi
echo "$USER_FLAG" > "$DEV_HOME/user.txt"
chown "root:$DEV_USER" "$DEV_HOME/user.txt"
chmod "$USER_FLAG_MODE" "$DEV_HOME/user.txt"
echo "$ROOT_FLAG" > /root/root.txt
chown root:root /root/root.txt
chmod "$ROOT_FLAG_MODE" /root/root.txt
ok "Flags placed (user.txt root:$DEV_USER $USER_FLAG_MODE, root.txt root:root $ROOT_FLAG_MODE)"

# ─── 7. PostgreSQL ────────────────────────────────────────────────────────────
info "Configuring PostgreSQL..."
DB_PASS="$(tr -dc 'A-Za-z0-9' </dev/urandom | head -c 32 || true)"
systemctl enable --now postgresql
sudo -u postgres psql -tAc "SELECT 1 FROM pg_roles WHERE rolname='$DB_USER'" | grep -q 1 \
    || sudo -u postgres psql -qc "CREATE ROLE $DB_USER LOGIN PASSWORD '$DB_PASS';"
sudo -u postgres psql -qc "ALTER ROLE $DB_USER NOSUPERUSER NOCREATEROLE PASSWORD '$DB_PASS';"
sudo -u postgres psql -tAc "SELECT 1 FROM pg_database WHERE datname='$DB_NAME'" | grep -q 1 \
    || sudo -u postgres createdb -O "$DB_USER" "$DB_NAME"

# Windmill's startup migrations GRANT/REVOKE/ALTER these roles but never create them,
# and $DB_USER is deliberately NOCREATEROLE (a superuser DB role would hand the
# foothold an RCE via COPY PROGRAM). So postgres pre-creates them NOLOGIN, and
# $DB_USER gets ADMIN OPTION so its own GRANT/REVOKE statements are permitted.
# Without this, migration 20221211192539 fails with 'role "windmill_admin" does not
# exist' and windmill.service crash-loops (I-07). The list is every role named in the
# binary's migrations: grep -aoE '(GRANT|REVOKE|ALTER|CREATE) ?(ROLE)?[A-Za-z ,_]*(TO|FROM|ROLE) [a-z_]+'
for R in windmill_user windmill_admin custom_instance_user ducklake_user; do
    sudo -u postgres psql -tAc "SELECT 1 FROM pg_roles WHERE rolname='$R'" | grep -q 1 \
        || sudo -u postgres psql -qc "CREATE ROLE $R NOLOGIN;"
    sudo -u postgres psql -qc "GRANT $R TO $DB_USER WITH ADMIN OPTION;"
done
# windmill_admin must bypass row-level security; Windmill relies on this for its
# per-workspace RLS policies.
sudo -u postgres psql -qc "ALTER ROLE windmill_admin BYPASSRLS;"
ok "PostgreSQL roles for Windmill's migrations present (${DB_USER} stays NOSUPERUSER NOCREATEROLE)"

PGCONF="$(sudo -u postgres psql -tAc 'SHOW config_file')"
sed -i "s/^#\?listen_addresses.*/listen_addresses = 'localhost'/" "$PGCONF"
systemctl restart postgresql
# The public exploit for the foothold CVE tries to read Windmill secrets out of
# PostgreSQL's data files. They must stay unreadable to the 'windmill' account.
PGDATA="$(sudo -u postgres psql -tAc 'SHOW data_directory')"
[[ "$(stat -c '%U %a' "$PGDATA")" == "postgres 700" ]] || fail "$PGDATA is not postgres 700"
ok "PostgreSQL ready (localhost only, data dir 700)"

# ─── 8. Windmill (native, no Docker) ──────────────────────────────────────────
info "Installing Windmill v${WM_VERSION}..."
WM_BIN=/usr/local/bin/windmill
WM_URL="https://github.com/windmill-labs/windmill/releases/download/v${WM_VERSION}/${WM_ASSET}"
if [[ ! -x "$WM_BIN" ]]; then
    curl -fsSL -o "$WM_BIN.part" "$WM_URL" \
        || fail "Could not download $WM_URL — check WM_ASSET in build/config.env against the release page"
    mv "$WM_BIN.part" "$WM_BIN"
    chmod 755 "$WM_BIN"
fi
GOT_SHA="$(sha256sum "$WM_BIN" | awk '{print $1}')"
if [[ -n "$WM_SHA256" ]]; then
    [[ "$GOT_SHA" == "$WM_SHA256" ]] || fail "Windmill binary hash mismatch: $GOT_SHA"
    ok "Windmill binary matches pinned SHA-256"
else
    warn "Windmill binary SHA-256 is $GOT_SHA — pin it as WM_SHA256 in build/config.env"
fi
install -d -o "$WM_USER" -g "$WM_USER" -m 750 "$WM_HOME/logs" "$WM_HOME/cache"

# Deliberately NO SUPERADMIN_SECRET: it would be recoverable through the same CVE
# (/proc/self/environ) and open a second, unintended route to authenticated RCE.
#
# SERVER_BIND_ADDR pins the app to loopback so the HAProxy front end is the only way in (I-12).
# Without it Windmill listens on 0.0.0.0:$WM_PORT and is reachable directly from the
# HTB network, bypassing the vhost redirect; there is
# no firewall on this box, so the bind address is the only control. The variable is
# NOT BIND_ADDR — measured against the 1.603.0 binary, only SERVER_BIND_ADDR has any
# effect (BIND_ADDR, WM_BIND_ADDR, BIND_ADDRESS, ADDRESS, HOST, LISTEN_ADDR and
# WINDMILL_BIND_ADDR all leave it on 0.0.0.0).
#
# KEEP THIS FILE FREE OF BUILD COMMENTARY. The foothold CVE lets the player read it
# (QA-06 accepts the DATABASE_URL leak), so anything written below is attacker-visible:
# explanatory comments here would leak design intent and read as unrealistic for an
# ops team's config. Explanations belong in this script, not in the artifact (I-16).
cat > /etc/windmill.env << EOF
DATABASE_URL=postgres://${DB_USER}:${DB_PASS}@127.0.0.1:5432/${DB_NAME}?sslmode=disable
MODE=standalone
NUM_WORKERS=1
PORT=${WM_PORT}
SERVER_BIND_ADDR=127.0.0.1
BASE_URL=http://${BOX_FQDN}
BASE_INTERNAL_URL=http://127.0.0.1:${WM_PORT}
RUST_LOG=info
DISABLE_NSJAIL=true
EOF
chown "root:$WM_USER" /etc/windmill.env
chmod 640 /etc/windmill.env

install -m 644 "$SCRIPT_DIR/systemd/windmill.service" /etc/systemd/system/windmill.service
systemctl daemon-reload
systemctl enable --now windmill.service

# `systemctl enable --now` returns once systemd has FORKED the unit, not once the app
# is healthy, and windmill.service sets Restart=always. A crash-looping Windmill
# therefore satisfied the old unconditional ok() (I-08): stage 1 reported success
# while /api/version was dead and the proxy served 502/503. Probe the API for real instead.
WM_SEEN=""
for _ in $(seq 1 60); do
    WM_SEEN="$(curl -fsS -m 3 "http://127.0.0.1:${WM_PORT}/api/version" 2>/dev/null || true)"
    [[ -n "$WM_SEEN" ]] && break
    sleep 2
done
[[ -n "$WM_SEEN" ]] || fail "Windmill never answered /api/version (120 s). State=$(systemctl is-active windmill). Last log: $(journalctl -u windmill -n 15 --no-pager 2>&1 | tail -4)"
[[ "$WM_SEEN" == *"$WM_VERSION"* ]] \
    || fail "Windmill reports '$WM_SEEN' but WM_VERSION is $WM_VERSION (the foothold CVE needs < 1.603.3)"
# Community Edition is a design requirement: the EE build gates features behind a
# licence and does not match the intended chain.
[[ "$WM_SEEN" != *EE* ]] || fail "Windmill is an Enterprise build ('$WM_SEEN'); WM_ASSET must be the CE amd64 binary"
ok "Windmill '$WM_SEEN' answering on 127.0.0.1:${WM_PORT} as '$WM_USER'"

# ─── 9. HAProxy (front end) ──────────────────────────────────────────────────
# HAProxy rather than nginx (QA-05): nginx resolves "../" itself and answers 400 to
# any path that climbs above the URL root, which broke the public exploit tools
# (hard-coded depth 6) and needed a non-default `$request_uri` proxy_pass to reach the
# bug at all. HAProxy forwards the path untouched with its stock settings.
info "Configuring HAProxy..."
if dpkg -s nginx-common &>/dev/null || dpkg -s nginx &>/dev/null; then
    systemctl disable --now nginx &>/dev/null || true
    apt-get purge -y -qq 'nginx*' || fail "could not purge nginx"
    rm -rf /etc/nginx /var/log/nginx
fi
sed "s/__BOX_FQDN__/${BOX_FQDN}/g; s/__WM_PORT__/${WM_PORT}/g" \
    "$SCRIPT_DIR/haproxy/haproxy.cfg" > /etc/haproxy/haproxy.cfg
chown root:root /etc/haproxy/haproxy.cfg
chmod 644 /etc/haproxy/haproxy.cfg
haproxy -c -q -f /etc/haproxy/haproxy.cfg || fail "HAProxy config invalid"
systemctl enable haproxy >/dev/null
systemctl restart haproxy
PROXY_SEEN=""
for _ in $(seq 1 15); do
    PROXY_SEEN="$(curl -fsS -m 3 -H "Host: ${BOX_FQDN}" http://127.0.0.1/api/version 2>/dev/null || true)"
    [[ -n "$PROXY_SEEN" ]] && break
    sleep 2
done
[[ "$PROXY_SEEN" == *"$WM_VERSION"* ]] || fail "Windmill not reachable through HAProxy on :80 (got '${PROXY_SEEN:-nothing}')"
ok "HAProxy serving $BOX_FQDN on :80 -> Windmill ('$PROXY_SEEN')"

# ─── 10. Shared-instance self-heal (cleanup automation) ───────────────────────
if [[ "$ENABLE_PAGECACHE_HEAL" == "1" ]]; then
    info "Installing page-cache self-heal timer..."
    install -d -m 700 /root/cleanup
    install -m 700 "$SCRIPT_DIR/cleanup/pagecache-heal.py" /root/cleanup/pagecache-heal.py
    install -m 600 "$SCRIPT_DIR/lib/suid-allowlist.txt" /root/cleanup/targets.txt
    echo /etc/passwd >> /root/cleanup/targets.txt
    echo /etc/group  >> /root/cleanup/targets.txt
    install -m 644 "$SCRIPT_DIR/systemd/pagecache-heal.service" /etc/systemd/system/
    install -m 644 "$SCRIPT_DIR/systemd/pagecache-heal.timer"   /etc/systemd/system/
    systemctl daemon-reload
    systemctl enable --now pagecache-heal.timer
    ok "pagecache-heal.timer active (every 60 s, root-only)"
fi

# ─── 11. Record credentials for the HTB submission form ───────────────────────
CREDS=/root/.windfall-credentials
cat > "$CREDS" << EOF
# Windfall — credentials for the HTB submission form and writeup "Info for HTB"
# DELETED from the image by 04-finalize.sh. Copy it off the VM.
root         : ${ROOT_PASS}
${DEV_USER}  : ${DEV_PASS}   (SSH is key-only; console login only)
postgres db  : ${DB_USER} / ${DB_PASS}  (localhost only, not on the attack path)
user.txt     : ${USER_FLAG}
root.txt     : ${ROOT_FLAG}
windmill sha : ${GOT_SHA}
EOF
chmod 600 "$CREDS"

echo ""
ok "Stage 1 complete."
warn "Credentials written to $CREDS — copy them off the VM now."
echo "  Next: sudo make seed"
