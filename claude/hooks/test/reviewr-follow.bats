#!/usr/bin/env bats
# Tests for claude/hooks/reviewr-follow.sh: a file edit of the agent points ctrl+b d of
# its Renux pane at the git root of that file, with no reviewr-target call.
# Run: bats claude/hooks/test/

SCRIPT="$BATS_TEST_DIRNAME/../reviewr-follow.sh"
PICK="$BATS_TEST_DIRNAME/../../../config/rex/bin/reviewr-pick"
SETTINGS="$BATS_TEST_DIRNAME/../../settings.json"

setup() {
  export XDG_STATE_HOME="$BATS_TEST_TMPDIR/state"
  export REX_BLOCK=blk1
  REC="$XDG_STATE_HOME/rex/reviewr/blk1.json"
  PANE="$BATS_TEST_TMPDIR/pane"
  git init -q "$PANE"
  WT="$BATS_TEST_TMPDIR/wt"
  git init -q "$WT"
  mkdir -p "$WT/deep"
  WT_REAL=$(cd "$WT" && pwd -P)
}

# edit TOOL PATH: run the hook on a PostToolUse input of TOOL for the file PATH.
edit() {
  local key=file_path
  [ "$1" != NotebookEdit ] || key=notebook_path
  run bash "$SCRIPT" < <(jq -n --arg t "$1" --arg k "$key" --arg p "$2" --arg c "$PANE" \
    '{hook_event_name: "PostToolUse", tool_name: $t, tool_input: {($k): $p}, cwd: $c}')
}

# session SOURCE: run the hook on a SessionStart input with SOURCE.
session() {
  run bash "$SCRIPT" < <(jq -n --arg s "$1" '{hook_event_name: "SessionStart", source: $s}')
}

# record DIR: write the record of reviewr-target.
record() {
  mkdir -p "$(dirname "$REC")"
  jq -n --arg d "$1" '{dir: $d}' >"$REC"
}

@test "an Edit in a repo writes the record of the git root with no base" {
  touch "$WT/deep/a.txt"
  edit Edit "$WT/deep/a.txt"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  [ "$(jq -c . "$REC")" = "$(jq -cn --arg d "$WT_REAL" '{dir: $d}')" ]
}

@test "a Write, a MultiEdit and a NotebookEdit also write the record" {
  for tool in Write MultiEdit NotebookEdit; do
    rm -f "$REC"
    touch "$WT/deep/b.ipynb"
    edit "$tool" "$WT/deep/b.ipynb"
    [ "$status" -eq 0 ]
    [ "$(jq -r .dir "$REC")" = "$WT_REAL" ]
  done
}

@test "the hook writes nothing outside Renux" {
  unset REX_BLOCK
  touch "$WT/a.txt"
  edit Edit "$WT/a.txt"
  [ "$status" -eq 0 ]
  [ ! -e "$XDG_STATE_HOME/rex" ]
}

@test "an Edit of a file out of a repo keeps the record" {
  record "$PANE"
  mkdir -p "$BATS_TEST_TMPDIR/scratch"
  touch "$BATS_TEST_TMPDIR/scratch/n.md"
  edit Write "$BATS_TEST_TMPDIR/scratch/n.md"
  [ "$status" -eq 0 ]
  [ "$(jq -r .dir "$REC")" = "$PANE" ]
}

@test "an Edit in the repo of a reviewr-target subfolder keeps the record" {
  record "$WT_REAL/deep"
  touch "$WT/a.txt"
  edit Edit "$WT/a.txt"
  [ "$status" -eq 0 ]
  [ "$(jq -r .dir "$REC")" = "$WT_REAL/deep" ]
}

@test "an Edit in another repo replaces the record" {
  record "$(cd "$PANE" && pwd -P)"
  touch "$WT/a.txt"
  edit Edit "$WT/a.txt"
  [ "$status" -eq 0 ]
  [ "$(jq -r .dir "$REC")" = "$WT_REAL" ]
}

@test "an Edit in a linked worktree gives the root of the worktree" {
  git -C "$PANE" commit -q --allow-empty -m init
  git -C "$PANE" worktree add -q -b feat "$BATS_TEST_TMPDIR/linked"
  mkdir -p "$BATS_TEST_TMPDIR/linked/x"
  touch "$BATS_TEST_TMPDIR/linked/x/f.txt"
  edit Edit "$BATS_TEST_TMPDIR/linked/x/f.txt"
  [ "$status" -eq 0 ]
  [ "$(jq -r .dir "$REC")" = "$(cd "$BATS_TEST_TMPDIR/linked" && pwd -P)" ]
}

@test "an Edit in a Claude Code isolation worktree keeps the record" {
  record "$WT_REAL"
  iso="$PANE/.claude/worktrees/agent-1"
  git init -q "$iso"
  touch "$iso/f.txt"
  edit Edit "$iso/f.txt"
  [ "$status" -eq 0 ]
  [ "$(jq -r .dir "$REC")" = "$WT_REAL" ]
}

@test "an Edit in the .git folder keeps the record" {
  record "$WT_REAL"
  edit Edit "$PANE/.git/info/exclude"
  [ "$status" -eq 0 ]
  [ "$(jq -r .dir "$REC")" = "$WT_REAL" ]
}

@test "a tool call with no path writes nothing" {
  run bash "$SCRIPT" <<<'{"hook_event_name":"PostToolUse","tool_name":"Edit","tool_input":{}}'
  [ "$status" -eq 0 ]
  [ ! -e "$REC" ]
}

@test "a bad input exits 0 and writes nothing" {
  run bash "$SCRIPT" <<<'not json'
  [ "$status" -eq 0 ]
  [ ! -e "$REC" ]
}

@test "a new or cleared session removes the record of the pane" {
  for src in startup clear; do
    record "$WT_REAL"
    session "$src"
    [ "$status" -eq 0 ]
    [ ! -e "$REC" ]
  done
}

@test "a resumed or compacted session keeps the record" {
  for src in resume compact; do
    record "$WT_REAL"
    session "$src"
    [ "$status" -eq 0 ]
    [ "$(jq -r .dir "$REC")" = "$WT_REAL" ]
  done
}

@test "reviewr-pick opens the worktree of the last Edit, not the pane folder" {
  touch "$WT/a.txt"
  edit Edit "$WT/a.txt"
  run "$PICK" blk1 "$PANE"
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "$WT_REAL" ]
}

@test "the settings run the hook after an edit tool and at the session start" {
  post=$(jq -r '.hooks.PostToolUse[] | select(any(.hooks[]; .command | contains("reviewr-follow.sh"))) | .matcher' "$SETTINGS")
  for tool in Edit Write MultiEdit NotebookEdit; do
    [[ $tool =~ $post ]]
  done
  [[ ! Bash =~ $post ]]
  start=$(jq -r '.hooks.SessionStart[] | select(any(.hooks[]; .command | contains("reviewr-follow.sh"))) | .matcher' "$SETTINGS")
  [[ startup =~ $start ]]
  [[ clear =~ $start ]]
  [[ ! resume =~ $start ]]
}
