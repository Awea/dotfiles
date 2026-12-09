#!/usr/bin/env bats
# vault_path of lib.sh: OBSIDIAN_VAULT_PATH, else the vault folder of this OS from
# claude/vault-path.sh. It does not read ~/.claude/settings.json.

setup() {
  PLUGIN_DIR="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  export HOME="$BATS_TEST_TMPDIR/home"
  mkdir -p "$HOME"
  unset OBSIDIAN_VAULT_PATH
  if [ "$(uname)" = Darwin ]; then
    OS_VAULT="$HOME/.syncthing/second-brain"
  else
    OS_VAULT="$HOME/Dropbox/documents/second-brain"
  fi
}

# vault: run vault_path in a new bash that sources lib.sh.
vault() { run bash -c 'source "$1/lib.sh" && vault_path' _ "$PLUGIN_DIR"; }

@test "vault_path prints OBSIDIAN_VAULT_PATH when it is set" {
  export OBSIDIAN_VAULT_PATH="$BATS_TEST_TMPDIR/vault"
  mkdir -p "$OBSIDIAN_VAULT_PATH"
  vault
  [ "$status" -eq 0 ]
  [ "$output" = "$BATS_TEST_TMPDIR/vault" ]
}

@test "vault_path prints the vault of this OS when OBSIDIAN_VAULT_PATH is not a folder" {
  mkdir -p "$HOME/second-brain/.git"
  export OBSIDIAN_VAULT_PATH="$BATS_TEST_TMPDIR/gone"
  vault
  [ "$status" -eq 0 ]
  [ "$output" = "$HOME/second-brain" ]
}

@test "vault_path prints the vault folder of this OS when the variable is not set" {
  mkdir -p "$OS_VAULT"
  vault
  [ "$status" -eq 0 ]
  [ "$output" = "$OS_VAULT" ]
}

@test "vault_path fails when the variable is not set and the folder of this OS is missing" {
  vault
  [ "$status" -ne 0 ]
  [ -z "$output" ]
}

@test "vault_path does not read the env of the Claude settings" {
  mkdir -p "$HOME/.claude" "$BATS_TEST_TMPDIR/other"
  printf '{"env":{"OBSIDIAN_VAULT_PATH":"%s"}}\n' "$BATS_TEST_TMPDIR/other" >"$HOME/.claude/settings.json"
  vault
  [ "$status" -ne 0 ]
  [ -z "$output" ]
}

@test "vault_path prints the git copy ~/second-brain when its .git exists" {
  mkdir -p "$HOME/second-brain/.git" "$OS_VAULT"
  vault
  [ "$status" -eq 0 ]
  [ "$output" = "$HOME/second-brain" ]
}
