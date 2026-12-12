#!/usr/bin/env bats

setup() {
    PROJECT_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
    SCRIPT="$PROJECT_ROOT/scripts/server_health_check.sh"
}

@test "health check completes successfully" {

    run "$SCRIPT"

    [ "$status" -eq 0 ]

    [[ "$output" == *"SERVER HEALTH REPORT"* ]]

    [[ "$output" == *"HEALTH REPORT COMPLETED"* ]]
}

@test "health report contains essential information" {

    run "$SCRIPT"

    [ "$status" -eq 0 ]

    [[ "$output" == *"Hostname:"* ]]

    [[ "$output" == *"Operating System:"* ]]

    [[ "$output" == *"CPU Cores:"* ]]

    [[ "$output" == *"Memory:"* ]]

    [[ "$output" == *"Root Disk:"* ]]
}

@test "health report displays system status" {

    run "$SCRIPT"

    [ "$status" -eq 0 ]

    [[ "$output" == *"Failed Units:"* ]]

    [[ "$output" == *"SSH Service:"* ]]

    [[ "$output" == *"Firewall:"* ]]
}

@test "unknown arguments are rejected" {

    run "$SCRIPT" --invalid

    [ "$status" -ne 0 ]

    [[ "$output" == *"Unknown argument"* ]]
}

@test "help option works" {

    run "$SCRIPT" --help

    [ "$status" -eq 0 ]

    [[ "$output" == *"Usage:"* ]]
}
