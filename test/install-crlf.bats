#!/usr/bin/env bats

REPO_ROOT="$(cd "$(dirname "$BATS_TEST_FILENAME")/.." && pwd)"

@test "one installer invocation repairs CRLF and continues with its original arguments" {
    source_dir="$BATS_TEST_TMPDIR/source with spaces"
    mkdir -p "$source_dir/lib"
    cp "$REPO_ROOT/install.sh" "$source_dir/"
    cp -R "$REPO_ROOT/lib/install" "$source_dir/lib/"
    module="$source_dir/lib/install/logging.sh"
    awk '{ printf "%s\r\n", $0 }' "$module" > "$module.crlf"
    mv "$module.crlf" "$module"

    run bash "$source_dir/install.sh" --version

    [ "$status" -eq 0 ]
    [[ "$output" == *"Fixed Windows line endings"* ]]
    [[ "$output" == *"install.sh version "* ]]
    cmp "$module" "$REPO_ROOT/lib/install/logging.sh"
}

@test "the installer leaves a bare carriage return inside a line intact" {
    source_dir="$BATS_TEST_TMPDIR/source"
    mkdir -p "$source_dir/lib"
    cp "$REPO_ROOT/install.sh" "$source_dir/"
    cp -R "$REPO_ROOT/lib/install" "$source_dir/lib/"
    printf '# carriage\rreturn\n' > "$source_dir/example.sh"
    cp "$source_dir/example.sh" "$source_dir/original"

    run bash "$source_dir/install.sh" --version

    [ "$status" -eq 0 ]
    [[ "$output" == *"install.sh version "* ]]
    [[ "$output" != *"Fixed Windows line endings"* ]]
    cmp "$source_dir/original" "$source_dir/example.sh"
}

@test "one uninstaller invocation repairs CRLF and processes its original arguments" {
    source_dir="$BATS_TEST_TMPDIR/uninstall with spaces"
    mkdir -p "$source_dir/lib"
    cp "$REPO_ROOT/uninstall.sh" "$source_dir/"
    cp -R "$REPO_ROOT/lib/install" "$source_dir/lib/"
    printf '# Windows line ending\r\n# embedded\rreturn\n' > "$source_dir/example.sh"

    run bash "$source_dir/uninstall.sh" --version

    [ "$status" -eq 0 ]
    [[ "$output" == *"uninstall.sh version "* ]]
    printf '# Windows line ending\n# embedded\rreturn\n' > "$source_dir/expected"
    cmp "$source_dir/expected" "$source_dir/example.sh"
}
