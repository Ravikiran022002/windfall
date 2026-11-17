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
find /var/log -type f -exec truncate -s 0 {} +

# History symlinks may have been replaced by an interactive shell during testing.
for H in /root /home/*; do
    [[ -d "$H" ]] || continue
    for F in .bash_history .zsh_history .python_history .psql_history .lesshst .viminfo; do
        if [[ ! -L "$H/$F" ]]; then rm -f "$H/$F"; ln -sf /dev/null "$H/$F"; fi
        chown -h root:root "$H/$F"
    done
done

info "Removing the build repository ($REPO_DIR)..."
case "$REPO_DIR" in
    /|/root|/home|/home/*/) fail "Refusing to delete $REPO_DIR" ;;
esac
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
