#!/usr/bin/env bats

bats_require_minimum_version 1.5.0

load helper

setup() {
  br_setup
  export PATH="$WRAP:$FAKES:$PATH"
}

# with_timeout ARGS...: run ARGS with a 5 s limit (gtimeout on macOS).
with_timeout() {
  if command -v timeout >/dev/null; then timeout 5 "$@"; else gtimeout 5 "$@"; fi
}

@test "in a board folder it adds the board MCP and settings before the caller args" {
  cd "$HOME/ws/alpha/db1"
  run claude -n x
  [ "$status" -eq 0 ]
  [ "$(cat "$FAKE_LOG")" = "--mcp-config=$BOARD_RESOURCES_HOME/alpha/mcp.json
--settings
$BOARD_RESOURCES_HOME/alpha/settings.json
-n
x" ]
}

@test "outside a board it adds nothing" {
  cd "$HOME"
  run claude -n x
  [ "$(cat "$FAKE_LOG")" = $'-n\nx' ]
}

@test "a board with no mcp.json gets only its settings" {
  cd "$HOME/ws/beta"
  run claude
  ! grep -q -- "--mcp-config" "$FAKE_LOG"
  grep -qx "$BOARD_RESOURCES_HOME/beta/settings.json" "$FAKE_LOG"
}

@test "a prompt argument gets the board flags" {
  cd "$HOME/ws/alpha"
  run claude "hello"
  grep -qx -- "--mcp-config=$BOARD_RESOURCES_HOME/alpha/mcp.json" "$FAKE_LOG"
  [ "$(tail -n 1 "$FAKE_LOG")" = hello ]
}

@test "a subcommand passes through unchanged" {
  cd "$HOME/ws/alpha"
  run claude mcp list
  [ "$(cat "$FAKE_LOG")" = $'mcp\nlist' ]
}

@test "--version passes through unchanged" {
  cd "$HOME/ws/alpha"
  run claude --version
  [ "$(cat "$FAKE_LOG")" = --version ]
}

@test "BOARD_RESOURCES_OFF=1 passes through unchanged" {
  cd "$HOME/ws/alpha"
  BOARD_RESOURCES_OFF=1 run claude -n x
  [ "$(cat "$FAKE_LOG")" = $'-n\nx' ]
}

@test "a caller --settings is kept and not doubled" {
  cd "$HOME/ws/alpha"
  run claude --settings '{}'
  [ "$(grep -c -- '--settings' "$FAKE_LOG")" -eq 1 ]
  grep -qx '{}' "$FAKE_LOG"
  grep -qx -- "--mcp-config=$BOARD_RESOURCES_HOME/alpha/mcp.json" "$FAKE_LOG"
}

@test "the wrapper folder twice on PATH does not loop" {
  cd "$HOME"
  PATH="$WRAP:$WRAP:$FAKES:$PATH" run with_timeout claude --version
  [ "$status" -eq 0 ]
  [ "$(cat "$FAKE_LOG")" = --version ]
}

@test "a symlink to the wrapper folder on PATH does not loop" {
  ln -s "$WRAP" "$HOME/wl"
  cd "$HOME"
  PATH="$HOME/wl:$WRAP:$FAKES:$PATH" run with_timeout "$HOME/wl/claude" --version
  [ "$status" -eq 0 ]
  [ "$(cat "$FAKE_LOG")" = --version ]
}

@test "no real claude on PATH: exit 127 with a message" {
  cd "$HOME"
  PATH="$WRAP:/usr/bin:/bin" run -127 claude --version
  [ "$status" -eq 127 ]
  [[ "$output" == *"no claude"* ]]
}

@test "a board with only mcp.json keeps a prompt as the prompt" {
  rm "$BOARD_RESOURCES_HOME/alpha/settings.json"
  cd "$HOME/ws/alpha"
  run claude "fix it" -p
  [ "$(cat "$FAKE_LOG")" = "--mcp-config=$BOARD_RESOURCES_HOME/alpha/mcp.json
fix it
-p" ]
}

# fake_direnv: a direnv on PATH that logs "direnv exec DIR" and runs the rest.
fake_direnv() {
  mkdir -p "$BATS_TEST_TMPDIR/direnv-bin"
  cat >"$BATS_TEST_TMPDIR/direnv-bin/direnv" <<'SH'
#!/usr/bin/env bash
# direnv 2.25 prints true or false, a newer direnv 0 for an allowed .envrc.
[ "$1" != status ] || { printf 'Found RC allowed %s\n' "${FAKE_DIRENV_ALLOWED:-true}"; exit 0; }
[ "$1" = exec ] || exit 9
[ "${FAKE_DIRENV_ALLOWED:-true}" = true ] || [ "${FAKE_DIRENV_ALLOWED:-true}" = 0 ] ||
  { echo "direnv: error .envrc is blocked" >&2; exit 1; }
printf 'direnv exec %s\n' "$2" >>"$FAKE_LOG"
shift 2
exec "$@"
SH
  chmod +x "$BATS_TEST_TMPDIR/direnv-bin/direnv"
  export PATH="$WRAP:$BATS_TEST_TMPDIR/direnv-bin:$FAKES:$PATH"
  unset DIRENV_DIR
}

@test "a board MCP file already in the args is not added again" {
  # Rex resumes a worker with the --mcp-config that dispatch.sh gave it.
  cd "$HOME/ws/alpha"
  run claude --resume x --mcp-config "$BOARD_RESOURCES_HOME/alpha/mcp.json"
  [ "$(grep -c -- "alpha/mcp.json" "$FAKE_LOG")" -eq 1 ]
  : >"$FAKE_LOG"
  run claude --resume x "--mcp-config=$BOARD_RESOURCES_HOME/alpha/mcp.json"
  [ "$(grep -c -- "alpha/mcp.json" "$FAKE_LOG")" -eq 1 ]
}

@test "a folder with .envrc runs claude through direnv exec" {
  # A claude that Rex resumes starts with no direnv env: its MCP tokens come from there.
  fake_direnv
  touch "$HOME/ws/beta/.envrc"
  cd "$HOME/ws/beta"
  run claude -n x
  [ "$status" -eq 0 ]
  [ "$(head -n 1 "$FAKE_LOG")" = "direnv exec $HOME/ws/beta" ]
  [ "$(tail -n 2 "$FAKE_LOG")" = $'-n\nx' ]
}

@test "direnv loaded for the folder: no direnv exec" {
  fake_direnv
  touch "$HOME/ws/beta/.envrc"
  cd "$HOME/ws/beta"
  DIRENV_DIR="-$HOME/ws/beta" run claude -n x
  [ -z "$(grep '^direnv exec' "$FAKE_LOG")" ]
}

@test "a linked worktree uses the .envrc of the main checkout" {
  # A new worktree has no direnv allow: dispatch.sh main_dir uses the main checkout too.
  fake_direnv
  git init -q "$HOME/main"
  git -C "$HOME/main" -c user.email=t@t -c user.name=t commit -q --allow-empty -m init
  git -C "$HOME/main" worktree add -q "$HOME/wt" -b wt
  touch "$HOME/main/.envrc"
  cd "$HOME/wt"
  run claude -n x
  [ "$(head -n 1 "$FAKE_LOG")" = "direnv exec $HOME/main" ]
}

@test "BOARD_RESOURCES_OFF=1 still gets direnv exec when direnv is not loaded" {
  fake_direnv
  touch "$HOME/ws/alpha/.envrc"
  cd "$HOME/ws/alpha"
  BOARD_RESOURCES_OFF=1 run claude -n x
  [ "$(cat "$FAKE_LOG")" = "direnv exec $HOME/ws/alpha"$'\n-n\nx' ]
}

@test "no direnv on PATH: the real claude runs" {
  touch "$HOME/ws/beta/.envrc"
  cd "$HOME/ws/beta"
  unset DIRENV_DIR
  # A PATH with the tools of the wrapper and no direnv (the host can have /usr/bin/direnv).
  local tools="$BATS_TEST_TMPDIR/tools" t
  mkdir -p "$tools"
  for t in bash env git dirname basename readlink cat grep sed awk jq mkdir; do
    ln -s "$(command -v "$t")" "$tools/$t"
  done
  PATH="$WRAP:$FAKES:$tools" run claude -n x
  [ "$status" -eq 0 ]
  [ -z "$(grep '^direnv exec' "$FAKE_LOG")" ]
  grep -qx -- -n "$FAKE_LOG"
}

@test "a blocked .envrc: claude runs with no direnv exec" {
  # direnv exec refuses a blocked .envrc, and claude would not start.
  fake_direnv
  touch "$HOME/ws/beta/.envrc"
  cd "$HOME/ws/beta"
  FAKE_DIRENV_ALLOWED=false run claude -n x
  [ "$status" -eq 0 ]
  [ -z "$(grep '^direnv exec' "$FAKE_LOG")" ]
  [ "$(tail -n 2 "$FAKE_LOG")" = $'-n\nx' ]
}

@test "an allowed .envrc of a newer direnv (status 0) gets direnv exec" {
  fake_direnv
  touch "$HOME/ws/beta/.envrc"
  cd "$HOME/ws/beta"
  FAKE_DIRENV_ALLOWED=0 run claude -n x
  [ "$(head -n 1 "$FAKE_LOG")" = "direnv exec $HOME/ws/beta" ]
}

@test "a resumed read worker gets no board file" {
  # A read worker has only the forge servers of its board, in its own file, or no MCP file:
  # the board values of its --settings env tell that the board flags are given already.
  cd "$HOME/ws/alpha"
  run claude --resume x --settings '{"env":{"BOARD_RESOURCES_OFF":"1"}}' --mcp-config /x/r-mcp.json
  [ -z "$(grep -- "alpha/mcp.json" "$FAKE_LOG")" ]
  [ -z "$(grep -- "alpha/settings.json" "$FAKE_LOG")" ]
  grep -qx /x/r-mcp.json "$FAKE_LOG"
  : >"$FAKE_LOG"
  run claude --resume x --settings '{"env":{"BOARD_RESOURCES_OFF":"1"}}'
  [ -z "$(grep -- "--mcp-config" "$FAKE_LOG")" ]
  # A laptop worker gets its settings as a file: its resume command stays short for Rex.
  printf '{"env":{"BOARD_RESOURCES_OFF":"1"}}\n' >"$BATS_TEST_TMPDIR/s.json"
  : >"$FAKE_LOG"
  run claude --resume x --settings "$BATS_TEST_TMPDIR/s.json" --mcp-config /x/r-mcp.json
  [ -z "$(grep -- "alpha/mcp.json" "$FAKE_LOG")" ]
  [ -z "$(grep -- "alpha/settings.json" "$FAKE_LOG")" ]
  grep -qx /x/r-mcp.json "$FAKE_LOG"
}
