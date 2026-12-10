#!/usr/bin/env bats
# Tests for claude/hooks/turn-status.sh. REX_TURN_TTY sends the reports to a file in place
# of the terminal, so that no test writes to the real pane.
# Run: bats claude/hooks/test/
# shellcheck disable=SC2030,SC2031 # Each test sets its own env: bats runs each test in a subshell.

SCRIPT="$BATS_TEST_DIRNAME/../turn-status.sh"

setup() {
  export XDG_STATE_HOME="$BATS_TEST_TMPDIR/state"
  # A board worker runs the tests too: its role changes the end of a wait.
  unset BOARD BOARD_ROLE
  export REX_BLOCK=block:01a2-fake REX_TURN_TTY="$BATS_TEST_TMPDIR/tty"
  : >"$REX_TURN_TTY"
  MARK="$XDG_STATE_HOME/claude-turn/01a2-fake"
  SUMMARY="$XDG_STATE_HOME/claude-turn/01a2-fake.summary"
}

# keep_summary: the sentence that rex-summary keeps for this pane ("Patches", in base64).
keep_summary() { mkdir -p "$(dirname "$SUMMARY")" && printf 'UGF0Y2hlcw==\n' >"$SUMMARY"; }

# hook EVENT JSON: run the hook for EVENT (end or start) with JSON on stdin.
hook() { run bash -c 'printf %s "$2" | "$1" "$3"' _ "$SCRIPT" "$2" "$1"; }

@test "the end of a turn writes the turn record and a mark" {
  hook end '{"hook_event_name":"Stop","session_id":"s1"}'
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  [ "$(cat "$REX_TURN_TTY")" = $'\033]7501;id=turn:state=done:app=claude-code\033\\' ]
  [ -f "$MARK" ]
}

@test "the start of a turn after an end clears the turn record and the mark" {
  hook end '{"hook_event_name":"Stop"}'
  : >"$REX_TURN_TTY"
  hook start '{"hook_event_name":"UserPromptSubmit","prompt":"go"}'
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  [ "$(cat "$REX_TURN_TTY")" = $'\033]7501;state=clear:id=turn\033\\' ]
  [ ! -e "$MARK" ]
}

@test "a tool of the main agent clears the turn record" {
  hook end '{"hook_event_name":"Stop"}'
  : >"$REX_TURN_TTY"
  hook start '{"hook_event_name":"PreToolUse","tool_name":"Bash","tool_input":{"command":"ls"}}'
  [ "$status" -eq 0 ]
  grep -qF 'state=clear:id=turn' "$REX_TURN_TTY"
  [ ! -e "$MARK" ]
}

@test "a tool of a subagent keeps the turn record" {
  hook end '{"hook_event_name":"Stop"}'
  : >"$REX_TURN_TTY"
  hook start '{"hook_event_name":"PreToolUse","agent_id":"a1","agent_type":"general-purpose","tool_name":"Bash"}'
  [ "$status" -eq 0 ]
  [ ! -s "$REX_TURN_TTY" ]
  [ -f "$MARK" ]
}

@test "a start with no mark writes nothing" {
  hook start '{"hook_event_name":"PreToolUse","tool_name":"Bash"}'
  [ "$status" -eq 0 ]
  [ ! -s "$REX_TURN_TTY" ]
}

@test "the start finds the terminal of the end in the mark" {
  hook end '{"hook_event_name":"Stop"}'
  other="$BATS_TEST_TMPDIR/other-tty"
  printf '%s\n' "$other" >"$MARK"
  : >"$other"
  unset REX_TURN_TTY
  export REX_TURN_PID=1
  hook start '{"hook_event_name":"UserPromptSubmit"}'
  [ "$status" -eq 0 ]
  grep -qF 'state=clear:id=turn' "$other"
}

@test "does nothing outside Rex" {
  unset REX_BLOCK
  hook end '{"hook_event_name":"Stop"}'
  [ "$status" -eq 0 ]
  [ ! -s "$REX_TURN_TTY" ]
  [ ! -e "$XDG_STATE_HOME/claude-turn" ]
}

@test "a turn end with no terminal exits 0 and writes no mark" {
  unset REX_TURN_TTY
  # The search for a terminal starts at pid 1: no parent has one.
  export REX_TURN_PID=1
  hook end '{"hook_event_name":"Stop"}'
  [ "$status" -eq 0 ]
  [ ! -e "$MARK" ]
}

@test "with no mark, the end writes no turn record: no start would clear it" {
  : >"$BATS_TEST_TMPDIR/file"
  export XDG_STATE_HOME="$BATS_TEST_TMPDIR/file"
  hook end '{"hook_event_name":"Stop"}'
  [ "$status" -eq 0 ]
  [ ! -s "$REX_TURN_TTY" ]
}

# The Stop input of an agent that ended its turn to wait for its own background job.
# shellcheck disable=SC2016 # The backticks are Markdown in the message, not a command.
WAIT_JOB='{"hook_event_name":"Stop","last_assistant_message":"State, step 3 of 5.\n\nI wait for `job-a` and `job-b`.\n","background_tasks":[{"id":"b1","type":"shell","status":"running","description":"Wait for job-a"}],"session_crons":[]}'

@test "an end that waits for its own background job keeps the agent working" {
  hook end "$WAIT_JOB"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  [ ! -s "$REX_TURN_TTY" ]
  [ ! -e "$MARK" ]
}

@test "an end that waits for its own background job clears an old turn record" {
  hook end '{"hook_event_name":"Stop"}'
  : >"$REX_TURN_TTY"
  hook end "$WAIT_JOB"
  [ "$status" -eq 0 ]
  [ "$(cat "$REX_TURN_TTY")" = $'\033]7501;state=clear:id=turn\033\\' ]
  [ ! -e "$MARK" ]
}

@test "an end that waits for a wakeup of the session keeps the agent working" {
  hook end '{"hook_event_name":"Stop","last_assistant_message":"I wait for the next check.","background_tasks":[],"session_crons":[{"id":"c1","schedule":"5 10 24 11 *","recurring":false,"prompt":"go"}]}'
  [ "$status" -eq 0 ]
  [ ! -s "$REX_TURN_TTY" ]
  [ ! -e "$MARK" ]
}

@test "an end that waits for a job with no background work shows done: nothing wakes the agent" {
  hook end '{"hook_event_name":"Stop","last_assistant_message":"I wait for job-a.","background_tasks":[],"session_crons":[]}'
  [ "$status" -eq 0 ]
  grep -qF 'id=turn:state=done' "$REX_TURN_TTY"
  [ -f "$MARK" ]
}

@test "an end with a question to the user shows done, also while a background shell runs" {
  hook end '{"hook_event_name":"Stop","last_assistant_message":"I wait for job-a.\n\nDo you agree with A?","background_tasks":[{"id":"b1","type":"shell","status":"running","description":"old shell"}]}'
  [ "$status" -eq 0 ]
  grep -qF 'id=turn:state=done' "$REX_TURN_TTY"
  [ -f "$MARK" ]
}

@test "a failed turn shows done, also after a wait line and with a background task" {
  hook end '{"hook_event_name":"StopFailure","error":"server_error","last_assistant_message":"I wait for job-a.","background_tasks":[{"id":"b1","type":"shell","status":"running","description":"job-a"}]}'
  [ "$status" -eq 0 ]
  grep -qF 'id=turn:state=done' "$REX_TURN_TTY"
}

@test "a wait line that ends on a question to the user shows done" {
  hook end '{"hook_event_name":"Stop","last_assistant_message":"I wait for job-a. Do you agree with A?","background_tasks":[{"id":"b1","type":"shell","status":"running","description":"job-a"}]}'
  [ "$status" -eq 0 ]
  grep -qF 'id=turn:state=done' "$REX_TURN_TTY"
}

@test "a bold wait line keeps the agent working" {
  hook end '{"hook_event_name":"Stop","last_assistant_message":"**I wait for** job-a.","background_tasks":[{"id":"b1","type":"shell","status":"running","description":"job-a"}]}'
  [ "$status" -eq 0 ]
  [ ! -s "$REX_TURN_TTY" ]
}

# The Stop input of an agent whose background reviewer runs, with any last line.
reviewer_end() {
  hook end "$(jq -cn --arg m "$1" '{hook_event_name:"Stop",last_assistant_message:$m,background_tasks:[{id:"a1",type:"subagent",status:"running",description:"Review the branch",agent_type:"reviewer"}],session_crons:[]}')"
}

@test "an end while a background subagent runs keeps the agent working, with any wording" {
  reviewer_end $'Summary.\n\nI still wait for the reviewer.'
  [ "$status" -eq 0 ]
  [ ! -s "$REX_TURN_TTY" ]
  [ ! -e "$MARK" ]
  reviewer_end 'The whole-branch review is still running.'
  [ "$status" -eq 0 ]
  [ ! -s "$REX_TURN_TTY" ]
}

@test "an end with a question while a background subagent runs keeps the agent working: the subagent wakes it" {
  # shellcheck disable=SC2016 # The backticks are Markdown in the message, not a command.
  reviewer_end 'I wait for the reviewer. When it has no findings, can I push `abc123`?'
  [ "$status" -eq 0 ]
  [ ! -s "$REX_TURN_TTY" ]
  [ ! -e "$MARK" ]
}

@test "an end while a background workflow runs keeps the agent working" {
  hook end '{"hook_event_name":"Stop","last_assistant_message":"The workflow runs.","background_tasks":[{"id":"w1","type":"workflow","status":"running","description":"wf","name":"wf"}]}'
  [ "$status" -eq 0 ]
  [ ! -s "$REX_TURN_TTY" ]
}

@test "an end while a background subagent runs clears an old turn record" {
  hook end '{"hook_event_name":"Stop"}'
  : >"$REX_TURN_TTY"
  reviewer_end 'The review runs.'
  [ "$(cat "$REX_TURN_TTY")" = $'\033]7501;state=clear:id=turn\033\\' ]
  [ ! -e "$MARK" ]
}

@test "a failed turn shows done, also while a background subagent runs" {
  hook end '{"hook_event_name":"StopFailure","error":"server_error","last_assistant_message":"I wait for the reviewer.","background_tasks":[{"id":"a1","type":"subagent","status":"running","description":"Review"}]}'
  [ "$status" -eq 0 ]
  grep -qF 'id=turn:state=done' "$REX_TURN_TTY"
}

@test "a still-wait line keeps the agent working while its background job runs" {
  hook end '{"hook_event_name":"Stop","last_assistant_message":"I still wait for job-a.","background_tasks":[{"id":"b1","type":"shell","status":"running","description":"job-a"}]}'
  [ "$status" -eq 0 ]
  [ ! -s "$REX_TURN_TTY" ]
}

@test "an end with no wait line and only a background shell shows done: a dev server never wakes the agent" {
  hook end '{"hook_event_name":"Stop","last_assistant_message":"The server runs on port 4000.","background_tasks":[{"id":"b1","type":"shell","status":"running","description":"mix phx.server"}]}'
  [ "$status" -eq 0 ]
  grep -qF 'id=turn:state=done' "$REX_TURN_TTY"
}

@test "the end of a turn also marks the summary record done" {
  keep_summary
  hook end '{"hook_event_name":"Stop"}'
  [ "$status" -eq 0 ]
  [ "$(cat "$REX_TURN_TTY")" = $'\033]7501;id=turn:state=done:app=claude-code\033\\\033]7501;id=summary:state=done:msg=UGF0Y2hlcw==\033\\' ]
}

@test "the start of a turn marks the summary record working again" {
  keep_summary
  hook end '{"hook_event_name":"Stop"}'
  : >"$REX_TURN_TTY"
  hook start '{"hook_event_name":"UserPromptSubmit","prompt":"go"}'
  [ "$status" -eq 0 ]
  [ "$(cat "$REX_TURN_TTY")" = $'\033]7501;state=clear:id=turn\033\\\033]7501;id=summary:state=working:msg=UGF0Y2hlcw==\033\\' ]
}

@test "an end that waits for its own background job leaves the summary record alone" {
  keep_summary
  hook end "$WAIT_JOB"
  [ "$status" -eq 0 ]
  [ ! -s "$REX_TURN_TTY" ]
}

@test "an end that waits for its own job after a done turn marks the summary record working" {
  keep_summary
  hook end '{"hook_event_name":"Stop"}'
  : >"$REX_TURN_TTY"
  hook end "$WAIT_JOB"
  [ "$status" -eq 0 ]
  [ "$(cat "$REX_TURN_TTY")" = $'\033]7501;state=clear:id=turn\033\\\033]7501;id=summary:state=working:msg=UGF0Y2hlcw==\033\\' ]
}

@test "a start with no mark writes no summary record" {
  keep_summary
  hook start '{"hook_event_name":"PreToolUse","tool_name":"Bash"}'
  [ "$status" -eq 0 ]
  [ ! -s "$REX_TURN_TTY" ]
}

@test "an empty summary file writes no summary record" {
  mkdir -p "$(dirname "$SUMMARY")" && : >"$SUMMARY"
  hook end '{"hook_event_name":"Stop"}'
  [ "$(cat "$REX_TURN_TTY")" = $'\033]7501;id=turn:state=done:app=claude-code\033\\' ]
}

@test "a summary file that is not base64 writes no summary record" {
  mkdir -p "$(dirname "$SUMMARY")" && printf 'x\033]0;evil\n' >"$SUMMARY"
  hook end '{"hook_event_name":"Stop"}'
  [ "$(cat "$REX_TURN_TTY")" = $'\033]7501;id=turn:state=done:app=claude-code\033\\' ]
}

@test "a session end forgets the summary" {
  keep_summary
  hook start '{"hook_event_name":"SessionEnd","reason":"prompt_input_exit"}'
  [ "$status" -eq 0 ]
  [ ! -e "$SUMMARY" ]
  [ ! -s "$REX_TURN_TTY" ]
}

@test "a new session in the pane forgets the summary of the old one" {
  keep_summary
  hook end '{"hook_event_name":"Stop"}'
  : >"$REX_TURN_TTY"
  hook start '{"hook_event_name":"SessionStart","source":"startup"}'
  [ "$status" -eq 0 ]
  [ ! -e "$SUMMARY" ]
  [ "$(cat "$REX_TURN_TTY")" = $'\033]7501;state=clear:id=turn\033\\' ]
  : >"$REX_TURN_TTY"
  hook end '{"hook_event_name":"Stop"}'
  [ "$(cat "$REX_TURN_TTY")" = $'\033]7501;id=turn:state=done:app=claude-code\033\\' ]
}

@test "a /clear forgets the summary" {
  keep_summary
  hook start '{"hook_event_name":"SessionStart","source":"clear"}'
  [ ! -e "$SUMMARY" ]
}

@test "a resume keeps the summary of its session" {
  keep_summary
  hook end '{"hook_event_name":"Stop"}'
  : >"$REX_TURN_TTY"
  hook start '{"hook_event_name":"SessionStart","source":"resume"}'
  [ -f "$SUMMARY" ]
  [ "$(cat "$REX_TURN_TTY")" = $'\033]7501;state=clear:id=turn\033\\\033]7501;id=summary:state=working:msg=UGF0Y2hlcw==\033\\' ]
}

# The Stop input of an agent that typed a command in the pane below and waits for the
# user to run it: its background shell runs rex-pane type, then rex-pane wait.
pane_end() {
  hook end "$(jq -cn --arg m "$1" '{hook_event_name:"Stop",last_assistant_message:$m,background_tasks:[{id:"b1",type:"shell",status:"running",description:"Type the step in the pane below and wait for it"}],session_crons:[]}')"
}

@test "an end that waits for the user in the pane below shows done, also while its background shell runs" {
  pane_end $'Step 2 of 4: the deploy.\n\nI wait for you to run it in the pane below.'
  [ "$status" -eq 0 ]
  grep -qF 'id=turn:state=done' "$REX_TURN_TTY"
  [ -f "$MARK" ]
}

@test "a still-wait line for the user shows done, also while a background shell runs" {
  pane_end 'I still wait for you to run it in the pane below.'
  [ "$status" -eq 0 ]
  grep -qF 'id=turn:state=done' "$REX_TURN_TTY"
}

@test "a wait line for a job whose name starts with you keeps the agent working" {
  pane_end 'I wait for youtube-sync.'
  [ "$status" -eq 0 ]
  [ ! -s "$REX_TURN_TTY" ]
}

@test "a bold wait line for the user shows done" {
  pane_end '**I wait for** you to run it in the pane below.'
  [ "$status" -eq 0 ]
  grep -qF 'id=turn:state=done' "$REX_TURN_TTY"
}

@test "a wait line for your answer shows done" {
  pane_end 'I wait for your go to deploy.'
  [ "$status" -eq 0 ]
  grep -qF 'id=turn:state=done' "$REX_TURN_TTY"
}

# The Stop input of a board worker that ended its turn to wait for CI, with no background
# work: the switchboard service wakes it with a message.
ci_end() {
  BOARD=perso BOARD_ROLE=worker hook end "$(jq -cn --arg m "${1:-I wait for the CI of https://github.com/o/r/pull/7.}" '{hook_event_name:"Stop",last_assistant_message:$m,background_tasks:[],session_crons:[]}')"
}

@test "a board worker that waits for CI with no background work shows working" {
  ci_end
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  [ "$(cat "$REX_TURN_TTY")" = $'\033]7501;id=wait:state=working\033\\' ]
  [ "$(sed -n 2p "$MARK")" = wait ]
}

# The Stop input of a board worker that waits for CI while a dev server runs in a background
# shell: Claude Code keeps its root record on working.
CI_SHELL='{"hook_event_name":"Stop","last_assistant_message":"I wait for the CI.","background_tasks":[{"id":"b1","type":"shell","status":"running"}],"session_crons":[]}'

@test "a board worker that waits for CI while a background shell runs gets the message: the turn record says working" {
  BOARD=perso BOARD_ROLE=worker hook end "$CI_SHELL"
  [ "$status" -eq 0 ]
  [ "$(cat "$REX_TURN_TTY")" = $'\033]7501;id=wait:state=working\033\\\033]7501;id=turn:state=working:app=claude-code\033\\' ]
  [ "$(sed -n 2p "$MARK")" = "wait turn" ]
}

@test "a board worker that waits for CI with a session cron gets the turn record too" {
  BOARD=perso BOARD_ROLE=worker hook end '{"hook_event_name":"Stop","last_assistant_message":"I wait for the CI.","background_tasks":[],"session_crons":[{"id":"c1"}]}'
  [ "$status" -eq 0 ]
  grep -qF 'id=turn:state=working:app=claude-code' "$REX_TURN_TTY"
}

@test "the start after a wait for CI with a background shell clears both records" {
  BOARD=perso BOARD_ROLE=worker hook end "$CI_SHELL"
  : >"$REX_TURN_TTY"
  hook start '{"hook_event_name":"UserPromptSubmit","prompt":"The CI is green."}'
  [ "$status" -eq 0 ]
  [ "$(cat "$REX_TURN_TTY")" = $'\033]7501;state=clear:id=wait\033\\\033]7501;state=clear:id=turn\033\\' ]
  [ ! -e "$MARK" ]
}

@test "a done turn after a wait for CI with a background shell clears the wait record" {
  BOARD=perso BOARD_ROLE=worker hook end "$CI_SHELL"
  : >"$REX_TURN_TTY"
  hook end '{"hook_event_name":"Stop"}'
  [ "$(cat "$REX_TURN_TTY")" = $'\033]7501;state=clear:id=wait\033\\\033]7501;id=turn:state=done:app=claude-code\033\\' ]
  [ "$(sed -n 2p "$MARK")" = turn ]
}

@test "a wait for CI with no background work after one with a background shell clears the turn record" {
  BOARD=perso BOARD_ROLE=worker hook end "$CI_SHELL"
  : >"$REX_TURN_TTY"
  ci_end
  [ "$(cat "$REX_TURN_TTY")" = $'\033]7501;state=clear:id=turn\033\\\033]7501;id=wait:state=working\033\\' ]
  [ "$(sed -n 2p "$MARK")" = wait ]
}

@test "a board worker that waits for the answer of another worker while a background shell runs gets the turn record" {
  BOARD=perso BOARD_ROLE=worker hook end '{"hook_event_name":"Stop","last_assistant_message":"I wait for the answer of signal-bot.","background_tasks":[{"id":"b1","type":"shell","status":"running"}],"session_crons":[]}'
  [ "$status" -eq 0 ]
  grep -qF 'id=turn:state=working:app=claude-code' "$REX_TURN_TTY"
}

@test "a board worker that waits for its own job in a background shell writes no record: the shell wakes it" {
  BOARD=perso BOARD_ROLE=worker hook end '{"hook_event_name":"Stop","last_assistant_message":"I wait for deploy-web-4fb7f80.","background_tasks":[{"id":"b1","type":"shell","status":"running"}],"session_crons":[]}'
  [ "$status" -eq 0 ]
  [ ! -s "$REX_TURN_TTY" ]
  [ ! -e "$MARK" ]
}

@test "a board worker that waits for its own job that checks the output writes no record: the shell wakes it" {
  BOARD=perso BOARD_ROLE=worker hook end '{"hook_event_name":"Stop","last_assistant_message":"I wait for the test run to check the output.","background_tasks":[{"id":"b1","type":"shell","status":"running"}],"session_crons":[]}'
  [ "$status" -eq 0 ]
  [ ! -s "$REX_TURN_TTY" ]
}

@test "a board worker that waits for the deploy label while a background shell runs gets the turn record" {
  BOARD=perso BOARD_ROLE=worker hook end '{"hook_event_name":"Stop","last_assistant_message":"I wait for the deploy label of https://github.com/o/r/pull/7.","background_tasks":[{"id":"b1","type":"shell","status":"running"}],"session_crons":[]}'
  [ "$status" -eq 0 ]
  grep -qF 'id=turn:state=working:app=claude-code' "$REX_TURN_TTY"
}

@test "a board worker that waits for CI while a background subagent runs writes no record: the subagent wakes it" {
  BOARD=perso BOARD_ROLE=worker hook end '{"hook_event_name":"Stop","last_assistant_message":"I wait for the CI.","background_tasks":[{"id":"a1","type":"subagent","status":"running"}],"session_crons":[]}'
  [ "$status" -eq 0 ]
  [ ! -s "$REX_TURN_TTY" ]
  [ ! -e "$MARK" ]
}

@test "a board worker that waits for another worker shows working" {
  ci_end 'I wait for the answer of signal-bot.'
  [ "$status" -eq 0 ]
  grep -qF 'id=wait:state=working' "$REX_TURN_TTY"
}

@test "the start after a wait for CI clears the wait record" {
  ci_end
  : >"$REX_TURN_TTY"
  hook start '{"hook_event_name":"UserPromptSubmit","prompt":"The CI is green."}'
  [ "$status" -eq 0 ]
  [ "$(cat "$REX_TURN_TTY")" = $'\033]7501;state=clear:id=wait\033\\' ]
  [ ! -e "$MARK" ]
}

@test "a board worker that waits for the user shows done" {
  ci_end 'I wait for your merge.'
  [ "$status" -eq 0 ]
  grep -qF 'id=turn:state=done' "$REX_TURN_TTY"
  run grep -qF 'id=wait' "$REX_TURN_TTY"
  [ "$status" -ne 0 ]
}

@test "a board worker wait line that ends on a question shows done" {
  ci_end 'I wait for the CI. Can I push?'
  [ "$status" -eq 0 ]
  grep -qF 'id=turn:state=done' "$REX_TURN_TTY"
}

@test "a wait for CI outside a board worker shows done: nothing wakes the agent" {
  BOARD_ROLE=orchestrator hook end '{"hook_event_name":"Stop","last_assistant_message":"I wait for the CI.","background_tasks":[],"session_crons":[]}'
  [ "$status" -eq 0 ]
  grep -qF 'id=turn:state=done' "$REX_TURN_TTY"
}

@test "a wait for CI after a done turn clears the turn record" {
  hook end '{"hook_event_name":"Stop"}'
  : >"$REX_TURN_TTY"
  ci_end
  [ "$(cat "$REX_TURN_TTY")" = $'\033]7501;state=clear:id=turn\033\\\033]7501;id=wait:state=working\033\\' ]
}

@test "a done turn after a wait for CI clears the wait record" {
  ci_end
  : >"$REX_TURN_TTY"
  hook end '{"hook_event_name":"Stop"}'
  [ "$(cat "$REX_TURN_TTY")" = $'\033]7501;state=clear:id=wait\033\\\033]7501;id=turn:state=done:app=claude-code\033\\' ]
  [ "$(sed -n 2p "$MARK")" = turn ]
}

@test "a wait for its own job after a wait for CI clears the wait record" {
  ci_end
  : >"$REX_TURN_TTY"
  hook end "$WAIT_JOB"
  [ "$(cat "$REX_TURN_TTY")" = $'\033]7501;state=clear:id=wait\033\\' ]
  [ ! -e "$MARK" ]
}

@test "a wait for CI marks the summary record working" {
  keep_summary
  ci_end
  [ "$(cat "$REX_TURN_TTY")" = $'\033]7501;id=wait:state=working\033\\\033]7501;id=summary:state=working:msg=UGF0Y2hlcw==\033\\' ]
}

@test "a board worker that waits for the user to merge shows done" {
  ci_end 'I wait for the user to merge the PR.'
  [ "$status" -eq 0 ]
  grep -qF 'id=turn:state=done' "$REX_TURN_TTY"
  run grep -qF 'id=wait' "$REX_TURN_TTY"
  [ "$status" -ne 0 ]
}

@test "a failed turn of a board worker shows done, also after a wait line" {
  BOARD=perso BOARD_ROLE=worker hook end '{"hook_event_name":"StopFailure","error":"server_error","last_assistant_message":"I wait for the CI of https://github.com/o/r/pull/7.","background_tasks":[],"session_crons":[]}'
  [ "$status" -eq 0 ]
  grep -qF 'id=turn:state=done' "$REX_TURN_TTY"
  run grep -qF 'id=wait' "$REX_TURN_TTY"
  [ "$status" -ne 0 ]
}

@test "a wait sentence at the end of the last line keeps the agent working while its background job runs" {
  pane_end $'Step 4 of 5.\n\nBaseline before the deploy: capital = $267.50. I\'m waiting for the deploy tick.'
  [ "$status" -eq 0 ]
  [ ! -s "$REX_TURN_TTY" ]
}

@test "a waiting line keeps the agent working while its background job runs" {
  pane_end 'I am still waiting for job-a.'
  [ "$status" -eq 0 ]
  [ ! -s "$REX_TURN_TTY" ]
}

@test "a waiting line for your answer shows done" {
  pane_end "Done with A. I’m waiting for your answer."
  [ "$status" -eq 0 ]
  grep -qF 'id=turn:state=done' "$REX_TURN_TTY"
}

@test "a wait sentence after a question on the same line shows done" {
  pane_end 'Do you agree with A? Done with B. I wait for job-a.'
  [ "$status" -eq 0 ]
  grep -qF 'id=turn:state=done' "$REX_TURN_TTY"
}

@test "a line whose last sentence is no wait shows done" {
  pane_end 'I wait for job-a. Then I deploy.'
  [ "$status" -eq 0 ]
  grep -qF 'id=turn:state=done' "$REX_TURN_TTY"
}

@test "a board worker that is waiting for CI after a state on the same line shows working" {
  ci_end "CI is still running. I'm waiting for the CI of https://github.com/o/r/pull/7."
  [ "$status" -eq 0 ]
  [ "$(cat "$REX_TURN_TTY")" = $'\033]7501;id=wait:state=working\033\\' ]
}

@test "a board worker that is waiting for the user shows done" {
  ci_end "I'm waiting for the user to merge the PR."
  [ "$status" -eq 0 ]
  grep -qF 'id=turn:state=done' "$REX_TURN_TTY"
}

@test "a wait line with a link that has a query keeps the agent working" {
  pane_end 'I wait for the run of https://github.com/o/r/actions?query=branch%3Aa.'
  [ "$status" -eq 0 ]
  [ ! -s "$REX_TURN_TTY" ]
}

@test "a question in brackets before a wait sentence shows done" {
  pane_end 'Merge it (ok?). I wait for job-a.'
  [ "$status" -eq 0 ]
  grep -qF 'id=turn:state=done' "$REX_TURN_TTY"
}

@test "a wait for a review shows done, also while a background shell runs" {
  pane_end "Pushed. I'm waiting for review."
  [ "$status" -eq 0 ]
  grep -qF 'id=turn:state=done' "$REX_TURN_TTY"
}

@test "a board worker that waits for an approval shows done" {
  ci_end 'I wait for approval to merge.'
  [ "$status" -eq 0 ]
  grep -qF 'id=turn:state=done' "$REX_TURN_TTY"
  run grep -qF 'id=wait' "$REX_TURN_TTY"
  [ "$status" -ne 0 ]
}

@test "a question in italics before a wait sentence shows done" {
  pane_end '_Merge it?_ Done. I wait for job-a.'
  [ "$status" -eq 0 ]
  grep -qF 'id=turn:state=done' "$REX_TURN_TTY"
}

@test "a board worker that waits for its PR to be merged shows done" {
  ci_end 'I wait for the PR to be merged.'
  [ "$status" -eq 0 ]
  grep -qF 'id=turn:state=done' "$REX_TURN_TTY"
}

@test "a board worker that waits for the CI of a merge commit shows working" {
  ci_end 'I wait for the CI of the merge commit on main.'
  [ "$status" -eq 0 ]
  grep -qF 'id=wait:state=working' "$REX_TURN_TTY"
}
