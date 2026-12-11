#!/usr/bin/env bats
# Tests of deploy_policy (lib/deploy-policy.sh): the deploy policy of a repo from its
# Claude settings.
# Run: bats bin.symlink/test/

bats_require_minimum_version 1.5.0

setup() {
  # shellcheck source=../lib/deploy-policy.sh
  source "$BATS_TEST_DIRNAME/../lib/deploy-policy.sh"
  REPO="$BATS_TEST_TMPDIR/repo"
  mkdir -p "$REPO/.claude"
}

# settings FILE JSON: write JSON to the settings FILE (settings.json or settings.local.json).
settings() { printf '%s\n' "$2" >"$REPO/.claude/$1"; }

@test "no settings gives ask" {
  run deploy_policy "$REPO"
  [ "$status" -eq 0 ]
  [ "$output" = ask ]
}

@test "an allow rule for deploy-run --yes gives allow" {
  settings settings.json '{"permissions":{"allow":["Bash(deploy-run --yes *)"]}}'
  run deploy_policy "$REPO"
  [ "$output" = allow ]
  settings settings.json '{"permissions":{"allow":["Bash(~/.bin/deploy-run --yes *)"]}}'
  run deploy_policy "$REPO"
  [ "$output" = allow ]
}

@test "an allow rule for deploy-run with no --yes gives ask" {
  settings settings.json '{"permissions":{"allow":["Bash(deploy-run *)"]}}'
  run deploy_policy "$REPO"
  [ "$output" = ask ]
}

@test "a deny rule beats an allow rule" {
  settings settings.json '{"permissions":{"allow":["Bash(deploy-run --yes *)"],"deny":["Bash(deploy-run*)"]}}'
  run deploy_policy "$REPO"
  [ "$output" = deny ]
}

@test "an ask rule beats an allow rule" {
  settings settings.json '{"permissions":{"allow":["Bash(deploy-run --yes *)"],"ask":["Bash(deploy-run --yes *)"]}}'
  run deploy_policy "$REPO"
  [ "$output" = ask ]
  settings settings.json '{"permissions":{"allow":["Bash(deploy-run --yes *)"]}}'
  settings settings.local.json '{"permissions":{"ask":["Bash(~/.bin/deploy-run*)"]}}'
  run deploy_policy "$REPO"
  [ "$output" = ask ]
}

@test "a rule in settings.local.json counts" {
  settings settings.local.json '{"permissions":{"allow":["Bash(deploy-run --yes *)"]}}'
  run deploy_policy "$REPO"
  [ "$output" = allow ]
}

@test "invalid JSON exits 2" {
  settings settings.json '{"permissions":'
  run --separate-stderr deploy_policy "$REPO"
  [ "$status" -eq 2 ]
  [ "$stderr" = "deploy-policy: $REPO/.claude/settings.json is not valid JSON." ]
}

@test "a push rule does not count" {
  settings settings.json '{"permissions":{"allow":["Bash(git push*)"]}}'
  run deploy_policy "$REPO"
  [ "$output" = ask ]
}
