#!/usr/bin/env bats
# dispatch.sh start: a worker claude as a window of the orchestrator session.

bats_require_minimum_version 1.5.0
load helper

setup() {
  rex_setup
  REPO="$BATS_TEST_TMPDIR/repo"
  repo_with_push_policy "$REPO"
  printf 'Fix the login bug.\n' >"$BATS_TEST_TMPDIR/p.md"
}

start() { run bash "$SKILL_DIR/dispatch.sh" start "${1:-task}" "$REPO" "Fix login" "$BATS_TEST_TMPDIR/p.md"; }

# alpha_board: REPO goes under the root of a test board alpha, with board MCP servers,
# allow rules and a notebooks folder.
alpha_board() {
  export BOARD_RESOURCES_HOME="$BATS_TEST_TMPDIR/board-resources"
  mkdir -p "$BOARD_RESOURCES_HOME/alpha" "$BATS_TEST_TMPDIR/ws/alpha"
  printf '%s\n' "$BATS_TEST_TMPDIR/ws/alpha" >"$BOARD_RESOURCES_HOME/alpha/roots"
  printf '%s\n' "$BATS_TEST_TMPDIR/ws/alpha/notebooks" >"$BOARD_RESOURCES_HOME/alpha/notebooks"
  printf '{"mcpServers":{}}\n' >"$BOARD_RESOURCES_HOME/alpha/mcp.json"
  printf '{"permissions":{"allow":["Bash(board-ro *)","mcp__appsignal"],"deny":["Bash(pass show beta/*)"]}}\n' \
    >"$BOARD_RESOURCES_HOME/alpha/settings.json"
  REPO="$BATS_TEST_TMPDIR/ws/alpha/repo"
  repo_with_push_policy "$REPO"
  printf '{"permissions":{"allow":["Bash(make test)"]}}\n' >"$REPO/.claude/settings.readonly.json"
}

# Rex versions of the tests above.

RO=block:01a1ef15-4833-735e-9530-226d79648a16
TELL_RULE() { printf 'Bash(%s/.claude/skills/board-orchestrator/dispatch.sh tell *)' "$HOME"; }

# rex_start_setup: the Rex setup, on top of the setup of this file.
rex_start_setup() {
  rex_setup
  mkdir -p "$XDG_STATE_HOME/board-orchestrator-hc"
}

auto_policy() {
  mkdir -p "$REPO/.claude"
  printf '{"permissions":{"allow":["Bash(make test)"]}}\n' >"$REPO/.claude/settings.readonly.json"
}

# wn_args [N]: the arguments of the Nth rex window new call, in RUN_ARGS.
wn_args() { mapfile -d '' RUN_ARGS <"$FAKE_DIR/rex/rex-window-new-${1:-1}.args"; }

@test "start refuses a name whose slug is the name of an orchestrator or of the service" {
  rex_start_setup
  rex_orchestrator "$RO" garden
  for n in Orchestrator "Garden orchestrator" "Board view" Switchboard "1 Board view" \
    "2 switchboard" "The new garden orchestrator and more stuff"; do
    run --separate-stderr bash "$SKILL_DIR/dispatch.sh" start task "$REPO" "$n" "$BATS_TEST_TMPDIR/p.md"
    [ "$status" -eq 2 ]
    [[ "$stderr" == *"the name of an orchestrator or of the service. Give another name."* ]]
  done
  [ -z "$(calls '^rex window new ')" ]
}

@test "start takes a long name that ends in orchestrator past its 30-character slug" {
  rex_start_setup
  rex_orchestrator "$RO" garden
  run --separate-stderr bash "$SKILL_DIR/dispatch.sh" start task "$REPO" \
    "Remove link characters from note names in the board orchestrator" "$BATS_TEST_TMPDIR/p.md"
  [ "$status" -eq 0 ]
  wn_args
  [ "$(arg_after -n)" = remove-link-characters-from ]
}

@test "start runs claude in a Rex window with the board env (Rex)" {
  rex_start_setup
  rex_orchestrator "$RO" garden
  start
  [ "$status" -eq 0 ]
  wn_args
  has_arg --focus=false
  [ "$(arg_after --cwd)" = "$REPO" ]
  has_arg BOARD=garden
  has_arg BOARD_ROLE=worker
  has_arg BOARD_NAME=fix-login
  session=$(arg_after --session-id)
  [[ "$session" =~ ^[0-9a-f-]{36}$ ]]
  has_arg "BOARD_SESSION=$session"
  [ "$(arg_after -n)" = fix-login ]
  [ "$(arg_after --)" = env ]
  [ "$(arg_after BOARD_RESOURCES_OFF=1)" = claude ]
}

@test "start gives the worker claude --autocompact 183k (Rex)" {
  rex_start_setup
  rex_orchestrator "$RO" garden
  start
  [ "$status" -eq 0 ]
  wn_args
  [ "$(arg_after --autocompact)" = 183k ]
}

@test "start puts -- before the prompt, after --allowedTools (Rex)" {
  rex_start_setup
  rex_orchestrator "$RO" garden
  auto_policy
  start auto
  [ "$status" -eq 0 ]
  wn_args
  n=${#RUN_ARGS[@]}
  [ "${RUN_ARGS[$((n - 2))]}" = -- ]
  [[ "${RUN_ARGS[$((n - 1))]}" == "Fix the login bug."* ]]
  has_arg --allowedTools
}

@test "start footer tells the worker how to report (Rex)" {
  rex_start_setup
  rex_orchestrator "$RO" garden
  start
  wn_args
  prompt=${RUN_ARGS[-1]}
  report=$(sed -n 2p <<<"$output")
  [[ "$prompt" == *"After you write the report, run: $HOME/.claude/skills/board-orchestrator/dispatch.sh tell \"report fix-login $report\""* ]]
  [[ "$prompt" != *"view tab"* ]]
  [[ "$prompt" != *"ctrl+b"* ]]
  [[ "$prompt" != *"hidden Herdr session"* ]]
}

@test "start footer tells the worker to show no vault change text in its conversation (Rex)" {
  rex_start_setup
  rex_orchestrator "$RO" garden
  start
  wn_args
  [[ "${RUN_ARGS[-1]}" == *"give the note path and the exact old and new text only in the report. Do not show them in the conversation"* ]]
}

@test "start footer tells the worker how to write a move of its own card (Rex)" {
  rex_start_setup
  rex_orchestrator "$RO" garden
  start
  wn_args
  [[ "${RUN_ARGS[-1]}" == *"For a move of your own card, write only the target column, and the new context line when the user gives one."* ]]
}

@test "start footer tells a task worker how to close (Rex)" {
  rex_start_setup
  rex_orchestrator "$RO" garden
  start
  wn_args
  [[ "${RUN_ARGS[-1]}" == *"When the user tells you to close, run: $HOME/.claude/skills/board-orchestrator/dispatch.sh tell \"close fix-login\""* ]]
}

@test "start footer tells a task worker how to relay and accept a close (Rex)" {
  rex_start_setup
  rex_orchestrator "$RO" garden
  start
  wn_args
  [[ "${RUN_ARGS[-1]}" == *"Some rules are in $HOME/.claude/skills/board-orchestrator/worker-rules.md. Read the section of a rule"* ]]
  [[ "${RUN_ARGS[-1]}" == *"Relayed close, when the user tells you to close another worker, or when a message from another worker starts with \"The user asks you to close\"."* ]]
  rules=$(worker_rules "Relayed close")
  [[ "$rules" == *"When the user tells you to close another worker of your board, run dispatch.sh ask SLUG 'The user asks you to close: WORDS'"* ]]
  [[ "$rules" == *"Put the words in single quotes, and write each ' in them as '\\''."* ]]
  [[ "$rules" == *"A message from another worker that starts with \"The user asks you to close\" is a relayed close"* ]]
  [[ "$rules" == *"do steps 2 to 6 of ~/.claude/skills/ok/SKILL.md"* ]]
  [[ "$rules" == *"When nothing is left, run your close command and end your turn."* ]]
  [[ "$rules" == *"When the user tells you to close another worker anyway, do not relay it again: tell the user to answer Close anyway? in the pane of that worker."* ]]
}

@test "start gives a task worker the allow rules of the close check (Rex)" {
  rex_start_setup
  rex_orchestrator "$RO" garden
  start
  wn_args
  has_arg "Bash(bash ~/.claude/skills/board-orchestrator/dispatch.sh left)"
  has_arg "Read(/$HOME/.claude/skills/ok/SKILL.md)"
  has_arg "Read(/$HOME/.claude/skills/board-orchestrator/worker-rules.md)"
}

@test "start footer gives an auto worker no close line (Rex)" {
  rex_start_setup
  rex_orchestrator "$RO" garden
  auto_policy
  start auto
  wn_args
  [[ "${RUN_ARGS[-1]}" != *"When the user tells you to close"* ]]
  [[ "${RUN_ARGS[-1]}" != *"relayed close"* ]]
  [[ "${RUN_ARGS[-1]}" != *"worker-rules.md"* ]]
  ! has_arg "Bash(bash ~/.claude/skills/board-orchestrator/dispatch.sh left)" || false
  ! has_arg "Read(/$HOME/.claude/skills/ok/SKILL.md)" || false
  ! has_arg "Read(/$HOME/.claude/skills/board-orchestrator/worker-rules.md)" || false
  [[ "${RUN_ARGS[-1]}" != *"dispatch.sh left"* ]]
}

@test "start footer gives a task worker the start question of a new task, and an auto worker not (Rex)" {
  rex_start_setup
  rex_orchestrator "$RO" garden
  start
  wn_args
  [[ "${RUN_ARGS[-1]}" == *"end your turn with this question alone on its last line: Start a worker in <repo> for <title>?"* ]]
  [[ "${RUN_ARGS[-1]}" == *"New repo, before you offer a start in a repo that does not exist yet or has no push policy."* ]]
  [[ "$(worker_rules "New repo")" == *"the orchestrator makes it with an empty first commit."*"tell the user to add allow to the yes, else the policy is ask."* ]]
  [[ "${RUN_ARGS[-1]}" != *"the orchestrator makes it with an empty first commit"* ]]
  [[ "${RUN_ARGS[-1]}" == *"allow in the words of the user gives the allow push policy, else ask."* ]]
  [[ "${RUN_ARGS[-1]}" != *"branch to the yes"* ]]
  [[ "${RUN_ARGS[-1]}" == *"Never offer the start in other words"* ]]
  [[ "${RUN_ARGS[-1]}" == *"Ask it also for a new task that the user wants a new worker to do"* ]]
  [[ "${RUN_ARGS[-1]}" == *"with a period: Start a worker in <repo> for <title>. Then write the report"* ]]
  [[ "${RUN_ARGS[-1]}" == *"When tell prints no approval for a task that the user approved, write its exact start or send line again"* ]]
  auto_policy
  start auto
  wn_args 2
  [[ "${RUN_ARGS[-1]}" != *"Start a worker in <repo>"* ]]
  [[ "${RUN_ARGS[-1]}" != *"New repo,"* ]]
}

@test "start footer gives a task worker the send question and the other boards with no conflict copy, and an auto worker not (Rex)" {
  rex_start_setup
  rex_orchestrator "$RO" garden
  export OBSIDIAN_VAULT_PATH="$BATS_TEST_TMPDIR/vault"
  mkdir -p "$OBSIDIAN_VAULT_PATH/Boards"
  for b in garden acme 'work notes'; do
    printf -- '---\nkanban-plugin: board\n---\n' >"$OBSIDIAN_VAULT_PATH/Boards/$b.md"
  done
  printf '# Not a board\n' >"$OBSIDIAN_VAULT_PATH/Boards/plain.md"
  printf -- '---\nkanban-plugin: board\n---\n' >"$OBSIDIAN_VAULT_PATH/Boards/acme.sync-conflict-20261204-101010-ABCDEFG.md"
  start
  wn_args
  [[ "${RUN_ARGS[-1]}" == *"Other board, before you offer the user a new task on another board. The other boards: acme, work notes."* ]]
  [[ "${RUN_ARGS[-1]}" != *"Send <title> to the board"* ]]
  rules=$(worker_rules "Other board")
  [[ "$rules" == *"end your turn with this question alone on its last line: Send <title> to the board <board> with start? Never offer the send in other words"* ]]
  [[ "$rules" == *"with a period: Send <title> to the board <board> with start. (or with save.)"* ]]
  auto_policy
  start auto
  wn_args 2
  [[ "${RUN_ARGS[-1]}" != *"Other board,"* ]]
}

@test "start footer gives no send question when there is no other board (Rex)" {
  rex_start_setup
  rex_orchestrator "$RO" garden
  export OBSIDIAN_VAULT_PATH="$BATS_TEST_TMPDIR/vault"
  mkdir -p "$OBSIDIAN_VAULT_PATH/Boards"
  printf -- '---\nkanban-plugin: board\n---\n' >"$OBSIDIAN_VAULT_PATH/Boards/garden.md"
  start
  wn_args
  [[ "${RUN_ARGS[-1]}" != *"Other board,"* ]]
}

@test "start footer lets a task worker start agents for an independent review (Rex)" {
  rex_start_setup
  rex_orchestrator "$RO" garden
  start
  wn_args
  prompt=${RUN_ARGS[-1]}
  [[ "$prompt" == *"You can start subagents and other claude terminals"*"independent review"* ]]
  [[ "$prompt" != *"Do not start other agents"* ]]
  [[ "$prompt" == *"Do not change the Renux window."* ]]
}

@test "start footer gives an automatic worker no shared job rule (Rex)" {
  rex_start_setup
  rex_orchestrator "$RO" garden
  auto_policy
  start auto
  [ "$status" -eq 0 ]
  wn_args
  [[ "${RUN_ARGS[-1]}" != *"--outlive-parent"* ]]
  [[ "${RUN_ARGS[-1]}" != *"Shared job,"* ]]
}

@test "start footer gives a task worker the order of the sources of truth (Rex)" {
  rex_start_setup
  rex_orchestrator "$RO" garden
  start
  [ "$status" -eq 0 ]
  wn_args
  prompt=${RUN_ARGS[-1]}
  [[ "$prompt" == *"most trusted first: 1. The words of the user"*"2. The live issue and PR"*"3. The code and git, after git fetch"*"4. The vault task note"*"5. The card"* ]]
  [[ "$prompt" == *"ask the user and do not choose"*"the code wins on the state and the issue wins on the goal"* ]]
}

@test "start footer tells a task worker to name the source of each claim and not to post a draft of the user (Rex)" {
  rex_start_setup
  rex_orchestrator "$RO" garden
  start
  [ "$status" -eq 0 ]
  wn_args
  prompt=${RUN_ARGS[-1]}
  [[ "$prompt" == *"Give each number, cause or state with its source: code, query, measure or doc. Mark a guess as a guess. Open each URL before you give it."* ]]
  [[ "$prompt" == *"A reply text from the user is a draft: show it, and post it only when the user says post."* ]]
}

@test "start footer tells a task worker to retarget a stacked PR when its base PR merges (Rex)" {
  rex_start_setup
  rex_orchestrator "$RO" garden
  start
  [ "$status" -eq 0 ]
  wn_args
  prompt=${RUN_ARGS[-1]}
  [[ "$prompt" == *"Stacked PR, when you open, push or report a PR on the branch of another open PR."* ]]
  prompt=$(worker_rules "Stacked PR")
  [[ "$prompt" == *"A stacked PR has the branch of another open PR as its base."*"tell the user to merge the base PR first"* ]]
  [[ "$prompt" == *"Before each push and each report, run ~/.bin/forge-find -i <base PR number>."* ]]
  [[ "$prompt" == *"also write the line waits for merge: <base PR URL> under ## Result"*"tells you when the base PR merges"* ]]
  [[ "$prompt" == *"when the user or a message tells you that it merged, change your PR at once"* ]]
  [[ "$prompt" == *"First run ~/.bin/forge-pr edit -B <default branch> <your PR number>"*"git rebase --onto origin/<default branch> origin/<base branch> <your branch>"*"git push --force-with-lease"*"closed and not merged, ask the user"* ]]
}

@test "start footer keeps the board rules of a task worker at most 8500 bytes (Rex)" {
  rex_start_setup
  rex_orchestrator "$RO" garden
  start
  [ "$status" -eq 0 ]
  pfile=$(ls "$XDG_STATE_HOME"/board-orchestrator-hc/prompts/*.rules)
  # The size of the temp root changes with TMPDIR and the test number, and the size of
  # the pid and random parts of the report name with the run: measure them at a fixed size.
  rules=$(<"$pfile")
  rules=${rules//"$BATS_TEST_TMPDIR"//tmp/bats-run-XXXXXX/test/1}
  size=$(printf '%s\n' "$rules" | sed -E 's/-[0-9]+-[0-9]+\.md/-4194304-32767.md/g' | wc -c)
  echo "board rules: $size bytes"
  [ "$size" -le 8500 ]
}

@test "start footer gives an automatic worker no stacked PR rule (Rex)" {
  rex_start_setup
  rex_orchestrator "$RO" garden
  auto_policy
  start auto
  [ "$status" -eq 0 ]
  wn_args
  [[ "${RUN_ARGS[-1]}" != *"stacked PR"* ]]
  [[ "${RUN_ARGS[-1]}" != *"Stacked PR,"* ]]
}

@test "start footer tells a task worker to report its CI wait and to check the CI before it says the PR can merge (Rex)" {
  rex_start_setup
  rex_orchestrator "$RO" garden
  start
  [ "$status" -eq 0 ]
  wn_args
  prompt=${RUN_ARGS[-1]}
  [[ "$prompt" == *"RESULT: WAITS FOR AGENT when you wait for another worker or for CI"* ]]
  [[ "$prompt" == *"CI, after each push to a PR or to the default branch, before each report that gives a PR, and when a message tells about the CI of a URL."* ]]
  [[ "$prompt" != *"forge-checks"* ]]
  prompt=$(worker_rules CI)
  [[ "$prompt" == *"After each push to a PR, run ~/.bin/forge-checks <PR number> in the worktree of the PR."* ]]
  [[ "$prompt" == *"waits for ci: <PR URL>"* ]]
  [[ "$prompt" == *"https://<host>/<owner>/<repo>/commit/<full SHA>"* ]]
  [[ "$prompt" == *'"The CI of <URL> is green"'* ]]
  [[ "$prompt" != *"rex-job ci-<repo>"* ]]
  [[ "$prompt" == *"Before each report that gives a PR, run ~/.bin/forge-checks <PR number> again in the worktree of the PR."* ]]
  [[ "$prompt" == *"Name each red or running check in the report"* ]]
  [[ "$prompt" == *"Say that a PR can merge only when forge-checks ends with green or no checks."* ]]
}

@test "start footer gives an automatic worker no CI wait rule (Rex)" {
  rex_start_setup
  rex_orchestrator "$RO" garden
  auto_policy
  start auto
  [ "$status" -eq 0 ]
  wn_args
  [[ "${RUN_ARGS[-1]}" != *"forge-checks"* ]]
}

@test "start footer gives an automatic worker no order of the sources of truth and no claim source rule (Rex)" {
  rex_start_setup
  rex_orchestrator "$RO" garden
  auto_policy
  start auto
  [ "$status" -eq 0 ]
  wn_args
  [[ "${RUN_ARGS[-1]}" != *"most trusted first"* ]]
  [[ "${RUN_ARGS[-1]}" != *"Mark a guess as a guess"* ]]
}

@test "start footer tells a task worker to ask each risk choice before the plan (Rex)" {
  rex_start_setup
  rex_orchestrator "$RO" garden
  start
  [ "$status" -eq 0 ]
  wn_args
  prompt=${RUN_ARGS[-1]}
  [[ "$prompt" == *"a new public name, an open port, a secret, a new host or a new trust edge."*"Ask each risk choice before the plan"*"Give 2 or more options, with the risk and the cost of each."* ]]
  [[ "$prompt" == *"tell who can fake it and what a fake can do. Tell it in the design and in the report."* ]]
  [[ "$prompt" == *"When a measure breaks a target number of the card, the issue or the spec, stop and ask the user."* ]]
  [[ "$prompt" == *"Give each task that you propose one line of cost and gain."* ]]
}

@test "start footer tells a task worker to ask the user before each new card of a done report (Rex)" {
  rex_start_setup
  rex_orchestrator "$RO" garden
  start
  [ "$status" -eq 0 ]
  wn_args
  prompt=${RUN_ARGS[-1]}
  [[ "$prompt" == *"Before a RESULT: DONE report, propose a new card only for a bug that the user sees, a later step of the user that this card does not wait for"* ]]
  [[ "$prompt" == *"a read-back (a live check) with a date"* ]]
  [[ "$prompt" == *"Ask the user one question with one numbered option for each proposed card (title, project, priority, context line), and end your turn."* ]]
  [[ "$prompt" == *"Write a new task under ## Vault changes only for a card that the user picks, with the date of a read-back on its context line."* ]]
  [[ "$prompt" == *"Write each other open item as one line - [<project>] <text> under ## Open items: the orchestrator adds it to the project note."* ]]
  [[ "$prompt" == *"Leave out an item that a named card holds, and in a report that you write again, each task of an earlier report."* ]]
  [[ "$prompt" == *"Keep a task that the user said yes to after that report, for a start or a send."* ]]
  [[ "$prompt" != *"also when the user did not ask for it"* ]]
  [[ "$prompt" != *"the user drops the cards that are not needed"* ]]
  start read
  [ "$status" -eq 0 ]
  wn_args 2
  [[ "${RUN_ARGS[-1]}" == *"You read only"*"Before a RESULT: DONE report, propose a new card only"* ]]
}

@test "start footer gives an automatic worker no open item rule (Rex)" {
  rex_start_setup
  rex_orchestrator "$RO" garden
  auto_policy
  start auto
  [ "$status" -eq 0 ]
  wn_args
  [[ "${RUN_ARGS[-1]}" != *"open item"* ]]
}

@test "start footer tells a task worker to check the view of the user before DONE, and a read worker not (Rex)" {
  rex_start_setup
  rex_orchestrator "$RO" garden
  start
  [ "$status" -eq 0 ]
  wn_args
  prompt=${RUN_ARGS[-1]}
  [[ "$prompt" == *"Before RESULT: DONE, check the result where the user will see it"*"Write in ## Result what you checked."* ]]
  [[ "$prompt" == *"write the full report again when that work is done, not after each step."* ]]
  start read
  [ "$status" -eq 0 ]
  wn_args 2
  [[ "${RUN_ARGS[-1]}" != *"Before RESULT: DONE"* ]]
}

@test "start footer gives an automatic worker no risk choice rule (Rex)" {
  rex_start_setup
  rex_orchestrator "$RO" garden
  auto_policy
  start auto
  [ "$status" -eq 0 ]
  wn_args
  [[ "${RUN_ARGS[-1]}" != *"risk choice"* ]]
}

@test "start auto mode adds the read-only flags (Rex)" {
  rex_start_setup
  rex_orchestrator "$RO" garden
  auto_policy
  start auto
  [ "$status" -eq 0 ]
  wn_args
  has_arg --setting-sources
  [ "$(arg_after --permission-mode)" = dontAsk ]
  [[ "${RUN_ARGS[-1]}" == *"Bash(make test)"* ]]
  [[ "${RUN_ARGS[-1]}" != *"You can start subagents"* ]]
}

@test "start auto lets the worker read its prompt file after a compact (Rex)" {
  rex_start_setup
  rex_orchestrator "$RO" garden
  auto_policy
  start auto
  [ "$status" -eq 0 ]
  wn_args
  session=$(arg_after --session-id)
  has_arg "Read(/$XDG_STATE_HOME/board-orchestrator-hc/prompts/$session.md)"
}

@test "start records the worker (Rex)" {
  rex_start_setup
  rex_orchestrator "$RO" garden
  start
  wn_args
  session=$(arg_after --session-id)
  new=$(sed -n 1p <<<"$output")
  report=$(sed -n 2p <<<"$output")
  line=$(cat "$XDG_STATE_HOME/board-orchestrator-hc/workers")
  [ "$line" = "$(printf '%s\ttask\tgarden\t%s\t%s\t%s\tfix-login' "$new" "$report" "$session" "$REPO")" ]
}

@test "start keeps the full prompt in a file of the session, for a compact (Rex)" {
  rex_start_setup
  rex_orchestrator "$RO" garden
  start
  [ "$status" -eq 0 ]
  wn_args
  session=$(arg_after --session-id)
  f="$XDG_STATE_HOME/board-orchestrator-hc/prompts/$session.md"
  [ -f "$f" ]
  [ "$(cat "$f")" = "${RUN_ARGS[-1]}" ]
  [[ "$(cat "$f")" == "Fix the login bug."*"When you finish, write your report to"* ]]
}

@test "start removes the prompt file when the worker does not start (Rex)" {
  rex_start_setup
  rex_orchestrator "$RO" garden
  export FAKE_REX_WINDOW_FAIL=1
  start
  [ "$status" -eq 1 ]
  [ -f "$FAKE_DIR/rex/rex-window-new-1.args" ]
  [ -z "$(ls -A "$XDG_STATE_HOME/board-orchestrator-hc/prompts" 2>/dev/null)" ]
}

@test "start prints the block, the report and the short ID (Rex)" {
  rex_start_setup
  rex_orchestrator "$RO" garden
  start
  [ "$status" -eq 0 ]
  addr=$(sed -n 1p <<<"$output")
  [[ "$addr" == block:* ]]
  [[ "$(sed -n 2p <<<"$output")" == "$XDG_STATE_HOME/board-orchestrator-hc/fix-login-"*.md ]]
  [ "$(sed -n 3p <<<"$output")" = "${addr: -8}" ]
}

@test "start task runs with a deny push policy (Rex)" {
  rex_start_setup
  rex_orchestrator "$RO" garden
  printf '{"permissions":{"deny":["Bash(git push*)"]}}\n' >"$REPO/.claude/settings.local.json"
  start
  [ "$status" -eq 0 ]
}

@test "start task writes the comment deny of the ask policy to a repo that has the old ask rules (Rex)" {
  rex_start_setup
  rex_orchestrator "$RO" garden
  local f="$REPO/.claude/settings.local.json"
  printf '{"permissions":{"allow":["Read"],"ask":["Bash(git push*)","Bash(gh pr comment*)","Bash(gh issue comment*)"]}}\n' >"$f"
  start
  [ "$status" -eq 0 ]
  # REPO has no origin on github.com: policy-set writes the Forgejo rules.
  [ "$(jq '.permissions.ask | index("Bash(gh pr comment*)")' "$f")" = null ]
  [ "$(jq '.permissions.deny | index("mcp__forgejo__create_issue_comment") != null' "$f")" = true ]
  [ "$(jq '.permissions.ask | index("Bash(git push*)") != null' "$f")" = true ]
  [ "$(jq -c '.permissions.allow' "$f")" = '["Read"]' ]
}

@test "start task tells the worker the push policy of its repo (Rex)" {
  rex_start_setup
  rex_orchestrator "$RO" garden
  start
  wn_args
  [[ "${RUN_ARGS[-1]}" == *"The push policy of your card repo is allow. Each push policy: allow,"* ]]
  [[ "${RUN_ARGS[-1]}" == *"give the branch in the report. A push rule in the CLAUDE.md of the repo comes first."* ]]
  [[ "${RUN_ARGS[-1]}" == *"ask, push, open, close or edit a PR only when the user asks, and never write a comment or a review on the forge;"* ]]
  [[ "${RUN_ARGS[-1]}" != *"branch, run each push"* ]]
  printf '{"permissions":{"ask":["Bash(git push*)"]}}\n' >"$REPO/.claude/settings.local.json"
  end_workers
  start
  wn_args 2
  [[ "${RUN_ARGS[-1]}" == *"The push policy of your card repo is ask."* ]]
}

@test "start task tells the worker the deploy policy of its repo (Rex)" {
  rex_start_setup
  rex_orchestrator "$RO" garden
  start
  wn_args
  [[ "${RUN_ARGS[-1]}" == *"Your card repo has the deploy policy ask. Your main checkout is"* ]]
  [[ "${RUN_ARGS[-1]}" == *"Do not merge. Deploy only by the Deploy steps rule."* ]]
  [[ "${RUN_ARGS[-1]}" != *"Do not merge, deploy or change production."* ]]
  printf '{"permissions":{"allow":["Bash(git push*)","Bash(deploy-run --yes *)"]}}\n' >"$REPO/.claude/settings.local.json"
  end_workers
  start
  wn_args 2
  [[ "${RUN_ARGS[-1]}" == *"Your card repo has the deploy policy allow."* ]]
}

@test "start read and start auto tell no deploy policy (Rex)" {
  rex_start_setup
  rex_orchestrator "$RO" garden
  start read
  wn_args
  [[ "${RUN_ARGS[-1]}" != *"card repo has the deploy policy"* ]]
  [[ "${RUN_ARGS[-1]}" == *"Do not merge, deploy or change production."* ]]
  auto_policy
  start auto
  wn_args 2
  [[ "${RUN_ARGS[-1]}" != *"card repo has the deploy policy"* ]]
  [[ "${RUN_ARGS[-1]}" == *"Do not merge, deploy or change production."* ]]
}

@test "start auto tells the worker no push policy (Rex)" {
  rex_start_setup
  rex_orchestrator "$RO" garden
  auto_policy
  start auto
  wn_args
  [[ "${RUN_ARGS[-1]}" != *"push policy"* ]]
}

@test "start task exits 2 with no push policy (Rex)" {
  rex_start_setup
  rex_orchestrator "$RO" garden
  rm "$REPO/.claude/settings.local.json"
  start
  [ "$status" -eq 2 ]
  [[ "$output" == *"no push policy"* ]]
  [ ! -e "$FAKE_DIR/rex/rex-window-new-1.args" ]
}

@test "start allows the worker to send its report to the orchestrator (Rex)" {
  rex_start_setup
  rex_orchestrator "$RO" garden
  start
  wn_args
  has_arg "$(TELL_RULE)"
}

@test "start auto mode allows the report send and lists it (Rex)" {
  rex_start_setup
  rex_orchestrator "$RO" garden
  auto_policy
  start auto
  wn_args
  has_arg "$(TELL_RULE)"
  [[ "${RUN_ARGS[-1]}" == *$'\n'"$(TELL_RULE)"* ]]
}

@test "start gives a task worker in a board folder the board MCP and rules (Rex)" {
  rex_start_setup
  rex_orchestrator "$RO" alpha
  alpha_board
  start
  [ "$status" -eq 0 ]
  wn_args
  [ "$(arg_after --mcp-config)" = "$BOARD_RESOURCES_HOME/alpha/mcp.json" ]
  settings=$(worker_settings)
  jq -e '.permissions.allow == ["Bash(board-ro *)","mcp__appsignal"]' <<<"$settings"
  jq -e '.permissions.deny | index("Bash(pass show beta/*)") != null' <<<"$settings"
  jq -e '.enabledPlugins["obsidian-second-brain@obsidian-second-brain"] == false' <<<"$settings"
}

@test "start auto mode adds the board rules to the repo readonly rules (Rex)" {
  rex_start_setup
  rex_orchestrator "$RO" alpha
  alpha_board
  start auto
  [ "$status" -eq 0 ]
  wn_args
  jq -e '.permissions.allow == ["Bash(make test)","Bash(board-ro *)","mcp__appsignal"]' <<<"$(worker_settings)"
  [[ "${RUN_ARGS[-1]}" == *"Bash(board-ro *)"* ]]
}

@test "start auto mode keeps the repo .mcp.json and adds the board one (Rex)" {
  rex_start_setup
  rex_orchestrator "$RO" alpha
  alpha_board
  printf '{"mcpServers":{}}\n' >"$REPO/.mcp.json"
  start auto
  wn_args
  [ "$(arg_after --mcp-config)" = "$REPO/.mcp.json" ]
  [ "$(arg_after "$REPO/.mcp.json")" = "$BOARD_RESOURCES_HOME/alpha/mcp.json" ]
}

@test "start gives a worker outside a board no board flags (Rex)" {
  rex_start_setup
  rex_orchestrator "$RO" garden
  alpha_board
  REPO="$BATS_TEST_TMPDIR/other"
  repo_with_push_policy "$REPO"
  start
  [ "$status" -eq 0 ]
  wn_args
  ! has_arg --mcp-config || false
  ! jq -e '.permissions' <<<"$(worker_settings)"
  [[ "${RUN_ARGS[-1]}" != *"notebooks"* ]]
}

# login_hook SETTINGS: the SessionStart hook entry of the login check in SETTINGS.
login_hook() { jq -c '.hooks.SessionStart[]? | select(.hooks[0].command | endswith("hooks/logins.sh'"'"'"))' <<<"$1"; }

@test "start gives a task worker in a board folder the login hook (Rex)" {
  rex_start_setup
  rex_orchestrator "$RO" alpha
  alpha_board
  start
  [ "$status" -eq 0 ]
  wn_args
  settings=$(worker_settings)
  hook=$(login_hook "$settings")
  jq -e '.matcher == "startup|resume" and .hooks[0].type == "command" and .hooks[0].timeout == 30' <<<"$hook"
  [ "$(jq -r '.hooks[0].command' <<<"$hook")" = "bash '$SKILL_DIR/hooks/logins.sh'" ]
  jq -e '.permissions.allow == ["Bash(board-ro *)","mcp__appsignal"]' <<<"$settings"
}

@test "start auto mode gives the login hook (Rex)" {
  rex_start_setup
  rex_orchestrator "$RO" alpha
  alpha_board
  start auto
  [ "$status" -eq 0 ]
  wn_args
  [ "$(jq -c '.hooks.SessionStart[0].hooks[0].command' <<<"$(worker_settings)")" = "$(jq -cn --arg c "bash '$SKILL_DIR/hooks/logins.sh' auto" '$c')" ]
}

@test "start gives a worker outside a board no login hook (Rex)" {
  rex_start_setup
  rex_orchestrator "$RO" garden
  alpha_board
  REPO="$BATS_TEST_TMPDIR/other"
  repo_with_push_policy "$REPO"
  start
  [ "$status" -eq 0 ]
  wn_args
  ! jq -e '.hooks' <<<"$(worker_settings)"
}

@test "start runs the worker claude with BOARD_RESOURCES_OFF=1 (Rex)" {
  rex_start_setup
  rex_orchestrator "$RO" alpha
  alpha_board
  start
  wn_args
  [ "$(arg_after --)" = env ]
  [ "$(arg_after BOARD_RESOURCES_OFF=1)" = claude ]
}

@test "start tells the worker the notebooks folder of its board (Rex)" {
  rex_start_setup
  rex_orchestrator "$RO" alpha
  alpha_board
  start
  wn_args
  [[ "${RUN_ARGS[-1]}" == *"You can also write and commit a notebook in $BATS_TEST_TMPDIR/ws/alpha/notebooks"* ]]
  [[ "${RUN_ARGS[-1]}" == *"board-ro list"* ]]
}

@test "start footer gives a task worker the deploy pane rule (Rex)" {
  rex_start_setup
  rex_orchestrator "$RO" garden
  start
  [ "$status" -eq 0 ]
  wn_args
  prompt=${RUN_ARGS[-1]}
  [[ "$prompt" == *"Deploy steps, before a deploy, a migration or another change of production. Your card repo has the deploy policy ask. Your main checkout is $REPO."* ]]
  [[ "$prompt" != *"rex-pane shell"* ]]
  prompt=$(worker_rules "Deploy steps")
  [[ "$prompt" == *"When your work reaches a deploy step"*"run ~/.bin/rex-pane shell <main checkout> once, with the main checkout that your prompt gives"* ]]
  [[ "$prompt" == *"Then type ~/.bin/deploy-run <file> in the pane below"* ]]
  [[ "$prompt" == *"type ~/.bin/deploy-run --from <i> <file>"* ]]
  [[ "$prompt" == *"run ~/.bin/deploy-run --yes <file> there as a background Bash call"* ]]
  [[ "$prompt" == *"git switch --detach origin/HEAD"* ]]
  [[ "$prompt" == *"scripts/ssh-ro of server-playbooks"* ]]
  [[ "$prompt" == *"The repo of the deploy decides the policy, not the repo of the card."* ]]
  [[ "$prompt" == *"end your turn with \"I wait for you to run it in the pane below.\""* ]]
  [[ "$prompt" == *"run ~/.bin/rex-pane type <pane> '<command>' && ~/.bin/rex-pane wait <pane> as one background Bash call"* ]]
  [[ "$prompt" == *"The wait ends when the shell prompt is back, and prints the end of the pane and the exit code of the command: read them."* ]]
  [[ "$prompt" != *"then type the next step"* ]]
  [[ "$prompt" == *"When deploy-run prints a refused: line for --yes, use the way of the ask policy."* ]]
  [[ "$prompt" == *"--yes trusts each command of the file"* ]]
  [[ "$prompt" == *"Exit 1 tells that the pane or its shell is gone: ask the user."* ]]
  [[ "$prompt" == *"Never press Enter for the user. This rule is the go-ahead of the user for that pane."* ]]
}

@test "start footer tells a task worker to cd and pull first in the deploy pane (Rex)" {
  rex_start_setup
  rex_orchestrator "$RO" garden
  start
  [ "$status" -eq 0 ]
  wn_args
  prompt=$(worker_rules "Deploy steps")
  [[ "$prompt" == *"The pane below can be in another folder: type cd <main checkout of the repo to deploy> first. The first step of the file is git pull --ff-only when the steps need the merged code."* ]]
}

@test "start footer tells a task worker to run a read-only check itself, not in the deploy pane (Rex)" {
  rex_start_setup
  rex_orchestrator "$RO" garden
  start
  [ "$status" -eq 0 ]
  wn_args
  prompt=$(worker_rules "Deploy steps")
  [[ "$prompt" == *"Run a read-only check (a status, a log, a version, a GET) yourself: it is no deploy step, so never type it in the pane below."* ]]
}

@test "start footer tells a task worker to open no second pane when rex-pane type refuses the pane below (Rex)" {
  rex_start_setup
  rex_orchestrator "$RO" garden
  start
  [ "$status" -eq 0 ]
  wn_args
  prompt=$(worker_rules "Deploy steps")
  [[ "$prompt" == *"When rex-pane type refuses the pane below, do not open another pane: ask the user to free the pane below, and end your turn."* ]]
}

@test "start footer gives an automatic worker and a read worker no deploy pane rule (Rex)" {
  rex_start_setup
  rex_orchestrator "$RO" garden
  start read
  [ "$status" -eq 0 ]
  wn_args
  [[ "${RUN_ARGS[-1]}" == *"You read only"* ]]
  [[ "${RUN_ARGS[-1]}" != *"Deploy steps,"* ]]
  auto_policy
  start auto
  [ "$status" -eq 0 ]
  wn_args 2
  [[ "${RUN_ARGS[-1]}" != *"rex-pane shell"* ]]
}

@test "start footer tells a task worker to write the merge wait line and to check a merge message (Rex)" {
  rex_start_setup
  rex_orchestrator "$RO" garden
  start
  [ "$status" -eq 0 ]
  wn_args
  prompt=${RUN_ARGS[-1]}
  [[ "$prompt" == *"Merge, when your report waits for the merge of a PR, or when a message tells that a PR is merged or closed."* ]]
  prompt=$(worker_rules Merge)
  [[ "$prompt" == *"When your report waits for the merge of a PR, write one line waits for merge: <PR URL> under ## Result"* ]]
  [[ "$prompt" == *"The switchboard service reads this line and tells you when the PR merges."* ]]
  [[ "$prompt" == *'A message "The PR <URL> is merged" or "The PR <URL> is closed" comes from the switchboard service or from the orchestrator.'* ]]
  [[ "$prompt" == *"First run ~/.bin/forge-find -i <PR number>"*"tell the user and do nothing else"* ]]
  [[ "$prompt" == *"nor the base PR of your stacked PR, tell the user"*"For a merged base PR, change your stacked PR as the section Stacked PR tells."* ]]
}

@test "start footer tells a task worker to write the label wait line and to check the live result (Rex)" {
  rex_start_setup
  rex_orchestrator "$RO" garden
  start
  [ "$status" -eq 0 ]
  wn_args
  prompt=${RUN_ARGS[-1]}
  [[ "$prompt" == *"Label, when you wait for a label on a PR, for example from a deploy bot after a /deploy comment, or when a message tells that a PR has a label."* ]]
  prompt=$(worker_rules Label)
  [[ "$prompt" == *"When your report waits for a label on a PR, write one line waits for label: <PR URL> <label> under ## Result"* ]]
  [[ "$prompt" == *'A message "The PR <URL> has the label <label>" comes from the orchestrator.'* ]]
  [[ "$prompt" == *"run ~/.bin/forge-find -i <PR number> -l"*"check the live result"* ]]
  [[ "$prompt" == *"When the label is there but the live result is not, start the report with RESULT: WAITS FOR USER and name the missing result: no new message comes while the label stays."* ]]
}

@test "start footer tells a task worker to write the review wait line and to change no code before the user agrees (Rex)" {
  rex_start_setup
  rex_orchestrator "$RO" garden
  start
  [ "$status" -eq 0 ]
  wn_args
  prompt=${RUN_ARGS[-1]}
  [[ "$prompt" == *"Waits, when your report waits for a review of a PR, or when a message tells about a review."* ]]
  prompt=$(worker_rules Waits)
  [[ "$prompt" == *"When your report waits for a review of a PR, write one line waits for review: <PR URL> under ## Result"* ]]
  [[ "$prompt" == *"change no code before the user agrees"* ]]
}

@test "start footer gives an automatic worker no label wait rule (Rex)" {
  rex_start_setup
  rex_orchestrator "$RO" garden
  auto_policy
  start auto
  [ "$status" -eq 0 ]
  wn_args
  [[ "${RUN_ARGS[-1]}" != *"Label,"* ]]
}

@test "start footer gives an automatic worker no merge wait rule (Rex)" {
  rex_start_setup
  rex_orchestrator "$RO" garden
  auto_policy
  start auto
  [ "$status" -eq 0 ]
  wn_args
  [[ "${RUN_ARGS[-1]}" != *"Merge,"* ]]
}
