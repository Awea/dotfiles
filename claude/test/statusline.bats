#!/usr/bin/env bats
# Tests for the Claude Code status line (claude/statusline.sh), its link and its setting.
# Run: bats claude/test/

bats_require_minimum_version 1.5.0

REPO="$(cd "$BATS_TEST_DIRNAME/../.." && pwd)"
SCRIPT="$REPO/claude/statusline.sh"

# The plan file and the budget file go to a temp folder, never to the real state folder.
setup() {
  export CLAUDE_USAGE_STATE_DIR="$BATS_TEST_TMPDIR/state"
  export XDG_STATE_HOME="$BATS_TEST_TMPDIR/xdg"
  PLAN="$CLAUDE_USAGE_STATE_DIR/plan.prom"
}

# line JSON: the status line for the session JSON on stdin, with no color codes.
line() { bash "$SCRIPT" <<<"$1" | sed $'s/\x1b\\[[0-9;]*m//g'; }

@test "the status line shows the used tokens, the window size and the percent" {
  run line '{"context_window":{"context_window_size":200000,"used_percentage":23,
    "current_usage":{"input_tokens":5000,"output_tokens":800,
    "cache_creation_input_tokens":1000,"cache_read_input_tokens":40000}}}'
  [ "$status" -eq 0 ]
  [ "$output" = "ctx 46k/200k 23%" ]
}

@test "the status line shows a 1M window" {
  run line '{"context_window":{"context_window_size":1000000,"used_percentage":12.6,
    "current_usage":{"input_tokens":126000,"output_tokens":0,
    "cache_creation_input_tokens":0,"cache_read_input_tokens":0}}}'
  [ "$status" -eq 0 ]
  [ "$output" = "ctx 126k/1M 13%" ]
}

@test "the status line rounds 999,600 tokens up to 1M, not 1000k" {
  run line '{"context_window":{"context_window_size":1000000,"used_percentage":99.96,
    "current_usage":{"input_tokens":999600}}}'
  [ "$status" -eq 0 ]
  [ "$output" = "ctx 1M/1M 100%" ]
}

@test "the status line shows the window size before the first message" {
  run line '{"context_window":{"context_window_size":200000,"used_percentage":null,
    "current_usage":null}}'
  [ "$status" -eq 0 ]
  [ "$output" = "ctx 0k/200k 0%" ]
}

@test "the status line shows a line when Claude Code sends no context data" {
  run line '{"model":{"display_name":"Opus"}}'
  [ "$status" -eq 0 ]
  [ "$output" = "ctx ?" ]
}

# color JSON: the color code before the used tokens, and before the percent.
color() {
  bash "$SCRIPT" <<<"$1" | sed -E $'s/^ctx \x1b\\[([0-9]+)m[^\x1b]*\x1b\\[0m\\/[^ ]* \x1b\\[([0-9]+)m.*/\\1 \\2/'
}

@test "the tokens and the percent are green below 100k, yellow to 150k, red over 150k" {
  for t in 50000:32 99400:32 99600:33 150000:33 150400:33 150600:31 400000:31; do
    run color "{\"context_window\":{\"context_window_size\":1000000,
      \"used_percentage\":10,\"current_usage\":{\"input_tokens\":${t%%:*}}}}"
    [ "$output" = "${t##*:} ${t##*:}" ] || { echo "${t%%:*}: $output"; return 1; }
  done
}

@test "a 200k window uses the same token thresholds" {
  run color '{"context_window":{"context_window_size":200000,"used_percentage":78,
    "current_usage":{"input_tokens":155000}}}'
  [ "$output" = "31 31" ]
  run color '{"context_window":{"context_window_size":200000,"used_percentage":60,
    "current_usage":{"input_tokens":120000}}}'
  [ "$output" = "33 33" ]
}

@test "the status line is green before the first message" {
  run color '{"context_window":{"context_window_size":200000,"used_percentage":null,
    "current_usage":null}}'
  [ "$output" = "32 32" ]
}

@test "make links the status line script" {
  cd "$REPO"
  run make -n HOME="$BATS_TEST_TMPDIR" "$BATS_TEST_TMPDIR/.claude/statusline.sh"
  [ "$status" -eq 0 ]
  [[ "$output" == *"ln -s $REPO/claude/statusline.sh $BATS_TEST_TMPDIR/.claude/statusline.sh"* ]]
  grep -q '^links:.*\$(HOME)/\.claude/statusline\.sh' "$REPO/Makefile"
}

@test "the settings run the status line script and skip it when it is missing" {
  cmd=$(jq -r '.statusLine.command' "$REPO/claude/settings.json")
  [ "$(jq -r '.statusLine.type' "$REPO/claude/settings.json")" = command ]
  [[ "$cmd" == *'$HOME/.claude/statusline.sh'* ]]
  run env HOME="$BATS_TEST_TMPDIR" sh -c "$cmd" <<<'{}'
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  mkdir -p "$BATS_TEST_TMPDIR/.claude"
  ln -s "$SCRIPT" "$BATS_TEST_TMPDIR/.claude/statusline.sh"
  run env HOME="$BATS_TEST_TMPDIR" sh -c "$cmd" <<<'{"context_window":{"context_window_size":200000}}'
  [ "$status" -eq 0 ]
  [[ "$(sed $'s/\x1b\\[[0-9;]*m//g' <<<"$output")" == "ctx 0k/200k "* ]]
}

# The plan file: the rate_limits of the status line input, for the Alloy of the leader.
CTX='"context_window":{"context_window_size":200000,"used_percentage":23,"current_usage":{"input_tokens":46000}}'
BOTH='"rate_limits":{"five_hour":{"used_percentage":23.5,"resets_at":1765000000},"seven_day":{"used_percentage":61,"resets_at":1765400000}}'

@test "the status line writes the 5-hour and 7-day percents and reset times to the plan file" {
  run line "{$CTX,$BOTH}"
  [ "$status" -eq 0 ]
  [ "$output" = "ctx 46k/200k 23%" ]
  [ "$(cat "$PLAN")" = '# TYPE claude_plan_used_percent gauge
claude_plan_used_percent{window="five_hour"} 23.5
claude_plan_used_percent{window="seven_day"} 61
# TYPE claude_plan_resets_at_seconds gauge
claude_plan_resets_at_seconds{window="five_hour"} 1765000000
claude_plan_resets_at_seconds{window="seven_day"} 1765400000' ]
}

@test "the plan file has only the windows of the input" {
  line "{$CTX,\"rate_limits\":{\"seven_day\":{\"used_percentage\":61,\"resets_at\":1765400000}}}" >/dev/null
  [ "$(grep -c five_hour "$PLAN")" -eq 0 ]
  grep -qx 'claude_plan_used_percent{window="seven_day"} 61' "$PLAN"
  grep -qx 'claude_plan_resets_at_seconds{window="seven_day"} 1765400000' "$PLAN"
}

@test "with no rate_limits, the old plan file stays" {
  mkdir -p "$CLAUDE_USAGE_STATE_DIR"
  echo old >"$PLAN"
  run line "{$CTX}"
  [ "$output" = "ctx 46k/200k 23%" ]
  run line "{$CTX,\"rate_limits\":null}"
  [ "$output" = "ctx 46k/200k 23%" ]
  run line "{$CTX,\"rate_limits\":{}}"
  [ "$output" = "ctx 46k/200k 23%" ]
  [ "$(cat "$PLAN")" = old ]
}

@test "with no rate_limits and no plan file, the status line writes no file" {
  line "{$CTX}" >/dev/null
  [ ! -e "$PLAN" ]
  [ -z "$(ls -A "$CLAUDE_USAGE_STATE_DIR" 2>/dev/null)" ]
}

@test "a value that is not a number is left out" {
  line "{$CTX,\"rate_limits\":{\"five_hour\":{\"used_percentage\":\"23\",\"resets_at\":1765000000},
    \"seven_day\":{\"used_percentage\":61,\"resets_at\":null}}}" >/dev/null
  [ "$(cat "$PLAN")" = '# TYPE claude_plan_used_percent gauge
claude_plan_used_percent{window="seven_day"} 61
# TYPE claude_plan_resets_at_seconds gauge
claude_plan_resets_at_seconds{window="five_hour"} 1765000000' ]
}

@test "the status line output stays the same with rate_limits" {
  a=$(bash "$SCRIPT" <<<"{$CTX}")
  b=$(bash "$SCRIPT" <<<"{$CTX,$BOTH}")
  [ "$a" = "$b" ]
}

@test "a plan folder that cannot be written does not change the line or the exit code" {
  mkdir -p "$BATS_TEST_TMPDIR/ro"
  chmod 500 "$BATS_TEST_TMPDIR/ro"
  CLAUDE_USAGE_STATE_DIR="$BATS_TEST_TMPDIR/ro/state" run line "{$CTX,$BOTH}"
  chmod 700 "$BATS_TEST_TMPDIR/ro"
  [ "$status" -eq 0 ]
  [ "$output" = "ctx 46k/200k 23%" ]
}

@test "a plan file write removes the temp files of a stopped write, not of a running one" {
  mkdir -p "$CLAUDE_USAGE_STATE_DIR"
  echo old >"$CLAUDE_USAGE_STATE_DIR/.plan.Stop01"
  touch -t 202001010000 "$CLAUDE_USAGE_STATE_DIR/.plan.Stop01"
  echo new >"$CLAUDE_USAGE_STATE_DIR/.plan.Run001"
  line "{$CTX,$BOTH}" >/dev/null
  [ ! -e "$CLAUDE_USAGE_STATE_DIR/.plan.Stop01" ]
  [ -e "$CLAUDE_USAGE_STATE_DIR/.plan.Run001" ]
  [ -s "$PLAN" ]
}

# plan FIVE_PCT FIVE_RESET WEEK_PCT WEEK_RESET: the status line input with these rate_limits.
plan() {
  echo "{$CTX,\"rate_limits\":{\"five_hour\":{\"used_percentage\":$1,\"resets_at\":$2},
    \"seven_day\":{\"used_percentage\":$3,\"resets_at\":$4}}}"
}

@test "a sample with an older reset time does not replace the plan file" {
  line "$(plan 10 1797000000 13 1797508800)" >/dev/null
  line "$(plan 80 1796900000 92 1796904000)" >/dev/null
  grep -qx 'claude_plan_used_percent{window="seven_day"} 13' "$PLAN"
  grep -qx 'claude_plan_resets_at_seconds{window="seven_day"} 1797508800' "$PLAN"
  grep -qx 'claude_plan_used_percent{window="five_hour"} 10' "$PLAN"
  grep -qx 'claude_plan_resets_at_seconds{window="five_hour"} 1797000000' "$PLAN"
}

@test "a lower percent with the same reset time does not replace the plan file" {
  line "$(plan 23.5 1765000000 61 1765400000)" >/dev/null
  line "$(plan 20 1765000000 50 1765400000)" >/dev/null
  grep -qx 'claude_plan_used_percent{window="five_hour"} 23.5' "$PLAN"
  grep -qx 'claude_plan_used_percent{window="seven_day"} 61' "$PLAN"
}

@test "a later reset time or a percent that is not lower replaces the plan file" {
  line "$(plan 80 1796900000 92 1796904000)" >/dev/null
  line "$(plan 2 1796918000 13 1797508800)" >/dev/null
  grep -qx 'claude_plan_used_percent{window="seven_day"} 13' "$PLAN"
  grep -qx 'claude_plan_used_percent{window="five_hour"} 2' "$PLAN"
  line "$(plan 2 1796918000 13.5 1797508800)" >/dev/null
  grep -qx 'claude_plan_used_percent{window="seven_day"} 13.5' "$PLAN"
}

@test "each window keeps the newer of the file and the input" {
  line "$(plan 40 1797000000 13 1797508800)" >/dev/null
  line "$(plan 5 1797018000 92 1796904000)" >/dev/null
  [ "$(cat "$PLAN")" = '# TYPE claude_plan_used_percent gauge
claude_plan_used_percent{window="five_hour"} 5
claude_plan_used_percent{window="seven_day"} 13
# TYPE claude_plan_resets_at_seconds gauge
claude_plan_resets_at_seconds{window="five_hour"} 1797018000
claude_plan_resets_at_seconds{window="seven_day"} 1797508800' ]
}

@test "a stale sample leaves the plan file untouched" {
  line "$(plan 10 1797000000 13 1797508800)" >/dev/null
  touch -t 202001010000 "$PLAN"
  touch -t 202001020000 "$BATS_TEST_TMPDIR/mark"
  line "$(plan 9 1797000000 12 1797508800)" >/dev/null
  [ ! "$PLAN" -nt "$BATS_TEST_TMPDIR/mark" ]
  [ "$(ls -A "$CLAUDE_USAGE_STATE_DIR")" = plan.prom ]
}

@test "a window that the input leaves out stays in the plan file" {
  line "$(plan 10 1797000000 13 1797508800)" >/dev/null
  line "{$CTX,\"rate_limits\":{\"five_hour\":{\"used_percentage\":2,\"resets_at\":1797018000}}}" >/dev/null
  grep -qx 'claude_plan_used_percent{window="five_hour"} 2' "$PLAN"
  grep -qx 'claude_plan_used_percent{window="seven_day"} 13' "$PLAN"
  line "$(plan 2 1797018000 92 1796904000)" >/dev/null
  grep -qx 'claude_plan_used_percent{window="seven_day"} 13' "$PLAN"
  grep -qx 'claude_plan_resets_at_seconds{window="seven_day"} 1797508800' "$PLAN"
}

@test "an input window with a missing value does not replace a full sample" {
  line "$(plan 10 1797000000 13 1797508800)" >/dev/null
  for week in '{"resets_at":1796904000}' '{"used_percentage":null,"resets_at":null}' null; do
    line "{$CTX,\"rate_limits\":{\"seven_day\":$week}}" >/dev/null
    grep -qx 'claude_plan_used_percent{window="seven_day"} 13' "$PLAN" || { echo "$week"; return 1; }
    grep -qx 'claude_plan_resets_at_seconds{window="seven_day"} 1797508800' "$PLAN"
  done
}

@test "a file reset time more than 8 days ahead does not block the plan file" {
  soon=$(($(date +%s) + 3 * 86400))
  mkdir -p "$CLAUDE_USAGE_STATE_DIR"
  printf '%s\n' '# TYPE claude_plan_used_percent gauge' \
    'claude_plan_used_percent{window="seven_day"} 50' \
    '# TYPE claude_plan_resets_at_seconds gauge' \
    'claude_plan_resets_at_seconds{window="seven_day"} 1797508800000' >"$PLAN"
  line "{$CTX,\"rate_limits\":{\"seven_day\":{\"used_percentage\":10,\"resets_at\":$soon}}}" >/dev/null
  grep -qx 'claude_plan_used_percent{window="seven_day"} 10' "$PLAN"
  grep -qx "claude_plan_resets_at_seconds{window=\"seven_day\"} $soon" "$PLAN"
}

@test "a plan file with bad lines is replaced" {
  mkdir -p "$CLAUDE_USAGE_STATE_DIR"
  printf '%s\n' bad 'claude_plan_used_percent 5' \
    'claude_plan_used_percent{window="seven_day"} x' >"$PLAN"
  line "{$CTX,$BOTH}" >/dev/null
  grep -qx 'claude_plan_used_percent{window="seven_day"} 61' "$PLAN"
  [ "$(grep -c bad "$PLAN")" -eq 0 ]
}

@test "the plan file write leaves no temp file" {
  line "{$CTX,$BOTH}" >/dev/null
  line "{$CTX,$BOTH}" >/dev/null
  [ "$(ls -A "$CLAUDE_USAGE_STATE_DIR")" = plan.prom ]
}

# The context of the budget file tests: 46k tokens.
STATE_INPUT='"context_window":{"context_window_size":200000,"used_percentage":23,
  "current_usage":{"input_tokens":5000,"cache_creation_input_tokens":1000,
  "cache_read_input_tokens":40000}}'

@test "the status line writes the cost and the tokens of the session" {
  run line "{\"session_id\":\"s-1\",\"cost\":{\"total_cost_usd\":31.2},$STATE_INPUT}"
  [ "$status" -eq 0 ]
  [ "$output" = "ctx 46k/200k 23%" ]
  [ "$(cat "$XDG_STATE_HOME/claude-budget/s-1")" = "31.2 46000" ]
  [ "$(ls -ld "$XDG_STATE_HOME/claude-budget" | cut -c1-10)" = drwx------ ]
}

@test "the status line writes no file for a bad session ID" {
  run line "{\"session_id\":\"../x\",\"cost\":{\"total_cost_usd\":1},$STATE_INPUT}"
  [ "$status" -eq 0 ]
  [ "$output" = "ctx 46k/200k 23%" ]
  [ -z "$(ls -A "$XDG_STATE_HOME/claude-budget" 2>/dev/null)" ]
  [ ! -e "$XDG_STATE_HOME/x" ]
}

@test "the status line writes cost 0 with no cost data" {
  run line "{\"session_id\":\"s-1\",$STATE_INPUT}"
  [ "$status" -eq 0 ]
  [ "$(cat "$XDG_STATE_HOME/claude-budget/s-1")" = "0 46000" ]
}

@test "the status line prints its line when the state folder cannot be made" {
  touch "$BATS_TEST_TMPDIR/file"
  run --separate-stderr env XDG_STATE_HOME="$BATS_TEST_TMPDIR/file" bash "$SCRIPT" \
    <<<"{\"session_id\":\"s-1\",$STATE_INPUT}"
  [ "$status" -eq 0 ]
  [[ "$output" == *"23%"* ]]
  [ -z "$stderr" ]
}
