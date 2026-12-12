#!/usr/bin/env bash

set -Eeuo pipefail

readonly SCRIPT_NAME="${0##*/}"

PASS_COUNT=0
WARN_COUNT=0
INFO_COUNT=0

# ------------------------------------------
# Reporting
# ------------------------------------------

report() {
    local level="$1"
    shift

    printf '[%s] %s\n' "$level" "$*"

    case "$level" in
        PASS)
            PASS_COUNT=$((PASS_COUNT + 1))
            ;;
        WARN)
            WARN_COUNT=$((WARN_COUNT + 1))
            ;;
        INFO)
            INFO_COUNT=$((INFO_COUNT + 1))
            ;;
    esac
}

die() {
    echo "ERROR: $*" >&2
    exit 1
}

usage() {
    cat <<EOF
Usage: ${SCRIPT_NAME}

Run a read-only Linux security audit.

Options:
    -h, --help    Display help
EOF
}

# ------------------------------------------
# SSH Configuration Audit
# ------------------------------------------

check_ssh_setting() {
    local config="$1"
    local directive="$2"
    local expected="$3"
    local actual

    actual="$(awk -v key="$directive" \
        '$1 == key { print $2; exit }' <<< "$config")"

    if [[ "$actual" == "$expected" ]]; then
        report PASS "SSH ${directive}: ${actual}"
    else
        report WARN \
            "SSH ${directive}: expected ${expected}, found ${actual:-unknown}"
    fi
}

check_ssh_configuration() {
    local config
    local root_login
    local max_auth_tries

    if ! command -v sshd >/dev/null 2>&1; then
        report INFO "OpenSSH server configuration cannot be inspected: sshd not installed"
        return
    fi

    if ! config="$(sshd -T 2>/dev/null)"; then
        report WARN "Unable to evaluate effective SSH configuration"
        return
    fi

    echo
    echo "[SSH CONFIGURATION]"

    root_login="$(awk '$1 == "permitrootlogin" {print $2; exit}' <<< "$config")"

    case "$root_login" in
        no|prohibit-password|forced-commands-only)
            report PASS "SSH PermitRootLogin: ${root_login}"
            ;;
        *)
            report WARN "SSH PermitRootLogin: ${root_login:-unknown}"
            ;;
    esac

    check_ssh_setting "$config" \
        passwordauthentication no

    check_ssh_setting "$config" \
        pubkeyauthentication yes

    check_ssh_setting "$config" \
        permitemptypasswords no

    check_ssh_setting "$config" \
        x11forwarding no

    max_auth_tries="$(awk '$1 == "maxauthtries" {print $2; exit}' <<< "$config")"

    if [[ "$max_auth_tries" =~ ^[0-9]+$ ]] &&
       (( 10#$max_auth_tries <= 4 )); then
        report PASS "SSH MaxAuthTries: ${max_auth_tries}"
    else
        report WARN "SSH MaxAuthTries: ${max_auth_tries:-unknown} (recommended maximum: 4)"
    fi
}

# ------------------------------------------
# SSH Service Audit
# ------------------------------------------

check_ssh_service() {

    echo
    echo "[SSH SERVICE]"

    if command -v systemctl >/dev/null 2>&1 &&
       systemctl is-active --quiet ssh 2>/dev/null; then

        report PASS "SSH service is active"

    elif command -v systemctl >/dev/null 2>&1 &&
         systemctl is-active --quiet sshd 2>/dev/null; then

        report PASS "SSHD service is active"

    elif command -v pgrep >/dev/null 2>&1 &&
         pgrep -x sshd >/dev/null 2>&1; then

        report PASS "SSHD process is running"

    else
        report INFO "SSH service status could not be confirmed"
    fi
}

# ------------------------------------------
# User and Privilege Audit
# ------------------------------------------

check_root_accounts() {

    local -a root_accounts=()

    mapfile -t root_accounts < <(
        getent passwd | awk -F: '$3 == 0 {print $1}'
    )

    echo
    echo "[ROOT ACCOUNTS]"

    if ((${#root_accounts[@]} == 1)) &&
       [[ "${root_accounts[0]}" == "root" ]]; then

        report PASS "Only the root account has UID 0"

    else

        report WARN "Accounts with UID 0: ${root_accounts[*]:-none}"
    fi
}

check_privileged_groups() {

    local group_name
    local group_entry
    local members

    echo
    echo "[PRIVILEGED GROUPS]"

    for group_name in sudo wheel; do

        group_entry="$(getent group "$group_name" || true)"

        if [[ -z "$group_entry" ]]; then
            continue
        fi

        members="${group_entry##*:}"

        if [[ -n "$members" ]]; then
            report INFO \
                "Group ${group_name} members (review authorization): ${members}"
        else
            report INFO "Group ${group_name} has no listed members"
        fi
    done
}

# ------------------------------------------
# Sudo Configuration Audit
# ------------------------------------------

check_sudoers() {

    echo
    echo "[SUDO CONFIGURATION]"

    if (( EUID != 0 )); then
        report INFO "Run as root to validate sudoers configuration"
        return
    fi

    if ! command -v visudo >/dev/null 2>&1; then
        report INFO "visudo is not installed"
        return
    fi

    if visudo -c >/dev/null 2>&1; then
        report PASS "Sudoers configuration syntax is valid"
    else
        report WARN "Sudoers configuration validation failed"
    fi

    local nopasswd_rules

    nopasswd_rules="$(
        {
            grep -RhsE \
                '^[[:space:]]*[^#].*NOPASSWD' \
                /etc/sudoers /etc/sudoers.d 2>/dev/null || true
        } |
            awk 'END { print NR+0 }'
    )"

    nopasswd_rules="${nopasswd_rules:-0}"

    if (( nopasswd_rules > 0 )); then
        report INFO \
            "${nopasswd_rules} NOPASSWD rule(s) found; review least-privilege requirements"
    else
        report PASS "No active NOPASSWD rules detected"
    fi
}

# ------------------------------------------
# Sensitive File Permission Audit
# ------------------------------------------

check_file_mode() {

    local path="$1"
    local description="$2"
    local forbidden_mask="$3"

    local mode_text
    local mode_number
    local mask_number

    if [[ ! -e "$path" ]]; then
        report INFO "${description}: file not found"
        return
    fi

    if ! mode_text="$(stat -c '%a' "$path" 2>/dev/null)"; then
        report INFO "${description}: permission could not be inspected"
        return
    fi

    mode_number=$((8#$mode_text))
    mask_number=$((8#$forbidden_mask))

    if (( (mode_number & mask_number) == 0 )); then
        report PASS "${description}: permissions ${mode_text}"
    else
        report WARN "${description}: suspicious permissions ${mode_text}"
    fi
}

check_sensitive_files() {

    echo
    echo "[SENSITIVE FILE PERMISSIONS]"

    # Group/other write access is not allowed.
    check_file_mode \
        /etc/passwd \
        "/etc/passwd" \
        "022"

    # Group read is permitted on some Linux distributions,
    # but group write and all other-user permissions are not.
    check_file_mode \
        /etc/shadow \
        "/etc/shadow" \
        "027"

    check_file_mode \
        /etc/gshadow \
        "/etc/gshadow" \
        "027"
}

check_ssh_host_keys() {

    local key
    local -a host_keys=()

    echo
    echo "[SSH HOST KEYS]"

    if [[ ! -d /etc/ssh ]]; then
        report INFO "SSH configuration directory not found"
        return
    fi

    mapfile -t host_keys < <(
        find /etc/ssh \
            -maxdepth 1 \
            -type f \
            -name 'ssh_host_*_key' \
            2>/dev/null
    )

    if ((${#host_keys[@]} == 0)); then
        report INFO "SSH private host keys not found"
        return
    fi

    for key in "${host_keys[@]}"; do
        check_file_mode "$key" \
            "SSH private host key $(basename "$key")" \
            "077"
    done
}

# ------------------------------------------
# Firewall Audit
# ------------------------------------------

check_firewall() {

    local status
    local ruleset

    echo
    echo "[FIREWALL]"

    if command -v ufw >/dev/null 2>&1; then

        status="$(
            ufw status 2>/dev/null |
                awk 'NR == 1 {print $2}' || true
        )"

        case "$status" in
            active)
                report PASS "UFW firewall is active"
                ;;
            inactive)
                report WARN "UFW firewall is inactive"
                ;;
            *)
                report INFO "UFW status could not be determined"
                ;;
        esac

        return
    fi

    if command -v nft >/dev/null 2>&1; then

        ruleset="$(nft list ruleset 2>/dev/null || true)"

        if [[ -n "$ruleset" ]]; then
            report INFO "An nftables ruleset exists; review its filtering policy"
        else
            report INFO "No nftables ruleset detected"
        fi

        return
    fi

    report INFO "UFW and nftables tools were not found; firewall may be managed externally"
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

    for cmd in awk getent stat find; do
        command -v "$cmd" >/dev/null 2>&1 ||
            die "Required command not found: ${cmd}"
    done

    echo "=========================================="
    echo "          LINUX SECURITY AUDIT"
    echo "=========================================="

    check_ssh_configuration
    check_ssh_service
    check_root_accounts
    check_privileged_groups
    check_sudoers
    check_sensitive_files
    check_ssh_host_keys
    check_firewall

    echo
    echo "=========================================="
    echo "             AUDIT SUMMARY"
    echo "=========================================="

    printf "PASS: %d\n" "$PASS_COUNT"
    printf "WARN: %d\n" "$WARN_COUNT"
    printf "INFO: %d\n" "$INFO_COUNT"

    echo
    echo "SECURITY AUDIT COMPLETED"
}

main "$@"
