#!/usr/bin/env bats
# Tests of ~/.zshenv. A fake rex on PATH answers whoami with the session of REX_BLOCK.
# Run: ASDF_BATS_VERSION=1.8.2 bats zsh/test/
# shellcheck disable=SC2030,SC2031 # Each test sets its own env: bats runs each test in a subshell.

setup() {
  ENV="$BATS_TEST_DIRNAME/../zshenv.symlink"
  mkdir -p "$BATS_TEST_TMPDIR/bin"
  cat >"$BATS_TEST_TMPDIR/bin/rex" <<'SH'
#!/bin/sh
printf 'rex %s\n' "$*" >>"$BATS_TEST_TMPDIR/rex.log"
printf '{"session_id":"session:of-%s"}\n' "$REX_BLOCK"
SH
  chmod +x "$BATS_TEST_TMPDIR/bin/rex"
  export PATH="$BATS_TEST_TMPDIR/bin:$PATH"
  unset REX_SESSION REX_BLOCK
}

# shell SCRIPT: run SCRIPT in a zsh that sourced the zshenv.
shell() {
  zsh -f -c "source ${ENV@Q}; $1"
}

@test "a Rex terminal gets REX_SESSION from rex whoami, as Rex sets only REX_BLOCK" {
  export REX_BLOCK=block:b1
  run shell 'print -r -- $REX_SESSION; zsh -f -c "print -r -- \$REX_SESSION"'
  [ "$status" -eq 0 ]
  [ "$output" = $'session:of-block:b1\nsession:of-block:b1' ]
  grep -q -- '--autostart=false whoami --json' "$BATS_TEST_TMPDIR/rex.log"
}

@test "a REX_SESSION of the env stays, with no rex call" {
  export REX_BLOCK=block:b1 REX_SESSION=session:kept
  run shell 'print -r -- $REX_SESSION'
  [ "$output" = session:kept ]
  [ ! -e "$BATS_TEST_TMPDIR/rex.log" ]
}

@test "a shell out of Rex calls no rex" {
  run shell 'print -r -- "[$REX_SESSION]"'
  [ "$output" = "[]" ]
  [ ! -e "$BATS_TEST_TMPDIR/rex.log" ]
}

@test "a zsh -c job finds the programs of ~/.local/bin, after the asdf shims" {
  export HOME="$BATS_TEST_TMPDIR/home"
  mkdir -p "$HOME/.local/bin"
  printf '#!/bin/sh\necho claude-ok\n' >"$HOME/.local/bin/claude"
  chmod +x "$HOME/.local/bin/claude"
  export PATH="$BATS_TEST_TMPDIR/bin:/usr/bin:/bin"
  unset ASDF_DATA_DIR
  run shell 'claude; print -r -- ":$PATH:"'
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = claude-ok ]
  [[ ${lines[1]} == *":$HOME/.asdf/shims:$HOME/.local/bin:"* ]]
}
