#!/usr/bin/env bats
# Tests for the Makefile rule of ~/.config/obsidian-second-brain/.env: the
# obsidian-second-brain plugin reads the vault path there when its hook has no
# OBSIDIAN_VAULT_PATH, for example in a Claude that Rex started.
# Run: bats claude/test/

REPO="$(cd "$BATS_TEST_DIRNAME/../.." && pwd)"

setup() {
  H="$BATS_TEST_TMPDIR/home"
  mkdir -p "$H"
  ENV_FILE="$H/.config/obsidian-second-brain/.env"
  if [ "$(uname)" = Darwin ]; then V="$H/.syncthing/second-brain"; else V="$H/Dropbox/documents/second-brain"; fi
}

# make_env: run the rule with HOME=$H and no OBSIDIAN_VAULT_PATH.
make_env() { run env -u OBSIDIAN_VAULT_PATH bash -c 'cd "$1" && HOME="$2" make -s HOME="$2" "$3"' _ "$REPO" "$H" "$ENV_FILE"; }

@test "make writes the vault path of this OS to the plugin config" {
  make_env
  [ "$status" -eq 0 ]
  [ "$(cat "$ENV_FILE")" = "OBSIDIAN_VAULT_PATH=$V" ]
}

@test "make keeps a plugin config that exists" {
  mkdir -p "$(dirname "$ENV_FILE")"
  printf 'OBSIDIAN_VAULT_PATH=/mine\nOTHER=1\n' >"$ENV_FILE"
  make_env
  [ "$status" -eq 0 ]
  [ "$(cat "$ENV_FILE")" = "$(printf 'OBSIDIAN_VAULT_PATH=/mine\nOTHER=1')" ]
}
