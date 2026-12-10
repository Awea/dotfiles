#!/usr/bin/env bats
# dispatch.sh start read: a worker that only reads, with no push policy and no worktree.

bats_require_minimum_version 1.5.0
load helper

RO=block:01a1ef15-4833-735e-9530-226d79648a16

# The caller is the orchestrator of alpha. The board has the projects alpha (repo REPO,
# with no push policy) and beta (repo OTHER), and board resources with MCP servers and
# rules.
setup() {
  rex_setup
  export OBSIDIAN_VAULT_PATH="$BATS_TEST_TMPDIR/vault"
  V="$OBSIDIAN_VAULT_PATH"
  mkdir -p "$V/Boards" "$V/Projects" "$V/Tasks"
  REPO="$BATS_TEST_TMPDIR/repo"
  OTHER="$BATS_TEST_TMPDIR/other"
  git init -q "$REPO"
  git init -q "$OTHER"
  printf -- '---\nrepo: %s\n---\n' "$REPO" >"$V/Projects/alpha.md"
  printf -- '---\nrepo: %s\n---\n' "$OTHER" >"$V/Projects/beta.md"
  printf -- '## 📥 Backlog\n\n- [ ] 🟢 **[alpha] Fix login**\n\t[[Projects/alpha]]\n- [ ] 🟢 **[beta] Other**\n\t[[Projects/beta]]\n' \
    >"$V/Boards/alpha.md"
  export BOARD_RESOURCES_HOME="$BATS_TEST_TMPDIR/board-resources"
  mkdir -p "$BOARD_RESOURCES_HOME/alpha"
  printf '{"mcpServers":{"forgejo":{"command":"forgejo-mcp"},"cloudflare-api":{"command":"cf"}}}\n' \
    >"$BOARD_RESOURCES_HOME/alpha/mcp.json"
  printf '{"permissions":{"allow":["Bash(board-ro *)","mcp__cloudflare-api"],"deny":["Bash(pass show *)"]}}\n' \
    >"$BOARD_RESOURCES_HOME/alpha/settings.json"
  printf 'Triage the login cards.\n' >"$BATS_TEST_TMPDIR/p.md"
  rex_orchestrator "$RO" alpha
}

start_read() { run --separate-stderr bash "$SKILL_DIR/dispatch.sh" start read "${1:-$REPO}" "Fix login" "$BATS_TEST_TMPDIR/p.md"; }

# wn_args [N]: the arguments of the Nth rex window new call, in RUN_ARGS.
wn_args() { mapfile -d '' RUN_ARGS <"$FAKE_DIR/rex/rex-window-new-${1:-1}.args"; }

# has_rule LIST RULE: exit 0 when permissions.LIST of the settings has RULE.
has_rule() { jq -e --arg r "$2" ".permissions.$1 | index(\$r)" <<<"$SETTINGS" >/dev/null || { echo "$1: $2"; return 1; }; }

# lacks_rule LIST RULE: exit 0 when permissions.LIST of the settings has no RULE. A bats
# test does not fail on a "! cmd" before its last line: use these helpers.
lacks_rule() { if jq -e --arg r "$2" ".permissions.$1 | index(\$r)" <<<"$SETTINGS" >/dev/null; then echo "has $1: $2"; return 1; fi; }

# lacks_arg VALUE: exit 0 when RUN_ARGS has no VALUE.
lacks_arg() { if has_arg "$1"; then echo "has arg: $1"; return 1; fi; }

# no_hooks: exit 0 when the settings have no hooks.
no_hooks() { [ "$(jq -c '.hooks' <<<"$SETTINGS")" = null ]; }

@test "start read runs a worker in the repo with no push policy and no worktree" {
  start_read
  [ "$status" -eq 0 ]
  addr=$(sed -n 1p <<<"$output")
  report=$(sed -n 2p <<<"$output")
  [[ "$addr" == block:* ]]
  [[ "$report" == "$XDG_STATE_HOME/board-orchestrator-hc/fix-login-"*.md ]]
  wn_args
  [ "$(arg_after --cwd)" = "$REPO" ]
  [ "$(arg_after -n)" = fix-login ]
  session=$(arg_after --session-id)
  [ "$(cat "$XDG_STATE_HOME/board-orchestrator-hc/workers")" = \
    "$(printf '%s\tread\talpha\t%s\t%s\t%s\tfix-login' "$addr" "$report" "$session" "$REPO")" ]
  [ ! -e "$HOME/.workspace/.worktrees" ]
  [ -z "$(git -C "$REPO" worktree list | sed 1d)" ]
}

@test "the read worker settings deny pushes, forge writes and edits, and allow reads" {
  start_read
  report=$(sed -n 2p <<<"$output")
  wn_args
  SETTINGS=$(worker_settings)
  for rule in 'Bash(git push*)' 'Bash(gh pr comment*)' 'Bash(gh pr merge*)' 'Bash(git commit*)' \
    'Bash(git -C * commit*)' mcp__forgejo__create_issue_comment 'Bash(pass show *)' \
    "Edit(/$REPO/**)" "Edit(/$OTHER/**)" "Edit(/$V/**)"; do
    has_rule deny "$rule"
  done
  for rule in 'Bash(gh pr view*)' 'Bash(gh pr diff*)' 'Bash(gh pr checks*)' 'Bash(gh repo view*)' \
    "Bash($HOME/.claude/skills/board-orchestrator/gh-get.sh *)" 'Bash(~/.claude/skills/board-orchestrator/gh-get.sh *)' \
    'Bash(git log*)' 'Bash(git -C * log*)' \
    "Read(/$V/**)" "Read(/$OTHER/**)"; do
    has_rule allow "$rule"
  done
  has_rule deny 'Bash(gh api*)'
  no_hooks
  lacks_arg --permission-mode
  lacks_arg --setting-sources
  has_arg "Edit(/$report)"
  [ "$(jq -c '.mcpServers | keys' "$(arg_after --mcp-config)")" = '["forgejo"]' ]
}

@test "start read in a repo with an allow push policy still denies a push" {
  repo_with_push_policy "$REPO"
  start_read
  [ "$status" -eq 0 ]
  wn_args
  SETTINGS=$(worker_settings)
  has_rule deny 'Bash(git push*)'
  has_rule deny 'Bash(git -C * push*)'
}

@test "start read in the vault denies edits of the vault once" {
  start_read "$V"
  [ "$status" -eq 0 ]
  wn_args
  [ "$(arg_after --cwd)" = "$V" ]
  SETTINGS=$(worker_settings)
  [ "$(jq --arg r "Edit(/$V/**)" '[.permissions.deny[] | select(. == $r)] | length' <<<"$SETTINGS")" -eq 1 ]
  has_rule deny "Edit(/$REPO/**)"
}

@test "the read prompt has the report rules and no push policy or worktree" {
  start_read
  report=$(sed -n 2p <<<"$output")
  wn_args
  prompt=${RUN_ARGS[-1]}
  [[ "$prompt" == "Triage the login cards."* ]]
  [[ "$prompt" == *"write your report to $report"* ]]
  [[ "$prompt" == *"RESULT: DONE"* ]]
  [[ "$prompt" == *"close fix-login"* ]]
  [[ "$prompt" == *"Some rules are in $HOME/.claude/skills/board-orchestrator/worker-rules.md."*"Relayed close, when the user tells you to close another worker"* ]]
  [[ "$prompt" != *"Stacked PR,"* ]]
  has_arg "Bash(bash ~/.claude/skills/board-orchestrator/dispatch.sh left)"
  has_arg "Read(/$HOME/.claude/skills/ok/SKILL.md)"
  has_arg "Read(/$HOME/.claude/skills/board-orchestrator/worker-rules.md)"
  [[ "$prompt" == *"You read only"* ]]
  [[ "$prompt" == *"A risk choice is the choice of the user"* ]]
  [[ "$prompt" == *"Mark a guess as a guess"* ]]
  [[ "$prompt" == *"$OTHER"* ]]
  [[ "$prompt" != *"push policy of your card repo"* ]]
  [[ "$prompt" != *"Your git worktree"* ]]
  [[ "$prompt" != *"rex-job"* ]]
  [[ "$prompt" != *"notebook"* ]]
}

@test "left of a read worker checks only the report" {
  start_read
  addr=$(sed -n 1p <<<"$output")
  report=$(sed -n 2p <<<"$output")
  run --separate-stderr bash "$SKILL_DIR/dispatch.sh" left "$addr"
  [ "$status" -eq 3 ]
  [ "$output" = "report: none" ]
  printf 'RESULT: DONE\n' >"$report"
  run --separate-stderr bash "$SKILL_DIR/dispatch.sh" left "$addr"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "start with an unknown mode gives the usage with read" {
  run --separate-stderr bash "$SKILL_DIR/dispatch.sh" start write "$REPO" "Fix login" "$BATS_TEST_TMPDIR/p.md"
  [ "$status" -eq 2 ]
  [[ "$stderr" == *"task|auto|read"* ]]
}

@test "a vault path that does not exist gives no rule for the whole host" {
  export OBSIDIAN_VAULT_PATH="$BATS_TEST_TMPDIR/no-vault"
  start_read
  [ "$status" -eq 0 ]
  wn_args
  SETTINGS=$(worker_settings)
  lacks_rule allow 'Read(//**)'
  lacks_rule deny 'Edit(//**)'
  has_rule deny "Edit(/$REPO/**)"
}

@test "the read prompt starts no other claude terminal and does not promise a refusal" {
  start_read
  wn_args
  prompt=${RUN_ARGS[-1]}
  [[ "$prompt" == *"You can start subagents"* ]]
  [[ "$prompt" != *"other claude terminals"* ]]
  [[ "$prompt" == *"Claude refuses or asks for these calls"* ]]
}

@test "the read prompt gives gh-get.sh for a GitHub API read" {
  start_read
  wn_args
  [[ "${RUN_ARGS[-1]}" == *"$HOME/.claude/skills/board-orchestrator/gh-get.sh PATH"* ]]
}

@test "the read worker settings deny the git calls that write a file or run a command" {
  start_read
  wn_args
  SETTINGS=$(worker_settings)
  for rule in 'Bash(git -c *)' 'Bash(git -C * -c *)' 'Bash(git *--output*)' 'Bash(git *--upload-pack*)' \
    'Bash(git *--open-files-in-pager*)' 'Bash(git grep*-O*)' 'Bash(git add *)' 'Bash(git -C * apply *)' \
    'Bash(git cherry-pick *)' 'Bash(git -C * config *)' 'Bash(git worktree add*)' 'Bash(git -C * remote *)'; do
    has_rule deny "$rule"
  done
}

@test "a read worker in a board folder gets no notebook, no board allow rule but board-ro and no login hook" {
  printf '%s\n' "$BATS_TEST_TMPDIR" >"$BOARD_RESOURCES_HOME/alpha/roots"
  printf '%s\n' "$BATS_TEST_TMPDIR/notebooks" >"$BOARD_RESOURCES_HOME/alpha/notebooks"
  # REPO is in the folder of the board alpha: a task worker would get its notebooks.
  [ "$(bash -c 'source "$1/../../../board-resources/lib.sh" && board_of "$2" && board_notebooks alpha' _ "$SKILL_DIR" "$REPO")" = \
    "$(printf 'alpha\n%s' "$BATS_TEST_TMPDIR/notebooks")" ]
  start_read
  [ "$status" -eq 0 ]
  wn_args
  [[ "${RUN_ARGS[-1]}" != *"notebook"* ]]
  SETTINGS=$(worker_settings)
  lacks_rule allow mcp__cloudflare-api
  no_hooks
}

@test "a read worker of a board with no settings.read.json gets the board-ro rule of settings.json only" {
  start_read
  [ "$status" -eq 0 ]
  report=$(sed -n 2p <<<"$output")
  wn_args
  SETTINGS=$(worker_settings)
  has_rule allow 'Bash(board-ro *)'
  lacks_rule allow mcp__cloudflare-api
  lacks_rule deny 'Bash(board-ro*)'
  has_rule deny 'Bash(board-ro notebook*)'
  jq -e '.env.BOARD_RESOURCES_BOARD == "alpha"' <<<"$SETTINGS"
  [ "$(jq -c '.mcpServers | keys' "${report%.md}-mcp.json")" = '["forgejo"]' ]
}

@test "a read worker of a board whose settings.json has no board-ro rule gets no board-ro" {
  printf '{"permissions":{"allow":["mcp__cloudflare-api","Bash(board-row *)"]}}\n' \
    >"$BOARD_RESOURCES_HOME/alpha/settings.json"
  start_read
  [ "$status" -eq 0 ]
  wn_args
  SETTINGS=$(worker_settings)
  has_rule deny 'Bash(board-ro*)'
  lacks_rule allow 'Bash(board-row *)'
}

@test "a read worker gets a board-ro:* rule of settings.json" {
  printf '{"permissions":{"allow":["Bash(board-ro:*)","Bash(board-row *)"]}}\n' \
    >"$BOARD_RESOURCES_HOME/alpha/settings.json"
  start_read
  [ "$status" -eq 0 ]
  wn_args
  SETTINGS=$(worker_settings)
  has_rule allow 'Bash(board-ro:*)'
  lacks_rule allow 'Bash(board-row *)'
  lacks_rule deny 'Bash(board-ro*)'
}

@test "a read worker gets the read rules of settings.read.json, their MCP servers and its board for board-ro" {
  printf '{"permissions":{"allow":["Bash(board-ro *)","mcp__cloudflare-api__search","Edit(/x/**)"]}}\n' \
    >"$BOARD_RESOURCES_HOME/alpha/settings.read.json"
  start_read
  [ "$status" -eq 0 ]
  report=$(sed -n 2p <<<"$output")
  wn_args
  SETTINGS=$(worker_settings)
  has_rule allow 'Bash(board-ro *)'
  has_rule allow mcp__cloudflare-api__search
  lacks_rule allow 'Edit(/x/**)'
  has_rule deny 'Bash(board-ro notebook*)'
  lacks_rule deny 'Bash(board-ro*)'
  jq -e '.env.BOARD_RESOURCES_BOARD == "alpha"' <<<"$SETTINGS"
  [ "$(jq -c '.mcpServers | keys' "${report%.md}-mcp.json")" = '["cloudflare-api","forgejo"]' ]
}

@test "a read worker in a sub-folder of a repo can edit no part of that repo" {
  mkdir -p "$REPO/sub"
  start_read "$REPO/sub"
  [ "$status" -eq 0 ]
  wn_args
  SETTINGS=$(worker_settings)
  has_rule deny "Edit(/$REPO/sub/**)"
  has_rule deny "Edit(/$REPO/**)"
  has_rule allow "Read(/$REPO/**)"
}

@test "two read workers whose titles start the same get their own slug in the cards file" {
  run --separate-stderr bash "$SKILL_DIR/dispatch.sh" start read "$REPO" "Answer: what is the state of the login page" "$BATS_TEST_TMPDIR/p.md"
  [ "$status" -eq 0 ]
  run --separate-stderr bash "$SKILL_DIR/dispatch.sh" start read "$REPO" "Answer: what is the state of the login form" "$BATS_TEST_TMPDIR/p.md"
  [ "$status" -eq 0 ]
  [ "$(cut -f2 "$XDG_STATE_HOME/board-orchestrator-hc/cards")" = "answer-what-is-the-state-of-the-login-page
answer-what-is-the-state-of-the-login-form" ]
  [ "$(cut -f1 "$XDG_STATE_HOME/board-orchestrator-hc/cards" | sort -u | wc -l)" -eq 2 ]
}

@test "a read worker of a board with no settings.read.json and no board-ro rule gets a warning and a prompt line" {
  local line='board-ro is off for this board: do not run it. Write the live data that you could not read in the report.'
  printf '{"permissions":{"allow":["mcp__cloudflare-api"]}}\n' >"$BOARD_RESOURCES_HOME/alpha/settings.json"
  start_read
  [ "$status" -eq 0 ]
  [[ "$stderr" == *'dispatch: the board alpha has no settings.read.json and no board-ro rule in settings.json: the read worker gets no board-ro.'* ]]
  wn_args
  [[ "${RUN_ARGS[-1]}" == *"$line"* ]]
  printf '{"permissions":{"allow":["Bash(board-ro *)"]}}\n' >"$BOARD_RESOURCES_HOME/alpha/settings.json"
  start_read
  [ "$status" -eq 0 ]
  [[ "$stderr" != *'settings.read.json'* ]]
  wn_args 2
  [[ "${RUN_ARGS[-1]}" != *"board-ro is off"* ]]
  printf '{"permissions":{"allow":["Bash(board-ro *)"]}}\n' >"$BOARD_RESOURCES_HOME/alpha/settings.read.json"
  start_read
  [ "$status" -eq 0 ]
  [[ "$stderr" != *'settings.read.json'* ]]
  wn_args 3
  [[ "${RUN_ARGS[-1]}" != *"board-ro is off"* ]]
}

# bad_read_line TEXT: a read worker of a board whose settings.read.json holds TEXT gets a
# warning and the board-ro is off line, also when settings.json has a board-ro rule.
bad_read_line() {
  printf '%s\n' "$1" >"$BOARD_RESOURCES_HOME/alpha/settings.read.json"
  start_read
  [ "$status" -eq 0 ]
  [[ "$stderr" == *'settings.read.json is not a valid settings file: the worker gets no board-ro.'* ]]
  wn_args
  [[ "${RUN_ARGS[-1]}" == *'board-ro is off for this board: do not run it.'* ]]
}

@test "a read worker of a board with an empty settings.read.json gets the board-ro is off line" {
  bad_read_line ''
}

@test "a read worker of a board whose settings.read.json is not valid JSON gets the board-ro is off line" {
  bad_read_line '{bad'
}

@test "a read worker of a board whose settings.read.json has two values gets the board-ro is off line" {
  bad_read_line '{} {}'
}

@test "a read worker of a board whose settings.read.json has an allow string gets the board-ro is off line" {
  bad_read_line '{"permissions":{"allow":"Bash(board-ro *)"}}'
}

@test "a read worker of a board whose settings.read.json is not an object gets the board-ro is off line" {
  bad_read_line '[]'
}
