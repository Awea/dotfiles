#!/usr/bin/env bats
# hooks/guard.sh (PreToolUse Bash) and hooks/compact.sh (SessionStart compact).

bats_require_minimum_version 1.5.0
load helper

# guard COMMAND [CWD [SESSION]]: run the hook on a Bash call.
guard() {
  local json
  json=$(jq -cn --arg c "$1" --arg d "${2:-${REPO:-$BATS_TEST_TMPDIR}}" --arg s "${3:-s1}" --arg t "${TRANSCRIPT:-}" \
    '{session_id: $s, cwd: $d, tool_name: "Bash", tool_input: {command: $c}}
      + (if $t == "" then {} else {transcript_path: $t} end)')
  run bash "$SKILL_DIR/hooks/guard.sh" <<<"$json"
}

# decision: the permission decision of the last guard run, or empty.
decision() { jq -r '.hookSpecificOutput.permissionDecision // empty' <<<"$output"; }
reason() { jq -r '.hookSpecificOutput.permissionDecisionReason // empty' <<<"$output"; }

# push_repo: REPO, a clone of a bare origin with the branch master, with the allow push
# policy, on a new branch feat that origin does not have.
push_repo() {
  export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t
  # A fixed time for the commits and the reflog: the review tests do not read the clock.
  export GIT_COMMITTER_DATE="@1750000000 +0000"
  ORIGIN="$BATS_TEST_TMPDIR/origin.git" REPO="$BATS_TEST_TMPDIR/repo"
  git init -q --bare "$ORIGIN"
  git -C "$ORIGIN" symbolic-ref HEAD refs/heads/master
  git init -q "$REPO"
  git -C "$REPO" checkout -q -b master
  git -C "$REPO" commit -q --allow-empty -m one
  git -C "$REPO" remote add origin "$ORIGIN"
  git -C "$REPO" push -q -u origin master
  git -C "$REPO" remote set-head origin master
  mkdir -p "$REPO/.claude"
  printf '{"permissions":{"allow":["Bash(git push*)"]}}\n' >"$REPO/.claude/settings.local.json"
  git -C "$REPO" checkout -q -b feat
  git -C "$REPO" commit -q --allow-empty -m two
}

# agent_call EPOCH TYPE [ID]: add to TRANSCRIPT an Agent call of the subagent type TYPE
# at the time EPOCH, with the tool use ID ID, as Claude Code writes it.
agent_call() {
  jq -cn --argjson e "$1" --arg t "$2" --arg id "${3:-tu-x}" \
    '{type: "assistant", timestamp: ($e | todate | sub("Z$"; ".123Z")),
      message: {content: [{type: "tool_use", id: $id, name: "Agent",
        input: {subagent_type: $t, description: "Review the branch", prompt: "x"}}]}}' >>"$TRANSCRIPT"
}

# review_repo: push_repo with an empty transcript.
review_repo() {
  push_repo
  TRANSCRIPT="$BATS_TEST_TMPDIR/transcript.jsonl"
  : >"$TRANSCRIPT"
}

compact() { run bash "$SKILL_DIR/hooks/compact.sh" <<<'{"source":"compact"}'; }

@test "guard reads the policy of a card folder in a sub-folder of the repo" {
  as_worker
  review_repo
  mkdir -p "$REPO/app/.claude"
  rm "$REPO/.claude/settings.local.json"
  printf '{"permissions":{"ask":["Bash(git push*)"]}}\n' >"$REPO/app/.claude/settings.local.json"
  guard 'git push -u origin feat' "$REPO/app"
  [ "$(decision)" = ask ]
  [[ "$(reason)" == *"no reviewer agent ran"* ]]
}

@test "guard does not decide a push, a PR edit or a forge-pr call with no review check, or outside a repo" {
  as_worker
  push_repo
  guard 'git push origin master'
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  guard 'gh pr edit 1 --body x'
  [ -z "$output" ]
  guard 'forge-pr edit -b x 1'
  [ -z "$output" ]
  guard 'git push' "$BATS_TEST_TMPDIR"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

# allow_repo: the push policy allow in REPO.
allow_repo() { printf '{"permissions":{"allow":["Bash(git push*)"]}}\n' >"$REPO/.claude/settings.local.json"; }

# T0: a time after the commits of push_repo (1750000000).
T0=1800000000

# reviewer_call EPOCH ID: add to TRANSCRIPT a reviewer Agent call at the time EPOCH, and
# its result with the agent ID ID, as Claude Code writes them.
reviewer_call() {
  agent_call "$1" reviewer "tu-$2"
  jq -cn --arg id "$2" \
    '{type: "user", message: {content: [{type: "tool_result", tool_use_id: ("tu-" + $id), content: "launched"}]},
      toolUseResult: {agentId: $id, status: "async_launched"}}' >>"$TRANSCRIPT"
}

# send_call EPOCH TO: add to TRANSCRIPT a SendMessage call to the agent TO at the time EPOCH.
send_call() {
  jq -cn --argjson e "$1" --arg to "$2" \
    '{type: "assistant", timestamp: ($e | todate | sub("Z$"; ".123Z")),
      message: {content: [{type: "tool_use", id: "tu-send", name: "SendMessage",
        input: {to: $to, message: "Review the new commits"}}]}}' >>"$TRANSCRIPT"
}

# change_at EPOCH: commit a change of a file in REPO at the time EPOCH.
change_at() {
  printf '%s\n' "$1" >>"$REPO/file"
  git -C "$REPO" add file
  GIT_COMMITTER_DATE="@$1 +0000" git -C "$REPO" commit -q -m "change $1"
}

@test "guard does not decide a push in a repo with only the old branch mark" {
  as_worker
  push_repo
  printf '{"env":{"BOARD_PUSH_POLICY":"branch"}}\n' >"$REPO/.claude/settings.local.json"
  guard 'git push -u origin HEAD'
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  guard 'gh pr edit 1 --body x'
  [ -z "$output" ]
}

@test "guard refuses a push when no reviewer ran in the session" {
  as_worker
  review_repo
  allow_repo
  guard 'git push -u origin feat'
  [ "$status" -eq 0 ]
  [ "$(decision)" = deny ]
  [[ "$(reason)" == *"no reviewer agent ran in this session"* ]]
  [[ "$(reason)" != *"Also"* ]]
  agent_call $((T0 + 100)) general-purpose
  guard 'git push -u origin feat'
  [ "$(decision)" = deny ]
}

# ask_repo: the push policy ask in REPO: the permission rule asks the user for each push.
ask_repo() { printf '{"permissions":{"ask":["Bash(git push*)"]}}\n' >"$REPO/.claude/settings.local.json"; }

@test "guard tells the worker how to get the review when it refuses a push" {
  as_worker
  review_repo
  allow_repo
  reviewer_call $((T0 + 100)) r1
  change_at $((T0 + 200))
  guard 'git push -u origin feat'
  [ "$(decision)" = deny ]
  [[ "$(reason)" == *"Send the commit range that no review saw to the same reviewer with SendMessage"* ]]
  [[ "$(reason)" == *"run the push again in a call of its own"* ]]
  [[ "$(reason)" == *"give the user the push command to run"* ]]
  [[ "$(reason)" != *"Yes pushes"* ]]
}

@test "guard asks with the review reason in a repo with the ask policy" {
  as_worker
  review_repo
  ask_repo
  guard 'git push -u origin feat'
  [ "$(decision)" = ask ]
  [[ "$(reason)" == *"no reviewer agent ran in this session. Yes pushes with no agent review."* ]]
  reviewer_call $((T0 + 100)) r1
  change_at $((T0 + 200))
  guard 'git push -u origin feat'
  [ "$(decision)" = ask ]
  [[ "$(reason)" == *"changed after the last review"* ]]
  send_call $((T0 + 300)) r1
  guard 'git push -u origin feat'
  [ -z "$output" ]
}

@test "guard leaves a push with no review to the deny rule of the deny policy" {
  as_worker
  review_repo
  printf '{"permissions":{"deny":["Bash(git push*)"]}}\n' >"$REPO/.claude/settings.local.json"
  guard 'git push -u origin feat'
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "guard refuses a push when the only reviewer call is in the copy of a fork" {
  as_worker
  review_repo
  allow_repo
  agent_call "$T0" reviewer
  mkdir -p "$XDG_STATE_HOME/board-orchestrator-hc/forks"
  printf '1\n' >"$XDG_STATE_HOME/board-orchestrator-hc/forks/transcript.lines"
  guard 'git push -u origin feat'
  [ "$(decision)" = deny ]
  agent_call $((T0 + 100)) reviewer
  guard 'git push -u origin feat'
  [ -z "$output" ]
}

@test "guard allows a push when a reviewer ran after the last commit" {
  as_worker
  review_repo
  allow_repo
  change_at "$T0"
  reviewer_call $((T0 + 100)) r1
  guard 'git push -u origin feat'
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "guard refuses a push when a commit changed the branch after the last review" {
  as_worker
  review_repo
  allow_repo
  change_at "$T0"
  reviewer_call $((T0 + 100)) r1
  change_at $((T0 + 200))
  guard 'git push -u origin feat'
  [ "$status" -eq 0 ]
  [ "$(decision)" = deny ]
  [[ "$(reason)" == *"changed after the last review"* ]]
}

@test "guard allows a push when the commit ran together with the reviewer call" {
  as_worker
  review_repo
  allow_repo
  reviewer_call $((T0 + 100)) r1
  change_at $((T0 + 110))
  guard 'git push -u origin feat'
  [ -z "$output" ]
}

@test "guard allows a push after a squash or a rebase that keeps the changes of the branch" {
  as_worker
  review_repo
  allow_repo
  change_at "$T0"
  change_at $((T0 + 10))
  reviewer_call $((T0 + 100)) r1
  GIT_COMMITTER_DATE="@$((T0 + 200)) +0000" git -C "$REPO" reset -q --soft master
  GIT_COMMITTER_DATE="@$((T0 + 200)) +0000" git -C "$REPO" commit -q -m squashed
  guard 'git push -u origin feat'
  [ -z "$output" ]
  export GIT_COMMITTER_DATE="@$((T0 + 300)) +0000"
  git -C "$REPO" checkout -q master
  printf 'x\n' >"$REPO/other"
  git -C "$REPO" add other
  git -C "$REPO" commit -q -m other
  git -C "$REPO" push -q origin master 2>/dev/null
  git -C "$REPO" checkout -q feat
  GIT_COMMITTER_DATE="@$((T0 + 400)) +0000" git -C "$REPO" rebase -q master
  guard 'git push -u origin feat'
  [ -z "$output" ]
}

@test "guard counts a SendMessage to the reviewer as a review" {
  as_worker
  review_repo
  allow_repo
  change_at "$T0"
  reviewer_call $((T0 + 100)) r1
  change_at $((T0 + 200))
  send_call $((T0 + 300)) other
  guard 'git push -u origin feat'
  [ "$(decision)" = deny ]
  send_call $((T0 + 400)) r1
  guard 'git push -u origin feat'
  [ -z "$output" ]
}

@test "guard counts a SendMessage to the name of the reviewer as a review" {
  as_worker
  review_repo
  allow_repo
  change_at "$T0"
  jq -cn --argjson e $((T0 + 100)) \
    '{type: "assistant", timestamp: ($e | todate),
      message: {content: [{type: "tool_use", id: "tu-n", name: "Agent",
        input: {subagent_type: "reviewer", name: "rev", description: "Review", prompt: "x"}}]}}' >>"$TRANSCRIPT"
  change_at $((T0 + 200))
  guard 'git push -u origin feat'
  [ "$(decision)" = deny ]
  send_call $((T0 + 300)) rev
  guard 'git push -u origin feat'
  [ -z "$output" ]
}

@test "guard refuses a push when HEAD has no reflog entry from the time of the review" {
  as_worker
  review_repo
  allow_repo
  reviewer_call 1700000000 r1
  guard 'git push -u origin feat'
  [ "$(decision)" = deny ]
  [[ "$(reason)" == *"changed after the last review"* ]]
}

@test "guard allows a branch delete with no reviewer" {
  as_worker
  review_repo
  allow_repo
  for c in 'git push origin --delete old' 'git push -d origin old' 'git push origin :old'; do
    guard "$c"
    [ "$status" -eq 0 ]
    [ -z "$output" ]
  done
}

@test "guard checks the review of the repo of git -C when the cwd is outside the repo" {
  as_worker
  review_repo
  allow_repo
  guard "git -C $REPO commit --allow-empty -m \"a b\" && git -C $REPO push" "$BATS_TEST_TMPDIR"
  [ "$status" -eq 0 ]
  [ "$(decision)" = deny ]
  reviewer_call "$T0" r1
  guard "git -C $REPO push" "$BATS_TEST_TMPDIR"
  [ -z "$output" ]
  change_at $((T0 + 200))
  guard "git -C $REPO push" "$BATS_TEST_TMPDIR"
  [ "$(decision)" = deny ]
  [[ "$(reason)" == *"changed after the last review"* ]]
}

@test "guard reads the policy of the folder of the push, and of the cwd when it cannot read that folder" {
  as_worker
  review_repo
  ask_repo
  for c in "git status && cd $REPO && git push" "git -C $REPO push"; do
    guard "$c" "$BATS_TEST_TMPDIR"
    [ "$status" -eq 0 ]
    [ "$(decision)" = ask ] || { echo "not ask: $c"; return 1; }
  done
  reviewer_call "$T0" r1
  guard 'git -C "$R" push' "$REPO"
  [ "$(decision)" = ask ]
  [[ "$(reason)" == *"cannot find the repo of the push"* ]]
}

@test "guard refuses a push when it cannot find the repo of the push" {
  as_worker
  review_repo
  allow_repo
  reviewer_call "$T0" r1
  for c in 'git push' 'git -C "$R" push' 'cd "$R" && git push'; do
    guard "$c" "$BATS_TEST_TMPDIR"
    [ "$status" -eq 0 ]
    [ "$(decision)" = deny ]
    [[ "$(reason)" == *"cannot find the repo of the push"* ]]
  done
  guard 'git --git-dir=x push' "$REPO"
  [ "$(decision)" = deny ]
  [[ "$(reason)" == *"cannot find the repo of the push"* ]]
}

@test "guard reads the repo of a -C with a tilde or quotes, and of a later cd" {
  as_worker
  review_repo
  allow_repo
  change_at "$T0"
  reviewer_call $((T0 + 100)) r1
  guard "git -C ~/../repo push" "$BATS_TEST_TMPDIR"
  [ -z "$output" ]
  change_at $((T0 + 200))
  for c in "git -C ~/../repo push" "git -C \"$REPO\" push" "git status && cd $REPO && git push" "cd '$REPO' && git push"; do
    guard "$c" "$BATS_TEST_TMPDIR"
    [ "$(decision)" = deny ]
    [[ "$(reason)" == *"changed after the last review"* ]]
  done
}

@test "guard refuses a push when only the whitespace or the mode of a file changed after the review" {
  as_worker
  review_repo
  allow_repo
  printf 'a b\n' >"$REPO/file"
  git -C "$REPO" add file
  GIT_COMMITTER_DATE="@$T0 +0000" git -C "$REPO" commit -q -m file
  reviewer_call $((T0 + 100)) r1
  printf 'a  b\n' >"$REPO/file"
  GIT_COMMITTER_DATE="@$((T0 + 200)) +0000" git -C "$REPO" commit -q -am space
  guard 'git push -u origin feat'
  [ "$(decision)" = deny ]
  reviewer_call $((T0 + 300)) r2
  chmod +x "$REPO/file"
  GIT_COMMITTER_DATE="@$((T0 + 400)) +0000" git -C "$REPO" commit -q -am mode
  guard 'git push -u origin feat'
  [ "$(decision)" = deny ]
}

@test "guard reads the reflog of the pushed branch, not of HEAD" {
  as_worker
  review_repo
  allow_repo
  change_at "$T0"
  reviewer_call $((T0 + 100)) r1
  GIT_COMMITTER_DATE="@$((T0 + 150)) +0000" git -C "$REPO" checkout -q -b feat2
  change_at $((T0 + 200))
  GIT_COMMITTER_DATE="@$((T0 + 250)) +0000" git -C "$REPO" checkout -q feat
  guard 'git push -u origin feat2'
  [ "$(decision)" = deny ]
  [[ "$(reason)" == *"changed after the last review"* ]]
  guard 'git push -u origin feat'
  [ -z "$output" ]
}

@test "guard skips a transcript line with a timestamp that it cannot read" {
  as_worker
  review_repo
  allow_repo
  reviewer_call $((T0 + 100)) r1
  jq -cn '{type: "assistant", timestamp: "2027-01-15T09:00:00+01:00",
    message: {content: [{type: "tool_use", id: "tu-o", name: "Agent",
      input: {subagent_type: "reviewer", description: "Review", prompt: "x"}}]}}' >>"$TRANSCRIPT"
  guard 'git push -u origin feat'
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "guard refuses a commit and its push in one call after a reviewer ran" {
  as_worker
  review_repo
  allow_repo
  git -C "$REPO" push -q -u origin feat 2>/dev/null
  agent_call "$T0" reviewer
  for c in 'git commit --allow-empty -m x && git push' 'git -C . merge -q x; git push'; do
    guard "$c"
    [ "$status" -eq 0 ]
    [ "$(decision)" = deny ]
    [[ "$(reason)" == *"makes a commit before the push"* ]]
  done
  guard 'git push && git commit --allow-empty -m x'
  [ -z "$output" ]
}

@test "guard reads a reviewer call past a cut-off line of the transcript" {
  as_worker
  review_repo
  allow_repo
  agent_call "$T0" reviewer
  printf '%s\n' '{"type":"assistant","message":{"content":[{"type":"tool_use","name":"Agent","input":{"subagent_type":"reviewer"' >>"$TRANSCRIPT"
  guard 'git push -u origin feat'
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "guard does not check the review with no transcript" {
  as_worker
  review_repo
  allow_repo
  unset TRANSCRIPT
  guard 'git push -u origin feat'
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

# The role is in the env of the pane.
as_worker() { export REX_BLOCK=b1 REX_SESSION=rs1 BOARD=garden BOARD_ROLE=worker BOARD_NAME=w1; }
as_rex_orchestrator() { export REX_BLOCK=b1 BOARD="${1:-garden}" BOARD_ROLE=orchestrator; }

@test "guard allows an agent start and a slow command in a Rex worker, outside rex (Rex)" {
  as_worker
  for c in 'claude "review the branch"' 'codex' 'make test' 'bin/wait-deploy 4fb7f80'; do
    guard "$c"
    [ "$status" -eq 0 ] || { echo "blocked: $c"; return 1; }
    [ -z "$output" ]
  done
}

@test "guard allows a command of a Rex orchestrator and of a Rex pane not on a board (Rex)" {
  as_rex_orchestrator
  guard 'claude "x"'
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  unset BOARD BOARD_ROLE
  guard 'claude "x"'
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}
@test "guard reads the policy of a card folder in a sub-folder of the repo (Rex)" {
  as_worker
  review_repo
  mkdir -p "$REPO/app/.claude"
  rm "$REPO/.claude/settings.local.json"
  printf '{"permissions":{"ask":["Bash(git push*)"]}}\n' >"$REPO/app/.claude/settings.local.json"
  guard 'git push -u origin feat' "$REPO/app"
  [ "$(decision)" = ask ]
  [[ "$(reason)" == *"no reviewer agent ran"* ]]
}

@test "guard does not decide a push, a PR edit or a forge-pr call with no review check, or outside a repo (Rex)" {
  as_worker
  push_repo
  guard 'git push origin master'
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  guard 'gh pr edit 1 --body x'
  [ -z "$output" ]
  guard 'forge-pr edit -b x 1'
  [ -z "$output" ]
  guard 'git push' "$BATS_TEST_TMPDIR"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "guard does not decide a push outside a worker (Rex)" {
  push_repo
  as_rex_orchestrator
  guard 'git push origin master'
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}
@test "compact speaks only for an orchestrator (Rex)" {
  as_rex_orchestrator
  compact
  [ "$status" -eq 0 ]
  [ "$(jq -r .hookSpecificOutput.hookEventName <<<"$output")" = SessionStart ]
  ctx=$(jq -r .hookSpecificOutput.additionalContext <<<"$output")
  [[ "$ctx" == *"~/.claude/skills/board-orchestrator/SKILL.md"* ]]
  [[ "$ctx" == *"orchestrator of the board garden"* ]]
}

@test "compact gives the orchestrator the quiet line of the skill (Rex)" {
  as_rex_orchestrator
  compact
  ctx=$(jq -r .hookSpecificOutput.additionalContext <<<"$output")
  tr '\n' ' ' <"$SKILL_DIR/SKILL.md" | tr -s ' ' | grep -qF 'run `dispatch.sh quiet BOARD` and end your turn with its output alone'
  [[ "$ctx" == *'write only the quiet text of the skill: the output of `dispatch.sh quiet BOARD`'* ]]
}

@test "compact removes the report read marks of the compacted orchestrator session (Rex)" {
  as_rex_orchestrator
  dir="$XDG_STATE_HOME/board-orchestrator-hc/read"
  mkdir -p "$dir/sess-a" "$dir/sess-b"
  : >"$dir/sess-a/r.md"
  : >"$dir/sess-b/r.md"
  run bash "$SKILL_DIR/hooks/compact.sh" <<<'{"source":"compact","session_id":"sess-a"}'
  [ "$status" -eq 0 ]
  [ ! -e "$dir/sess-a" ]
  [ -e "$dir/sess-b/r.md" ]
}

@test "compact gives the whole board name as the arguments (Rex)" {
  as_rex_orchestrator "my board"
  compact
  ctx=$(jq -r .hookSpecificOutput.additionalContext <<<"$output")
  [[ "$ctx" == *'with "my board" as the whole argument text'* ]]
}

# logins [EXIT [OUT]]: run hooks/logins.sh (with the argument LOGINS_MODE) with a fake
# board-ro check that prints OUT and exits EXIT. With no EXIT, no board-ro is on PATH.
logins() {
  local bin="$BATS_TEST_TMPDIR/fake-bin"
  mkdir -p "$bin"
  rm -f "$bin/board-ro"
  if [ $# -gt 0 ]; then
    printf '#!/usr/bin/env bash\n[ "$1" = check ] || exit 9\nprintf "%%s\\n" "%s"\nexit %s\n' "${2:-}" "$1" >"$bin/board-ro"
    chmod +x "$bin/board-ro"
  fi
  BOARD_LOGINS_RETRY_WAIT=0 PATH="$bin:/usr/bin:/bin" run bash "$SKILL_DIR/hooks/logins.sh" ${LOGINS_MODE:+"$LOGINS_MODE"} <<<'{"source":"startup"}'
}

@test "logins says nothing when all logins work" {
  logins 0 'board-ro check: all logins work (1 MCP servers, 1 databases, 1 TzKT logins)'
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "logins gives the failures to the user, and the worker tells only the ones it needs" {
  logins 1 'mcp aiven: Needs authentication. Fix: x'
  [ "$status" -eq 0 ]
  jq -e '.systemMessage | contains("mcp aiven: Needs authentication. Fix: x")' <<<"$output"
  jq -e '.hookSpecificOutput.hookEventName == "SessionStart"' <<<"$output"
  jq -e '.hookSpecificOutput.additionalContext | contains("mcp aiven: Needs authentication. Fix: x")' <<<"$output"
  ctx=$(jq -r .hookSpecificOutput.additionalContext <<<"$output")
  # The worker tells a failure only when its work needs that login: the pane shows them all.
  [[ "$ctx" == *"When your work needs one of these logins"* ]]
  [[ "$ctx" != *"first reply"* ]]
}

@test "logins tells the time of the check, and the worker checks again before it tells a failure" {
  logins 1 'db x: gpg: decryption failed: No secret key. Fix: run gpg-unlock'
  [ "$status" -eq 0 ]
  jq -e '.systemMessage | test("at [0-9]{2}:[0-9]{2} UTC")' <<<"$output"
  ctx=$(jq -r .hookSpecificOutput.additionalContext <<<"$output")
  # The user can fix a login after the start: a failure of the start check can be old.
  [[ "$ctx" == *"run board-ro check again"* ]]
  LOGINS_MODE=auto logins 1 'db x: gpg: decryption failed: No secret key. Fix: run gpg-unlock'
  ctx=$(jq -r .hookSpecificOutput.additionalContext <<<"$output")
  [[ "$ctx" == *"run board-ro check again"* ]]
}

# flaky_logins OUT1 EXIT2 OUT2: a fake board-ro check that prints OUT1 and exits 1 at its
# first run, then prints OUT2 and exits EXIT2.
flaky_logins() {
  local bin="$BATS_TEST_TMPDIR/fake-bin"
  mkdir -p "$bin"
  printf '#!/usr/bin/env bash\nf=%q\nif [ -e "$f" ]; then printf "%%s\\n" %q; exit %s; fi\n: >"$f"\nprintf "%%s\\n" %q\nexit 1\n' \
    "$BATS_TEST_TMPDIR/ran" "$3" "$2" "$1" >"$bin/board-ro"
  chmod +x "$bin/board-ro"
  BOARD_LOGINS_RETRY_WAIT=0 PATH="$bin:/usr/bin:/bin" run bash "$SKILL_DIR/hooks/logins.sh" <<<'{"source":"startup"}'
}

@test "logins says nothing when the second check works" {
  flaky_logins 'mcp aiven: timeout. Fix: x' 0 'board-ro check: all logins work'
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "logins runs no second check that could pass the hook time-out" {
  BOARD_CHECK_TIMEOUT=30 flaky_logins 'mcp aiven: timeout. Fix: x' 0 'board-ro check: all logins work'
  [ "$status" -eq 0 ]
  jq -e '.systemMessage | contains("mcp aiven: timeout")' <<<"$output"
}

@test "logins gives the lines of the second check when both fail" {
  flaky_logins 'mcp aiven: timeout. Fix: x' 1 'db x: no secret key. Fix: run gpg-unlock'
  [ "$status" -eq 0 ]
  jq -e '.systemMessage | contains("db x: no secret key") and (contains("mcp aiven") | not)' <<<"$output"
}

@test "logins says nothing outside a board" {
  logins 2 'board-ro: no board holds /x'
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "logins reports a missing board-ro" {
  logins
  [ "$status" -eq 0 ]
  jq -e '.systemMessage | contains("board-ro: not on PATH")' <<<"$output"
}

@test "logins tells an automatic worker to stop with STATUS: STOP, not to wait" {
  LOGINS_MODE=auto logins 1 'mcp aiven: Needs authentication. Fix: x'
  [ "$status" -eq 0 ]
  ctx=$(jq -r '.hookSpecificOutput.additionalContext' <<<"$output")
  [[ "$ctx" == *"mcp aiven: Needs authentication. Fix: x"* ]]
  [[ "$ctx" == *"STATUS: STOP"* ]]
  [[ "$ctx" != *"ask the user"* ]]
}

# lines_repo: review_repo with a file of 10 lines on master and origin, and a reviewed
# change of its line 8 on feat.
lines_repo() {
  review_repo
  allow_repo
  git -C "$REPO" checkout -q master
  printf '%s\n' a b c d e f g h i j >"$REPO/lines"
  git -C "$REPO" add lines
  git -C "$REPO" commit -q -m lines
  git -C "$REPO" push -q origin master 2>/dev/null
  git -C "$REPO" checkout -q feat
  GIT_COMMITTER_DATE="@$T0 +0000" git -C "$REPO" rebase -q master
  sed -i.bak 's/^h$/H/' "$REPO/lines"
  git -C "$REPO" add lines
  GIT_COMMITTER_DATE="@$T0 +0000" git -C "$REPO" commit -q -m 'change h'
  reviewer_call $((T0 + 100)) r1
  # A local master commit that origin does not have, out of the context of the hunk.
  export GIT_COMMITTER_DATE="@$((T0 + 200)) +0000"
  git -C "$REPO" checkout -q master
  sed -i.bak 's/^a$/A/' "$REPO/lines"
  git -C "$REPO" commit -q -am 'change a'
  git -C "$REPO" checkout -q feat
}

@test "guard allows a push after a clean rebase onto a master with local commits" {
  as_worker
  lines_repo
  GIT_COMMITTER_DATE="@$((T0 + 300)) +0000" git -C "$REPO" rebase -q master
  guard 'git push -u origin feat'
  [ -z "$output" ]
}

@test "guard refuses a push after a rebase that adds a change" {
  as_worker
  lines_repo
  export GIT_COMMITTER_DATE="@$((T0 + 300)) +0000"
  git -C "$REPO" rebase -q master
  printf 'f\n' >>"$REPO/lines"
  git -C "$REPO" commit -q -am 'add f'
  guard 'git push -u origin feat'
  [ "$(decision)" = deny ]
  [[ "$(reason)" == *"changed after the last review"* ]]
  git -C "$REPO" reset -q --hard HEAD~1
  sed -i.bak 's/^H$/H /' "$REPO/lines"
  git -C "$REPO" commit -q -a --amend -m 'change h'
  guard 'git push -u origin feat'
  [ "$(decision)" = deny ]
}

@test "guard refuses a push of master or of a branch that master holds after a new commit" {
  as_worker
  lines_repo
  printf 'k\n' >>"$REPO/lines"
  git -C "$REPO" commit -q -am 'add k'
  git -C "$REPO" checkout -q master
  git -C "$REPO" merge -q --ff-only feat 2>/dev/null || git -C "$REPO" reset -q --hard feat
  git -C "$REPO" checkout -q feat
  guard 'git push -u origin feat'
  [ "$(decision)" = deny ]
  git -C "$REPO" checkout -q master
  guard 'git push origin master'
  [ "$(decision)" = deny ]
}

@test "guard refuses a push after a rebase that adds a merge commit" {
  as_worker
  lines_repo
  export GIT_COMMITTER_DATE="@$((T0 + 300)) +0000"
  git -C "$REPO" rebase -q master
  git -C "$REPO" checkout -q -b side master~1
  printf 'x\n' >"$REPO/side"
  git -C "$REPO" add side
  git -C "$REPO" commit -q -m side
  git -C "$REPO" checkout -q feat
  git -C "$REPO" merge -q --no-ff -m merge side
  git -C "$REPO" branch -q -D side
  guard 'git push -u origin feat'
  [ "$(decision)" = deny ]
}
