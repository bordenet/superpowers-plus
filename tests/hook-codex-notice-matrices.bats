#!/usr/bin/env bats
# CODEX_RED_HOOK can point to a staged installation for the same replay.
@test "Codex checks push scope independently of transcripts and Desktop call IDs" {
  python3 -B -m unittest discover -s "$BATS_TEST_DIRNAME" -p 'codex_push_policy_test.py'
}
