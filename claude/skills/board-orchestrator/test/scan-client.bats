#!/usr/bin/env bats
# board-scan.sh cards, card, find, like, due and start: the client of the scan socket of the
# switchboard service. A fake service (fake-switchboard.pl) answers in the test folder.

bats_require_minimum_version 1.5.0
load helper

setup() {
  base_setup
  export OBSIDIAN_VAULT_PATH="$BATS_TEST_TMPDIR/vault"
  mkdir -p "$OBSIDIAN_VAULT_PATH/Boards"
  unset BOARD_SCAN_NOW BOARD_SCAN_CHAIN BOARD_SCAN_WAIT
  fake_scan
}

teardown() { stop_scan; }

scan() { run --separate-stderr bash "$SKILL_DIR/board-scan.sh" "$@"; }

# request FILTER: FILTER (jq) of the last request of the fake service, with sorted keys.
request() { scan_requests | tail -n 1 | jq -cS "$1"; }

@test "each scan kind sends its board, its args, now and chain to the service" {
  printf '{"done":0}\n' >"$FAKE_SCAN_DIR/cards.out"
  BOARD_SCAN_NOW="2026-12-03 10:00" scan cards main
  [ "$status" -eq 0 ]
  [ "$(request '[.v, .scan, .board, .args, .now, .chain, has("inputs")]')" = '[1,"cards","main",[],"2026-12-03 10:00",true,false]' ]
  : >"$FAKE_SCAN_DIR/card.out"
  BOARD_SCAN_NOW="2026-12-03 10:00" scan card main ''
  [ "$(request '[.scan, .args]')" = '["card",[""]]' ]
  : >"$FAKE_SCAN_DIR/find.out"
  BOARD_SCAN_NOW="2026-12-03 10:00" scan find main 'a "quoted" text'
  [ "$(request '[.scan, .args]')" = '["find",["a \"quoted\" text"]]' ]
  : >"$FAKE_SCAN_DIR/like.out"
  BOARD_SCAN_NOW="2026-12-03 10:00" scan like main 'New card' 'Answer: x'
  [ "$(request '[.scan, .args]')" = '["like",["New card","Answer: x"]]' ]
  BOARD_SCAN_NOW="2026-12-03 10:00" scan like main '-x' '--'
  [ "$status" -eq 0 ]
  [ "$(request '.args')" = '["-x","--"]' ]
  : >"$FAKE_SCAN_DIR/due.out"
  BOARD_SCAN_NOW="2026-12-03 10:00" scan due main 'One' 'Two'
  [ "$(request '[.scan, .board, .args]')" = '["due","main",["One","Two"]]' ]
}

@test "the request gives the local time as now when BOARD_SCAN_NOW is not set" {
  : >"$FAKE_SCAN_DIR/cards.out"
  scan cards main
  [ "$status" -eq 0 ]
  [[ "$(scan_requests | tail -n 1 | jq -r .now)" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}\ [0-9]{2}:[0-9]{2}$ ]]
}

@test "due sends chain false with BOARD_SCAN_CHAIN=off" {
  : >"$FAKE_SCAN_DIR/due.out"
  BOARD_SCAN_CHAIN=off scan due main One
  [ "$status" -eq 0 ]
  [ "$(request .chain)" = false ]
}

@test "the client prints the out and err text of the answer as they are, and exits with its code" {
  printf 'line «one» 🟢\n\tand a tab "q" \\ end' >"$FAKE_SCAN_DIR/card.out"
  printf 'board-scan: 2 cards under other headings: Ideas\n\n' >"$FAKE_SCAN_DIR/card.err"
  echo 3 >"$FAKE_SCAN_DIR/card.exit"
  # Bats cuts the last line ends of output: compare the bytes of files.
  run bash -c 'bash "$1/board-scan.sh" card main x >"$2/out" 2>"$2/err"' _ "$SKILL_DIR" "$BATS_TEST_TMPDIR"
  [ "$status" -eq 3 ]
  cmp "$FAKE_SCAN_DIR/card.out" "$BATS_TEST_TMPDIR/out"
  cmp "$FAKE_SCAN_DIR/card.err" "$BATS_TEST_TMPDIR/err"
}

@test "a usage error of the service gives exit 2 and its stderr line" {
  printf 'usage: board-scan.sh card BOARD TEXT\n' >"$FAKE_SCAN_DIR/card.err"
  echo 2 >"$FAKE_SCAN_DIR/card.exit"
  scan card main
  [ "$status" -eq 2 ]
  [ "$(request .args)" = '[]' ]
  [ "$stderr" = 'usage: board-scan.sh card BOARD TEXT' ]
}

@test "no service on the socket gives the does not answer line and exit 2" {
  stop_scan
  scan cards main
  [ "$status" -eq 2 ]
  [ -z "$output" ]
  [ "$stderr" = "board-scan: the switchboard service does not answer on $SWITCHBOARD_SOCKET." ]
}

@test "a service that closes with no line, or sends nothing in BOARD_SCAN_WAIT seconds, does not answer" {
  printf '\n' >"$FAKE_SCAN_DIR/cards.json"
  scan cards main
  [ "$status" -eq 2 ]
  [ "$stderr" = "board-scan: the switchboard service does not answer on $SWITCHBOARD_SOCKET." ]
  printf 'HANG\n' >"$FAKE_SCAN_DIR/cards.json"
  BOARD_SCAN_WAIT=1 scan cards main
  [ "$status" -eq 2 ]
  [ "$stderr" = "board-scan: the switchboard service does not answer on $SWITCHBOARD_SOCKET." ]
}

@test "an error answer of the service gives its error and exit 2" {
  printf '{"v":1,"error":"bad scan"}\n' >"$FAKE_SCAN_DIR/cards.json"
  scan cards main
  [ "$status" -eq 2 ]
  [ "$stderr" = 'board-scan: the switchboard service gives the error: bad scan.' ]
  local bad
  for bad in '{"v":1,"out":"x"}' '{"v":1,"exit":256,"out":"x"}' '{"v":1,"exit":true,"out":"x"}'; do
    printf '%s\n' "$bad" >"$FAKE_SCAN_DIR/cards.json"
    scan cards main
    [ "$status" -eq 2 ]
    [ -z "$output" ]
    [ "$stderr" = "board-scan: the switchboard service gives a bad answer on $SWITCHBOARD_SOCKET." ]
  done
}

# A fake dispatch.sh: it logs its args, prints $D/<cmd>.out and $D/<cmd>.err, and exits with
# $D/<cmd>.code (0 when there is no such file).
fake_dispatch() {
  D="$BATS_TEST_TMPDIR/d"
  mkdir -p "$D"
  cat >"$BATS_TEST_TMPDIR/fake-dispatch" <<'FAKE'
#!/usr/bin/env bash
d="$(dirname "$0")/d"
printf '%s\n' "$*" >>"$d/args.log"
[ ! -f "$d/$1.out" ] || cat "$d/$1.out"
[ ! -f "$d/$1.err" ] || cat "$d/$1.err" >&2
exit "$(cat "$d/$1.code" 2>/dev/null || echo 0)"
FAKE
  export BOARD_SCAN_DISPATCH="$BATS_TEST_TMPDIR/fake-dispatch"
}

@test "start sends the reads of dispatch.sh, the rules and the inbox, and prints the sections of the answer" {
  fake_dispatch
  printf '{"from":"x","title_line":"- [ ] **Q**"}\n' >"$D/queue.out"
  printf 'Triage of main is due.\n' >"$D/triage-check.out"
  printf '{"name":"w1","mode":"task"}\n' >"$D/workers.out"
  printf 'dispatch: no state.\nsecond line\n' >"$D/resumable.err"
  echo 1 >"$D/resumable.code"
  echo 3 >"$D/chain.code"
  printf -- '---\n---\n## Section 0 — Rules\nKeep it.\n' >"$OBSIDIAN_VAULT_PATH/_CLAUDE.md"
  mkdir -p "$OBSIDIAN_VAULT_PATH/_inbox"
  printf 'Buy milk\n' >"$OBSIDIAN_VAULT_PATH/_inbox/2026-12-03-100000.md"
  printf '== Rules ==\nKeep it.\n\n' >"$FAKE_SCAN_DIR/start.out"
  BOARD_SCAN_NOW="2026-12-03 10:00" scan start main
  [ "$status" -eq 0 ]
  [ "$output" = "$(printf '== Rules ==\nKeep it.')" ]
  [ "$(sort "$D/args.log" | paste -sd '|' -)" = 'chain show main|queue|resumable main|triage-check main|workers main' ]
  [ "$(request '[.scan, .board, .args, .now]')" = '["start","main",[],"2026-12-03 10:00"]' ]
  [ "$(request '.inputs.queue')" = '{"fail":"","out":"{\"from\":\"x\",\"title_line\":\"- [ ] **Q**\"}\n"}' ]
  [ "$(request '.inputs."triage-check"')" = '{"fail":"","out":"Triage of main is due.\n"}' ]
  [ "$(request '.inputs.workers')" = '{"fail":"","out":"{\"name\":\"w1\",\"mode\":\"task\"}\n"}' ]
  [ "$(request '.inputs.resumable')" = '{"fail":"dispatch: no state.\n","out":""}' ]
  [ "$(request '.inputs.chain')" = '{"fail":"dispatch.sh chain failed\n","out":""}' ]
  [ "$(request '.inputs.rules')" = '"## Section 0 — Rules\nKeep it.\n"' ]
  [ "$(request '.inputs.inbox | split("\n") | .[0] | fromjson | [.file, .text]')" = '["_inbox/2026-12-03-100000.md","Buy milk\n"]' ]
}

@test "a missing or bad start inputs file gives exit 2 and sends no request" {
  local f
  printf '[]\n' >"$BATS_TEST_TMPDIR/list.json"
  for f in "$BATS_TEST_TMPDIR/none.json" "$BATS_TEST_TMPDIR/list.json"; do
    run --separate-stderr env BOARD_SCAN_INPUTS="$f" bash -c 'source "$1/term.sh"; switchboard_scan start main' _ "$SKILL_DIR"
    [ "$status" -eq 2 ]
    [ "$stderr" = "board-scan: no start inputs in $f." ]
  done
  [ -z "$(scan_requests)" ]
}

@test "start gives the exit 2 and the stderr line of the service for a missing board" {
  fake_dispatch
  printf 'board-scan: no board gone in /v/Boards.\n' >"$FAKE_SCAN_DIR/start.err"
  echo 2 >"$FAKE_SCAN_DIR/start.exit"
  scan start gone
  [ "$status" -eq 2 ]
  [ "$stderr" = 'board-scan: no board gone in /v/Boards.' ]
}

@test "board-scan.sh has no card parse, due rule or duplicate score of its own" {
  ! grep -qE 'like_matches|card_of|keys_of' "$SKILL_DIR/board-scan.sh"
}
