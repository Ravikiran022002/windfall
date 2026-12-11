#!/usr/bin/env bash
# Windfall — Stage 4: final clean and power off (the LAST thing you run)
#
# Removes credential caches, the build repository itself, logs, and history left by
# your own testing, then powers off so nobody logs in again before export.
#
#   sudo make finalize            # clean + poweroff
#   NO_POWEROFF=1 sudo make finalize

set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib/common.sh
. "$SCRIPT_DIR/lib/common.sh"
REPO_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"

[[ -f /root/.windfall-credentials ]] && \
    warn "/root/.windfall-credentials still exists. It is deleted now — make sure you copied it off."
read -r -p "Type FINALIZE to wipe build artefacts and power off: " a
[[ "$a" == "FINALIZE" ]] || fail "Aborted"

info "Removing credential caches and build artefacts..."
rm -f /root/.windfall-credentials /root/.windfall-wm-admin /root/.windfall-flags
rm -rf /root/.ssh/known_hosts /home/*/.ssh/known_hosts /root/.cache /home/*/.cache
rm -f /home/*/.sudo_as_admin_successful
find /tmp /var/tmp -mindepth 1 -maxdepth 1 ! -name 'systemd-private-*' -exec rm -rf {} + 2>/dev/null || true

info "Cleaning logs and caches..."
apt-get clean
rm -rf /var/lib/apt/lists/*
journalctl --rotate &>/dev/null || true
journalctl --vacuum-time=1s &>/dev/null || true
find /var/log -type f \( -name '*.gz' -o -name '*.[0-9]' -o -name '*.old' \) -delete
find /var/log -type f -not -path '/var/log/journal/*' -exec truncate -s 0 {} +

# History symlinks may have been replaced by an interactive shell during testing.
for H in /root /home/*; do
    [[ -d "$H" ]] || continue
    for F in "${HISTORY_FILES[@]}"; do
        if [[ ! -L "$H/$F" ]]; then rm -f "$H/$F"; ln -sf /dev/null "$H/$F"; fi
        chown -h root:root "$H/$F"
    done
done

# The Ubuntu installer (or a cloud image) always creates an admin account with sudo.
# It must not ship: it is a second login with full sudo. -f removes it even while you
# are logged in through it; the session ends at poweroff anyway.
info "Removing build/installer accounts..."
trap '' HUP
for U in $(awk -F: -v d="$DEV_USER" '$3>=1000 && $3<65534 && $1!=d {print $1}' /etc/passwd); do
    userdel -f -r "$U" 2>/dev/null || userdel -f "$U"
    if [[ -n "$U" && "$U" != "$DEV_USER" && "$U" != "$WM_USER" && -d "/home/$U" ]]; then
        rm -rf "/home/${U:?}"
    fi
    # Any sudoers drop-in that names this account, whatever its file name — the build
    # operator's NOPASSWD rule lives in e.g. /etc/sudoers.d/90-builder, not .../builder.
    for F in /etc/sudoers.d/*; do
        [[ -f "$F" && "$(basename "$F")" != README ]] || continue
        grep -qw -- "$U" "$F" && { rm -f "$F"; warn "  removed sudoers drop-in $F"; }
    done
    rm -f "/var/lib/sudo/lectured/$U"
    warn "  removed account $U"
done
visudo -c >/dev/null || fail "sudoers no longer parses after account removal"
EXTRA="$(awk -F: -v d="$DEV_USER" '$3>=1000 && $3<65534 && $1!=d {print $1}' /etc/passwd)"
[[ -z "$EXTRA" ]] || fail "Accounts still present: $EXTRA"
[[ -z "$(getent group sudo | cut -d: -f4)" ]] || fail "sudo group not empty: $(getent group sudo)"
grep -rqsE '^[^#].*ALL' /etc/sudoers.d/ && fail "Unexpected rule in /etc/sudoers.d: $(grep -rlE '^[^#].*ALL' /etc/sudoers.d/)"
ok "Only root and $DEV_USER remain as login accounts; sudo group empty"

info "Removing the build repository ($REPO_DIR)..."
safe_repo_dir "$REPO_DIR" || fail "Refusing to delete $REPO_DIR"
cd /
rm -rf "$REPO_DIR"
sync

ok "Image is clean."
if [[ "${NO_POWEROFF:-0}" == "1" ]]; then
    warn "NO_POWEROFF=1 — power off yourself without logging in again."
else
    info "Powering off in 5 seconds. Export the VM; do not boot it again before export."
    sleep 5
    systemctl poweroff
fi
