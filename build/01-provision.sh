#!/usr/bin/env bash
# Windfall — Stage 1: provision services, users and flags
#
# Target OS : Ubuntu 24.04.x LTS (Server, minimal). REQUIRED by HTB submission rules.
# Kernel    : must remain 6.8.0-<117 for CVE-2026-31431. See 03-harden.sh for the hold.
# Run as    : root, on the build VM only. Not shipped inside the final image.
#
# This script is idempotent enough to re-run, but the flags are generated ONCE and
# persisted to /root/.windfall-flags so a re-run never silently rotates them.

set -euo pipefail

RED='\033[0;31m'; GREEN='\033[0;32m'; YELLOW='\033[1;33m'; CYAN='\033[0;36m'; NC='\033[0m'
info() { echo -e "${CYAN}[*]${NC} $1"; }
ok()   { echo -e "${GREEN}[+]${NC} $1"; }
warn() { echo -e "${YELLOW}[!]${NC} $1"; }
fail() { echo -e "${RED}[-]${NC} $1"; exit 1; }

[[ $EUID -eq 0 ]] || fail "Run as root"

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

WM_VERSION="1.603.0"                 # vulnerable to CVE-2026-29059 (fixed in 1.603.3)
WM_HOME="/home/windmill"             # username must match home dir exactly (HTB rule)
WM_PORT="8000"                       # loopback only; nginx is the sole public listener
DEV_USER="developer"
BOX_NAME="windfall"
BOX_FQDN="windfall.htb"
DB_NAME="windmill"
DB_USER="windmill"

# ─── 1. Pre-flight ────────────────────────────────────────────────────────────
info "Verifying host is a supported HTB base image..."
. /etc/os-release
[[ "$ID" == "ubuntu" && "$VERSION_ID" =~ ^(24\.04|26\.04)$ ]] \
    || fail "HTB requires Ubuntu 24/26 or Debian 13. Found: $PRETTY_NAME"
ok "Base OS: $PRETTY_NAME"

KERNEL="$(uname -r)"
KVER="$(echo "$KERNEL" | cut -d- -f1)"
KABI="$(echo "$KERNEL" | cut -d- -f2)"
if [[ "$KVER" == "6.8.0" && "$KABI" -lt 117 ]]; then
    ok "Kernel $KERNEL is vulnerable to CVE-2026-31431 (Copy Fail)"
else
    warn "Kernel $KERNEL is OUTSIDE the Copy Fail window (need 6.8.0-<117 on Noble)."
    warn "The foothold still works; the intended root step will not. Fix before submitting."
fi

modinfo algif_aead &>/dev/null || fail "algif_aead missing — install linux-modules-extra-$KERNEL"
ok "algif_aead module present"

# ─── 2. Identity ──────────────────────────────────────────────────────────────
# HTB requires the hostname to match the box name exactly, and the web app to be
# served from a .htb domain.
info "Setting hostname and locale..."
hostnamectl set-hostname "$BOX_NAME"
sed -i "/127.0.1.1/d" /etc/hosts
printf '127.0.1.1\t%s %s\n' "$BOX_FQDN" "$BOX_NAME" >> /etc/hosts

# HTB requires en_US locale.
locale-gen en_US.UTF-8 >/dev/null
update-locale LANG=en_US.UTF-8 LC_ALL=en_US.UTF-8
timedatectl set-timezone UTC
ok "Hostname=$BOX_NAME FQDN=$BOX_FQDN locale=en_US.UTF-8 tz=UTC"

# ─── 3. Packages ──────────────────────────────────────────────────────────────
info "Installing packages..."
export DEBIAN_FRONTEND=noninteractive
apt-get update -qq
apt-get install -y -qq nginx postgresql postgresql-contrib curl ca-certificates openssh-server
ok "Packages installed"

# ─── 4. Users ─────────────────────────────────────────────────────────────────
# 'windmill' is the service account the vulnerable app runs as. It is deliberately
# unprivileged and has no shell: compromising the app must not hand out a shell
# directly, only arbitrary file READ via the CVE.
info "Creating users..."
if ! id windmill &>/dev/null; then
    useradd --system --create-home --home-dir "$WM_HOME" \
            --shell /usr/sbin/nologin --comment "Windmill service account" windmill
fi
chmod 750 "$WM_HOME"

if ! id "$DEV_USER" &>/dev/null; then
    useradd --create-home --shell /bin/bash --comment "Developer" "$DEV_USER"
fi
# Strong random password: the account is key-only, and the password must never be
# guessable or crackable. It is recorded for HTB staff, not discoverable in-game.
DEV_PASS="$(tr -dc 'A-Za-z0-9' </dev/urandom | head -c 24)"
ROOT_PASS="$(tr -dc 'A-Za-z0-9' </dev/urandom | head -c 24)"
echo "${DEV_USER}:${DEV_PASS}" | chpasswd
echo "root:${ROOT_PASS}" | chpasswd

# Explicitly ensure the developer holds NO privileged group membership. This is the
# single most common source of an unintended root path.
for G in sudo admin adm lxd docker plugdev staff; do
    gpasswd -d "$DEV_USER" "$G" &>/dev/null || true
done
ok "Users created (developer, windmill)"

# Shared workspace the seeded backup job archives. It exists so the scheduled job
# actually succeeds — a nightly job that errors forever is an unrealistic artifact.
# Contents are benign: no credentials, no hints, nothing on the attack path.
install -d -o "$DEV_USER" -g "$DEV_USER" -m 755 /srv/workspace
cat > /srv/workspace/README.md << 'EOF'
# Shared automation workspace

Scratch space for the ops automation jobs. Archived nightly by
`f/ops/workspace_backup`. Do not store anything here that is not reproducible.
EOF
chown "$DEV_USER:$DEV_USER" /srv/workspace/README.md

# ─── 5. SSH key for developer ─────────────────────────────────────────────────
# INTENTIONAL MISCONFIGURATION (the only one on the box):
# id_rsa is mode 644 and the home is 755, so the unprivileged 'windmill' service
# account can read it. This is what turns the arbitrary-read CVE into a foothold.
# Rationale is documented in design/BLUEPRINT.md; NO in-game hint file is planted,
# because reading ~/.ssh/id_rsa after an arbitrary-read primitive is standard practice
# and needs no hand-holding.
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
# HTB requires MD5-format flags: exactly 32 lowercase hex characters, no wrapper.
# Generated once and cached so reprovisioning never rotates them.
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

# Exact ownership/permissions mandated by HTB.
echo "$USER_FLAG" > "$DEV_HOME/user.txt"
chown "root:$DEV_USER" "$DEV_HOME/user.txt"
chmod 644 "$DEV_HOME/user.txt"

echo "$ROOT_FLAG" > /root/root.txt
chown root:root /root/root.txt
chmod 640 /root/root.txt
ok "Flags placed (MD5 format, HTB ownership/permissions)"

# ─── 7. PostgreSQL ────────────────────────────────────────────────────────────
# Loopback only. Not part of the attack path; it exists because Windmill requires it.
info "Configuring PostgreSQL..."
DB_PASS="$(tr -dc 'A-Za-z0-9' </dev/urandom | head -c 32)"
systemctl enable --now postgresql
sudo -u postgres psql -tAc "SELECT 1 FROM pg_roles WHERE rolname='$DB_USER'" | grep -q 1 \
    || sudo -u postgres psql -qc "CREATE ROLE $DB_USER LOGIN PASSWORD '$DB_PASS';"
sudo -u postgres psql -qc "ALTER ROLE $DB_USER PASSWORD '$DB_PASS';"
sudo -u postgres psql -tAc "SELECT 1 FROM pg_database WHERE datname='$DB_NAME'" | grep -q 1 \
    || sudo -u postgres createdb -O "$DB_USER" "$DB_NAME"

PGCONF="$(sudo -u postgres psql -tAc 'SHOW config_file')"
sed -i "s/^#\?listen_addresses.*/listen_addresses = 'localhost'/" "$PGCONF"
systemctl restart postgresql
ok "PostgreSQL ready (listening on localhost only)"

# ─── 8. Windmill (native, no Docker) ──────────────────────────────────────────
# Installed as a plain binary under systemd rather than in a container. A container
# would require bind-mounting /etc/passwd and /home into it for the CVE to reach
# anything interesting, which is a contrived artifact a reviewer would flag.
info "Installing Windmill v${WM_VERSION}..."
WM_BIN=/usr/local/bin/windmill
if [[ ! -x "$WM_BIN" ]]; then
    curl -fsSL -o "$WM_BIN" \
        "https://github.com/windmill-labs/windmill/releases/download/v${WM_VERSION}/windmill-amd64" \
        || fail "Could not download Windmill v${WM_VERSION} binary — check the release asset name"
    chmod 755 "$WM_BIN"
fi
install -d -o windmill -g windmill -m 750 "$WM_HOME/logs" "$WM_HOME/cache"

# Runtime config. Note there is deliberately NO SUPERADMIN_SECRET here: a token in
# the environment would be recoverable via /proc/self/environ using the same CVE and
# would open a second, unintended route to the same foothold.
cat > /etc/windmill.env << EOF
DATABASE_URL=postgres://${DB_USER}:${DB_PASS}@127.0.0.1:5432/${DB_NAME}?sslmode=disable
MODE=standalone
NUM_WORKERS=1
PORT=${WM_PORT}
BASE_URL=http://${BOX_FQDN}
BASE_INTERNAL_URL=http://127.0.0.1:${WM_PORT}
RUST_LOG=info
DISABLE_NSJAIL=true
EOF
chown root:windmill /etc/windmill.env
chmod 640 /etc/windmill.env

install -m 644 "$SCRIPT_DIR/systemd/windmill.service" /etc/systemd/system/windmill.service
systemctl daemon-reload
systemctl enable --now windmill.service
ok "Windmill v${WM_VERSION} running as 'windmill' on 127.0.0.1:${WM_PORT}"

# ─── 9. Nginx ─────────────────────────────────────────────────────────────────
info "Configuring nginx..."
install -m 644 "$SCRIPT_DIR/nginx/windfall.conf" /etc/nginx/sites-available/windfall.conf
ln -sf /etc/nginx/sites-available/windfall.conf /etc/nginx/sites-enabled/windfall.conf
rm -f /etc/nginx/sites-enabled/default
nginx -t || fail "nginx config invalid"
systemctl enable --now nginx
systemctl reload nginx
ok "nginx serving $BOX_FQDN on :80"

# ─── 10. Record credentials for the HTB submission form ───────────────────────
CREDS=/root/.windfall-credentials
cat > "$CREDS" << EOF
# Windfall — credentials for the HTB submission form and writeup "Info for HTB"
# DELETE THIS FILE before exporting the final image (03-harden.sh does this).
root         : ${ROOT_PASS}
${DEV_USER}  : ${DEV_PASS}
postgres db  : ${DB_USER} / ${DB_PASS}  (localhost only, not in the attack path)
user.txt     : ${USER_FLAG}
root.txt     : ${ROOT_FLAG}
EOF
chmod 600 "$CREDS"

echo ""
ok "Stage 1 complete."
warn "Credentials written to $CREDS — copy them off the VM now."
echo "  Next: bash 02-seed-windmill.sh   then   bash 03-harden.sh"
