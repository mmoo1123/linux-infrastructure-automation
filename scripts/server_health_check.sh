#!/usr/bin/env bash

set -Eeuo pipefail

readonly SCRIPT_NAME="${0##*/}"

usage() {
    cat <<EOF
Usage: ${SCRIPT_NAME}

Collect Linux server health information.

Options:
    -h, --help    Display help
EOF
}

die() {
    echo "ERROR: $*" >&2
    exit 1
}

get_os_info() {
    if [[ -r /etc/os-release ]]; then
        # shellcheck disable=SC1091
        source /etc/os-release
        printf '%s\n' "${PRETTY_NAME:-Unknown}"
    else
        printf 'Unknown\n'
    fi
}

get_memory_info() {
    free -h | awk '
        /^Mem:/ {
            printf "%s total, %s used, %s available",
                   $2, $3, $7
        }
    '
}

get_disk_info() {
    df -hP / | awk '
        NR == 2 {
            printf "%s total, %s used, %s available (%s)",
                   $2, $3, $4, $5
        }
    '
}

get_load_average() {
    if [[ -r /proc/loadavg ]]; then
        awk '{printf "1m: %s, 5m: %s, 15m: %s",
                     $1, $2, $3}' /proc/loadavg
    else
        printf 'Unavailable\n'
    fi
}

get_systemd_state() {
    local state

    if ! command -v systemctl >/dev/null 2>&1; then
        printf 'Unavailable\n'
        return
    fi

    state="$(systemctl is-system-running 2>/dev/null || true)"

    printf '%s\n' "${state:-Unknown}"
}

get_failed_units() {
    local units

    if ! command -v systemctl >/dev/null 2>&1; then
        printf 'Unavailable\n'
        return
    fi

    units="$(systemctl list-units \
        --state=failed \
        --no-legend \
        --plain 2>/dev/null || true)"

    if [[ -z "$units" ]]; then
        printf '0\n'
    else
        printf '%s\n' "$units" |
            awk 'NF { count++ } END { print count+0 }'
    fi
}

get_service_state() {
    local service="$1"
    local state

    if ! command -v systemctl >/dev/null 2>&1; then
        printf 'Unknown\n'
        return
    fi

    state="$(systemctl is-active "$service" 2>/dev/null || true)"

    printf '%s\n' "${state:-Unknown}"
}

get_firewall_status() {
    local status

    if ! command -v ufw >/dev/null 2>&1; then
        printf 'UFW not installed\n'
        return
    fi

    status="$(ufw status 2>/dev/null | head -n 1 || true)"

    printf '%s\n' "${status:-Unknown}"
}

get_network_info() {
    if ! command -v ip >/dev/null 2>&1; then
        printf 'Network tool unavailable\n'
        return
    fi

    ip -brief address show | awk '
        $1 != "lo" && $3 != "" {
            printf "  %-12s %s\n", $1, $3
        }
    '
}

get_listening_ports() {
    local result

    if ! command -v ss >/dev/null 2>&1; then
        printf 'ss unavailable\n'
        return
    fi

    result="$(ss -H -tuln |
        awk '{printf "  %-6s %s\n", $1, $5}' |
        head -n 10 || true)"

    printf '%s\n' "${result:-No listening sockets found}"
}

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

    for cmd in hostname uname uptime nproc free df awk; do
        command -v "$cmd" >/dev/null 2>&1 ||
            die "Required command not found: $cmd"
    done

    echo "=========================================="
    echo "          SERVER HEALTH REPORT"
    echo "=========================================="

    echo

    printf "%-24s %s\n" "Hostname:" "$(hostname)"
    printf "%-24s %s\n" "Operating System:" "$(get_os_info)"
    printf "%-24s %s\n" "Kernel:" "$(uname -r)"
    printf "%-24s %s\n" "Architecture:" "$(uname -m)"
    printf "%-24s %s\n" "CPU Cores:" "$(nproc)"
    printf "%-24s %s\n" "Load Average:" "$(get_load_average)"
    printf "%-24s %s\n" "Memory:" "$(get_memory_info)"
    printf "%-24s %s\n" "Root Disk:" "$(get_disk_info)"
    printf "%-24s %s\n" "Uptime:" "$(uptime -p)"

    echo
    echo "System Status:"
    printf "%-24s %s\n" "Systemd:" "$(get_systemd_state)"
    printf "%-24s %s\n" "Failed Units:" "$(get_failed_units)"
    printf "%-24s %s\n" "SSH Service:" "$(get_service_state ssh)"
    printf "%-24s %s\n" "Firewall:" "$(get_firewall_status)"

    echo
    echo "Network Interfaces:"
    get_network_info

    echo
    echo "Listening Sockets:"
    get_listening_ports

    echo
    echo "=========================================="
    echo "          HEALTH REPORT COMPLETED"
    echo "=========================================="
}

main "$@"
