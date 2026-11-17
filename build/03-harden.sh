#!/usr/bin/env bash
# Windfall — Stage 3: harden, close unintended paths, and clean the image
#
# Run LAST, immediately before exporting the VM. This is destructive: it removes the
# build tooling and the credential caches from the image.

set -euo pipefail

RED='\033[0;31m'; GREEN='\033[0;32m'; YELLOW='\033[1;33m'; CYAN='\033[0;36m'; NC='\033[0m'
info() { echo -e "${CYAN}[*]${NC} $1"; }
ok()   { echo -e "${GREEN}[+]${NC} $1"; }
warn() { echo -e "${YELLOW}[!]${NC} $1"; }
fail() { echo -e "${RED}[-]${NC} $1"; exit 1; }

[[ $EUID -eq 0 ]] || fail "Run as root"

DEV_USER="developer"
KERNEL="$(uname -r)"

# ─── 1. Keep the kernel in the Copy Fail window ───────────────────────────────
# CVE-2026-31431 is fixed on Noble at 6.8.0-117.117. Unattended upgrades would
# silently remove the intended root step, so both the kernel and the auto-updater
# are held. HTB permits an outdated component when an exploit requires it; this is
# declared explicitly in the submission notes.
info "Pinning the kernel at $KERNEL..."
apt-mark hold "linux-image-$KERNEL" "linux-modules-$KERNEL" "linux-modules-extra-$KERNEL" \
              linux-image-generic linux-headers-generic linux-generic &>/dev/null || true
systemctl disable --now unattended-upgrades.service &>/dev/null || true
systemctl disable --now apt-daily.timer apt-daily-upgrade.timer &>/dev/null || true
ok "Kernel held; unattended upgrades disabled"

# The Ubuntu mitigation for Copy Fail is a modprobe blacklist. Ensure it is absent
# and that the module is loadable by an unprivileged user through AF_ALG.
rm -f /etc/modprobe.d/manual-disable-algif_aead.conf \
      /etc/modprobe.d/disable-algif_aead.conf \
      /etc/modprobe.d/blacklist-algif-aead.conf
modprobe algif_aead 2>/dev/null || true
ok "algif_aead available"

# ─── 2. Remove unintended privilege paths ─────────────────────────────────────
info "Closing unintended paths..."

# No sudoers entry of any kind for the developer. The previous build shipped a
# self-contradicting rule; the correct answer for this box is simply no rule.
rm -f /etc/sudoers.d/windfall
for G in sudo admin adm lxd docker plugdev staff disk shadow; do
    gpasswd -d "$DEV_USER" "$G" &>/dev/null || true
done
[[ -z "$(id -nG "$DEV_USER" | tr ' ' '\n' | grep -Ex 'sudo|admin|lxd|docker|disk|shadow')" ]] \
    || fail "$DEV_USER still holds a privileged group"

# Nothing on this box needs a capability or a non-distro SUID binary.
info "  SUID binaries not shipped with Ubuntu 24.04 base:"
comm -13 \
  <(printf '%s\n' /usr/bin/su /usr/bin/mount /usr/bin/umount /usr/bin/sudo /usr/bin/passwd \
      /usr/bin/chsh /usr/bin/chfn /usr/bin/newgrp /usr/bin/gpasswd /usr/bin/fusermount3 \
      /usr/bin/pkexec /usr/lib/dbus-1.0/dbus-daemon-launch-helper \
      /usr/lib/openssh/ssh-keysign /usr/libexec/polkit-agent-helper-1 | sort) \
  <(find / -xdev -perm -4000 -type f 2>/dev/null | sort) | sed 's/^/    /'

info "  File capabilities present:"
getcap -r / 2>/dev/null | sed 's/^/    /'

# Windmill executes user-supplied job code by design. Confirm it can never do so as
# anyone but the unprivileged service account.
[[ "$(systemctl show windmill.service -p User --value)" == "windmill" ]] \
    || fail "windmill.service is not running as the windmill user"
grep -q '^NoNewPrivileges=true' /etc/systemd/system/windmill.service \
    || fail "windmill.service is missing NoNewPrivileges"
ok "Unintended paths closed"

# ─── 3. SSH ───────────────────────────────────────────────────────────────────
info "Configuring SSH..."
cat > /etc/ssh/sshd_config.d/99-windfall.conf << 'EOF'
PasswordAuthentication no
PermitRootLogin no
PubkeyAuthentication yes
KbdInteractiveAuthentication no
EOF
# Ubuntu 24.04 ships rsa-sha2 signatures enabled by default, so the 3072-bit RSA key
# authenticates without the player needing legacy algorithm flags.
sshd -t || fail "sshd config invalid"
systemctl restart ssh
ok "SSH is key-only, no root login"

# ─── 4. Network ───────────────────────────────────────────────────────────────
# HTB asks for /etc/network/interfaces with netplan removed. Only 22 and 80 are
# reachable; Windmill (8000) and PostgreSQL (5432) are bound to loopback by
# configuration rather than by firewall rules, so there are NO custom firewall
# rules to declare and no firewall state that can drift.
info "Switching to /etc/network/interfaces..."
IFACE="$(ip -o -4 route show default | awk '{print $5; exit}')"
[[ -n "$IFACE" ]] || fail "Could not determine the default interface"
apt-get install -y -qq ifupdown
cat > /etc/network/interfaces << EOF
auto lo
iface lo inet loopback

auto $IFACE
iface $IFACE inet dhcp
EOF
apt-get purge -y -qq netplan.io &>/dev/null || true
rm -rf /etc/netplan
systemctl disable --now systemd-networkd.service systemd-networkd.socket &>/dev/null || true
systemctl enable networking.service &>/dev/null || true
ok "Networking on ifupdown via $IFACE; netplan removed"

info "Verifying nothing but 22/80 is externally bound..."
ss -tlnH | awk '{print $4}' | grep -Ev '^(127\.0\.0\.1|\[::1\]|127\.0\.0\.53)' | sed 's/^/    /'
warn "  The list above must contain only :22 and :80"

# ─── 5. Shell history ─────────────────────────────────────────────────────────
# HTB requires history files redirected to /dev/null and owned by root.
info "Neutralising shell history..."
for H in /root /home/*; do
    [[ -d "$H" ]] || continue
    for F in .bash_history .zsh_history .python_history .psql_history .mysql_history .lesshst; do
        rm -f "$H/$F"
        ln -sf /dev/null "$H/$F"
        chown -h root:root "$H/$F"
    done
done
# Also stop the shell from trying to write one in the first place.
printf 'unset HISTFILE\nexport HISTFILESIZE=0\nexport HISTSIZE=0\n' > /etc/profile.d/00-nohistory.sh
chmod 644 /etc/profile.d/00-nohistory.sh
ok "History files symlinked to /dev/null and root-owned"

# ─── 6. Remove build artefacts and secrets from the image ─────────────────────
info "Removing build artefacts..."
rm -f /root/.windfall-credentials /root/.windfall-wm-admin /root/.windfall-flags
rm -rf /root/windfall /root/build /home/*/windfall
rm -f /home/"$DEV_USER"/notes.txt          # no planted TODO/hint files
rm -rf /root/.ssh/known_hosts /home/*/.ssh/known_hosts
find / -xdev -name '*.orig' -o -name '*.rej' -o -name '*.bak.windfall' 2>/dev/null | sed 's/^/    stale: /'
ok "Build artefacts removed"

info "Cleaning logs and caches..."
apt-get autoremove -y -qq; apt-get clean
journalctl --rotate &>/dev/null || true
journalctl --vacuum-time=1s &>/dev/null || true
find /var/log -type f -name '*.gz' -delete
find /var/log -type f -name '*.[0-9]' -delete
: > /var/log/wtmp; : > /var/log/btmp; : > /var/log/lastlog
: > /var/log/auth.log 2>/dev/null || true
: > /var/log/nginx/access.log; : > /var/log/nginx/error.log
rm -rf /var/lib/apt/lists/*
ok "Logs and caches cleaned"

# ─── 7. Final state ───────────────────────────────────────────────────────────
info "Restarting services for a clean boot state..."
systemctl restart postgresql windmill nginx
sleep 5

echo ""
ok "Stage 3 complete."
warn "Run build/verify.sh now, then power off and export the VM."
warn "Do NOT log in again after export — that would repopulate history and logs."
