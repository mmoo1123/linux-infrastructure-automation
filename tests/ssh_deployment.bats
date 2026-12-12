
#!/usr/bin/env bats

setup() {
    PROJECT_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"

    DEPLOY_SCRIPT="$PROJECT_ROOT/scripts/deploy_ssh_hardening.sh"

    REMOTE_HELPER="$PROJECT_ROOT/scripts/ssh_policy_remote_transaction.sh"
}

@test "deployment script help works" {

    run "$DEPLOY_SCRIPT" --help

    [ "$status" -eq 0 ]

    [[ "$output" == *"--check"* ]]
    [[ "$output" == *"--apply"* ]]
}

@test "remote transaction helper help works" {

    run "$REMOTE_HELPER" --help

    [ "$status" -eq 0 ]

    [[ "$output" == *"apply POLICY_FILE TIMEOUT"* ]]
    [[ "$output" == *"rollback STATE_DIRECTORY TIMEOUT"* ]]
}

@test "remote helper rejects unknown operations" {

    run "$REMOTE_HELPER" invalid-operation

    [ "$status" -ne 0 ]

    [[ "$output" == *"Unknown operation"* ]]
}
