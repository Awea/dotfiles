#!/usr/bin/env bats
# Tests of zsh/config.zsh. script gives the zsh a terminal, as a pane does.

# in_tty CMD: run the shell line CMD in a zsh with a terminal.
in_tty() {
  if script --version >/dev/null 2>&1; then
    script -qec "zsh -fc '$1'" /dev/null
  else
    script -q /dev/null zsh -fc "$1"
  fi
}

@test "ctrl+z does not stop the program in front of the terminal" {
  local config="$BATS_TEST_DIRNAME/../config.zsh"
  run in_tty "stty susp ^Z; stty -a"
  [[ "$output" == *"susp = ^Z"* ]]
  run in_tty "stty susp ^Z; DOTFILES=$BATS_TEST_DIRNAME/../.. source $config 2>/dev/null; stty -a"
  [[ "$output" == *"susp = <undef>"* ]]
}
