#!/usr/bin/env bats

# Project paths
setup() {
    PROJECT_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
    SCRIPT="$PROJECT_ROOT/scripts/system_inventory.sh"
}

@test "inventory script completes successfully" {

    run "$SCRIPT"

    [ "$status" -eq 0 ]

    [[ "$output" == *"LINUX SYSTEM INVENTORY"* ]]

    [[ "$output" == *"INVENTORY COMPLETED"* ]]
}

@test "help option displays usage information" {

    run "$SCRIPT" --help

    [ "$status" -eq 0 ]

    [[ "$output" == *"Usage:"* ]]

    [[ "$output" == *"--help"* ]]
}

@test "unknown argument is rejected" {

    run "$SCRIPT" --invalid

    [ "$status" -ne 0 ]

    [[ "$output" == *"ERROR: Unknown argument"* ]]
}

@test "inventory contains essential system information" {

    run "$SCRIPT"

    [ "$status" -eq 0 ]

    [[ "$output" == *"Hostname:"* ]]

    [[ "$output" == *"Operating System:"* ]]

    [[ "$output" == *"Kernel Version:"* ]]

    [[ "$output" == *"CPU Cores:"* ]]

    [[ "$output" == *"Memory:"* ]]

    [[ "$output" == *"Root Disk:"* ]]
}

@test "inventory displays default route information" {

    run "$SCRIPT"

    [ "$status" -eq 0 ]

    [[ "$output" == *"Default Route:"* ]]
}
