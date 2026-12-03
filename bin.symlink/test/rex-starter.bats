#!/usr/bin/env bats
# Tests of rex-starter. REX_STARTER_TTY sends the record to a file in place of stdout, so
# that a test sees it apart from the output of the command. REX_BIN is a stub rex that logs
# each call to $LOG: a test sets REX_BLOCK and REX_SESSION, the block of the tab, to make
# the script name the tab.
# Run: bats bin.symlink/test/
# shellcheck disable=SC2030,SC2031 # Each test sets its own env: bats runs each test in a subshell.

setup() {
  RS="$BATS_TEST_DIRNAME/../rex-starter"
  OUT="$BATS_TEST_TMPDIR/tty"
  : >"$OUT"
  unset REX_STARTER_TTY
  # The env of the test run can be a Renux pane: no test renames a real tab.
  unset REX_BLOCK REX_SESSION REX_BIN_DIR
  LOG="$BATS_TEST_TMPDIR/log"
  : >"$LOG"
  # The stub answers for the block block:tab of the window window:w, with the label
  # $STUB_LABEL and $STUB_BLOCKS blocks in the window. STUB_FAIL=1 makes each call fail.
  export LOG STUB_LABEL=shop323-test STUB_BLOCKS=1 STUB_FAIL=""
  export REX_BIN="$BATS_TEST_TMPDIR/rex"
  cat >"$REX_BIN" <<'STUB'
#!/usr/bin/env bash
[ "$1 $2 $3" = "--autostart=false --timeout 2s" ] || { printf 'rex: no global flags\n' >&2; exit 1; }
shift 3
printf '%s\n' "$*" >>"$LOG"
[ -z "$STUB_FAIL" ] || { printf 'rex: no server\n' >&2; exit 1; }
case "$1 $2" in
  "api call") jq -cn --arg l "$STUB_LABEL" '{block: {block_id: "block:tab", label: $l, window_id: "window:w"}}' ;;
  "window inspect") jq -cn --argjson n "$STUB_BLOCKS" '{window_id: "window:w", layers: [{blocks: [range($n) | {block_id: "block:\(.)"}]}]}' ;;
esac
STUB
  chmod +x "$REX_BIN"
}

# in_tab: set the env that Rex gives to the command of a tab.
in_tab() {
  export REX_BLOCK=block:tab REX_SESSION=session:s
}

# msg_of FILE: the decoded msg of the record in FILE.
msg_of() {
  sed -n 's/.*:msg=\([A-Za-z0-9+\/=]*\).*/\1/p' "$1" | base64 -d
}

@test "writes a starter record, then runs the command" {
  REX_STARTER_TTY="$OUT" run "$RS" block:abc echo hi
  [ "$status" -eq 0 ]
  [ "$output" = hi ]
  [ "$(head -c 9 "$OUT" | od -An -c | tr -d ' ')" = '033]7501;id' ]
  grep -qF ';id=starter:state=idle:msg=' "$OUT"
  # shellcheck disable=SC1003 # the text 033\ of od, no escaped quote
  [ "$(tail -c 2 "$OUT" | od -An -c | tr -d ' ')" = '033\' ]
  [ "$(msg_of "$OUT")" = block:abc ]
}

@test "an empty block only runs the command" {
  REX_STARTER_TTY="$OUT" run "$RS" "" echo hi
  [ "$status" -eq 0 ]
  [ "$output" = hi ]
  [ ! -s "$OUT" ]
}

@test "a stdout that is not a terminal gets no record" {
  run "$RS" block:abc echo hi
  [ "$status" -eq 0 ]
  [ "$output" = hi ]
}

@test "removes control characters from the block" {
  REX_STARTER_TTY="$OUT" run "$RS" "$(printf 'block:a\tb\n')" true
  [ "$status" -eq 0 ]
  [ "$(msg_of "$OUT")" = block:ab ]
}

@test "keeps each word of the command and its exit code" {
  run "$RS" block:abc printf '%s|' "a b" -D
  [ "$status" -eq 0 ]
  [ "$output" = 'a b|-D|' ]
  run "$RS" block:abc sh -c 'exit 7'
  [ "$status" -eq 7 ]
}

@test "no command is a usage error" {
  run "$RS" block:abc
  [ "$status" -eq 2 ]
}

@test "names the tab after the label of its block" {
  in_tab
  run "$RS" block:abc echo hi
  [ "$status" -eq 0 ]
  [ "$output" = hi ]
  grep -qF 'session.describe_block {"session_id":"session:s","block_id":"block:tab"}' "$LOG"
  grep -qxF 'window inspect -s session:s window:w --json' "$LOG"
  grep -qxF 'window rename -s session:s window:w shop323-test' "$LOG"
}

@test "--name names the tab in place of the label" {
  in_tab
  run "$RS" --name "postgres :26481" block:abc echo hi
  [ "$status" -eq 0 ]
  [ "$output" = hi ]
  grep -qxF 'window rename -s session:s window:w postgres :26481' "$LOG"
  REX_STARTER_TTY="$OUT" run "$RS" --name x block:abc true
  [ "$(msg_of "$OUT")" = block:abc ]
}

@test "outside a Rex tab, names no tab" {
  run "$RS" block:abc echo hi
  [ "$status" -eq 0 ]
  [ ! -s "$LOG" ]
}

@test "a block with no label names no tab" {
  in_tab
  STUB_LABEL="" run "$RS" block:abc true
  [ "$status" -eq 0 ]
  ! grep -q '^window rename' "$LOG"
}

@test "a block that shares its tab with other blocks names no tab" {
  in_tab
  STUB_BLOCKS=2 run "$RS" block:abc true
  [ "$status" -eq 0 ]
  ! grep -q '^window rename' "$LOG"
}

@test "a failed rex call still runs the command" {
  in_tab
  STUB_FAIL=1 run "$RS" block:abc echo hi
  [ "$status" -eq 0 ]
  [[ "$output" == *"rex-starter: cannot name the tab"* ]]
  [[ "$output" == *hi ]]
}

@test "removes control characters from the name" {
  in_tab
  run "$RS" --name "$(printf 'dev\033]0;x\007 server')" block:abc true
  grep -qxF 'window rename -s session:s window:w dev]0;x server' "$LOG"
}

@test "REX_BIN_DIR gives the folder of rex" {
  in_tab
  mkdir "$BATS_TEST_TMPDIR/bin"
  mv "$REX_BIN" "$BATS_TEST_TMPDIR/bin/rex"
  unset REX_BIN
  REX_BIN_DIR="$BATS_TEST_TMPDIR/bin" run "$RS" block:abc true
  grep -qxF 'window rename -s session:s window:w shop323-test' "$LOG"
}

@test "--name with no value is a usage error" {
  run "$RS" --name
  [ "$status" -eq 2 ]
  run "$RS" --name x block:abc
  [ "$status" -eq 2 ]
}
