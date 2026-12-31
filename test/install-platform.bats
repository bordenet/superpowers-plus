#!/usr/bin/env bats

setup() {
    root="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
}

@test "platform detection maps Darwin and Linux to supported installers" {
    for pair in Darwin:macos Linux:linux; do
        run bash -c 'uname() { echo "$kernel"; }; kernel=$1; source "$2/lib/install/platform.sh"; echo "$PLATFORM"' _ "${pair%:*}" "$root"
        [ "$status" -eq 0 ]
        [ "$output" = "${pair#*:}" ]
    done
}

@test "unsupported platform stops installation before touching the user profile" {
    mkdir "$BATS_TEST_TMPDIR/home"
    printf '#!/bin/sh\necho MINGW64_NT\n' > "$BATS_TEST_TMPDIR/uname"
    chmod +x "$BATS_TEST_TMPDIR/uname"
    run env PATH="$BATS_TEST_TMPDIR:$PATH" HOME="$BATS_TEST_TMPDIR/home" bash "$root/install.sh" --check
    [ "$status" -ne 0 ]
    [[ "$output" == *"Use macOS or Linux"* ]]
    [ -z "$(ls -A "$BATS_TEST_TMPDIR/home")" ]
}
