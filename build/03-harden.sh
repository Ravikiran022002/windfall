#!/usr/bin/env bash
# Windfall — Stage 3: harden and close unintended paths
#
# Run after you have solved the box by hand. Some changes (NIC naming, ifupdown)
# take effect on the next boot, so the order is:
#     make harden  ->  reboot  ->  make verify  ->  make finalize (cleans + powers off)
#
# This stage does NOT delete the build repository or the credential caches any more:
# the original did, which made the documented "make verify" step impossible.
# 04-finalize.sh does that as the very last action.

set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib/common.sh
. "$SCRIPT_DIR/lib/common.sh"

# ─── 1. Kernel / kmod hold and the intended root step ─────────────────────────
info "Re-asserting kernel and kmod holds..."
# shellcheck disable=SC2046
apt-mark hold $(kernel_hold_list) >/dev/null
systemctl disable --now unattended-upgrades.service apt-daily.timer apt-daily-upgrade.timer &>/dev/null || true
apt-get purge -y -qq unattended-upgrades &>/dev/null || true
rm -f /etc/modprobe.d/disable-algif_aead.conf /etc/modprobe.d/manual-disable-algif_aead.conf
algif_aead_blocked && fail "algif_aead is blocked by: $(modprobe -c | grep algif_aead)"
ok "Kernel $(uname -r) and kmod held; algif_aead loadable"

info "Checking that nothing except the held packages is out of date..."
wait_for_clock_sync
apt-get update -qq
PENDING="$(apt-get -s dist-upgrade | awk '/^Inst /{print $2}')"
[[ -z "$PENDING" ]] || fail "Packages still upgradable (box must be fully updated): $PENDING"
ok "No pending upgrades outside the holds"

# ─── 2. Remove unintended privilege paths ─────────────────────────────────────
info "Closing unintended paths..."
rm -f /etc/sudoers.d/windfall
for G in sudo admin adm lxd docker plugdev staff disk shadow; do
    gpasswd -d "$DEV_USER" "$G" &>/dev/null || true
done
[[ -z "$(id -nG "$DEV_USER" | tr ' ' '\n' | grep -Ex 'sudo|admin|adm|lxd|docker|disk|shadow' || true)" ]] \
    || fail "$DEV_USER still holds a privileged group"

# snapd: setuid/capability helper, background network refreshes, ~100 MB of RAM,
# nothing on this box uses it.
if dpkg -s snapd &>/dev/null; then
    apt-get purge -y -qq snapd && rm -rf /snap /var/snap /var/lib/snapd /root/snap /home/*/snap
    ok "snapd removed"
fi

# lxd-installer ships /sbin/lxd and /sbin/lxc as wrappers that install the LXD
# snap on demand. snapd is gone by now so they could never work, but verify's
# "Docker / LXD not installed" check sees /usr/sbin/lxd and rightly fails (I-13).
if dpkg -s lxd-installer &>/dev/null; then
    apt-get purge -y -qq lxd-installer
    ok "lxd-installer removed (snap wrapper for /sbin/lxd, /sbin/lxc)"
fi

# PackageKit pulls in libgstreamer1.0-0, whose gst-ptp-helper carries
# cap_net_bind_service,cap_net_admin,cap_sys_nice=ep — file capabilities that
# verify flags and that nothing on a server needs (I-14). Removing PackageKit
# also takes software-properties-common, which is likewise unused here.
for P in packagekit packagekit-tools software-properties-common libgstreamer1.0-0; do
    if dpkg -s "$P" &>/dev/null; then apt-get purge -y -qq "$P" || fail "could not purge $P"; fi
done
ok "PackageKit and libgstreamer removed (dropped gst-ptp-helper's capabilities)"

UNEXPECTED="$(comm -13 <(grep -v '^#' "$SCRIPT_DIR/lib/suid-allowlist.txt" | sort) \
                       <(find / -xdev -perm -4000 -type f 2>/dev/null | sort))"
[[ -z "$UNEXPECTED" ]] || fail "SUID files not in the allowlist:\n$UNEXPECTED"
CAPS="$(getcap -r / 2>/dev/null | grep -Ev '^/usr/bin/(ping|mtr-packet) ' || true)"
[[ -z "$CAPS" ]] || warn "File capabilities present (review):\n$CAPS"

[[ "$(systemctl show windmill.service -p User --value)" == "$WM_USER" ]] \
    || fail "windmill.service is not running as $WM_USER"
grep -q '^NoNewPrivileges=true' /etc/systemd/system/windmill.service \
    || fail "windmill.service is missing NoNewPrivileges"
ok "Unintended paths closed"

# ─── 3. SSH ───────────────────────────────────────────────────────────────────
# sshd uses the FIRST value it reads for each keyword, and drop-ins are read in
# lexical order. The original 99- drop-in lost to 50-cloud-init.conf
# (PasswordAuthentication yes on cloud/installer images). 00- wins.
info "Configuring SSH..."
rm -f /etc/ssh/sshd_config.d/99-windfall.conf /etc/ssh/sshd_config.d/00-windfall.conf \
      /etc/ssh/sshd_config.d/50-cloud-init.conf
cat > /etc/ssh/sshd_config.d/00-hardening.conf << 'EOF'
PasswordAuthentication no
KbdInteractiveAuthentication no
PermitRootLogin no
PubkeyAuthentication yes
EOF
# The host keys were generated when the OS was installed, so their comment carries
# the install-time hostname (root@windfall on this build -- the public exploit's name).
# The .pub files are world-readable, so the player can read that through the
# foothold. Relabel them with the box's name. The keys and their fingerprints are
# unchanged (ssh-keygen -c only rewrites the comment), so nothing that already
# trusts this host key -- the build tooling's known_hosts included -- breaks.
for K in /etc/ssh/ssh_host_*_key; do
    [[ -f "$K" ]] || continue
    ssh-keygen -q -c -C "root@$BOX_NAME" -P "" -f "$K" >/dev/null \
        || fail "could not relabel the comment on $K"
done
ok "SSH host keys labelled root@$BOX_NAME"
sshd -t || fail "sshd config invalid"
EFFECTIVE="$(sshd -T 2>/dev/null)"
grep -qx 'passwordauthentication no' <<< "$EFFECTIVE" || fail "sshd still allows passwords"
grep -qx 'permitrootlogin no'        <<< "$EFFECTIVE" || fail "sshd still allows root login"
# Ubuntu 24.04 ships sshd socket-activated: ssh.socket is enabled and
# ssh.service is 'disabled', so sshd only starts when a connection arrives.
# For an HTB image that must be reachable the moment it boots, make it a plain
# always-running daemon instead (I-15). This also makes verify's
# "ssh active and enabled" check meaningful rather than a false alarm.
if [[ "$(systemctl is-enabled ssh.socket 2>/dev/null)" == "enabled" ]]; then
    systemctl disable --now ssh.socket
    ok "ssh.socket disabled (was socket-activating sshd on demand)"
fi
systemctl enable ssh
systemctl restart ssh
[[ "$(systemctl is-enabled ssh)" == "enabled" ]] || fail "ssh.service is not enabled: $(systemctl is-enabled ssh)"
ss -ltnH | wildcard_listener_on 22 \
    || fail "no externally reachable listener on 22 after restarting sshd: $(ss -ltnH | awk '{print $4}' | tr '\n' ' ')"
ok "SSH is key-only, no root login, enabled as a standalone daemon (checked with sshd -T)"

# ─── 4. cloud-init ────────────────────────────────────────────────────────────
# On first boot in HTB's hypervisor cloud-init sees a new instance-id and can
# regenerate host keys, rewrite networking and reset the hostname.
if dpkg -s cloud-init &>/dev/null; then
    touch /etc/cloud/cloud-init.disabled
    apt-get purge -y -qq cloud-init && rm -rf /etc/cloud /var/lib/cloud
    ok "cloud-init removed"
fi

# apport: crash reporting is useless on a challenge image and it is recurring
# privilege-escalation surface. Concretely (found by lse at T5.4, I-17):
#   * /var/crash ships 3777, so 'developer' can write into a directory that the
#     root cron job /etc/cron.daily/apport then walks,
#   * apport-core-dump-handler points kernel.core_pattern at a root-run helper.
# Neither is a demonstrated root path here — that cron job prunes at depth 1,
# never follows symlinks, and its rm -Rf branch needs -mtime +7, which a fresh
# HTB instance never reaches. It is removed because it is unnecessary surface
# that enumeration flags, not because an exploit was proven.
for P in apport apport-core-dump-handler apport-symptoms; do
    if dpkg -s "$P" &>/dev/null; then apt-get purge -y -qq "$P" || fail "could not purge $P"; fi
done
rm -rf /var/crash /etc/cron.daily/apport
ok "apport removed (/var/crash 3777 + its root cron job are gone)"

# motd-news phones ubuntu.com on a timer. Pointless on an isolated HTB network
# and it adds outbound traffic plus noise in the player's enumeration.
systemctl disable --now motd-news.timer &>/dev/null || true
systemctl mask motd-news.service &>/dev/null || true
rm -f /etc/update-motd.d/50-motd-news
ok "motd-news disabled (no outbound calls from the image)"

# ─── 5. Network: ifupdown on eth0 ─────────────────────────────────────────────
# The NIC name on the build hypervisor (ens33, enp0s3, ...) will not match HTB's.
# Classic naming makes the first NIC eth0 everywhere, so the interfaces file below
# can never point at a non-existent device after import.
info "Switching to /etc/network/interfaces on eth0..."
if ! grep -q 'net.ifnames=0' /etc/default/grub; then
    sed -i 's/^GRUB_CMDLINE_LINUX="\(.*\)"/GRUB_CMDLINE_LINUX="\1 net.ifnames=0 biosdevname=0"/' /etc/default/grub
    sed -i 's/GRUB_CMDLINE_LINUX=" /GRUB_CMDLINE_LINUX="/' /etc/default/grub
    update-grub 2>&1 | tail -1
fi
cat > /etc/network/interfaces << 'EOF'
auto lo
iface lo inet loopback

allow-hotplug eth0
iface eth0 inet dhcp
EOF
# Purging netplan.io can take metapackages (ubuntu-minimal/ubuntu-server) with it;
# mark everything manual first so 'autoremove' cannot cascade into real packages.
# shellcheck disable=SC2046
apt-mark manual $(apt-mark showauto) >/dev/null 2>&1 || true
# I-21 pattern: guard on "installed", then let a real purge failure abort. The old
# `|| true` here hid it; verify's "netplan removed" check would still have caught the
# result, but at the end of a 40-minute run instead of at the line that failed.
if dpkg -s netplan.io &>/dev/null; then
    apt-get purge -y -qq netplan.io &>/dev/null || fail "could not purge netplan.io"
fi
rm -rf /etc/netplan
systemctl disable systemd-networkd.service systemd-networkd.socket systemd-networkd-wait-online.service &>/dev/null || true
systemctl enable networking.service &>/dev/null
ok "ifupdown on eth0 configured (effective after reboot); netplan removed"

# ─── 6. Shell history ─────────────────────────────────────────────────────────
info "Neutralising shell history..."
for H in /root /home/*; do
    [[ -d "$H" ]] || continue
    for F in "${HISTORY_FILES[@]}"; do
        rm -f "$H/$F"
        ln -sf /dev/null "$H/$F"
        chown -h root:root "$H/$F"
    done
done
printf 'unset HISTFILE\nexport HISTFILESIZE=0\nexport HISTSIZE=0\n' > /etc/profile.d/00-nohistory.sh
chmod 644 /etc/profile.d/00-nohistory.sh
ok "History files symlinked to /dev/null and root-owned"

rm -f "/home/$DEV_USER/notes.txt"   # no planted TODO/hint files

systemctl restart postgresql windmill haproxy
# I-08 class: don't announce success while a service is dead. The post-reboot verify
# would catch it, but then the failure is 40 minutes from its cause. Windmill takes a
# few seconds to come up, so poll rather than test once.
for S in postgresql windmill haproxy; do
    for _ in $(seq 1 15); do
        systemctl is-active --quiet "$S" && break
        sleep 2
    done
    systemctl is-active --quiet "$S" || fail "$S is not running after harden restarted it"
done
ok "postgresql, windmill and haproxy all came back after the restart"
echo ""
ok "Stage 3 complete."
warn "Reboot now (network naming changes), then: sudo make verify"
