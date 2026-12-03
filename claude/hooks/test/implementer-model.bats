#!/usr/bin/env bats
# Tests for claude/hooks/implementer-model.sh.
# Run: bats claude/hooks/test/

SCRIPT="$BATS_TEST_DIRNAME/../implementer-model.sh"
SETTINGS="$BATS_TEST_DIRNAME/../../settings.json"

# agent DESCRIPTION MODEL [TYPE] [EFFORT] [PROMPT]: run the hook on an Agent call. An empty
# MODEL, TYPE or EFFORT leaves that field out of the call.
agent() {
  local json
  json=$(jq -cn --arg d "$1" --arg m "$2" --arg t "${3:-}" --arg e "${4:-}" --arg p "${5:-x}" \
    '{tool_name: "Agent", tool_input: ({description: $d, prompt: $p}
      + (if $m == "" then {} else {model: $m} end)
      + (if $t == "" then {} else {subagent_type: $t} end)
      + (if $e == "" then {} else {effort: $e} end))}')
  run bash "$SCRIPT" <<<"$json"
}

@test "refuses opus and fable for an implementer description" {
  for d in 'Implement Task 1: rename to Polls' 'Implement Tasks 13, 14, 16: Runner + Cli' \
    'Fix wave for the PR 1 final review' 'Board final-review fix wave' 'Apply five minor review fixes' \
    'Address the reviewer findings' 'Fixing the flaky test' 'Implementation of the LoL kind'; do
    for m in opus Opus claude-opus-5-5 fable; do
      for t in general-purpose ''; do
        agent "$d" "$m" "$t"
        [ "$status" -eq 2 ] || { echo "not refused: $m $t: $d"; return 1; }
        [[ "$output" == *'"sonnet"'* ]]
      done
    done
  done
}

@test "refuses opus for a subagent at effort low" {
  agent 'Nomad job' opus general-purpose low
  [ "$status" -eq 2 ]
}

@test "refuses opus for a prompt of the superpowers implementer template" {
  agent 'Task 15: Nomad job' opus general-purpose '' $'You are implementing Task 15: Nomad job\n\n## Task Description'
  [ "$status" -eq 2 ]
}

@test "allows an implementer on sonnet, on haiku or with no model" {
  for m in sonnet claude-sonnet-5-5 haiku ''; do
    agent 'Implement Task 2: Polls.Kind behaviour' "$m" general-purpose low
    [ "$status" -eq 0 ] || { echo "refused: $m"; return 1; }
    [ -z "$output" ]
  done
}

@test "allows opus for a subagent that is not an implementer" {
  for d in 'Builder check of design doc' 'Find why the indexer stops' 'Suffix tree search' \
    'Prefix the reviewer prompt' 'Map the call sites of Polls'; do
    for e in '' high; do
      agent "$d" opus general-purpose "$e"
      [ "$status" -eq 0 ] || { echo "refused: $e: $d"; return 1; }
    done
  done
}

@test "refuses a fix wave that names a review, at any effort" {
  for d in 'Final review fix wave' 'Code review fix wave' 'Fix review findings' 'Apply review fixes' \
    'Address review findings' 'PR review fixes' 'Fix review of tasks 3-4' 'Resolve review findings' \
    'Fixed the parser' 'Rebase board branch on origin/main' 'Board: apply the review of Task 3' \
    'Wave 2: fix findings of the review of Task 5'; do
    for e in '' high; do
      agent "$d" opus general-purpose "$e"
      [ "$status" -eq 2 ] || { echo "not refused: $e: $d"; return 1; }
    done
  done
}

@test "leaves a review to review-agent-type, also at effort low" {
  for d in 'Re-review Task 10 fix round 1' 'Review card slug fix' 'Fable review of cost-fix commits' \
    'Re-review the final fix wave' 'Review Task 3 spec' 'Spec review Task 3' 'Final implementation review' \
    'Spec review: implemented Task 3' 'Quality review of applied fixes'; do
    for e in '' high low; do
      agent "$d" opus general-purpose "$e"
      [ "$status" -eq 0 ] || { echo "refused: $e: $d"; return 1; }
    done
  done
  agent 'Quality check Task 3' opus superpowers:code-reviewer low
  [ "$status" -eq 0 ]
}

@test "allows opus for a search, a plan, a review and a fork" {
  for t in Explore Plan reviewer claude-code-guide fork; do
    agent 'Implement Task 3: find the call sites' opus "$t" low
    [ "$status" -eq 0 ] || { echo "refused: $t"; return 1; }
  done
}

@test "ignores another tool" {
  run bash "$SCRIPT" <<<'{"tool_name":"Bash","tool_input":{"command":"echo implement","model":"opus"}}'
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "the settings run the hook before an Agent call" {
  matcher=$(jq -r '.hooks.PreToolUse[] | select(any(.hooks[]; .command | contains("implementer-model.sh"))) | .matcher' "$SETTINGS")
  [[ Agent =~ $matcher ]]
  [[ Task =~ $matcher ]]
  [[ ! Bash =~ $matcher ]]
}
