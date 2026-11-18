#!/usr/bin/env bash
# Windfall — Stage 0: install and pin the intended kernel
#
# Run TWICE, with a reboot in between:
#   pass 1 (any kernel)      installs $TARGET_KERNEL, holds it, makes GRUB boot it
#   reboot
#   pass 2 (on $TARGET_KERNEL) purges every other kernel and the kernel metapackages,
#                              so nothing on the image can ever boot or pull a newer one
#
# Why this stage exists: a current 24.04 ISO installs a kernel that already contains
# the CVE-2026-31431 fix, and the original build only *warned* about that. A box
# whose intended root step silently does not work must never reach export.

set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib/common.sh
. "$SCRIPT_DIR/lib/common.sh"

. /etc/os-release
[[ "$ID" == "ubuntu" && "$VERSION_ID" == "24.04" ]] \
    || fail "This stage targets Ubuntu 24.04 (noble). Found: $PRETTY_NAME"

TARGET_ABI="$(cut -d- -f2 <<< "$TARGET_KERNEL")"
[[ "$TARGET_ABI" -lt "$COPYFAIL_FIXED_ABI" ]] \
    || fail "TARGET_KERNEL $TARGET_KERNEL is not below the fixed ABI $COPYFAIL_FIXED_ABI"

# Stop the box patching itself mid-build. unattended-upgrades would otherwise install
# the fixed kernel and the kmod mitigation behind our back.
info "Disabling automatic updates for the rest of the build..."
systemctl disable --now unattended-upgrades.service apt-daily.timer apt-daily-upgrade.timer &>/dev/null || true
cat > /etc/apt/apt.conf.d/20auto-upgrades << 'EOF'
APT::Periodic::Update-Package-Lists "0";
APT::Periodic::Unattended-Upgrade "0";
EOF
ok "Automatic updates disabled"

if [[ "$(uname -r)" != "$TARGET_KERNEL" ]]; then
    # ── Pass 1 ────────────────────────────────────────────────────────────────
    info "Pass 1: installing linux-image-$TARGET_KERNEL..."
    wait_for_clock_sync
    apt-get update -qq
    apt-get install -y -qq "linux-image-$TARGET_KERNEL" "linux-modules-$TARGET_KERNEL" \
        || fail "Could not install $TARGET_KERNEL. Check 'apt-cache policy linux-image-$TARGET_KERNEL'."
    apt-mark hold "linux-image-$TARGET_KERNEL" "linux-modules-$TARGET_KERNEL" >/dev/null

    # Boot the target kernel by its menu title (stable across update-grub runs).
    ENTRY="Advanced options for Ubuntu>Ubuntu, with Linux $TARGET_KERNEL"
    sed -i '/^GRUB_DEFAULT=/d' /etc/default/grub
    echo "GRUB_DEFAULT=\"$ENTRY\"" >> /etc/default/grub
    update-grub 2>&1 | tail -3
    grep -q "with Linux $TARGET_KERNEL'" /boot/grub/grub.cfg \
        || fail "GRUB has no entry for $TARGET_KERNEL"
    ok "GRUB will boot $TARGET_KERNEL"
    warn "Reboot now, then run this stage again: sudo make kernel"
    exit 0
fi

# ── Pass 2: running the target kernel ─────────────────────────────────────────
info "Pass 2: running $TARGET_KERNEL — removing every other kernel..."
mapfile -t OTHERS < <(dpkg-query -W -f='${Package} ${Status}\n' 'linux-image-*' 'linux-modules-*' \
                       'linux-headers-*' 'linux-generic*' 'linux-virtual*' 'linux-hwe*' 2>/dev/null \
                     | awk '/ installed$/ {print $1}' | grep -v -- "$TARGET_KERNEL" || true)
if ((${#OTHERS[@]})); then
    apt-mark unhold "${OTHERS[@]}" >/dev/null 2>&1 || true
    apt-get purge -y -qq "${OTHERS[@]}"
fi
apt-mark hold "linux-image-$TARGET_KERNEL" "linux-modules-$TARGET_KERNEL" >/dev/null

INSTALLED="$(ls /boot/vmlinuz-* 2>/dev/null | wc -l)"
[[ "$INSTALLED" -eq 1 && -e "/boot/vmlinuz-$TARGET_KERNEL" ]] \
    || fail "Expected exactly one kernel in /boot, found: $(ls /boot/vmlinuz-* | tr '\n' ' ')"

sed -i '/^GRUB_DEFAULT=/d' /etc/default/grub
echo 'GRUB_DEFAULT=0' >> /etc/default/grub
update-grub 2>&1 | tail -2
ok "Only $TARGET_KERNEL is installed; it is held and is GRUB's default"
echo "  Next: sudo make provision"
