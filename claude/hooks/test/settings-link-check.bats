#!/usr/bin/env bats
# Tests for claude/hooks/settings-link-check.sh: the SessionStart hook warns the user when
# ~/.claude/settings.json is not the link to claude/settings.json of the dotfiles.
# Run: bats claude/hooks/test/

SCRIPT="$BATS_TEST_DIRNAME/../settings-link-check.sh"

setup() {
  export HOME="$BATS_TEST_TMPDIR/home"
  unset CLAUDE_CONFIG_DIR
  mkdir -p "$HOME/.claude" "$BATS_TEST_TMPDIR/dotfiles/claude"
  REPO_FILE="$BATS_TEST_TMPDIR/dotfiles/claude/settings.json"
  printf '{}\n' >"$REPO_FILE"
  LIVE="$HOME/.claude/settings.json"
}

check() { run bash "$SCRIPT" <<<'{"hook_event_name":"SessionStart","source":"startup"}'; }

@test "the hook is silent when the live file is the link to the dotfiles file" {
  ln -s "$REPO_FILE" "$LIVE"
  check
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "the hook warns when the live file is a plain file" {
  printf '{}\n' >"$LIVE"
  check
  [ "$status" -eq 0 ]
  [ "$(jq -r .systemMessage <<<"$output")" != null ]
  [[ "$output" == *"make links"* ]]
}

@test "the hook warns when the link is dangling" {
  ln -s "$BATS_TEST_TMPDIR/gone/claude/settings.json" "$LIVE"
  check
  [ "$status" -eq 0 ]
  [[ "$(jq -r .systemMessage <<<"$output")" == *"make links"* ]]
}

@test "the hook warns when the link goes to another file" {
  printf '{}\n' >"$BATS_TEST_TMPDIR/other.json"
  ln -s "$BATS_TEST_TMPDIR/other.json" "$LIVE"
  check
  [ "$status" -eq 0 ]
  [[ "$(jq -r .systemMessage <<<"$output")" == *"make links"* ]]
}

@test "the hook reads CLAUDE_CONFIG_DIR" {
  export CLAUDE_CONFIG_DIR="$BATS_TEST_TMPDIR/config"
  mkdir -p "$CLAUDE_CONFIG_DIR"
  ln -s "$REPO_FILE" "$CLAUDE_CONFIG_DIR/settings.json"
  check
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "the warning is valid JSON with a quote in the path" {
  export CLAUDE_CONFIG_DIR="$BATS_TEST_TMPDIR/a\"b"
  mkdir -p "$CLAUDE_CONFIG_DIR"
  printf '{}\n' >"$CLAUDE_CONFIG_DIR/settings.json"
  check
  [ "$status" -eq 0 ]
  [[ "$(jq -r .systemMessage <<<"$output")" == *'a"b'* ]]
}
