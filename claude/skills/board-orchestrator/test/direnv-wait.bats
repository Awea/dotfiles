#!/usr/bin/env bats
# direnv-wait.sh: the worker tab waits until direnv allows the .envrc, then runs the worker.

bats_require_minimum_version 1.5.0
load helper

setup() {
  base_setup
  DIR="$BATS_TEST_TMPDIR/repo"
  mkdir -p "$DIR" "$HOME/.local/bin"
  printf 'use flake\n' >"$DIR/.envrc"
  # lib.sh puts ~/.local/bin before /usr/bin: the fake direnv goes there. Its status
  # reads the allowed value in the file allowed. Its exec logs the call and runs the
  # command after DIR.
  cat >"$HOME/.local/bin/direnv" <<EOS
#!/usr/bin/env bash
if [ "\$1" = status ]; then
  printf 'Found RC allowed %s\n' "\$(cat "$BATS_TEST_TMPDIR/allowed")"
  exit 0
fi
printf 'direnv %s\n' "\$*" >>"$FAKE_LOG"
shift 2
exec "\$@"
EOS
  chmod +x "$HOME/.local/bin/direnv"
  export DIRENV_WAIT_EVERY=0.1
}

@test "an allowed .envrc runs the command at once with direnv exec" {
  printf 'true\n' >"$BATS_TEST_TMPDIR/allowed"
  run bash "$SKILL_DIR/direnv-wait.sh" "$DIR" "$BATS_TEST_TMPDIR/wait.log" -- echo started
  [ "$status" -eq 0 ]
  [ "$output" = started ]
  [ -n "$(calls "^direnv exec $DIR echo started$")" ]
  [[ "$(head -n 1 "$BATS_TEST_TMPDIR/wait.log")" == "direnv-wait: pid "[0-9]*" wait for direnv allow $DIR" ]]
  [ "$(tail -n 1 "$BATS_TEST_TMPDIR/wait.log")" = "direnv-wait: exit 0" ]
}

@test "a blocked .envrc shows the allow command and runs the command after the allow" {
  printf 'false\n' >"$BATS_TEST_TMPDIR/allowed"
  (sleep 0.5 && printf '0\n' >"$BATS_TEST_TMPDIR/allowed") &
  run bash "$SKILL_DIR/direnv-wait.sh" "$DIR" "$BATS_TEST_TMPDIR/wait.log" -- echo started
  [ "$status" -eq 0 ]
  [[ "$output" == *"direnv blocks $DIR/.envrc"* ]]
  [[ "$output" == *"direnv allow $DIR"* ]]
  [ "${lines[-1]}" = started ]
  [ -n "$(calls "^direnv exec $DIR echo started$")" ]
}

@test "envrc_blocked reads the old and the new direnv status values" {
  source "$SKILL_DIR/lib.sh"
  for v in false 1 2; do
    printf '%s\n' "$v" >"$BATS_TEST_TMPDIR/allowed"
    envrc_blocked "$DIR"
  done
  for v in true 0; do
    printf '%s\n' "$v" >"$BATS_TEST_TMPDIR/allowed"
    if envrc_blocked "$DIR"; then false; fi
  done
  rm "$DIR/.envrc"
  printf 'false\n' >"$BATS_TEST_TMPDIR/allowed"
  if envrc_blocked "$DIR"; then false; fi
}
