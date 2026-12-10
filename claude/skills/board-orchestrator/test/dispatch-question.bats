#!/usr/bin/env bats
# dispatch.sh question, question-done and questions: the orchestrator records each of its
# questions in the file questions-BOARD.jsonl of the state folder. The switchboard pane
# reads that file and shows the open questions (SKILL.md, "Questions").

bats_require_minimum_version 1.5.0
load helper

setup() {
  base_setup
  Q="$XDG_STATE_HOME/board-orchestrator-hc/questions-garden.jsonl"
  F="$BATS_TEST_TMPDIR/question.txt"
}

dispatch() { run bash "$SKILL_DIR/dispatch.sh" "$@"; }

# ask TEXT: write TEXT to the question file and run question garden.
ask() {
  printf '%b' "$1" >"$F"
  dispatch question garden "$F"
}

@test "question prints the text and numbers the options from 1" {
  ask 'Apply the vault changes of X?\n\nYes\nNo\n'
  [ "$status" -eq 0 ]
  [ "$output" = "$(printf 'I ask: Apply the vault changes of X?\n\n1. Yes\n2. No')" ]
  [ "$(wc -l <"$Q")" -eq 1 ]
  [ "$(jq -c '[.op, .n, .options]' "$Q")" = '["add",1,[[1,"Yes"],[2,"No"]]]' ]
  [[ "$(jq -r .at "$Q")" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9:]{8}Z$ ]]
}

@test "option numbers continue after the open questions" {
  ask 'First?\n\nA\nB\n'
  ask 'Second?\n\nC\nD\n'
  [ "$output" = "$(printf 'I ask: Second?\n\n3. C\n4. D')" ]
  [ "$(tail -n 1 "$Q" | jq .n)" -eq 2 ]
}

@test "option numbers start at 1 again when no question is open" {
  ask 'First?\n\nA\nB\n'
  dispatch question-done garden 1
  [ "$status" -eq 0 ]
  ask 'Second?\n\nC\nD\n'
  [ "$output" = "$(printf 'I ask: Second?\n\n1. C\n2. D')" ]
  [ "$(tail -n 1 "$Q" | jq .n)" -eq 2 ]
}

@test "a question with no option prints only the I ask line" {
  ask 'Which project?\n'
  [ "$status" -eq 0 ]
  [ "$output" = "I ask: Which project?" ]
  [ "$(jq -c .options "$Q")" = '[]' ]
}

@test "a leading I ask, dash or number is removed" {
  ask 'I ask: Which?\n\n- Red\n3. Blue\n'
  [ "$output" = "$(printf 'I ask: Which?\n\n1. Red\n2. Blue')" ]
}

@test "a question of two lines keeps its lines" {
  ask 'Send the cards?\nStart makes a worker start.\n\nSave\nStart\n'
  [ "$output" = "$(printf 'I ask: Send the cards?\nStart makes a worker start.\n\n1. Save\n2. Start')" ]
  [ "$(jq -r .text "$Q")" = "$(printf 'Send the cards?\nStart makes a worker start.')" ]
}

@test "a question with shell characters keeps its text" {
  text='Say "hi" $HOME `x` <b> '"'y'"' 🟢?'
  printf '%s\n\nYes\n' "$text" >"$F"
  dispatch question garden "$F"
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "I ask: $text" ]
  [ "$(jq -r .text "$Q")" = "$text" ]
}

@test "question-done closes once" {
  ask 'First?\n\nA\n'
  dispatch question-done garden 1
  dispatch question-done garden 1
  [ "$status" -eq 0 ]
  [ "$(jq -c 'select(.op == "done") | .n' "$Q")" = 1 ]
  dispatch question-done garden 9
  [ "$status" -eq 0 ]
  [ "$(wc -l <"$Q")" -eq 2 ]
  dispatch question-done garden x
  [ "$status" -eq 2 ]
}

@test "questions lists the open ones with age and options" {
  ask 'First?\n\nA\nB\n'
  ask 'Second?\nMore text.\n\nC\nD\n'
  dispatch question-done garden 1
  dispatch questions garden
  [ "$status" -eq 0 ]
  [ "${#lines[@]}" -eq 1 ]
  [[ "$output" =~ ^2$'\t'[0-9]+s$'\t''Second? More text.'$'\t''3. C | 4. D'$ ]]
}

@test "questions prints nothing with no open question" {
  dispatch questions garden
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "a question with the text of an open question adds nothing" {
  ask 'Start X?\n\nYes\nNo\n'
  ask 'Start X?\n\nStart\nCard only\n'
  [ "$status" -eq 0 ]
  [ "$output" = "question: «1» is open with the same text. Write nothing." ]
  [ "$(wc -l <"$Q")" -eq 1 ]
}

@test "case and spaces do not make a new question" {
  ask 'Start   X?\nNow.\n\nYes\n'
  ask 'I ask: start x? now.\n\nYes\n'
  [ "$output" = "question: «1» is open with the same text. Write nothing." ]
  [ "$(wc -l <"$Q")" -eq 1 ]
}

@test "the text of a closed question is a new question" {
  ask 'Start X?\n\nYes\n'
  dispatch question-done garden 1
  ask 'Start X?\n\nYes\n'
  [ "$output" = "$(printf 'I ask: Start X?\n\n1. Yes')" ]
  [ "$(tail -n 1 "$Q" | jq .n)" -eq 2 ]
}

@test "asks prints one line for each open question with its options" {
  ask 'First?\n\nA\nB\n'
  ask 'Second?\nMore text.\n\nC\nD\n'
  ask 'Third?\n\nE\n'
  dispatch question-done garden 1
  dispatch asks garden
  [ "$status" -eq 0 ]
  [ "${#lines[@]}" -eq 2 ]
  [[ "${lines[0]}" =~ ^«2»\ [0-9]+s\ Second\?\ More\ text\.\ —\ 3\.\ C\ \|\ 4\.\ D$ ]]
  [[ "${lines[1]}" =~ ^«3»\ [0-9]+s\ Third\?\ —\ 5\.\ E$ ]]
}

@test "asks gives a question with no option no dash part" {
  ask 'Which project?\n'
  dispatch asks garden
  [[ "$output" =~ ^«1»\ [0-9]+s\ Which\ project\?$ ]]
}

@test "asks prints No open question. with none" {
  dispatch asks garden
  [ "$status" -eq 0 ]
  [ "$output" = "No open question." ]
}

@test "quiet prints only the quiet line with no open question" {
  ask 'First?\n\nA\n'
  dispatch question-done garden 1
  dispatch quiet garden
  [ "$status" -eq 0 ]
  [ "$output" = "Nothing for you." ]
}

@test "quiet adds the open questions after the quiet line" {
  ask 'First?\n\nA\nB\n'
  ask 'Second?\n\nC\n'
  dispatch quiet garden
  [ "$status" -eq 0 ]
  [ "${#lines[@]}" -eq 3 ]
  [ "${lines[0]}" = "Nothing for you. Open questions:" ]
  [[ "${lines[1]}" =~ ^«1»\ [0-9]+s\ First\?\ —\ 1\.\ A\ \|\ 2\.\ B$ ]]
  [[ "${lines[2]}" =~ ^«2»\ [0-9]+s\ Second\?\ —\ 3\.\ C$ ]]
}

@test "a second quiet of a session gives one line with the numbers and the oldest age" {
  export CLAUDE_CODE_SESSION_ID=s1
  ask 'First?\n\nA\n'
  ask 'Second?\n\nB\n'
  dispatch quiet garden
  [ "${#lines[@]}" -eq 3 ]
  dispatch quiet garden
  [ "$status" -eq 0 ]
  [[ "$output" =~ ^Nothing\ for\ you\.\ Open\ questions:\ «1»\ «2»,\ the\ oldest\ [0-9]+s\.$ ]]
  dispatch question-done garden 1
  dispatch quiet garden
  [[ "$output" =~ ^Nothing\ for\ you\.\ Open\ questions:\ «2»,\ the\ oldest\ [0-9]+s\.$ ]]
  dispatch asks garden
  [ "${#lines[@]}" -eq 1 ]
  [[ "${lines[0]}" =~ ^«2»\ [0-9]+s\ Second\?\ —\ 2\.\ B$ ]]
}

@test "quiet gives the full list again for a new question, another session or no session" {
  export CLAUDE_CODE_SESSION_ID=s1
  ask 'First?\n\nA\n'
  dispatch quiet garden
  dispatch quiet garden
  [ "${#lines[@]}" -eq 1 ]
  ask 'Second?\n\nB\n'
  dispatch quiet garden
  [ "${#lines[@]}" -eq 3 ]
  CLAUDE_CODE_SESSION_ID=s2 dispatch quiet garden
  [ "${#lines[@]}" -eq 3 ]
  unset CLAUDE_CODE_SESSION_ID
  dispatch quiet garden
  dispatch quiet garden
  [ "${#lines[@]}" -eq 3 ]
}

@test "quiet gives the full list again after a compact of the session" {
  export CLAUDE_CODE_SESSION_ID=s1
  ask 'First?\n\nA\n'
  dispatch quiet garden
  dispatch quiet garden
  [ "${#lines[@]}" -eq 1 ]
  REX_BLOCK=b1 BOARD=garden BOARD_ROLE=orchestrator run bash "$SKILL_DIR/hooks/compact.sh" <<<'{"session_id":"s1"}'
  dispatch quiet garden
  [ "${#lines[@]}" -eq 2 ]
}

@test "asks and quiet need a board" {
  run --separate-stderr bash "$SKILL_DIR/dispatch.sh" asks
  [ "$status" -eq 2 ]
  [ "$stderr" = "usage: dispatch.sh asks BOARD" ]
  run --separate-stderr bash "$SKILL_DIR/dispatch.sh" quiet
  [ "$status" -eq 2 ]
  [ "$stderr" = "usage: dispatch.sh quiet BOARD" ]
}

@test "an add line with no text breaks no read" {
  ask 'First?\n\nA\n'
  printf '{"op":"add","n":99,"at":"x"}\n' >>"$Q"
  ask 'Second?\n\nB\n'
  [ "$status" -eq 0 ]
  [ "$output" = "$(printf 'I ask: Second?\n\n2. B')" ]
  dispatch quiet garden
  [ "$status" -eq 0 ]
  [ "${#lines[@]}" -eq 3 ]
}

@test "a broken line does not stop the reads" {
  ask 'First?\n\nA\n'
  printf '{"op":"add","n":\n' >>"$Q"
  ask 'Second?\n\nB\n'
  [ "$output" = "$(printf 'I ask: Second?\n\n2. B')" ]
  dispatch questions garden
  [ "${#lines[@]}" -eq 2 ]
}

@test "the board name becomes its slug" {
  printf 'Which?\n' >"$F"
  dispatch question "My Garden" "$F"
  [ "$status" -eq 0 ]
  [ -s "$XDG_STATE_HOME/board-orchestrator-hc/questions-my-garden.jsonl" ]
}

@test "a missing or empty file gives exit 2 and writes nothing" {
  dispatch question garden "$BATS_TEST_TMPDIR/none.txt"
  [ "$status" -eq 2 ]
  : >"$F"
  dispatch question garden "$F"
  [ "$status" -eq 2 ]
  [ ! -e "$Q" ]
}

@test "an add drops the questions closed more than 7 days ago, and keeps the highest n" {
  old=2026-01-01T00:00:00Z
  mkdir -p "$(dirname "$Q")"
  {
    jq -cn --arg at "$old" '{op: "add", n: 1, at: $at, text: "Old?", options: []}'
    jq -cn --arg at "$old" '{op: "done", n: 1, at: $at}'
    jq -cn --arg at "$old" '{op: "add", n: 2, at: $at, text: "Old open?", options: []}'
    jq -cn --arg at "$old" '{op: "add", n: 3, at: $at, text: "Old last?", options: []}'
    jq -cn --arg at "$old" '{op: "done", n: 3, at: $at}'
  } >"$Q"
  ask 'New?\n'
  [ "$(jq -c 'select(.op == "add") | .n' "$Q" | tr '\n' ' ')" = "2 3 4 " ]
  [ "$(jq -c 'select(.op == "done") | .n' "$Q" | tr '\n' ' ')" = "3 " ]
}

@test "parallel questions all get their line and their own number" {
  # Each call has its own text: the same text twice is one question.
  for i in $(seq 1 40); do printf 'Race %s?\n\nA\n' "$i" >"$F-$i"; done
  # 3 rounds of 40 calls: one round seldom shows a lost line.
  mkdir -p "$(dirname "$Q")"
  for round in 1 2 3; do
    : >"$Q"
    for i in $(seq 1 40); do
      bash "$SKILL_DIR/dispatch.sh" question garden "$F-$i" >"$BATS_TEST_TMPDIR/out-$round-$i" &
    done
    wait
    [ "$(wc -l <"$Q")" -eq 40 ]
    [ "$(jq -s 'map(.n) | unique | length' "$Q")" -eq 40 ]
    # Each call prints the option number of its own add line: 40 different numbers.
    [ "$(cat "$BATS_TEST_TMPDIR"/out-"$round"-* | grep '^[0-9]*\. A$' | sort -u | wc -l)" -eq 40 ]
  done
}

@test "a lock of a dead holder does not block a question" {
  mkdir -p "$Q.lock"
  printf '999999\n' >"$Q.lock/pid"
  ask 'After a crash?\n\nA\n'
  [ "$status" -eq 0 ]
  [ "$(wc -l <"$Q")" -eq 1 ]
}
