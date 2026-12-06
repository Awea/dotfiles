#!/usr/bin/env bats
# Tests of prune-disk. The script puts the real Nix first in its PATH, so the fakes of nix,
# docker and uname are exported bash functions: a function wins over a PATH command.
# Run: bats bin.symlink/test/

setup() {
  PD="$BATS_TEST_DIRNAME/../prune-disk"
  export HOME="$BATS_TEST_TMPDIR/home"
  mkdir -p "$HOME"
  nix-collect-garbage() { :; }
  nix-store() { :; }
  docker() { return 1; }
  uname() { echo Darwin; }
  export -f nix-collect-garbage nix-store docker uname
}

@test "a file in ~/Library/Caches stays, also with an old access time" {
  plugin="$HOME/Library/Caches/antidote/github.com/zsh-users/zsh-completions/zsh-completions.plugin.zsh"
  mkdir -p "$(dirname "$plugin")"
  echo 'fpath+=()' >"$plugin"
  touch -a -t 202001010000 "$plugin"

  run "$PD" --force

  [ "$status" -eq 0 ]
  [ -f "$plugin" ]
}

@test "a listed cache goes" {
  mkdir -p "$HOME/.cache/uv/wheels"
  touch "$HOME/.cache/uv/wheels/a.whl"

  run "$PD" --force

  [ "$status" -eq 0 ]
  [ ! -e "$HOME/.cache/uv" ]
}
