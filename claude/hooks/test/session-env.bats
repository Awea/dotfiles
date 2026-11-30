#!/usr/bin/env bats
# Tests for claude/hooks/session-env.sh: the SessionStart hook writes the vault path of
# this OS to $CLAUDE_ENV_FILE, so that the Bash tool of Claude Code has it.
# Run: bats claude/hooks/test/

SCRIPT="$BATS_TEST_DIRNAME/../session-env.sh"

setup() {
  export HOME="$BATS_TEST_TMPDIR/home"
  mkdir -p "$HOME"
  unset OBSIDIAN_VAULT_PATH
  export CLAUDE_ENV_FILE="$BATS_TEST_TMPDIR/env"
  if [ "$(uname)" = Darwin ]; then
    OS_VAULT="$HOME/.syncthing/second-brain"
  else
    OS_VAULT="$HOME/Dropbox/documents/second-brain"
  fi
}

# vault_of FILE: the OBSIDIAN_VAULT_PATH that a shell gets from the env file FILE.
vault_of() { env -u OBSIDIAN_VAULT_PATH bash -c '. "$1" && printf %s "$OBSIDIAN_VAULT_PATH"' _ "$1"; }

@test "the hook writes the vault path of this OS to the env file" {
  run bash "$SCRIPT" <<<'{"hook_event_name":"SessionStart","source":"startup"}'
  [ "$status" -eq 0 ]
  [ "$(vault_of "$CLAUDE_ENV_FILE")" = "$OS_VAULT" ]
}

@test "the hook keeps a vault path that is set" {
  export OBSIDIAN_VAULT_PATH="/x/my vault"
  run bash "$SCRIPT" </dev/null
  [ "$status" -eq 0 ]
  [ "$(vault_of "$CLAUDE_ENV_FILE")" = "/x/my vault" ]
}

@test "the hook runs through a link to it" {
  ln -s "$(cd "$BATS_TEST_DIRNAME/.." && pwd)/session-env.sh" "$BATS_TEST_TMPDIR/link.sh"
  run bash "$BATS_TEST_TMPDIR/link.sh" </dev/null
  [ "$status" -eq 0 ]
  [ "$(vault_of "$CLAUDE_ENV_FILE")" = "$OS_VAULT" ]
}

@test "the hook does nothing with no env file" {
  unset CLAUDE_ENV_FILE
  run bash "$SCRIPT" </dev/null
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  [ ! -e "$BATS_TEST_TMPDIR/env" ]
}
