#!/usr/bin/env bash

set -Eeuo pipefail

# ==========================================
# Linux Infrastructure Automation
# System Inventory Script
# ==========================================

readonly SCRIPT_NAME="${0##*/}"

# ------------------------------------------
# Usage
# ------------------------------------------

usage() {
    cat <<EOF
Usage: ${SCRIPT_NAME}

Collect basic Linux system information.

Options:
    -h, --help      Show this help message
EOF
}

# ------------------------------------------
# Error handling
# ------------------------------------------

die() {
    echo "ERROR: $*" >&2
    exit 1
}

# ------------------------------------------
# Dependency validation
# ------------------------------------------

require_commands() {
    local command_name

    for command_name in "$@"; do
        command -v "$command_name" >/dev/null 2>&1 \
            || die "Required command not found: ${command_name}"
    done
}

# ------------------------------------------
# Operating System Information
# ------------------------------------------

get_os_info() {

    [[ -r /etc/os-release ]] \
        || die "/etc/os-release is not readable"

    # shellcheck disable=SC1091
    source /etc/os-release

    printf '%s\n' "${PRETTY_NAME:-Unknown}"
}

# ------------------------------------------
# Memory Information
# ------------------------------------------

get_memory_info() {

    free -h | awk '
        /^Mem:/ {
            printf "%s total, %s used, %s available",
                   $2, $3, $7
        }
    '
}

# ------------------------------------------
# Disk Information
# ------------------------------------------

get_disk_info() {

    df -hP / | awk '
        NR == 2 {
            printf "%s total, %s used, %s available (%s)",
                   $2, $3, $4, $5
        }
    '
}

# ------------------------------------------
# Network Information
# ------------------------------------------

get_network_info() {

    ip -brief address show | awk '
        $1 != "lo" && $3 != "" {
            printf "  %-12s %s\n", $1, $3
        }
    '
}

# ------------------------------------------
# Default Route Information
# ------------------------------------------

get_default_route() {

    local route

    route="$(ip route show default | awk '
        NR == 1 {
            print "via " $3 " dev " $5
        }
    ')"

    printf '%s\n' "${route:-Not configured}"
}

# ------------------------------------------
# Main
# ------------------------------------------

main() {

    case "${1:-}" in
        "")
            ;;
        -h|--help)
            usage
            exit 0
            ;;
        *)
            die "Unknown argument: $1"
            ;;
    esac

    require_commands hostname uname uptime nproc free df ip awk

    echo "=========================================="
    echo "         LINUX SYSTEM INVENTORY"
    echo "=========================================="

    echo

    printf "%-22s %s\n" "Hostname:" "$(hostname)"

    printf "%-22s %s\n" "Operating System:" "$(get_os_info)"

    printf "%-22s %s\n" "Kernel Version:" "$(uname -r)"

    printf "%-22s %s\n" "Architecture:" "$(uname -m)"

    printf "%-22s %s\n" "CPU Cores:" "$(nproc)"

    printf "%-22s %s\n" "Memory:" "$(get_memory_info)"

    printf "%-22s %s\n" "Root Disk:" "$(get_disk_info)"

    printf "%-22s %s\n" "Uptime:" "$(uptime -p)"

    echo
    echo "Network Interfaces:"
    get_network_info

    echo
    printf "%-22s %s\n" "Default Route:" "$(get_default_route)"

    echo
    echo "=========================================="
    echo "         INVENTORY COMPLETED"
    echo "=========================================="
}

main "$@"
