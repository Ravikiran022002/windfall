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

# Wait until the clock is NTP-synchronised before touching apt (I-09).
#
# A VM booted from a restored snapshot starts with a stale clock and
# systemd-timesyncd only steps it a few seconds later. apt that runs inside that
# window rejects every index with
#   "Release file ... is not valid yet (invalid for another 44min 38s)"
# and exits 100. P6 restores `base` and builds immediately, so this race is on the
# mandated final-build path, not a one-off.
wait_for_clock_sync() {
    local i
    command -v timedatectl >/dev/null || return 0
    timedatectl set-ntp true >/dev/null 2>&1 || true
    for i in $(seq 1 60); do
        if timedatectl show -p NTPSynchronized --value 2>/dev/null | grep -qx yes; then
            [[ $i -gt 1 ]] && ok "Clock synchronised after $((i*2))s"
            return 0
        fi
        [[ $i -eq 5 ]] && systemctl restart systemd-timesyncd >/dev/null 2>&1 || true
        sleep 2
    done
    # Don't fail the build: an air-gapped rebuild has no NTP but may still have a
    # correct RTC. apt will complain for real if the skew actually matters.
    warn "Clock still not NTP-synchronised after 120 s (now: $(date -u)). If apt reports 'Release file is not valid yet', fix the clock and re-run."
}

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

# True if `ss -ltnH` output on stdin shows an EXTERNALLY REACHABLE listener on $1.
#
# Reads stdin rather than running ss itself so it can be tested against captured
# output (tests/run-local-tests.sh). The check this replaces was
#     ss -ltnH | grep -q ':22$'
# which can never match: each line continues with the peer column ("0.0.0.0:*"),
# so no line ends in ":22". It failed harden's first real execution while sshd was
# in fact listening correctly on 0.0.0.0:22 (I-26).
#
# Requiring a WILDCARD bind, not merely "something on :22", is deliberate: a
# loopback-only sshd would pass a naive port test and still make the shipped box
# unreachable. The box gets its address by DHCP on HTB's network, so a wildcard
# bind is the only correct configuration here.
wildcard_listener_on() {
    local port="$1"
    awk '{print $4}' | grep -qE "^(0\.0\.0\.0|\[::\]|\*):${port}\$"
}

# History files symlinked to /dev/null and root-owned by 03-harden.sh and 04-finalize.sh.
# shellcheck disable=SC2034
HISTORY_FILES=(
    .bash_history .zsh_history .python_history .psql_history .mysql_history
    .lesshst .viminfo .sqlite_history .wget-hsts
)

# True if $1 is safe for 04-finalize.sh to rm -rf: refuses /, /root, /home, and any
# direct child of /home (e.g. /home/builder), while allowing subdirectories such as
# /home/builder/windfall.
safe_repo_dir() {
    local d="${1%/}"
    [[ -n "$d" ]] || return 1
    case "$d" in
        /|/root|/home) return 1 ;;
    esac
    if [[ "$d" == /home/* && "$d" != /home/*/* ]]; then
        return 1
    fi
    return 0
}

# True if none of the given files carries build or design commentary a player could
# read through the foothold (all of these are world-readable on the box).
#
# The box's own FQDN is removed before matching. It legitimately appears in the
# RENDERED proxy config ("-m str sluice.htb", "redirect location http://sluice.htb"),
# and the first version of this check -- a bare case-insensitive "HTB" -- matched it,
# so verify failed on every correctly built box while the local test, which only
# looked at the unrendered template (__BOX_FQDN__), passed.
#
# Every file must exist: a missing file would otherwise read as "clean".
no_build_spoilers() {
    local f fq="${BOX_FQDN:?}"
    [[ $# -gt 0 ]] || return 1
    for f in "$@"; do [[ -r "$f" ]] || return 1; done
    ! sed "s/${fq//./\\.}//Ig" "$@" \
        | grep -qiE 'hackthebox|\bHTB\b|\bCVE\b|intended|01-provision|config\.env|\bI-[0-9]{2}\b'
}
