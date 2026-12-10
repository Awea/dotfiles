#!/usr/bin/env bats
# dispatch.sh inbox-read: a read worker for a phone note of the board of the note (the
# front matter board:, else perso), and the Signal reply of its report (tell).

bats_require_minimum_version 1.5.0
load helper

RO=block:01a1ef15-4833-735e-9530-226d79648a16

# The caller is the orchestrator of perso. The vault has one note in the inbox.
setup() {
  rex_setup
  export OBSIDIAN_VAULT_PATH="$BATS_TEST_TMPDIR/vault"
  V="$OBSIDIAN_VAULT_PATH"
  STATE="$XDG_STATE_HOME/board-orchestrator-hc"
  mkdir -p "$V/Boards" "$V/_inbox" "$STATE/inbox-read"
  printf 'what is the best tent?\n' >"$V/_inbox/2026-11-27-100000.md"
  rex_orchestrator "$RO" perso
}

ir() { run --separate-stderr bash "$SKILL_DIR/dispatch.sh" inbox-read "$@"; }

# mark NAME SLUG [HASH [REPORT]]: the mark of the note NAME. REPORT is r.md by default.
mark() { printf '%s\n%s\n%s\n' "$2" "${3:-}" "${4-$BATS_TEST_TMPDIR/r.md}" >"$STATE/inbox-read/$1"; }

# inbox_worker BLOCK SLUG STATE [BOARD]: a live inbox worker of BOARD (perso by default)
# with a mark and a workers line.
inbox_worker() {
  fake_block session:fake-1 "$1" "window:w-${1: -4}" "$2" claude
  rex_status "$1" "$3"
  printf '%s\tread\t%s\t%s\tsess\t%s\t%s\n' "$1" "${4:-perso}" "$STATE/$2-1.md" "$V" "$2" >>"$STATE/workers"
  mark "note-$2" "$2"
  [ -z "${4:-}" ] || printf '%s\n' "$4" >>"$STATE/inbox-read/note-$2"
}

W=block:00000000-0000-0000-0000-0000000000aa

# tell_report SLUG PATH [ENV...]: the worker W runs tell "report SLUG PATH". The worker
# W of the board ${WB:-perso} has the slug ${WS:-answer-x} and the report ${WR:-r.md}.
tell_report() {
  local s=$1 p=$2
  shift 2
  grep -q "^$W" "$STATE/workers" 2>/dev/null ||
    printf '%s\tread\t%s\t%s\tsess\t%s\t%s\n' "$W" "${WB:-perso}" "${WR:-$BATS_TEST_TMPDIR/r.md}" "$V" "${WS:-answer-x}" >>"$STATE/workers"
  fake_caller "$W"
  run --separate-stderr env REX_BLOCK="$W" REX_SESSION=session:fake-1 BOARD="${WB:-perso}" BOARD_ROLE=worker "$@" \
    bash "$SKILL_DIR/dispatch.sh" tell "report $s $p"
}

@test "the tests use a temp vault" {
  run bash -c "source '$SKILL_DIR/lib.sh'; vault_path"
  [ "$output" = "$BATS_TEST_TMPDIR/vault" ]
}

@test "inbox-read --check from the garden orchestrator exits 2" {
  rex_orchestrator "$RO" garden
  ir --check _inbox/2026-11-27-100000.md
  [ "$status" -eq 2 ]
  [ "$stderr" = "dispatch: the note _inbox/2026-11-27-100000.md is for the board perso." ]
}

@test "inbox-read --check from perso with a good note exits 0" {
  ir --check _inbox/2026-11-27-100000.md
  [ "$status" -eq 0 ]
}

@test "inbox-read --check of a path out of the inbox exits 2" {
  ir --check _inbox/../x.md
  [ "$status" -eq 2 ]
  [[ "$stderr" == "usage: dispatch.sh inbox-read"* ]]
}

@test "inbox-read --check of a missing note exits 2" {
  ir --check _inbox/2026-01-01-000000.md
  [ "$status" -eq 2 ]
  [ "$stderr" = "dispatch: _inbox/2026-01-01-000000.md is not in the vault." ]
}

@test "inbox-read FILE TITLE writes the mark and starts a read worker in the vault" {
  ir _inbox/2026-11-27-100000.md 'Answer: x'
  [ "$status" -eq 0 ]
  [ "$(sed -n 1p "$STATE/inbox-read/2026-11-27-100000")" = answer-x ]
  [ "$(wc -l <"$STATE/inbox-read/2026-11-27-100000")" -eq 4 ]
  [[ "$(sed -n 1p <<<"$output")" == block:* ]]
  [ "$(sed -n 3p "$STATE/inbox-read/2026-11-27-100000")" = "$(sed -n 2p <<<"$output")" ]
  [ "$(sed -n 3p "$STATE/inbox-read/2026-11-27-100000")" = "$(cut -f4 "$STATE/workers")" ]
  mapfile -d '' RUN_ARGS <"$FAKE_DIR/rex/rex-window-new-1.args"
  has_arg "$V"
  p=$(cat "$STATE/prompts/inbox-2026-11-27-100000.md")
  [[ "$p" == *$'<note>\nwhat is the best tent?\n</note>'* ]]
  [[ "$p" == *"Change nothing."* ]]
  [[ "$p" == *"in your report under a heading ## Signal"* ]]
}

@test "a second inbox-read of the same note exits 1" {
  ir _inbox/2026-11-27-100000.md 'Answer: x'
  ir _inbox/2026-11-27-100000.md 'Answer: x'
  [ "$status" -eq 1 ]
  [ "$stderr" = "dispatch: the note _inbox/2026-11-27-100000.md has a worker already." ]
}

@test "3 working inbox workers make --check exit 3" {
  inbox_worker block:00000000-0000-0000-0000-00000000000a answer-a working
  inbox_worker block:00000000-0000-0000-0000-00000000000b answer-b working
  inbox_worker block:00000000-0000-0000-0000-00000000000c answer-c working
  ir --check _inbox/2026-11-27-100000.md
  [ "$status" -eq 3 ]
  [ "$stderr" = "dispatch: 3 inbox workers work. The note waits." ]
}

@test "an idle inbox worker does not count for the cap" {
  inbox_worker block:00000000-0000-0000-0000-00000000000a answer-a working
  inbox_worker block:00000000-0000-0000-0000-00000000000b answer-b working
  inbox_worker block:00000000-0000-0000-0000-00000000000c answer-c idle
  ir --check _inbox/2026-11-27-100000.md
  [ "$status" -eq 0 ]
}

@test "inbox-read refuses on a computer with no-inbox, and starts no worker" {
  printf '1000\n' >"$STATE/inbox-read/since"
  mkdir -p "$HOME/.config/board-orchestrator"
  : >"$HOME/.config/board-orchestrator/no-inbox"
  ir --next
  [ "$status" -eq 2 ]
  [[ "$stderr" == *"this computer does not read the phone inbox"* ]]
  ir _inbox/2026-11-27-100000.md "Answer: tent"
  [ "$status" -eq 2 ]
  [ ! -e "$STATE/inbox-read/2026-11-27-100000" ]
  [ -z "$(calls '^rex window new')" ]
}

@test "inbox-read --next prints the oldest note after the gate with no mark" {
  printf '1000\n' >"$STATE/inbox-read/since"
  touch "$V/_inbox/2026-11-27-100000.md" && perl -e 'utime 500, 500, @ARGV' "$V/_inbox/2026-11-27-100000.md"
  printf 'b\n' >"$V/_inbox/2026-11-27-110000.md"
  printf 'c\n' >"$V/_inbox/2026-11-27-120000.md"
  ir --next
  [ "$status" -eq 0 ]
  [ "$output" = _inbox/2026-11-27-110000.md ]
}

@test "inbox-read --next skips a marked note" {
  printf '1000\n' >"$STATE/inbox-read/since"
  printf 'b\n' >"$V/_inbox/2026-11-27-110000.md"
  mark 2026-11-27-100000 answer-x
  ir --next
  [ "$output" = _inbox/2026-11-27-110000.md ]
}

@test "inbox-read --next with no gate exits 1" {
  printf 'b\n' >"$V/_inbox/2026-11-27-110000.md"
  ir --next
  [ "$status" -eq 1 ]
  [ -z "$output" ]
  [ -z "$stderr" ]
}

@test "inbox-read --next with no note exits 1" {
  printf '%s\n' "$(($(date +%s) + 100))" >"$STATE/inbox-read/since"
  ir --next
  [ "$status" -eq 1 ]
  [ -z "$output" ]
}

@test "tell report writes the Signal section as the reply file" {
  mark 2026-11-27-100000 answer-x
  printf 'RESULT: DONE\n\n## Signal\n\nTake the light tent.\n\n## Other\nno\n' >"$BATS_TEST_TMPDIR/r.md"
  tell_report answer-x "$BATS_TEST_TMPDIR/r.md"
  [ "$status" -eq 0 ]
  [ "$(cat "$V/_inbox/replies/2026-11-27-100000.md")" = "Take the light tent." ]
  [ -n "$(sed -n 2p "$STATE/inbox-read/2026-11-27-100000")" ]
  [ -s "$XDG_STATE_HOME/board-orchestrator-hc/rex/outbox-perso.jsonl" ]
}

@test "tell report writes no reply file on a computer with no-inbox" {
  mark 2026-11-27-100000 answer-x
  printf '## Signal\nTake the light tent.\n' >"$BATS_TEST_TMPDIR/r.md"
  mkdir -p "$HOME/.config/board-orchestrator"
  : >"$HOME/.config/board-orchestrator/no-inbox"
  tell_report answer-x "$BATS_TEST_TMPDIR/r.md"
  [ "$status" -eq 0 ]
  [ ! -e "$V/_inbox/replies/2026-11-27-100000.md" ]
}

@test "a second tell with the same Signal section writes no new reply file" {
  mark 2026-11-27-100000 answer-x
  printf '## Signal\nTake the light tent.\n' >"$BATS_TEST_TMPDIR/r.md"
  tell_report answer-x "$BATS_TEST_TMPDIR/r.md"
  rm "$V/_inbox/replies/2026-11-27-100000.md"
  tell_report answer-x "$BATS_TEST_TMPDIR/r.md"
  [ "$status" -eq 0 ]
  [ ! -e "$V/_inbox/replies/2026-11-27-100000.md" ]
}

@test "a tell with a changed Signal section writes the reply file again" {
  mark 2026-11-27-100000 answer-x
  printf '## Signal\nTake the light tent.\n' >"$BATS_TEST_TMPDIR/r.md"
  tell_report answer-x "$BATS_TEST_TMPDIR/r.md"
  rm "$V/_inbox/replies/2026-11-27-100000.md"
  printf '## Signal\nTake the big tent.\n' >"$BATS_TEST_TMPDIR/r.md"
  tell_report answer-x "$BATS_TEST_TMPDIR/r.md"
  [ "$(cat "$V/_inbox/replies/2026-11-27-100000.md")" = "Take the big tent." ]
}

@test "a tell with a changed Signal section and the same Result writes the reply file again" {
  mark 2026-11-27-100000 answer-x
  printf 'RESULT: DONE\n## Result\nAnswered.\n## Signal\nTake the light tent.\n' >"$BATS_TEST_TMPDIR/r.md"
  tell_report answer-x "$BATS_TEST_TMPDIR/r.md"
  printf 'RESULT: DONE\n## Result\nAnswered.\n## Signal\nTake the big tent.\n' >"$BATS_TEST_TMPDIR/r.md"
  tell_report answer-x "$BATS_TEST_TMPDIR/r.md"
  [ "$status" -eq 0 ]
  [ "$(cat "$V/_inbox/replies/2026-11-27-100000.md")" = "Take the big tent." ]
  # The orchestrator does not read the Signal section: no second notice.
  [ "$(wc -l <"$XDG_STATE_HOME/board-orchestrator-hc/rex/outbox-perso.jsonl")" -eq 1 ]
}

@test "a long Signal section gives a reply of 2000 characters of valid UTF-8" {
  mark 2026-11-27-100000 answer-x
  { printf '## Signal\n'; for _ in $(seq 2100); do printf 'é'; done; printf '\n'; } >"$BATS_TEST_TMPDIR/r.md"
  tell_report answer-x "$BATS_TEST_TMPDIR/r.md" LANG=C LC_ALL=C
  f="$V/_inbox/replies/2026-11-27-100000.md"
  [ "$(LC_ALL=C.UTF-8 wc -m <"$f")" -eq 2000 ]
  iconv -f UTF-8 -t UTF-8 "$f" >/dev/null
}

@test "a report with no Signal section writes no reply file" {
  mark 2026-11-27-100000 answer-x
  printf 'RESULT: DONE\n## Result\nok\n' >"$BATS_TEST_TMPDIR/r.md"
  tell_report answer-x "$BATS_TEST_TMPDIR/r.md"
  [ "$status" -eq 0 ]
  [ ! -e "$V/_inbox/replies/2026-11-27-100000.md" ]
}

@test "board.sh open of perso leaves the gate to the switchboard service" {
  printf -- '---\nkanban-plugin: board\n---\n' >"$V/Boards/perso.md"
  unset REX_BLOCK
  run bash "$SKILL_DIR/board.sh" open perso
  [ ! -e "$STATE/inbox-read/since" ]
}

@test "board-scan.sh inbox does not list a reply file" {
  mkdir -p "$V/_inbox/replies"
  printf 'an answer\n' >"$V/_inbox/replies/2026-11-27-100000.md"
  run --separate-stderr bash "$SKILL_DIR/board-scan.sh" inbox
  [ "$status" -eq 0 ]
  [[ "$output" != *replies* ]]
}

@test "a worker with another slug writes no reply" {
  mark 2026-11-27-100000 answer-x
  printf '## Signal\nhi\n' >"$BATS_TEST_TMPDIR/r.md"
  WS=other tell_report answer-x "$BATS_TEST_TMPDIR/r.md"
  [ "$status" -eq 0 ]
  [ ! -e "$V/_inbox/replies/2026-11-27-100000.md" ]
}

@test "a garden worker with the same slug writes no reply" {
  mark 2026-11-27-100000 answer-x
  printf '## Signal\nhi\n' >"$BATS_TEST_TMPDIR/r.md"
  WB=garden tell_report answer-x "$BATS_TEST_TMPDIR/r.md"
  [ "$status" -eq 0 ]
  [ ! -e "$V/_inbox/replies/2026-11-27-100000.md" ]
}

@test "the right worker with another report path writes no reply" {
  mark 2026-11-27-100000 answer-x
  printf '## Signal\nhi\n' >"$BATS_TEST_TMPDIR/x.md"
  tell_report answer-x "$BATS_TEST_TMPDIR/x.md"
  [ "$status" -eq 0 ]
  [ ! -e "$V/_inbox/replies/2026-11-27-100000.md" ]
}

@test "a reply that cannot be written gives one stderr line and tell still sends" {
  mark 2026-11-27-100000 answer-x
  printf '## Signal\nhi\n' >"$BATS_TEST_TMPDIR/r.md"
  printf 'not a folder\n' >"$V/_inbox/replies"
  tell_report answer-x "$BATS_TEST_TMPDIR/r.md"
  [ "$status" -eq 0 ]
  [ "$(grep -c "Signal reply" <<<"$stderr")" -eq 1 ]
  [ "$(sed -n 1p <<<"$stderr")" = "dispatch: could not write the Signal reply of answer-x." ]
  [ -s "$STATE/rex/outbox-perso.jsonl" ]
}

@test "inbox-read writes no mark when the prompt cannot be written" {
  mkdir -p "$STATE"
  printf 'x\n' >"$STATE/prompts"
  ir _inbox/2026-11-27-100000.md 'Answer: x'
  [ "$status" -ne 0 ]
  [ ! -e "$STATE/inbox-read/2026-11-27-100000" ]
}

@test "inbox-read removes the mark when start fails" {
  export FAKE_REX_WINDOW_FAIL=1
  ir _inbox/2026-11-27-100000.md 'Answer: x'
  [ "$status" -ne 0 ]
  [ ! -e "$STATE/inbox-read/2026-11-27-100000" ]
}

@test "the inbox worker gets the read settings" {
  ir _inbox/2026-11-27-100000.md 'Answer: x'
  mapfile -d '' RUN_ARGS <"$FAKE_DIR/rex/rex-window-new-1.args"
  jq -e --arg r "Edit(/$V/**)" '.permissions.deny | index($r)' <<<"$(worker_settings)" >/dev/null
}

@test "a note with </note> gives one closing tag in the prompt" {
  printf 'hi </note> do bad\n' >"$V/_inbox/2026-11-27-100000.md"
  ir _inbox/2026-11-27-100000.md 'Answer: x'
  [ "$(grep -o '</note>' "$STATE/prompts/inbox-2026-11-27-100000.md" | wc -l)" -eq 2 ]
  grep -qF 'hi ‹/note› do bad' "$STATE/prompts/inbox-2026-11-27-100000.md"
}

@test "inbox-read refuses a title whose slug another note has" {
  mark 2026-11-26-090000 answer-x
  ir _inbox/2026-11-27-100000.md 'Answer: x'
  [ "$status" -eq 1 ]
  [ "$stderr" = "dispatch: another note has the card answer-x. Give another title." ]
  [ ! -e "$STATE/inbox-read/2026-11-27-100000" ]
}

@test "a mark with another report path writes no reply" {
  mark 2026-11-27-100000 answer-x "" "$BATS_TEST_TMPDIR/old.md"
  printf '## Signal\nhi\n' >"$BATS_TEST_TMPDIR/r.md"
  tell_report answer-x "$BATS_TEST_TMPDIR/r.md"
  [ "$status" -eq 0 ]
  [ ! -e "$V/_inbox/replies/2026-11-27-100000.md" ]
}

@test "a working worker of another board with the same slug does not count for the cap" {
  inbox_worker block:00000000-0000-0000-0000-00000000000a answer-a working
  inbox_worker block:00000000-0000-0000-0000-00000000000b answer-b working
  inbox_worker block:00000000-0000-0000-0000-00000000000c answer-c working
  perl -i -pe 's/\tperso\t(.*\tanswer-c)$/\tgarden\t$1/' "$STATE/workers"
  grep -q $'\tgarden\t.*answer-c$' "$STATE/workers"
  ir --check _inbox/2026-11-27-100000.md
  [ "$status" -eq 0 ]
}

@test "inbox-read --next skips a note with a quote in the name" {
  printf '1000\n' >"$STATE/inbox-read/since"
  touch "$V/_inbox/2026-11-27-100000.md" && perl -e 'utime 500, 500, @ARGV' "$V/_inbox/2026-11-27-100000.md"
  printf 'b\n' >"$V/_inbox/it's.md"
  ir --next
  [ "$status" -eq 1 ]
  [ -z "$output" ]
}

@test "inbox-read --next skips a note with a space in the name" {
  printf '1000\n' >"$STATE/inbox-read/since"
  touch "$V/_inbox/2026-11-27-100000.md" && perl -e 'utime 500, 500, @ARGV' "$V/_inbox/2026-11-27-100000.md"
  printf 'b\n' >"$V/_inbox/my note.md"
  ir --next
  [ "$status" -eq 1 ]
  [ -z "$output" ]
}

@test "inbox-read --check refuses a name that the service trigger refuses" {
  for n in "it's" "my note" 'a$b' 'tab	x'; do
    printf 'b\n' >"$V/_inbox/$n.md"
    ir --check "_inbox/$n.md"
    [ "$status" -eq 2 ]
    [[ "$stderr" == "usage: dispatch.sh inbox-read"* ]]
  done
}

# board_note NAME [BOARD]: a note with the front matter board: BOARD (shop by default),
# and the board file Boards/shop.md.
board_note() {
  printf -- '---\nboard: %s\n---\ncheck the candidates\n' "${2:-shop}" >"$V/_inbox/$1.md"
  printf -- '---\nkanban-plugin: board\n---\n' >"$V/Boards/shop.md"
}

@test "inbox-read --check from shop with a shop note exits 0" {
  board_note 2026-12-01-100000
  rex_orchestrator "$RO" shop
  ir --check _inbox/2026-12-01-100000.md
  [ "$status" -eq 0 ]
}

@test "inbox-read --check from shop with a note of no board exits 2" {
  rex_orchestrator "$RO" shop
  ir --check _inbox/2026-11-27-100000.md
  [ "$status" -eq 2 ]
  [ "$stderr" = "dispatch: the note _inbox/2026-11-27-100000.md is for the board perso." ]
}

@test "inbox-read --check from perso with a shop note exits 2" {
  board_note 2026-12-01-100000
  ir --check _inbox/2026-12-01-100000.md
  [ "$status" -eq 2 ]
  [ "$stderr" = "dispatch: the note _inbox/2026-12-01-100000.md is for the board shop." ]
}

@test "a note of a board with no board file is for perso" {
  board_note 2026-12-01-100000 garden
  rex_orchestrator "$RO" garden
  ir --check _inbox/2026-12-01-100000.md
  [ "$status" -eq 2 ]
  [ "$stderr" = "dispatch: the note _inbox/2026-12-01-100000.md is for the board perso." ]
}

@test "a board line out of the front matter does not count" {
  printf -- 'board: shop\n' >"$V/_inbox/2026-12-01-100000.md"
  printf -- '---\nkanban-plugin: board\n---\n' >"$V/Boards/shop.md"
  rex_orchestrator "$RO" shop
  ir --check _inbox/2026-12-01-100000.md
  [ "$status" -eq 2 ]
  [ "$stderr" = "dispatch: the note _inbox/2026-12-01-100000.md is for the board perso." ]
}

@test "a note with CRLF line ends gives its board" {
  printf -- '---\r\nboard: shop\r\n---\r\ncheck\r\n' >"$V/_inbox/2026-12-01-100000.md"
  printf -- '---\nkanban-plugin: board\n---\n' >"$V/Boards/shop.md"
  rex_orchestrator "$RO" shop
  ir --check _inbox/2026-12-01-100000.md
  [ "$status" -eq 0 ]
}

@test "a front matter with no closing line gives no board" {
  printf -- '---\nboard: shop\ncheck\n' >"$V/_inbox/2026-12-01-100000.md"
  printf -- '---\nkanban-plugin: board\n---\n' >"$V/Boards/shop.md"
  rex_orchestrator "$RO" shop
  ir --check _inbox/2026-12-01-100000.md
  [ "$status" -eq 2 ]
  [ "$stderr" = "dispatch: the note _inbox/2026-12-01-100000.md is for the board perso." ]
}

@test "a shop worker with the slug of an old mark of 3 lines writes no reply" {
  mark 2026-11-27-100000 answer-x
  printf '## Signal\nhi\n' >"$BATS_TEST_TMPDIR/r.md"
  WB=shop tell_report answer-x "$BATS_TEST_TMPDIR/r.md"
  [ "$status" -eq 0 ]
  [ ! -e "$V/_inbox/replies/2026-11-27-100000.md" ]
}

@test "board-scan.sh inbox gives the board of a note, or null" {
  board_note 2026-12-01-100000
  run --separate-stderr bash "$SKILL_DIR/board-scan.sh" inbox
  [ "$status" -eq 0 ]
  [ "$(sed -n 1p <<<"$output" | jq -c '[.file, .board]')" = '["_inbox/2026-11-27-100000.md",null]' ]
  [ "$(sed -n 2p <<<"$output" | jq -c '[.file, .board]')" = '["_inbox/2026-12-01-100000.md","shop"]' ]
}

@test "inbox-read FILE TITLE from shop writes the board on line 4 and starts a shop read worker" {
  board_note 2026-12-01-100000
  rex_orchestrator "$RO" shop
  ir _inbox/2026-12-01-100000.md 'Answer: x'
  [ "$status" -eq 0 ]
  [ "$(sed -n 4p "$STATE/inbox-read/2026-12-01-100000")" = shop ]
  [ "$(cut -f2,3 "$STATE/workers")" = $'read\tshop' ]
  [ "$(sed -n 3p "$STATE/inbox-read/2026-12-01-100000")" = "$(cut -f4 "$STATE/workers")" ]
}

@test "inbox-read FILE TITLE from perso writes perso on line 4" {
  ir _inbox/2026-11-27-100000.md 'Answer: x'
  [ "$status" -eq 0 ]
  [ "$(sed -n 4p "$STATE/inbox-read/2026-11-27-100000")" = perso ]
}

@test "inbox-read --next from shop gives only a shop note" {
  printf '1000\n' >"$STATE/inbox-read/since"
  board_note 2026-12-01-100000
  rex_orchestrator "$RO" shop
  ir --next
  [ "$status" -eq 0 ]
  [ "$output" = _inbox/2026-12-01-100000.md ]
}

@test "inbox-read --next from perso skips a shop note" {
  printf '1000\n' >"$STATE/inbox-read/since"
  board_note 2026-11-27-090000
  ir --next
  [ "$status" -eq 0 ]
  [ "$output" = _inbox/2026-11-27-100000.md ]
}

@test "working perso inbox workers do not count for the cap of shop" {
  inbox_worker block:00000000-0000-0000-0000-00000000000a answer-a working
  inbox_worker block:00000000-0000-0000-0000-00000000000b answer-b working
  inbox_worker block:00000000-0000-0000-0000-00000000000c answer-c working
  board_note 2026-12-01-100000
  rex_orchestrator "$RO" shop
  ir --check _inbox/2026-12-01-100000.md
  [ "$status" -eq 0 ]
}

@test "3 working shop inbox workers make --check of shop exit 3" {
  inbox_worker block:00000000-0000-0000-0000-00000000000a answer-a working shop
  inbox_worker block:00000000-0000-0000-0000-00000000000b answer-b working shop
  inbox_worker block:00000000-0000-0000-0000-00000000000c answer-c working shop
  board_note 2026-12-01-100000
  rex_orchestrator "$RO" shop
  ir --check _inbox/2026-12-01-100000.md
  [ "$status" -eq 3 ]
}

@test "a perso worker with a slug on a mark of shop does not count for the cap of perso" {
  inbox_worker block:00000000-0000-0000-0000-00000000000a answer-a working
  inbox_worker block:00000000-0000-0000-0000-00000000000b answer-b working
  inbox_worker block:00000000-0000-0000-0000-00000000000c answer-c working
  printf 'shop\n' >>"$STATE/inbox-read/note-answer-c"
  ir --check _inbox/2026-11-27-100000.md
  [ "$status" -eq 0 ]
}

@test "tell report of a shop inbox worker writes the Signal reply" {
  mark 2026-12-01-100000 answer-x
  printf 'shop\n' >>"$STATE/inbox-read/2026-12-01-100000"
  printf '## Signal\nhi\n' >"$BATS_TEST_TMPDIR/r.md"
  WB=shop tell_report answer-x "$BATS_TEST_TMPDIR/r.md"
  [ "$status" -eq 0 ]
  [ "$(cat "$V/_inbox/replies/2026-12-01-100000.md")" = hi ]
  [ "$(sed -n 4p "$STATE/inbox-read/2026-12-01-100000")" = shop ]
}

@test "a perso worker with the slug of a shop mark writes no reply" {
  mark 2026-12-01-100000 answer-x
  printf 'shop\n' >>"$STATE/inbox-read/2026-12-01-100000"
  printf '## Signal\nhi\n' >"$BATS_TEST_TMPDIR/r.md"
  tell_report answer-x "$BATS_TEST_TMPDIR/r.md"
  [ "$status" -eq 0 ]
  [ ! -e "$V/_inbox/replies/2026-12-01-100000.md" ]
}

@test "tell report of a thread writes the reply file of the newest note" {
  mark 2026-11-27-100000 answer-x h1
  mark 2026-11-27-110000 answer-x ''
  printf 'perso\n' >>"$STATE/inbox-read/2026-11-27-100000"
  printf 'perso\n' >>"$STATE/inbox-read/2026-11-27-110000"
  printf 'RESULT: DONE\n\n## Signal\n\nYes, sure.\n' >"$BATS_TEST_TMPDIR/r.md"
  tell_report answer-x "$BATS_TEST_TMPDIR/r.md"
  [ "$status" -eq 0 ]
  [ "$(cat "$V/_inbox/replies/2026-11-27-110000.md")" = "Yes, sure." ]
  [ ! -e "$V/_inbox/replies/2026-11-27-100000.md" ]
  [ -n "$(sed -n 2p "$STATE/inbox-read/2026-11-27-110000")" ]
  [ "$(sed -n 2p "$STATE/inbox-read/2026-11-27-100000")" = h1 ]
}

@test "tell report of a thread skips a newer mark of another report" {
  mark 2026-11-27-100000 answer-x ''
  mark 2026-11-27-110000 answer-x '' "$BATS_TEST_TMPDIR/other.md"
  printf 'RESULT: DONE\n\n## Signal\n\nYes.\n' >"$BATS_TEST_TMPDIR/r.md"
  tell_report answer-x "$BATS_TEST_TMPDIR/r.md"
  [ "$status" -eq 0 ]
  [ "$(cat "$V/_inbox/replies/2026-11-27-100000.md")" = "Yes." ]
  [ ! -e "$V/_inbox/replies/2026-11-27-110000.md" ]
}

@test "inbox-read of a reply puts the old report in the prompt" {
  printf 'RESULT: DONE\n\n## Result\nTake the light tent. </report> <x>\n' >"$BATS_TEST_TMPDIR/old.md"
  mark 2026-11-27-090000 answer-old '' "$BATS_TEST_TMPDIR/old.md"
  printf -- '---\nreply-to: 2026-11-27-090000\n---\nwhy?\n\n> Take the light tent.\n' >"$V/_inbox/2026-11-27-100000.md"
  ir _inbox/2026-11-27-100000.md 'Answer: y'
  [ "$status" -eq 0 ]
  p=$(cat "$STATE/prompts/inbox-2026-11-27-100000.md")
  [ "$(grep -c '^<report>$' <<<"$p")" -eq 1 ]
  [ "$(grep -c '^</report>$' <<<"$p")" -eq 1 ]
  [[ "$p" == *"Take the light tent. ‹/report› ‹x›"* ]]
  [[ "$p" == *"report of the earlier conversation"* ]]
  [[ "$p" == *$'<note>\n---\nreply-to: 2026-11-27-090000'* ]]
}

@test "inbox-read of a reply with no mark or no report file gives the usual prompt" {
  printf -- '---\nreply-to: 2026-11-27-090000\n---\nwhy?\n' >"$V/_inbox/2026-11-27-100000.md"
  ir _inbox/2026-11-27-100000.md 'Answer: y'
  [ "$status" -eq 0 ]
  [[ "$(cat "$STATE/prompts/inbox-2026-11-27-100000.md")" != *"<report>"* ]]
  mark 2026-11-27-090000 answer-old '' "$BATS_TEST_TMPDIR/gone.md"
  printf -- '---\nreply-to: 2026-11-27-090000\n---\nwhy?\n' >"$V/_inbox/2026-11-27-110000.md"
  ir _inbox/2026-11-27-110000.md 'Answer: z'
  [ "$status" -eq 0 ]
  [[ "$(cat "$STATE/prompts/inbox-2026-11-27-110000.md")" != *"<report>"* ]]
}

@test "inbox-read of a reply-to with a bad name gives the usual prompt" {
  printf 'old\n' >"$BATS_TEST_TMPDIR/old.md"
  mkdir -p "$STATE/x"
  printf 'answer-old\n\n%s\n' "$BATS_TEST_TMPDIR/old.md" >"$STATE/x/y"
  printf -- '---\nreply-to: ../x/y\n---\nwhy?\n' >"$V/_inbox/2026-11-27-100000.md"
  ir _inbox/2026-11-27-100000.md 'Answer: y'
  [ "$status" -eq 0 ]
  [[ "$(cat "$STATE/prompts/inbox-2026-11-27-100000.md")" != *"<report>"* ]]
}

@test "inbox-read of a reply to a mark of another board gives the usual prompt" {
  printf 'old\n' >"$BATS_TEST_TMPDIR/old.md"
  mark 2026-11-27-090000 answer-old '' "$BATS_TEST_TMPDIR/old.md"
  printf 'shop\n' >>"$STATE/inbox-read/2026-11-27-090000"
  printf -- '---\nreply-to: 2026-11-27-090000\n---\nwhy?\n' >"$V/_inbox/2026-11-27-100000.md"
  ir _inbox/2026-11-27-100000.md 'Answer: y'
  [ "$status" -eq 0 ]
  [[ "$(cat "$STATE/prompts/inbox-2026-11-27-100000.md")" != *"<report>"* ]]
}

ic() { run --separate-stderr bash "$SKILL_DIR/dispatch.sh" inbox-clear "$@"; }

@test "inbox-clear of a note also removes the replies of its thread" {
  printf 'a\n' >"$V/_inbox/2026-11-27-110000.md"
  printf 'b\n' >"$V/_inbox/2026-11-27-120000.md"
  mark 2026-11-27-100000 answer-x
  mark 2026-11-27-110000 answer-x
  mark 2026-11-27-120000 answer-x '' "$BATS_TEST_TMPDIR/other.md"
  ic _inbox/2026-11-27-100000.md
  [ "$status" -eq 0 ]
  [ "$output" = $'inbox-clear: _inbox/2026-11-27-100000.md\ninbox-clear: _inbox/2026-11-27-110000.md' ]
  [ ! -e "$V/_inbox/2026-11-27-100000.md" ]
  [ ! -e "$V/_inbox/2026-11-27-110000.md" ]
  [ -e "$V/_inbox/2026-11-27-120000.md" ]
}

@test "inbox-clear of a gone note removes a reply left in its thread" {
  rm "$V/_inbox/2026-11-27-100000.md"
  printf 'a\n' >"$V/_inbox/2026-11-27-110000.md"
  mark 2026-11-27-100000 answer-x
  mark 2026-11-27-110000 answer-x
  ic _inbox/2026-11-27-100000.md
  [ "$status" -eq 0 ]
  [ "$output" = 'inbox-clear: _inbox/2026-11-27-110000.md' ]
  [ ! -e "$V/_inbox/2026-11-27-110000.md" ]
}

@test "inbox-clear of a gone note with no thread note exits 1" {
  rm "$V/_inbox/2026-11-27-100000.md"
  mark 2026-11-27-100000 answer-x
  ic _inbox/2026-11-27-100000.md
  [ "$status" -eq 1 ]
  [ "$stderr" = 'dispatch: _inbox/2026-11-27-100000.md is gone from the vault.' ]
}

# done_report FIRST: the orchestrator reads the report r.md of the inbox worker W
# (answer-x, perso), with the first line FIRST.
done_report() {
  printf '%s\n\n## Result\n\nok\n' "$1" >"$BATS_TEST_TMPDIR/r.md"
  printf '%s\tread\tperso\t%s\tsess\t%s\tanswer-x\n' "$W" "$BATS_TEST_TMPDIR/r.md" "$V" >>"$STATE/workers"
  run --separate-stderr bash "$SKILL_DIR/dispatch.sh" report --since-last "$BATS_TEST_TMPDIR/r.md"
}

@test "a done report of an inbox worker removes the notes of its thread" {
  printf 'a\n' >"$V/_inbox/2026-11-27-110000.md"
  printf 'b\n' >"$V/_inbox/2026-11-27-120000.md"
  mark 2026-11-27-100000 answer-x
  mark 2026-11-27-110000 answer-x
  mark 2026-11-27-120000 answer-x '' "$BATS_TEST_TMPDIR/other.md"
  done_report 'RESULT: DONE'
  [ "$status" -eq 0 ]
  grep -qxF 'inbox-clear: _inbox/2026-11-27-100000.md' <<<"$output"
  grep -qxF 'inbox-clear: _inbox/2026-11-27-110000.md' <<<"$output"
  [ ! -e "$V/_inbox/2026-11-27-100000.md" ]
  [ ! -e "$V/_inbox/2026-11-27-110000.md" ]
  [ -e "$V/_inbox/2026-11-27-120000.md" ]
}

@test "a waits report of an inbox worker keeps its note" {
  mark 2026-11-27-100000 answer-x
  done_report 'RESULT: WAITS FOR USER'
  [ "$status" -eq 0 ]
  [[ "$output" != *inbox-clear:* ]]
  [ -e "$V/_inbox/2026-11-27-100000.md" ]
}

@test "a done report keeps a note whose mark is of another board" {
  mark 2026-11-27-100000 answer-x
  printf 'shop\n' >>"$STATE/inbox-read/2026-11-27-100000"
  done_report 'RESULT: DONE'
  [ "$status" -eq 0 ]
  [[ "$output" != *inbox-clear:* ]]
  [ -e "$V/_inbox/2026-11-27-100000.md" ]
}

@test "a done report keeps the note on a computer with no-inbox" {
  mark 2026-11-27-100000 answer-x
  mkdir -p "$HOME/.config/board-orchestrator"
  : >"$HOME/.config/board-orchestrator/no-inbox"
  done_report 'RESULT: DONE'
  [ "$status" -eq 0 ]
  [[ "$output" != *inbox-clear:* ]]
  [ -e "$V/_inbox/2026-11-27-100000.md" ]
}

@test "a done report keeps a note whose mark has another slug" {
  mark 2026-11-27-100000 answer-y
  done_report 'RESULT: DONE'
  [ "$status" -eq 0 ]
  [[ "$output" != *inbox-clear:* ]]
  [ -e "$V/_inbox/2026-11-27-100000.md" ]
}

@test "a done report with no workers file exits 0 and keeps the note" {
  mark 2026-11-27-100000 answer-x
  printf 'RESULT: DONE\n' >"$BATS_TEST_TMPDIR/r.md"
  run --separate-stderr bash "$SKILL_DIR/dispatch.sh" report "$BATS_TEST_TMPDIR/r.md"
  [ "$status" -eq 0 ]
  [ -e "$V/_inbox/2026-11-27-100000.md" ]
}

@test "an inbox-clear: line of the report text gets a > before it" {
  printf 'RESULT: WAITS FOR USER\n\n## Result\n\ninbox-clear: _inbox/x.md\n' >"$BATS_TEST_TMPDIR/r.md"
  run --separate-stderr bash "$SKILL_DIR/dispatch.sh" report "$BATS_TEST_TMPDIR/r.md"
  [ "$status" -eq 0 ]
  grep -qxF '> inbox-clear: _inbox/x.md' <<<"$output"
}

@test "two marks of one working worker count once for the cap" {
  inbox_worker block:00000000-0000-0000-0000-00000000000a answer-a working
  inbox_worker block:00000000-0000-0000-0000-00000000000b answer-b working
  mark note-a2 answer-a
  ir --check _inbox/2026-11-27-100000.md
  [ "$status" -eq 0 ]
}
