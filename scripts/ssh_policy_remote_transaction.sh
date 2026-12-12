#!/usr/bin/env bash

set -Eeuo pipefail

readonly SSHD_BIN="/usr/sbin/sshd"
readonly TARGET_CONFIG="/etc/ssh/sshd_config.d/00-linux-infrastructure-hardening.conf"
readonly MAIN_CONFIG="/etc/ssh/sshd_config"
readonly STATE_ROOT="/var/backups/linux-infra-ssh-policy"

die() {
    echo "ERROR: $*" >&2
    exit 1
}

usage() {
    cat <<EOF
Usage:
  $0 apply POLICY_FILE TIMEOUT
  $0 rollback STATE_DIRECTORY TIMEOUT
  $0 --help
EOF
}

require_root() {
    if (( EUID != 0 )); then
        die "This operation must run as root"
    fi
}

validate_timeout() {
    local timeout="$1"

    [[ "$timeout" =~ ^[0-9]+$ ]] ||
        die "Timeout must be a positive integer"

    (( timeout >= 30 && timeout <= 600 )) ||
        die "Timeout must be between 30 and 600 seconds"
}

reload_sshd() {

    # Standard Ubuntu systemd environment
    if command -v systemctl >/dev/null 2>&1; then

        if systemctl is-active --quiet ssh.service 2>/dev/null; then
            systemctl reload ssh.service && return 0
        fi

        if systemctl is-active --quiet sshd.service 2>/dev/null; then
            systemctl reload sshd.service && return 0
        fi
    fi

    # Container lab: sshd may run as PID 1
    if [[ -r /proc/1/comm ]] &&
       [[ "$(< /proc/1/comm)" == "sshd" ]]; then

        kill -HUP 1
        return 0
    fi

    # Fallback: signal the oldest sshd process
    if command -v pgrep >/dev/null 2>&1; then

        local master_pid

        master_pid="$(pgrep -xo sshd || true)"

        if [[ -n "$master_pid" ]]; then
            kill -HUP "$master_pid"
            return 0
        fi
    fi

    return 1
}

restore_state() {

    local state_dir="$1"

    if [[ -f "$state_dir/PREVIOUS_EXISTS" ]]; then

        [[ -f "$state_dir/previous.conf" ]] ||
            die "Previous configuration backup is missing"

        cp -a "$state_dir/previous.conf" "$TARGET_CONFIG"

    else

        rm -f "$TARGET_CONFIG"

    fi

    "$SSHD_BIN" -t ||
        die "Restored SSH configuration failed validation"

    reload_sshd ||
        die "Unable to reload restored SSH configuration"
}

verify_setting() {

    local effective="$1"
    local directive="$2"
    local expected="$3"
    local actual

    actual="$(
        awk -v key="$directive" \
            '$1 == key { print $2; exit }' <<< "$effective"
    )"

    [[ "$actual" == "$expected" ]] ||
        die "Effective SSH setting mismatch: ${directive}=${actual:-unknown}"
}

rollback_worker() {

    local state_dir="$1"
    local timeout="$2"

    [[ "$state_dir" == "$STATE_ROOT/"* ]] ||
        die "Invalid transaction directory"

    [[ -d "$state_dir" ]] ||
        die "Transaction directory not found"

    validate_timeout "$timeout"

    sleep "$timeout"

    if [[ -f "$state_dir/CONFIRMED" ||
          -f "$state_dir/ROLLED_BACK" ]]; then
        exit 0
    fi

    echo "Deployment was not confirmed. Rolling back..." \
        >> "$state_dir/rollback.log"

    if restore_state "$state_dir"; then

        touch "$state_dir/ROLLED_BACK"

        echo "Automatic rollback completed" \
            >> "$state_dir/rollback.log"

    else

        echo "CRITICAL: Automatic rollback failed" \
            >> "$state_dir/rollback.log"

        exit 1
    fi
}

apply_policy() {

    local candidate="$1"
    local timeout="$2"
    local state_dir
    local effective

    require_root

    validate_timeout "$timeout"

    [[ -f "$candidate" ]] ||
        die "Policy file not found"

    [[ -x "$SSHD_BIN" ]] ||
        die "OpenSSH daemon not found"

    [[ -r "$MAIN_CONFIG" ]] ||
        die "Main SSH configuration not found"

    [[ -d /etc/ssh/sshd_config.d ]] ||
        die "SSH drop-in directory not found"

    grep -Eq \
        '^[[:space:]]*Include[[:space:]]+/etc/ssh/sshd_config\.d/\*\.conf' \
        "$MAIN_CONFIG" ||
        die "Required SSH Include directive not found"

    # Validate current configuration first
    "$SSHD_BIN" -t ||
        die "Current SSH configuration is invalid"

    install -d -o root -g root -m 0700 "$STATE_ROOT"

    state_dir="$(mktemp -d "$STATE_ROOT/transaction.XXXXXX")"

    # Save the previous state
    if [[ -e "$TARGET_CONFIG" ]]; then

        cp -a "$TARGET_CONFIG" "$state_dir/previous.conf"

        touch "$state_dir/PREVIOUS_EXISTS"

    fi

    # Start rollback watchdog BEFORE changing SSH configuration
    nohup bash "$0" rollback "$state_dir" "$timeout" \
        >/dev/null 2>&1 </dev/null &

    # Install candidate policy
    install -o root -g root -m 0644 \
        "$candidate" "$TARGET_CONFIG"

    # Validate complete effective configuration syntax
    if ! "$SSHD_BIN" -t; then

        restore_state "$state_dir"

        touch "$state_dir/ROLLED_BACK"

        die "Candidate SSH configuration is invalid"

    fi

    # Verify effective configuration
    effective="$("$SSHD_BIN" -T)"

    verify_setting "$effective" permitrootlogin no
    verify_setting "$effective" pubkeyauthentication yes
    verify_setting "$effective" permitemptypasswords no
    verify_setting "$effective" maxauthtries 4
    verify_setting "$effective" logingracetime 60
    verify_setting "$effective" x11forwarding no
    verify_setting "$effective" permituserenvironment no

    # Apply changes without unnecessarily restarting the server
    if ! reload_sshd; then

        restore_state "$state_dir"

        touch "$state_dir/ROLLED_BACK"

        die "SSH reload failed"

    fi

    printf 'TRANSACTION_STATE_DIR=%s\n' "$state_dir"
}

main() {

    case "${1:-}" in

        --help|-h)
            usage
            exit 0
            ;;

        apply)
            (( $# == 3 )) || die "Expected POLICY_FILE and TIMEOUT"
            apply_policy "$2" "$3"
            ;;

        rollback)
            (( $# == 3 )) || die "Expected STATE_DIRECTORY and TIMEOUT"
            require_root
            rollback_worker "$2" "$3"
            ;;

        *)
            usage >&2
            die "Unknown operation"
            ;;

    esac
}

main "$@"
