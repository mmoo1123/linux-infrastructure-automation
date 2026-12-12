#!/usr/bin/env bash

set -Eeuo pipefail

readonly PROJECT_ROOT="$(
    cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd
)"

readonly POLICY="$PROJECT_ROOT/config/ssh/00-linux-infrastructure-hardening.conf"
readonly VALIDATOR="$PROJECT_ROOT/scripts/validate_ssh_policy.sh"
readonly REMOTE_HELPER="$PROJECT_ROOT/scripts/ssh_policy_remote_transaction.sh"

readonly REMOTE_HELPER_PATH="/usr/local/sbin/linux-infra-ssh-policy-remote"

# Lab connection defaults
SSH_HOST="${SSH_HOST:-127.0.0.1}"
SSH_PORT="${SSH_PORT:-2222}"
SSH_USER="${SSH_USER:-ansible}"
SSH_KEY="${SSH_KEY:-$HOME/.ssh/ansible_lab}"

ROLLBACK_TIMEOUT="${ROLLBACK_TIMEOUT:-120}"

MODE="check"
REMOTE_TMP=""

readonly SSH_TARGET="${SSH_USER}@${SSH_HOST}"

die() {
    echo "ERROR: $*" >&2
    exit 1
}

usage() {
    cat <<EOF
Usage: ${0##*/} [OPTIONS]

Options:
    --check       Validate prerequisites without changing SSH
    --apply       Apply SSH policy to the configured lab server
    -h, --help    Display help

Environment overrides:
    SSH_HOST
    SSH_PORT
    SSH_USER
    SSH_KEY
    ROLLBACK_TIMEOUT
EOF
}

ssh_remote() {

    ssh \
        -p "$SSH_PORT" \
        -i "$SSH_KEY" \
        -o BatchMode=yes \
        -o IdentitiesOnly=yes \
        -o StrictHostKeyChecking=yes \
        -o ConnectTimeout=5 \
        "$SSH_TARGET" "$1"
}

scp_remote() {

    scp \
        -P "$SSH_PORT" \
        -i "$SSH_KEY" \
        -o BatchMode=yes \
        -o IdentitiesOnly=yes \
        -o StrictHostKeyChecking=yes \
        -o ConnectTimeout=5 \
        "$1" "$SSH_TARGET:$2"
}

cleanup() {

    if [[ -n "$REMOTE_TMP" ]]; then
        ssh_remote "rm -rf '$REMOTE_TMP'" >/dev/null 2>&1 || true
    fi
}

check_dependencies() {

    for cmd in ssh scp sed awk; do

        command -v "$cmd" >/dev/null 2>&1 ||
            die "Required command not found: $cmd"

    done

    [[ -f "$SSH_KEY" ]] ||
        die "SSH private key not found: $SSH_KEY"

    [[ -f "$POLICY" ]] ||
        die "SSH policy file not found"

    [[ -x "$VALIDATOR" ]] ||
        die "Policy validator is not executable"

    [[ -f "$REMOTE_HELPER" ]] ||
        die "Remote deployment helper not found"

    [[ "$SSH_PORT" =~ ^[0-9]+$ ]] ||
        die "Invalid SSH port"

    [[ "$ROLLBACK_TIMEOUT" =~ ^[0-9]+$ ]] ||
        die "Invalid rollback timeout"

    (( ROLLBACK_TIMEOUT >= 30 &&
       ROLLBACK_TIMEOUT <= 600 )) ||
        die "Rollback timeout must be between 30 and 600 seconds"
}

check_remote_prerequisites() {

    echo "[1/4] Checking SSH connectivity..."

    ssh_remote 'test "$(id -un)" = "ansible"' ||
        die "Unable to authenticate to the expected lab user"

    echo "[2/4] Checking remote privileges..."

    ssh_remote 'sudo -n true' ||
        die "Remote passwordless sudo is unavailable"

    echo "[3/4] Checking current SSH configuration..."

    ssh_remote \
        'sudo -n /usr/sbin/sshd -t &&
         test -d /etc/ssh/sshd_config.d &&
         test -r /etc/ssh/sshd_config' ||
        die "Remote SSH prerequisites failed"

    echo "[4/4] Checking local SSH policy..."

    "$VALIDATOR" "$POLICY" ||
        die "Local SSH policy validation failed"

    echo
    echo "All pre-deployment checks passed."
}

check_mode() {

    check_dependencies
    check_remote_prerequisites

    echo
    echo "CHECK SUCCESSFUL"
    echo "No remote configuration was changed."
}

apply_mode() {

    check_dependencies
    check_remote_prerequisites

    echo
    echo "Preparing deployment..."

    REMOTE_TMP="$(
        ssh_remote 'mktemp -d /tmp/linux-infra-ssh.XXXXXX'
    )"

    [[ -n "$REMOTE_TMP" ]] ||
        die "Unable to create remote temporary directory"

    echo "Uploading policy and deployment helper..."

    scp_remote \
        "$POLICY" \
        "$REMOTE_TMP/policy.conf"

    scp_remote \
        "$REMOTE_HELPER" \
        "$REMOTE_TMP/remote-helper.sh"

    echo "Installing remote deployment helper..."

    ssh_remote \
        "sudo -n install -o root -g root -m 0750 \
        '$REMOTE_TMP/remote-helper.sh' \
        '$REMOTE_HELPER_PATH'"

    echo "Applying SSH hardening policy..."

    local transaction_output
    local state_dir

    transaction_output="$(
        ssh_remote \
            "sudo -n '$REMOTE_HELPER_PATH' apply \
            '$REMOTE_TMP/policy.conf' \
            '$ROLLBACK_TIMEOUT'"
    )"

    state_dir="$(
        sed -n \
            's/^TRANSACTION_STATE_DIR=//p' \
            <<< "$transaction_output"
    )"

    [[ -n "$state_dir" ]] ||
        die "Remote transaction did not return a valid state directory"

    echo "Testing a NEW SSH connection..."

    if ! ssh_remote \
        'printf "NEW_SSH_CONNECTION_SUCCESSFUL\n"'; then

        die "Connection verification failed. Automatic rollback is scheduled."

    fi

    echo "Confirming deployment..."

    ssh_remote "sudo -n touch '$state_dir/CONFIRMED'"

    ssh_remote "sudo -n test -f '$state_dir/CONFIRMED'"

    echo
    echo "=========================================="
    echo "       SSH DEPLOYMENT SUCCESSFUL"
    echo "=========================================="

    echo "Target: $SSH_TARGET:$SSH_PORT"
    echo "Rollback watchdog: $ROLLBACK_TIMEOUT seconds"
    echo "Transaction: $state_dir"
}

main() {

    case "${1:-}" in

        --help|-h)
            usage
            exit 0
            ;;

        --check)
            MODE="check"
            ;;

        --apply)
            MODE="apply"
            ;;

        *)
            usage >&2
            die "Use --check or --apply"
            ;;

    esac

    trap cleanup EXIT

    case "$MODE" in
        check)
            check_mode
            ;;
        apply)
            apply_mode
            ;;
    esac
}

main "$@"
