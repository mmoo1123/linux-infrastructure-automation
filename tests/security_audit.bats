
#!/usr/bin/env bats

setup() {
    PROJECT_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
    SCRIPT="$PROJECT_ROOT/scripts/security_audit.sh"
}

@test "security audit completes successfully" {

    run "$SCRIPT"

    [ "$status" -eq 0 ]

    [[ "$output" == *"LINUX SECURITY AUDIT"* ]]
    [[ "$output" == *"SECURITY AUDIT COMPLETED"* ]]
}

@test "help option displays usage" {

    run "$SCRIPT" --help

    [ "$status" -eq 0 ]

    [[ "$output" == *"Usage:"* ]]
    [[ "$output" == *"--help"* ]]
}

@test "unknown arguments are rejected" {

    run "$SCRIPT" --invalid

    [ "$status" -ne 0 ]

    [[ "$output" == *"Unknown argument"* ]]
}

@test "SSH configuration section is included" {

    run "$SCRIPT"

    [ "$status" -eq 0 ]

    [[ "$output" == *"[SSH CONFIGURATION]"* ]]
    [[ "$output" == *"PermitRootLogin"* || "$output" == *"sshd not installed"* ]]
}

@test "user and privilege audit sections are included" {

    run "$SCRIPT"

    [ "$status" -eq 0 ]

    [[ "$output" == *"[ROOT ACCOUNTS]"* ]]
    [[ "$output" == *"[PRIVILEGED GROUPS]"* ]]
    [[ "$output" == *"[SUDO CONFIGURATION]"* ]]
}

@test "filesystem and firewall audit sections are included" {

    run "$SCRIPT"

    [ "$status" -eq 0 ]

    [[ "$output" == *"[SENSITIVE FILE PERMISSIONS]"* ]]
    [[ "$output" == *"[SSH HOST KEYS]"* ]]
    [[ "$output" == *"[FIREWALL]"* ]]
}

@test "audit summary contains all result counters" {

    run "$SCRIPT"

    [ "$status" -eq 0 ]

    [[ "$output" == *"PASS:"* ]]
    [[ "$output" == *"WARN:"* ]]
    [[ "$output" == *"INFO:"* ]]
}
