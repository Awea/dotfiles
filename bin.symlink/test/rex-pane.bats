#!/usr/bin/env bats
# Tests of rex-pane, with the fake rex of the board-orchestrator tests. The fixture
# view-split.json has two tabs: the worker block 1 on the left half of its tab, block 2
# at the top right and block 3 at the bottom right. Block 4 is alone in another tab.
# Run: bats bin.symlink/test/
# shellcheck disable=SC2030,SC2031,SC2154 # stderr comes from run --separate-stderr. Each test sets its own env: bats runs each test in a subshell.

bats_require_minimum_version 1.5.0

block() { printf 'block:00000000-0000-0000-0000-%012d\n' "$1"; }

setup() {
  RP="$BATS_TEST_DIRNAME/../rex-pane"
  ORCH="$BATS_TEST_DIRNAME/../../claude/skills/board-orchestrator/test"
  export REX_BIN="$ORCH/fake-rex"
  export FAKE_DIR="$BATS_TEST_TMPDIR/fake" FAKE_LOG="$BATS_TEST_TMPDIR/log"
  mkdir -p "$FAKE_DIR/rex"
  : >"$FAKE_LOG"
  export REX_SESSION=session:fake-1 REX_BLOCK
  REX_BLOCK=$(block 1)
  local i w
  for i in 1 2 3 4; do
    w=window:fake-1
    [ "$i" != 4 ] || w=window:fake-2
    jq -cn --arg b "$(block "$i")" --arg w "$w" \
      '{session_id: "session:fake-1", window_id: $w, window_label: "tab", block_id: $b}' \
      >>"$FAKE_DIR/rex/blocks.jsonl"
  done
  cp "$ORCH/fixtures/rex/view-split.json" "$FAKE_DIR/rex/view.json"
  cp "$ORCH/fixtures/rex/process-shell.json" "$FAKE_DIR/rex/process-$(block 2).json"
  printf '{"title":"gpg"}\n' >"$FAKE_DIR/rex/title-$(block 2).json"
  printf '{"title":"logs"}\n' >"$FAKE_DIR/rex/title-$(block 3).json"
}

# set_rect BLOCK X Y W H: move the leaf of BLOCK in the view to that rect.
set_rect() {
  local f="$FAKE_DIR/rex/view.json"
  jq --arg b "$(block "$1")" --argjson r "[$2,$3,$4,$5]" \
    '(.. | objects | select(.block_id? == $b and has("rect")) | .rect) = $r' "$f" >"$f.tmp"
  mv "$f.tmp" "$f"
}

@test "ls lists the other panes of the tab with their position" {
  run "$RP" ls
  [ "$status" -eq 0 ]
  [ "${#lines[@]}" -eq 2 ]
  [ "${lines[0]}" = "$(printf '00000002\tright\tzsh\tgpg')" ]
  [ "${lines[1]}" = "$(printf '00000003\tright\tclaude\tlogs')" ]
}

@test "ls does not list the worker pane nor a pane of another tab" {
  run "$RP" ls
  [ "$status" -eq 0 ]
  [[ "$output" != *00000001* ]]
  [[ "$output" != *00000004* ]]
}

@test "a pane on a diagonal has two position words" {
  set_rect 1 0 0 0.5 0.5
  run "$RP" ls
  [ "$status" -eq 0 ]
  [ "$(cut -f1,2 <<<"$output")" = "$(printf '00000002\tright\n00000003\tbelow right')" ]
}

@test "ls with no other pane prints nothing and exits 0" {
  export REX_BLOCK
  REX_BLOCK=$(block 4)
  run --separate-stderr "$RP" ls
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  [[ "$stderr" == *"rex-pane: no other pane in this tab"* ]]
}

@test "ls exits 1 when REX_BLOCK is not in the view" {
  export REX_BLOCK
  REX_BLOCK=$(block 9)
  run "$RP" ls
  [ "$status" -eq 1 ]
  [[ "$output" == *"rex-pane: no tab for $REX_BLOCK"* ]]
}

@test "ls exits 1 outside Renux" {
  unset REX_BLOCK
  run "$RP" ls
  [ "$status" -eq 1 ]
  [[ "$output" == *"rex-pane: not in Renux"* ]]
  [ ! -s "$FAKE_LOG" ]
}

@test "ls exits 1 when Rex fails" {
  export FAKE_REX_FAIL=1
  run "$RP" ls
  [ "$status" -eq 1 ]
  [[ "$output" == *"rex-pane: "* ]]
}

@test "an unknown command is a usage error" {
  run "$RP" split
  [ "$status" -eq 2 ]
  [[ "$output" == *"usage: rex-pane"* ]]
  [ ! -s "$FAKE_LOG" ]
}

# sent_args: the arguments of the first rex send, one on each line.
sent_args() { tr '\0' '\n' <"$FAKE_DIR/rex/rex-send-1.args"; }

@test "read prints the end of the pane" {
  seq 1 50 | sed 's/^/line /' >"$FAKE_DIR/rex/capture.txt"
  run "$RP" read 00000002 5
  [ "$status" -eq 0 ]
  [ "$output" = "$(seq 46 50 | sed 's/^/line /')" ]
  grep -qxF "rex capture -s $REX_SESSION -b $(block 2) --trim" "$FAKE_LOG"
}

@test "read gives 40 lines by default" {
  seq 1 50 >"$FAKE_DIR/rex/capture.txt"
  run "$RP" read 00000003
  [ "$status" -eq 0 ]
  [ "${#lines[@]}" -eq 40 ]
  [ "${lines[0]}" = 11 ]
}

@test "read with a bad number of lines is a usage error" {
  local n
  for n in 0 -3 x 4x; do
    run "$RP" read 00000002 "$n"
    [ "$status" -eq 2 ]
  done
  [ ! -s "$FAKE_LOG" ]
}

@test "a full block ID of the tab is a pane" {
  printf 'hello\n' >"$FAKE_DIR/rex/capture.txt"
  run "$RP" read "$(block 2)"
  [ "$status" -eq 0 ]
  [ "$output" = hello ]
}

@test "a position word with two matches exits 3" {
  run "$RP" read right
  [ "$status" -eq 3 ]
  [[ "$output" == *"rex-pane ls"* ]]
  run ! grep -q 'rex capture' "$FAKE_LOG"
}

@test "a position word with no match exits 3" {
  run "$RP" read left
  [ "$status" -eq 3 ]
  [[ "$output" == *"rex-pane ls"* ]]
}

@test "a position word picks the one pane on that side" {
  set_rect 1 0 0 0.5 0.5
  printf 'bottom\n' >"$FAKE_DIR/rex/capture.txt"
  run "$RP" read below
  [ "$status" -eq 0 ]
  grep -qxF "rex capture -s $REX_SESSION -b $(block 3) --trim" "$FAKE_LOG"
}

@test "a pane of another tab exits 3" {
  run "$RP" read 00000004
  [ "$status" -eq 3 ]
  run "$RP" type "$(block 4)" ls
  [ "$status" -eq 3 ]
  run ! grep -q 'rex capture\|rex send' "$FAKE_LOG"
}

@test "the own pane exits 3" {
  run "$RP" read 00000001
  [ "$status" -eq 3 ]
  run "$RP" type "$REX_BLOCK" ls
  [ "$status" -eq 3 ]
  run ! grep -q 'rex capture\|rex send' "$FAKE_LOG"
}

@test "type sends the text with no Enter" {
  run --separate-stderr "$RP" type 00000002 'gpg-unlock --all'
  [ "$status" -eq 0 ]
  [ "$(sent_args)" = "$(printf '%s\n' -s "$REX_SESSION" -b "$(block 2)" 'gpg-unlock --all')" ]
  [[ "$stderr" == *"rex-pane: typed in 00000002: the user runs it there"* ]]
  run ! grep -q 'send-key' "$FAKE_LOG"
}

# Claude Code tells the agent that a background command "appears to be waiting for
# interactive input" when its output stops for 45 s and its last line matches one of these
# patterns (Claude Code 2.1.332). type && wait is such a command: the line of type stays
# the last line until the user runs the command.
@test "the line of type matches no prompt pattern of Claude Code" {
  run --separate-stderr "$RP" type 00000002 'gpg-unlock --all'
  [ "$status" -eq 0 ]
  run perl -e 'my @l = split /\n/, $ARGV[0]; my $l = $l[-1] // "";
    for my $p (qr{\(y/n\)}i, qr{\[y/n\]}i, qr{\(yes/no\)}i,
      qr{\b(?:Do you|Would you|Shall I|Are you sure|Ready to)\b.*\? *$}i,
      qr{Press (any key|Enter)}i, qr{Continue\?}i, qr{Overwrite\?}i) {
      if ($l =~ $p) { print "matches $p: $l\n"; exit 1 } }' -- "$stderr"
  [ "$status" -eq 0 ]
}

@test "type refuses a control char" {
  local t
  for t in $'gpg-unlock\n' $'a\rb' $'a\tb' $'\e[201~' $'a\x7fb' $'a\x03'; do
    run "$RP" type 00000002 "$t"
    [ "$status" -eq 2 ]
    [[ "$output" == *"rex-pane: "* ]]
  done
  [ ! -s "$FAKE_LOG" ]
}

@test "type refuses an empty text" {
  run "$RP" type 00000002 ""
  [ "$status" -eq 2 ]
  [ ! -s "$FAKE_LOG" ]
}

@test "type exits 1 when Rex fails" {
  export FAKE_REX_SEND_FAIL=1
  run "$RP" type 00000002 gpg-unlock
  [ "$status" -eq 1 ]
  [[ "$output" == *"nothing went in"* ]]
}

@test "type refuses a C1 control char and a text that is not UTF-8" {
  local t
  for t in $'a\xc2\x9bXb' $'a\x9bb' $'a\xc2\x85b'; do
    run "$RP" type 00000002 "$t"
    [ "$status" -eq 2 ]
  done
  [ ! -s "$FAKE_LOG" ]
}

@test "type sends UTF-8 text" {
  run "$RP" type 00000002 'echo café œuvre'
  [ "$status" -eq 0 ]
  [ "$(sent_args | tail -1)" = 'echo café œuvre' ]
}

@test "type refuses a pane that is not at a shell prompt" {
  run "$RP" type 00000003 gpg-unlock
  [ "$status" -eq 3 ]
  [[ "$output" == *"rex-pane: 00000003 is not at a shell prompt"* ]]
  jq '.foreground = (.foreground + {pid: 4242, name: "lazygit", path: "/usr/bin/lazygit"})' \
    "$ORCH/fixtures/rex/process-shell.json" >"$FAKE_DIR/rex/process-$(block 2).json"
  run "$RP" type 00000002 P
  [ "$status" -eq 3 ]
  run ! grep -q 'rex send' "$FAKE_LOG"
}

# On macOS, Rex starts the shell of a pane through /usr/bin/login: the child is login and
# the shell at the prompt is its child.
@test "type sends to a macOS shell under login" {
  jq '.child = {pid: 100, name: "login", path: "/usr/bin/login"}
    | .foreground = (.foreground + {pid: 101})
    | .ancestors = [{pid: 100, name: "login", path: "/usr/bin/login"}]' \
    "$ORCH/fixtures/rex/process-shell.json" >"$FAKE_DIR/rex/process-$(block 2).json"
  run "$RP" type 00000002 ls
  [ "$status" -eq 0 ]
  grep -q 'rex send' "$FAKE_LOG"
}

@test "type refuses a shell script under a macOS shell" {
  jq '.child = {pid: 100, name: "login", path: "/usr/bin/login"}
    | .foreground = (.foreground + {pid: 102, name: "bash", path: "/bin/bash"})
    | .ancestors = [{pid: 100, name: "login", path: "/usr/bin/login"},
        {pid: 101, name: "zsh", path: "/bin/zsh"}]' \
    "$ORCH/fixtures/rex/process-shell.json" >"$FAKE_DIR/rex/process-$(block 2).json"
  run "$RP" type 00000002 ls
  [ "$status" -eq 3 ]
  run ! grep -q 'rex send' "$FAKE_LOG"
}

@test "type gives rex send no input but the text" {
  export FAKE_REX_SEND_STDIN=1
  run bash -c 'printf "x\n" | "$1" type 00000002 ls' _ "$RP"
  [ "$status" -eq 0 ]
  [ ! -s "$FAKE_DIR/rex/send-stdin" ]
}

@test "two panes with the same short ID ask for the full block ID" {
  local f="$FAKE_DIR/rex/view.json"
  jq --arg b "$(block 3)" '(.. | objects | select(.block_id? == $b) | .block_id) = "block:11111111-0000-0000-0000-000000000002"' \
    "$f" >"$f.tmp"
  mv "$f.tmp" "$f"
  run "$RP" read 00000002
  [ "$status" -eq 3 ]
  [[ "$output" == *"full block ID"* ]]
}

# split_args: the arguments of the first rex split, one on each line.
split_args() { tr '\0' '\n' <"$FAKE_DIR/rex/rex-split-1.args"; }

@test "open splits the agent pane and opens the file on the right with no focus" {
  printf 'x\n' >"$BATS_TEST_TMPDIR/notes.txt"
  cd "$BATS_TEST_TMPDIR"
  run --separate-stderr "$RP" open notes.txt 12
  [ "$status" -eq 0 ]
  [ "$(split_args)" = "$(printf '%s\n' -s "$REX_SESSION" -b "$REX_BLOCK" --split right --focus=false \
    --cwd "$BATS_TEST_TMPDIR" --json -- "$(cd "$BATS_TEST_DIRNAME/.." && pwd -P)/renux-open" view 12 \
    "$BATS_TEST_TMPDIR/notes.txt")" ]
  [[ "$stderr" == *"rex-pane: opened $BATS_TEST_TMPDIR/notes.txt in the pane 00000101 on the right"* ]]
}

@test "open goes to line 1 by default and keeps an absolute path" {
  printf 'x\n' >"$BATS_TEST_TMPDIR/a.md"
  run "$RP" open "$BATS_TEST_TMPDIR/a.md"
  [ "$status" -eq 0 ]
  [ "$(split_args | tail -n 3)" = "$(printf '%s\n' view 1 "$BATS_TEST_TMPDIR/a.md")" ]
}

@test "open refuses a path that is not a file" {
  mkdir -p "$BATS_TEST_TMPDIR/dir"
  local p
  for p in "$BATS_TEST_TMPDIR/none.txt" "$BATS_TEST_TMPDIR/dir"; do
    run "$RP" open "$p"
    [ "$status" -eq 2 ]
    [[ "$output" == *"rex-pane: no file $p"* ]]
  done
  [ ! -s "$FAKE_LOG" ]
}

@test "open with a bad line or a bad number of arguments is a usage error" {
  printf 'x\n' >"$BATS_TEST_TMPDIR/a.txt"
  run "$RP" open "$BATS_TEST_TMPDIR/a.txt" 2
  [ "$status" -eq 0 ]
  : >"$FAKE_LOG"
  local a
  for a in "open" "open $BATS_TEST_TMPDIR/a.txt 0" "open $BATS_TEST_TMPDIR/a.txt x" \
    "open $BATS_TEST_TMPDIR/a.txt 2 3"; do
    # shellcheck disable=SC2086 # the words of the case
    run "$RP" $a
    [ "$status" -eq 2 ]
    [[ "$output" == *"usage: rex-pane"* ]]
  done
  [ ! -s "$FAKE_LOG" ]
}

@test "open exits 1 outside Renux and when Rex fails" {
  printf 'x\n' >"$BATS_TEST_TMPDIR/a.txt"
  (
    unset REX_BLOCK
    run "$RP" open "$BATS_TEST_TMPDIR/a.txt"
    [ "$status" -eq 1 ]
    [[ "$output" == *"rex-pane: not in Renux"* ]]
  )
  export FAKE_REX_FAIL=1
  run "$RP" open "$BATS_TEST_TMPDIR/a.txt"
  [ "$status" -eq 1 ]
  [[ "$output" == *"rex-pane: Rex fails: no pane opened"* ]]
}

# pane_below: block 1 on the top half of the tab, block 3 on the bottom half, block 2 with
# no clear side.
pane_below() {
  set_rect 1 0 0 1 0.5
  set_rect 3 0 0.5 1 0.5
}

@test "shell splits the agent pane below with a shell in DIR and no focus" {
  run --separate-stderr "$RP" shell "$BATS_TEST_TMPDIR"
  [ "$status" -eq 0 ]
  [ "$(split_args)" = "$(printf '%s\n' -s "$REX_SESSION" -b "$REX_BLOCK" --split below --focus=false \
    --cwd "$BATS_TEST_TMPDIR" --json)" ]
  [ "$output" = 00000101 ]
  [[ "$stderr" == *"rex-pane: opened a shell in $BATS_TEST_TMPDIR in the pane 00000101 below"* ]]
}

@test "shell makes a relative DIR absolute" {
  mkdir -p "$BATS_TEST_TMPDIR/sub"
  cd "$BATS_TEST_TMPDIR"
  run "$RP" shell sub
  [ "$status" -eq 0 ]
  [ "$(split_args | sed -n 9p)" = "$BATS_TEST_TMPDIR/sub" ]
}

@test "shell gives the pane below and opens none" {
  pane_below
  run --separate-stderr "$RP" shell "$BATS_TEST_TMPDIR"
  [ "$status" -eq 0 ]
  [ "$output" = 00000003 ]
  [ ! -e "$FAKE_DIR/rex/rex-split-1.args" ]
  [[ "$stderr" == *"rex-pane: the pane 00000003 below is ready"* ]]
}

@test "shell gives the same pane the second time" {
  pane_below
  run --separate-stderr "$RP" shell "$BATS_TEST_TMPDIR"
  [ "$output" = 00000003 ]
  run --separate-stderr "$RP" shell "$BATS_TEST_TMPDIR"
  [ "$status" -eq 0 ]
  [ "$output" = 00000003 ]
  [ ! -e "$FAKE_DIR/rex/rex-split-1.args" ]
}

@test "shell opens a pane when the only pane below is on a diagonal" {
  set_rect 1 0 0 0.5 0.5
  run --separate-stderr "$RP" shell "$BATS_TEST_TMPDIR"
  [ "$status" -eq 0 ]
  [ "$output" = 00000101 ]
  [ -e "$FAKE_DIR/rex/rex-split-1.args" ]
}

@test "shell refuses a DIR that is not a folder" {
  printf 'x\n' >"$BATS_TEST_TMPDIR/a.txt"
  local p
  for p in "$BATS_TEST_TMPDIR/none" "$BATS_TEST_TMPDIR/a.txt"; do
    run "$RP" shell "$p"
    [ "$status" -eq 2 ]
    [[ "$output" == *"rex-pane: no folder $p"* ]]
  done
  [ ! -s "$FAKE_LOG" ]
}

@test "shell with a bad number of arguments is a usage error" {
  local a
  for a in "shell" "shell $BATS_TEST_TMPDIR $BATS_TEST_TMPDIR"; do
    # shellcheck disable=SC2086 # the words of the case
    run "$RP" $a
    [ "$status" -eq 2 ]
    [[ "$output" == *"usage: rex-pane"*" | shell DIR | "* ]]
  done
  [ ! -s "$FAKE_LOG" ]
}

# split_answers CODE: a rex that runs the shell CODE for a split, and the fake rex for the
# other calls.
split_answers() {
  local wrap="$BATS_TEST_TMPDIR/split-rex"
  # shellcheck disable=SC2016 # the wrapper expands $1, not this shell
  printf '#!/usr/bin/env bash\nif [ "$1" = split ]; then %s; fi\nexec %q "$@"\n' "$1" "$REX_BIN" >"$wrap"
  chmod +x "$wrap"
  export REX_BIN="$wrap"
}

@test "shell exits 1 when the split of Rex fails" {
  split_answers 'exit 1'
  run "$RP" shell "$BATS_TEST_TMPDIR"
  [ "$status" -eq 1 ]
  [[ "$output" == *"rex-pane: Rex fails: no pane opened"* ]]
}

@test "shell exits 1 when the split of Rex gives no block ID" {
  split_answers "echo '{}'; exit 0"
  run "$RP" shell "$BATS_TEST_TMPDIR"
  [ "$status" -eq 1 ]
  [[ "$output" == *"rex-pane: Rex gives no block ID: see rex-pane ls"* ]]
}

@test "shell exits 1 outside Renux and when Rex fails" {
  (
    unset REX_BLOCK
    run "$RP" shell "$BATS_TEST_TMPDIR"
    [ "$status" -eq 1 ]
    [[ "$output" == *"rex-pane: not in Renux"* ]]
  )
  export FAKE_REX_FAIL=1
  run "$RP" shell "$BATS_TEST_TMPDIR"
  [ "$status" -eq 1 ]
  [[ "$output" == *"rex-pane: Rex does not answer"* ]]
}

# after_calls N CODE: from the Nth process call of the pane on, the fake rex runs the
# shell CODE before it answers. CODE changes the state of the pane, as the user does.
# shellcheck disable=SC2016 # the hook script expands these, not this shell
after_calls() {
  local hook="$FAKE_DIR/rex/on-api"
  {
    printf '#!/usr/bin/env bash\n'
    printf '[ "$1" = block.method ] || exit 0\n'
    printf 'n=$(($(cat "%s/n-hook" 2>/dev/null || echo 0) + 1))\n' "$FAKE_DIR/rex"
    printf 'printf "%%s\\n" "$n" >"%s/n-hook"\n' "$FAKE_DIR/rex"
    printf '[ "$n" -ge %s ] || exit 0\n' "$1"
    printf '%s\n' "$2"
  } >"$hook"
  chmod +x "$hook"
}

# run_program BLOCK: the pane of BLOCK runs make in the foreground.
run_program() {
  jq '.foreground = (.foreground + {pid: 4242, name: "make", path: "/usr/bin/make"})' \
    "$ORCH/fixtures/rex/process-shell.json" >"$FAKE_DIR/rex/process-$(block "$1").json"
}

# flag BLOCK: the watch flag of the pane of BLOCK.
flag() { printf '%s/renux/watch/%s\n' "$XDG_STATE_HOME" "$(block "$1")"; }

# wait_env: no sleep in the waits, and the watch flags in the test folder.
wait_env() {
  export REX_PANE_POLL=0 REX_PANE_SETTLE=0 XDG_STATE_HOME="$BATS_TEST_TMPDIR/state"
}

@test "wait ends when the hook of the shell removes the flag, and prints the exit code" {
  wait_env
  printf 'old\n$ cd /srv/app\n$\n' >"$FAKE_DIR/rex/capture.txt"
  local status_file
  status_file="$FAKE_DIR/rex/status-$(block 2).json"
  after_calls 3 "[ -e '$(flag 2)' ] || exit 0; rm '$(flag 2)'
    printf '%s\n' '{\"records\":[{\"id\":\"watch\",\"state\":\"done\",\"msg\":\"cd /srv/app · exit 0\"}]}' >'$status_file'"
  run --separate-stderr "$RP" wait 00000002 5
  [ "$status" -eq 0 ]
  [ "$output" = "$(printf 'old\n$ cd /srv/app\n$')" ]
  [[ "$stderr" == *"rex-pane: the command in 00000002 ended: cd /srv/app · exit 0"* ]]
  [ ! -e "$(flag 2)" ]
}

@test "wait with no hook ends when a program ran and the prompt is back" {
  wait_env
  run_program 2
  printf '$ make deploy\nok\n$\n' >"$FAKE_DIR/rex/capture.txt"
  after_calls 3 "cp '$ORCH/fixtures/rex/process-shell.json' '$FAKE_DIR/rex/process-$(block 2).json'"
  run --separate-stderr "$RP" wait 00000002 5
  [ "$status" -eq 0 ]
  [ "$output" = "$(printf '$ make deploy\nok\n$')" ]
  [[ "$stderr" == *"rex-pane: the command in 00000002 ended: the shell prompt is back, with no exit code"* ]]
  [ ! -e "$(flag 2)" ]
}

@test "wait does not end on a change of the screen alone, and times out with exit 4" {
  wait_env
  export REX_PANE_POLL=0.1
  printf 'old\n$ cd /srv/app' >"$FAKE_DIR/rex/capture.txt"
  after_calls 2 "printf 'new\nold\n\$ cd /srv/app2' >'$FAKE_DIR/rex/capture.txt'
    [ ! -e '$(flag 2)' ] || touch '$BATS_TEST_TMPDIR/flag-seen'"
  run --separate-stderr "$RP" wait 00000002 1
  [ "$status" -eq 4 ]
  [ "$output" = "$(printf 'new\nold\n$ cd /srv/app2')" ]
  [[ "$stderr" == *"rex-pane: no command ended in 00000002 in 1 s"* ]]
  [ -e "$BATS_TEST_TMPDIR/flag-seen" ]
  [ ! -e "$(flag 2)" ]
}

@test "a flag that goes with no new record of an end does not end the wait" {
  wait_env
  export REX_PANE_POLL=0.1
  printf '%s\n' '{"records":[{"id":"watch","state":"done","msg":"ls · exit 0","updated_at":"t1"}]}' \
    >"$FAKE_DIR/rex/status-$(block 2).json"
  after_calls 2 "rm -f '$(flag 2)'"
  run --separate-stderr "$RP" wait 00000002 1
  [ "$status" -eq 4 ]
  [[ "$stderr" == *"rex-pane: the watch flag of 00000002 went away: the wait goes on, with no exit code"* ]]
  [[ "$stderr" != *"command in 00000002 ended"* ]]
}

@test "wait exits 1 when the pane closes and Renux removes its flag" {
  wait_env
  # A process look that works first, then a look with no flag in a closed pane.
  after_calls 1 "case \$n in
    1) rm -f '$(flag 2)' ;;
    *) grep -v -F '$(block 2)' '$FAKE_DIR/rex/blocks.jsonl' >'$FAKE_DIR/rex/b.tmp'; mv '$FAKE_DIR/rex/b.tmp' '$FAKE_DIR/rex/blocks.jsonl' ;;
  esac"
  run "$RP" wait 00000002 5
  [ "$status" -eq 1 ]
  [[ "$output" == *"rex-pane: the pane 00000002 is gone"* ]]
}

@test "wait keeps a watch flag of the user" {
  wait_env
  export REX_PANE_POLL=0.1
  mkdir -p "$(dirname "$(flag 2)")"
  : >"$(flag 2)"
  run "$RP" wait 00000002 1
  [ "$status" -eq 4 ]
  [ -e "$(flag 2)" ]
}

@test "wait does not end while the program runs" {
  wait_env
  export REX_PANE_POLL=0.1
  run_program 2
  printf 'a\nb\n' >"$FAKE_DIR/rex/capture.txt"
  after_calls 2 "printf 'a\nb\nc\n' >'$FAKE_DIR/rex/capture.txt'"
  run "$RP" wait 00000002 1
  [ "$status" -eq 4 ]
}

@test "wait goes on after one failed Rex call" {
  wait_env
  run_program 2
  local blocks="$FAKE_DIR/rex/blocks.jsonl"
  cp "$blocks" "$FAKE_DIR/rex/blocks.keep"
  after_calls 2 "case \$n in
    2) grep -v -F '$(block 2)' '$blocks' >'$blocks.tmp'; mv '$blocks.tmp' '$blocks' ;;
    3) cp '$FAKE_DIR/rex/blocks.keep' '$blocks' ;;
    4) rm '$(flag 2)'
       printf '%s\\n' '{\"records\":[{\"id\":\"watch\",\"state\":\"done\",\"msg\":\"x · exit 0\"}]}' >'$FAKE_DIR/rex/status-$(block 2).json' ;;
  esac"
  run --separate-stderr "$RP" wait 00000002 5
  [ "$status" -eq 0 ]
  [[ "$stderr" == *"ended"* ]]
}

@test "wait exits 1 when the pane closes or its shell ends" {
  wait_env
  run_program 2
  after_calls 2 "grep -v -F '$(block 2)' '$FAKE_DIR/rex/blocks.jsonl' >'$FAKE_DIR/rex/b.tmp'; mv '$FAKE_DIR/rex/b.tmp' '$FAKE_DIR/rex/blocks.jsonl'"
  run "$RP" wait 00000002 5
  [ "$status" -eq 1 ]
  [[ "$output" == *"rex-pane: the pane 00000002 is gone"* ]]
  [ ! -e "$(flag 2)" ]
  cp "$ORCH/fixtures/rex/process-exited.json" "$FAKE_DIR/rex/process-$(block 3).json"
  run "$RP" wait 00000003 5
  [ "$status" -eq 1 ]
  [[ "$output" == *"rex-pane: the shell of 00000003 ended"* ]]
}

@test "wait with a bad time or a bad number of arguments is a usage error" {
  local a
  for a in "" "00000002 0" "00000002 x" "00000002 5 6"; do
    # shellcheck disable=SC2086 # split the arguments on purpose
    run "$RP" wait $a
    [ "$status" -eq 2 ]
    [[ "$output" == *"wait PANE [SECONDS]"* ]]
  done
  [ ! -s "$FAKE_LOG" ]
}

@test "wait refuses the own pane and a pane of another tab" {
  wait_env
  run "$RP" wait 00000001 5
  [ "$status" -eq 3 ]
  run "$RP" wait 00000004 5
  [ "$status" -eq 3 ]
}
