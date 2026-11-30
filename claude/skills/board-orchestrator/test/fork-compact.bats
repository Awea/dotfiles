#!/usr/bin/env bats
# fork-compact.sh: a compacted fork of an old session, then the worker claude on it.

bats_require_minimum_version 1.5.0
load helper

TITLE='Fix the "x" $y *'
FOCUS='Keep what you need for the next task: Fix the "x" $y *. Keep the files, the decisions, the commands and the facts of the user that bear on it. Drop the work of the old card that is done, unless the next task needs it.'

setup() {
  base_setup
  LOG="$BATS_TEST_TMPDIR/fork.log"
  # A fake claude: it keeps its argv, then acts as FAKE_CLAUDE tells: ok writes the
  # transcript of NEW and exits 0, empty exits 0 with no transcript, fail exits 1, hang
  # sleeps. partial writes the transcript of NEW, then fails. int sends a Ctrl-C to fork-compact.sh, as the terminal does, then sleeps.
  cat >"$FAKE_DIR/claude" <<'EOF'
#!/usr/bin/env bash
printf '%s\0' "$@" >"$FAKE_DIR/claude.args"
printf '%s\n' "${FORK_COMPACT:-}" >"$FAKE_DIR/claude.env"
t="$HOME/.claude/projects/-wt/NEW.jsonl"
mkdir -p "$(dirname "$t")"
case "${FAKE_CLAUDE:-ok}" in
  ok) printf '{}\n{}\n{}\n' >"$t" ;;
  partial) : >"$t"; exit 1 ;;
  # slowdie writes the fork, and on a kill it writes again before it ends.
  slowdie) : >"$t"; trap 'sleep 1; printf late >>"$t"; exit 143' TERM; while :; do sleep 0.1; done ;;
  empty) ;;
  fail) exit 1 ;;
  hang) exec sleep 30 ;;
  int) kill -INT "$PPID"; exec sleep 30 ;;
esac
EOF
  chmod +x "$FAKE_DIR/claude"
  export PATH="$FAKE_DIR:$PATH"
}

fork() {
  run --separate-stderr bash "$SKILL_DIR/fork-compact.sh" OLD NEW "$LOG" "$TITLE" -- \
    printf '%s\n' claude --session-id NEW -n x -- prompt
}

@test "fork-compact.sh runs the headless fork with the focus, then resumes NEW" {
  fork
  [ "$status" -eq 0 ]
  mapfile -d '' args <"$FAKE_DIR/claude.args"
  [ "${args[*]:0:6}" = "-p --resume OLD --fork-session --session-id NEW" ]
  [ "${args[6]}" = "/compact $FOCUS" ]
  [ "${#args[@]}" -eq 7 ]
  [ "${lines[-7]}" = claude ]
  [ "${lines[-6]}" = --resume ]
  [ "${lines[-5]}" = NEW ]
  [[ "$output" != *--session-id* ]]
}

@test "fork-compact.sh starts fresh when the compact fails" {
  FAKE_CLAUDE=fail fork
  [ "$status" -eq 0 ]
  [ "${lines[-6]}" = --session-id ]
  [ "${lines[-5]}" = NEW ]
  [ "$(tail -n 1 "$LOG")" = "fork-compact: exit 1" ]
}

@test "fork-compact.sh starts fresh when claude makes no transcript" {
  FAKE_CLAUDE=empty fork
  [ "$status" -eq 0 ]
  [ "${lines[-6]}" = --session-id ]
  [ "${lines[-5]}" = NEW ]
}

@test "fork-compact.sh moves aside the transcript of a failed fork" {
  FAKE_CLAUDE=partial fork
  [ "${lines[-6]}" = --session-id ]
  [ ! -e "$HOME/.claude/projects/-wt/NEW.jsonl" ]
  [ -e "$HOME/.claude/projects/-wt/NEW.jsonl.failed-fork" ]
  [ ! -e "$XDG_STATE_HOME/board-orchestrator-hc/forks/NEW.lines" ]
}

@test "fork-compact.sh waits for a killed compact to end, then moves its transcript aside" {
  FAKE_CLAUDE=slowdie FORK_COMPACT_LIMIT=1 fork
  [ "${lines[-6]}" = --session-id ]
  [ ! -e "$HOME/.claude/projects/-wt/NEW.jsonl" ]
  [ "$(cat "$HOME/.claude/projects/-wt/NEW.jsonl.failed-fork")" = late ]
}

@test "fork-compact.sh keeps the line count of the fork" {
  fork
  [ "$(cat "$XDG_STATE_HOME/board-orchestrator-hc/forks/NEW.lines")" = 3 ]
}

@test "fork-compact.sh tells the compact hook that the headless fork runs" {
  fork
  [ "$(cat "$FAKE_DIR/claude.env")" = 1 ]
}

@test "fork-compact.sh kills a compact at the time limit" {
  start=$SECONDS
  FAKE_CLAUDE=hang FORK_COMPACT_LIMIT=1 fork
  [ $((SECONDS - start)) -lt 10 ]
  [ "${lines[-6]}" = --session-id ]
  last=$(tail -n 1 "$LOG")
  [[ "$last" == "fork-compact: exit "* ]]
  [ "$last" != "fork-compact: exit 0" ]
}

@test "fork-compact.sh starts fresh at once after a Ctrl-C" {
  start=$SECONDS
  FAKE_CLAUDE=int fork
  [ $((SECONDS - start)) -lt 10 ]
  [ "${lines[-6]}" = --session-id ]
  [ "$(tail -n 1 "$LOG")" != "fork-compact: exit 0" ]
}

@test "fork-compact.sh prints the start line at once and keeps it in LOG" {
  fork
  [ "${lines[0]}" = "fork-compact: compact of the session OLD for: $TITLE" ]
  [ "$(head -n 1 "$LOG")" = "fork-compact: compact of the session OLD for: $TITLE" ]
}

@test "fork-compact.sh exits 2 with no --" {
  run --separate-stderr bash "$SKILL_DIR/fork-compact.sh" OLD NEW "$LOG" "$TITLE" printf x
  [ "$status" -eq 2 ]
  [ "$stderr" = "usage: fork-compact.sh OLD NEW LOG TITLE -- CMD..." ]
}
