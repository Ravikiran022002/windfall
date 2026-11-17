# Windfall — shared helpers. Source from build scripts: . "$SCRIPT_DIR/lib/common.sh"
# shellcheck shell=bash

RED='\033[0;31m'; GREEN='\033[0;32m'; YELLOW='\033[1;33m'; CYAN='\033[0;36m'; NC='\033[0m'
info() { echo -e "${CYAN}[*]${NC} $1"; }
ok()   { echo -e "${GREEN}[+]${NC} $1"; }
warn() { echo -e "${YELLOW}[!]${NC} $1"; }
fail() { echo -e "${RED}[-]${NC} $1" >&2; exit 1; }

[[ $EUID -eq 0 ]] || fail "Run as root"

BUILD_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=../config.env
. "$BUILD_DIR/config.env"

export DEBIAN_FRONTEND=noninteractive
export NEEDRESTART_MODE=a           # never block on needrestart's interactive prompt

# Kernel / kmod packages that must never be upgraded on this box.
kernel_hold_list() {
    dpkg-query -W -f='${Package}\n' 2>/dev/null \
      | grep -E '^linux-(image|modules|modules-extra|headers|generic|virtual|tools|hwe|signed|unsigned|cloud-tools|firmware-)' \
      || true
    echo kmod; echo libkmod2
}

# Effective modprobe config mentions of algif_aead (covers every modprobe.d directory).
algif_aead_blocked() {
    modprobe -c 2>/dev/null | grep -Eq '^(install algif_aead|blacklist algif_aead)'
}
