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
