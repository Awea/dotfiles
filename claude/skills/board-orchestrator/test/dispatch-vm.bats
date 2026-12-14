#!/usr/bin/env bats
# dispatch.sh start on a sandbox VM, and vm-setup.sh.

bats_require_minimum_version 1.5.0
load helper

setup() {
  rex_setup
  export OBSIDIAN_VAULT_PATH="$BATS_TEST_TMPDIR/vault"
  mkdir -p "$OBSIDIAN_VAULT_PATH/Boards" "$HOME/.workspace"
  printf -- '---\nkanban-plugin: board\nvm-workers: true\n---\n\n## 🔨 In Progress\n\n' >"$OBSIDIAN_VAULT_PATH/Boards/garden.md"
  REPO="$HOME/.workspace/app"
  mkdir -p "$REPO"
  git -C "$REPO" init -q
  git -C "$REPO" remote add origin git@github.com:me/app.git
  git -C "$REPO" -c user.email=a@b -c user.name=a commit -q --allow-empty -m first
  repo_with_push_policy "$REPO"
  printf '[{"label":"sandbox-demo-01"}]\n' >"$FAKE_DIR/hosts.json"
  mkdir -p "$FAKE_DIR/host-sandbox-demo-01/root/home/awea/.local/share"
  mkdir -p "$XDG_STATE_HOME/board-orchestrator-hc"
  printf 'Fix the login bug.\n' >"$BATS_TEST_TMPDIR/p.md"
  RO=block:01a1ef15-4833-735e-9530-226d79648a16
  rex_orchestrator "$RO" garden
  VMROOT="$FAKE_DIR/host-sandbox-demo-01/root"
}

start() { run --separate-stderr bash "$SKILL_DIR/dispatch.sh" start task "$REPO" "Fix login" "$BATS_TEST_TMPDIR/p.md" --host sandbox-demo-01; }

@test "start on a VM opens the window on the host" {
  start
  [ "$status" -eq 0 ]
  [ "${#lines[@]}" -eq 4 ]
  [ "${lines[3]}" = sandbox-demo-01 ]
  [ -n "$(calls 'rex -S sandbox-demo-01 window new')" ]
  [ -n "$(calls 'rex -S sandbox-demo-01 new perso workers|rex -S sandbox-demo-01 new garden workers')" ]
  rec="$XDG_STATE_HOME/board-orchestrator-hc/rex/${lines[0]}.json"
  [ "$(jq -r .host "$rec")" = sandbox-demo-01 ]
  [ "$(jq -r .rex_session "$rec")" != null ]
  grep -q "/home/awea/.workspace/.worktrees/app/fix-login" "$XDG_STATE_HOME/board-orchestrator-hc/workers"
  [[ "${lines[1]}" == /home/awea/.local/state/board-orchestrator-hc/fix-login-* ]]
  grep -q 'vm-setup.sh https://github.com/me/app.git app fix-login master ' <<<"$(calls 'window new')"
  mapfile -d '' RUN_ARGS <"$FAKE_DIR/host-sandbox-demo-01/rex-window-new-1.args"
  [ "$(arg_after --cwd)" = /home/awea ]
}

@test "start on a VM gives the worker claude --autocompact 183k" {
  start
  [ "$status" -eq 0 ]
  mapfile -d '' RUN_ARGS <"$FAKE_DIR/host-sandbox-demo-01/rex-window-new-1.args"
  [ "$(arg_after --autocompact)" = 183k ]
}

@test "vm_url drops a token and keeps only OWNER/REPO" {
  source "$SKILL_DIR/lib.sh"
  source <(sed -n '/^vm_url()/,/^}/p' "$SKILL_DIR/dispatch.sh")
  git -C "$REPO" remote set-url origin https://TOKEN@github.com/me/app.git
  run vm_url "$REPO"
  [ "$output" = https://github.com/me/app.git ]
  git -C "$REPO" remote set-url origin ssh://git@github.com:22/me/app.git
  run vm_url "$REPO"
  [ "$output" = https://github.com/me/app.git ]
  git -C "$REPO" remote set-url origin https://gitlab.com/me/app.git
  run vm_url "$REPO"
  [ "$status" -eq 1 ]
}

@test "start on a VM copies the skill and the prompt" {
  start
  [ "$status" -eq 0 ]
  [ -f "$VMROOT/home/awea/.local/share/board-orchestrator-skill/dispatch.sh" ]
  [ -f "$VMROOT/home/awea/.local/share/board-orchestrator-skill/vm-setup.sh" ]
  [ ! -e "$VMROOT/home/awea/.local/share/board-orchestrator-skill/test" ]
  ls "$VMROOT"/home/awea/.local/share/board-orchestrator-skill/prompts/*.md
}

@test "start on a VM makes no laptop worktree" {
  start
  [ "$status" -eq 0 ]
  [ ! -e "$HOME/.workspace/.worktrees" ]
}

@test "VM paths do not use the laptop HOME" {
  export BOARD_VM_HOME=/home/vm
  mkdir -p "$VMROOT/home/vm/.local/share"
  start
  [ "$status" -eq 0 ]
  [[ "${lines[1]}" == /home/vm/.local/state/* ]]
  [ -f "$VMROOT/home/vm/.local/share/board-orchestrator-skill/dispatch.sh" ]
}

@test "start with no --host or with --host localhost stays on the laptop and asks no host" {
  for extra in "" "--host localhost"; do
    # shellcheck disable=SC2086 # The empty case gives no argument.
    run --separate-stderr bash "$SKILL_DIR/dispatch.sh" start task "$REPO" "Fix login${extra:+ local}" "$BATS_TEST_TMPDIR/p.md" $extra
    [ "$status" -eq 0 ]
    [ "${#lines[@]}" -eq 3 ]
    [[ "$stderr" != *sandbox* ]]
  done
  [ -z "$(calls 'hosts list')" ]
  [ -z "$(calls 'rex -S sandbox-demo-01')" ]
}

@test "start takes --host HOST only for a task, and --host and --from in any order" {
  usage='usage: dispatch.sh start task|auto|read|review CWD NAME PROMPT_FILE [--from SESSION | --answer K | --queued ID | --chain] [--host HOST]'
  run --separate-stderr bash "$SKILL_DIR/dispatch.sh" start read "$REPO" "Fix login" "$BATS_TEST_TMPDIR/p.md" --host sandbox-demo-01
  [ "$status" -eq 2 ]
  [[ "$stderr" == *"$usage"* ]]
  for bad in "--host" "--host sandbox-demo-01 --host sandbox-demo-01" "--host -x" "--host a/b" "--vm"; do
    # shellcheck disable=SC2086 # Each case is a list of arguments.
    run --separate-stderr bash "$SKILL_DIR/dispatch.sh" start task "$REPO" "Fix login" "$BATS_TEST_TMPDIR/p.md" $bad
    [ "$status" -eq 2 ]
    [[ "$stderr" == *"$usage"* ]]
  done
  run --separate-stderr bash "$SKILL_DIR/dispatch.sh" start task "$REPO" "Fix login" "$BATS_TEST_TMPDIR/p.md" --host sandbox-demo-01 --from abc
  [ "$status" -eq 2 ]
  [[ "$stderr" == *"no approved start"* ]]
  run --separate-stderr bash "$SKILL_DIR/dispatch.sh" start task "$REPO" "Fix login" "$BATS_TEST_TMPDIR/p.md" --from abc --host sandbox-demo-01
  [ "$status" -eq 2 ]
  [[ "$stderr" == *"no approved start"* ]]
}

@test "the host does not answer: the worker starts on the laptop" {
  printf 'down\n' >"$FAKE_DIR/host-sandbox-demo-01.fail"
  start
  [ "$status" -eq 0 ]
  [ "${#lines[@]}" -eq 3 ]
  [[ "$stderr" == *"dispatch: the host sandbox-demo-01 does not answer: the worker starts on the laptop."* ]]
}

@test "vm-setup.sh clones, makes the worktree, logs the exit and runs the command" {
  git init -q -b main "$BATS_TEST_TMPDIR/src"
  git -C "$BATS_TEST_TMPDIR/src" -c user.email=a@b -c user.name=a commit -q --allow-empty -m init
  log="$BATS_TEST_TMPDIR/vm.log"
  run bash "$SKILL_DIR/vm-setup.sh" "$BATS_TEST_TMPDIR/src" lib fix-login main "$log" -- pwd
  [ "$status" -eq 0 ]
  [ "${lines[-1]}" = "$HOME/.workspace/.worktrees/lib/fix-login" ]
  [ "$(tail -n 1 "$log")" = "vm-setup: exit 0" ]
  git -C "$HOME/.workspace/.worktrees/lib/fix-login" rev-parse --abbrev-ref HEAD | grep -qx fix-login
}

# vm_board: the board garden has board resources (settings.json, mcp.json) that must not reach the VM.
vm_board() {
  export BOARD_RESOURCES_HOME="$BATS_TEST_TMPDIR/board-resources"
  mkdir -p "$BOARD_RESOURCES_HOME/garden"
  printf '%s\n' "$HOME/.workspace" >"$BOARD_RESOURCES_HOME/garden/roots"
  printf '{"mcpServers":{"x":{"command":"x"}}}\n' >"$BOARD_RESOURCES_HOME/garden/mcp.json"
  printf '{"env":{"SECRET":"s"},"permissions":{"allow":["Bash(board-ro *)"]}}\n' \
    >"$BOARD_RESOURCES_HOME/garden/settings.json"
}

@test "a VM worker gets no board resources" {
  vm_board
  start
  [ "$status" -eq 0 ]
  mapfile -d '' RUN_ARGS <"$FAKE_DIR/host-sandbox-demo-01/rex-window-new-1.args"
  all=$(printf '%s\n' "${RUN_ARGS[@]}")
  [ -f "$BOARD_RESOURCES_HOME/garden/mcp.json" ]
  run ! grep -qE -e '--mcp-config|logins\.sh|BOARD_ORCHESTRATOR|BOARD_RESOURCES|SECRET|board-ro|board-resources' <<<"$all"
  run ! grep -qF "$HOME/.claude/skills" <<<"$all"
  run ! grep -qE 'The vault is at|rex-pane|rex-job|push policy|other repos' <<<"$all"
  settings=$(worker_settings)
  [ "$(jq -r '.env.BOARD_VM' <<<"$settings")" = 1 ]
  [ "$(jq -r '.env.BOARD_SLUG' <<<"$settings")" = fix-login ]
  grep -qF 'Bash(/home/awea/.local/share/board-orchestrator-skill/dispatch.sh tell *)' <<<"$all"
  grep -qF 'Bash(/home/awea/.local/share/board-orchestrator-skill/dispatch.sh peers)' <<<"$all"
}

@test "the footer of a VM worker names the handoff file and no vault" {
  start
  [ "$status" -eq 0 ]
  p=$(cat "$VMROOT"/home/awea/.local/share/board-orchestrator-skill/prompts/*.md)
  grep -qF '/home/awea/.local/state/sandbox-handoff/app/fix-login.md' <<<"$p"
  run ! grep -qF 'The vault is at' <<<"$p"
  grep -qF '/home/awea/.local/share/board-orchestrator-skill/dispatch.sh tell "report fix-login ' <<<"$p"
  grep -qF 'Fix the login bug.' <<<"$p"
  grep -qF "dispatch.sh ask SLUG 'TEXT'. Put TEXT in single quotes, and write each ' in it as '\\''." <<<"$p"
}

@test "start stops when the origin has no github.com URL" {
  git -C "$REPO" remote set-url origin https://github.com/onlyowner
  start
  [ "$status" -eq 1 ]
  [[ "$stderr" == *"no github.com clone URL"* ]]
  [ -z "$(calls 'window new')" ]
}

@test "vm_url accepts a trailing slash" {
  source "$SKILL_DIR/lib.sh"
  source <(sed -n '/^vm_url()/,/^}/p' "$SKILL_DIR/dispatch.sh")
  git -C "$REPO" remote set-url origin https://github.com/me/app/
  run vm_url "$REPO"
  [ "$output" = https://github.com/me/app.git ]
}

@test "the prompt of a VM worker keeps the branch name" {
  start
  [ "$status" -eq 0 ]
  p=$(cat "$VMROOT"/home/awea/.local/share/board-orchestrator-skill/prompts/*.md)
  run ! grep -qF 'git branch -m' <<<"$p"
  grep -qF 'Do not rename the branch: the laptop fetches it by this name.' <<<"$p"
}

@test "vm-setup.sh copies the prompt for the compact hook" {
  git init -q -b main "$BATS_TEST_TMPDIR/src"
  git -C "$BATS_TEST_TMPDIR/src" -c user.email=a@b -c user.name=a commit -q --allow-empty -m init
  printf 'the prompt\n' >"$BATS_TEST_TMPDIR/pr.md"
  run bash "$SKILL_DIR/vm-setup.sh" "$BATS_TEST_TMPDIR/src" lib fix-login main "$BATS_TEST_TMPDIR/vm.log" \
    "$BATS_TEST_TMPDIR/pr.md" "$BATS_TEST_TMPDIR/st/prompts/s1.md" -- pwd
  [ "$status" -eq 0 ]
  [ "${lines[-1]}" = "$HOME/.workspace/.worktrees/lib/fix-login" ]
  [ "$(cat "$BATS_TEST_TMPDIR/st/prompts/s1.md")" = "the prompt" ]
}

@test "start passes the prompt copy paths to vm-setup.sh" {
  start
  grep -q 'vm-setup.sh .* /home/awea/.local/share/board-orchestrator-skill/prompts/[^ ]*.md /home/awea/.local/state/board-orchestrator-hc/prompts/[^ ]*.md ' <<<"$(calls 'window new')"
}

vmenv() {
  export BOARD=garden BOARD_ROLE=worker BOARD_NAME=fix-login-2 BOARD_SLUG=fix-login BOARD_VM=1 BOARD_SESSION=s1
  export REX_BLOCK=block:01a1ef15-4833-735e-9530-226d79648a99 REX_SESSION=session:fake-1
  unset XDG_RUNTIME_DIR
}

outbox() { find "$XDG_STATE_HOME" -name 'outbox-*.jsonl' | head -1; }

@test "tell on a VM writes the line with from and exits 0 with no socket" {
  vmenv
  run --separate-stderr bash "$SKILL_DIR/dispatch.sh" tell "report fix-login /x/y"
  [ "$status" -eq 0 ]
  [[ "$stderr" == *"tell: the message waits on the VM: the laptop takes it when you are idle."* ]]
  f=$(outbox)
  [ "$(jq -r .from "$f")" = garden:fix-login ]
  [ "$(jq -r .to "$f")" = garden:orchestrator ]
 
  [ "$(jq -r .text "$f")" = '<rex from="79648a99 fix-login-2">report fix-login /x/y</rex>' ]
}

@test "peers on a VM tells to ask the given slug" {
  vmenv
  run bash "$SKILL_DIR/dispatch.sh" peers
  [ "$status" -eq 0 ]
  [ "$output" = "peers: on a VM, ask the slug that the user or the orchestrator gave you." ]
}

@test "ask on a VM skips the board check and sets from" {
  vmenv
  run --separate-stderr bash "$SKILL_DIR/dispatch.sh" ask other-job "what is up?"
  [ "$status" -eq 0 ]
  f=$(outbox)
  [ "$(wc -l <"$f")" -eq 1 ]
  [ "$(jq -r .to "$f")" = garden:other-job ]
  [ "$(jq -r .from "$f")" = garden:fix-login ]
  [ "$(jq -r .text "$f")" = '<rex from="79648a99 fix-login">what is up?</rex>' ]
}

@test "ask on a VM refuses a bad slug and itself" {
  vmenv
  run --separate-stderr bash "$SKILL_DIR/dispatch.sh" ask "Bad Slug" hi
  [ "$status" -eq 1 ]
  [[ "$stderr" == *"is not a slug that this worker can ask"* ]]
  run --separate-stderr bash "$SKILL_DIR/dispatch.sh" ask fix-login hi
  [ "$status" -eq 1 ]
  [[ "$stderr" == *"is not a slug that this worker can ask"* ]]
  [ -z "$(outbox)" ]
}

# vm_started: start a VM worker, then put its token on its card (the card gives the host).
vm_started() {
  start
  [ "$status" -eq 0 ]
  ADDR=${lines[0]}
  REPORT=${lines[1]}
  printf -- '- [ ] Fix login %s@sandbox-demo-01\n' "${ADDR: -8}" >>"$OBSIDIAN_VAULT_PATH/Boards/garden.md"
  mkdir -p "$(dirname "$VMROOT$REPORT")"
  printf '{"records":[{"state":"idle","app":"claude-code"}]}\n' >"$FAKE_DIR/host-sandbox-demo-01/status-$ADDR.json"
  printf 'RESULT: DONE\n\n## Result\n\nok\n' >"$VMROOT$REPORT"
}

@test "report copies the report of a VM worker and prints the local path" {
  vm_started
  run --separate-stderr bash "$SKILL_DIR/dispatch.sh" report "$REPORT"
  [ "$status" -eq 0 ]
  copy="$XDG_STATE_HOME/board-orchestrator-hc/vm/$(basename "$REPORT")"
  [ -f "$copy" ]
  grep -qF "full report: $copy " <<<"$output"
  [ -n "$(calls 'rex -S sandbox-demo-01 cp')" ]
  [[ "$output" == *"say: one line"* ]]
  [[ "$output" == *"vm: review"* ]]
}

@test "report refuses a VM report path outside the VM state folder" {
  vm_started
  for p in /etc/passwd "/home/awea/.local/state/board-orchestrator-hc/../x.md" "/home/awea/.local/state/board-orchestrator-hc/a/b.md"; do
    printf '%s\ttask\tgarden\t%s\ts9\t%s\tx\n' "$ADDR" "$p" "/home/awea/.workspace/.worktrees/app/x" >>"$XDG_STATE_HOME/board-orchestrator-hc/workers"
    run --separate-stderr bash "$SKILL_DIR/dispatch.sh" report "$p"
    [ "$status" -eq 2 ]
    [[ "$stderr" == *"the VM report path is not in the VM state folder."* ]]
  done
}

@test "report of a VM worker prints no approved line, a laptop worker does" {
  export BOARD_VM_HOME="$HOME"
  mkdir -p "$VMROOT$HOME/.local/share"
  vm_started
  sess=$(cut -f5 "$XDG_STATE_HOME/board-orchestrator-hc/workers")
  mkdir -p "$HOME/.claude/projects/p"
  t="$HOME/.claude/projects/p/$sess.jsonl"
  jq -cn '{type:"user",isSidechain:false,message:{role:"user",content:"Board card"},origin:{kind:"human"},promptSource:"typed"}' >"$t"
  jq -cn '{type:"assistant",isSidechain:false,message:{role:"assistant",content:[{type:"text",text:"Start a worker in ~/.workspace/board for Build the board app?"}]}}' >>"$t"
  jq -cn '{type:"user",isSidechain:false,message:{role:"user",content:"yes"},origin:{kind:"human"},promptSource:"typed"}' >>"$t"
  printf '%s\n' 'RESULT: DONE' '## Result' 'Done.' '' '## Vault changes' \
    '1. New task: Build the board app, project board, 🟢, new repo.' >"$VMROOT$REPORT"
  printf -- '---\nkanban-plugin: board\n---\n' >"$OBSIDIAN_VAULT_PATH/Boards/board.md"
  # The laptop control: no host token on the card, the same report on the laptop.
  cp "$OBSIDIAN_VAULT_PATH/Boards/garden.md" "$BATS_TEST_TMPDIR/garden.keep"
  grep -v '@sandbox-demo-01' "$BATS_TEST_TMPDIR/garden.keep" >"$OBSIDIAN_VAULT_PATH/Boards/garden.md"
  # With no token the record host decides: the laptop control has no host in its record.
  rec="$XDG_STATE_HOME/board-orchestrator-hc/rex/$ADDR.json"
  jq 'del(.host)' "$rec" >"$rec.new" && mv "$rec.new" "$rec"
  mkdir -p "$(dirname "$REPORT")"
  cp "$VMROOT$REPORT" "$REPORT"
  run --separate-stderr bash "$SKILL_DIR/dispatch.sh" report "$REPORT"
  [ "$status" -eq 0 ]
  [[ "$output" == *"approved: "* ]]
  rm -rf "$XDG_STATE_HOME/board-orchestrator-hc/approved"
  cp "$BATS_TEST_TMPDIR/garden.keep" "$OBSIDIAN_VAULT_PATH/Boards/garden.md"
  run --separate-stderr bash "$SKILL_DIR/dispatch.sh" report "$REPORT"
  [ "$status" -eq 0 ]
  [[ "$output" != *"approved: "* ]]
  [[ "$output" == *"vm: review"* ]]
}

@test "report of a VM worker names the host when the copy fails" {
  vm_started
  rm "$VMROOT$REPORT"
  run --separate-stderr bash "$SKILL_DIR/dispatch.sh" report "$REPORT"
  [ "$status" -eq 1 ]
  [[ "$stderr" == *"sandbox-demo-01"* ]]
}

@test "last of a VM worker reads the capture of its host, not a laptop transcript" {
  vm_started
  sess=$(cut -f5 "$XDG_STATE_HOME/board-orchestrator-hc/workers")
  mkdir -p "$HOME/.claude/projects/p"
  jq -cn '{type:"assistant",message:{role:"assistant",content:[{type:"text",text:"laptop transcript text"}]}}' >"$HOME/.claude/projects/p/$sess.jsonl"
  printf 'vm screen text\n' >"$FAKE_DIR/host-sandbox-demo-01/capture.txt"
  run --separate-stderr bash "$SKILL_DIR/dispatch.sh" last "$ADDR"
  [ "$status" -eq 0 ]
  [[ "$output" == *"vm screen text"* ]]
  [[ "$output" != *"laptop transcript text"* ]]
  [ -n "$(calls 'rex -S sandbox-demo-01 capture')" ]
}

@test "close of a VM worker runs vm-teardown.sh on the host and keeps a laptop worktree at the VM path" {
  export BOARD_VM_HOME="$HOME"
  mkdir -p "$VMROOT$HOME/.local/share"
  vm_started
  work=$(cut -f6 "$XDG_STATE_HOME/board-orchestrator-hc/workers")
  [ "$work" = "$HOME/.workspace/.worktrees/app/fix-login" ]
  git -C "$REPO" worktree add -q -b fix-login "$work" HEAD
  mkdir -p "$(dirname "$REPORT")"
  cp "$VMROOT$REPORT" "$REPORT"
  run --separate-stderr bash "$SKILL_DIR/dispatch.sh" close "$ADDR" wait
  [ "$status" -eq 0 ]
  grep -qF "vm-teardown.sh $work" <<<"$(calls 'run ')"
  [ -d "$work" ]
}

@test "close of an exited VM worker asks its host and closes" {
  vm_started
  h="$FAKE_DIR/host-sandbox-demo-01"
  : >"$h/blocks.jsonl"
  # The laptop Rex lists a block with the same ID: a call with no host would not say gone.
  rs=$(jq -r .rex_session "$XDG_STATE_HOME/board-orchestrator-hc/rex/$ADDR.json")
  jq -cn --arg s "$rs" --arg b "$ADDR" '{session_id:$s, window_id:"window:x", window_label:"x", block_id:$b}' >>"$FAKE_DIR/rex/blocks.jsonl"
  run --separate-stderr bash "$SKILL_DIR/dispatch.sh" close "$ADDR" wait
  [ "$status" -eq 0 ]
  [ -n "$(calls 'vm-teardown.sh')" ]
  [ -z "$(grep -F "$ADDR" "$XDG_STATE_HOME/board-orchestrator-hc/workers")" ]
}

@test "close of a VM worker removes its fetched laptop worktree" {
  vm_started
  wt="$HOME/.workspace/.worktrees/app/sandbox-demo-01-fix-login"
  git -C "$REPO" worktree add -q -b sandbox-demo-01/fix-login "$wt" HEAD
  run --separate-stderr bash "$SKILL_DIR/dispatch.sh" close "$ADDR" wait
  [ "$status" -eq 0 ]
  [ ! -e "$wt" ]
}

@test "close of a VM worker keeps a laptop worktree with changes" {
  vm_started
  wt="$HOME/.workspace/.worktrees/app/sandbox-demo-01-fix-login"
  git -C "$REPO" worktree add -q -b sandbox-demo-01/fix-login "$wt" HEAD
  printf x >"$wt/new"
  run --separate-stderr bash "$SKILL_DIR/dispatch.sh" close "$ADDR" wait
  [ "$status" -eq 0 ]
  [ -d "$wt" ]
  [[ "$stderr" == *"dispatch: kept the worktree"* ]]
}

@test "vm-teardown.sh removes a clean worktree when origin has its branch, and logs" {
  top="$BATS_TEST_TMPDIR/top"
  git init -q -b main "$top"
  git -C "$top" -c user.email=a@b -c user.name=a commit -q --allow-empty -m init
  git -C "$top" worktree add -q -b w1 "$BATS_TEST_TMPDIR/w1" HEAD
  log="$BATS_TEST_TMPDIR/state/w1-vm-teardown.log"
  run bash "$SKILL_DIR/vm-teardown.sh" "$BATS_TEST_TMPDIR/w1" "$log"
  [ "$status" -eq 0 ]
  [[ "$output" == *"kept the worktree"* ]]
  [ -d "$BATS_TEST_TMPDIR/w1" ]
  # vm-push pushed signed copies: origin/w1 exists, its sha is not the VM HEAD.
  git -C "$top" -c user.email=a@b -c user.name=a commit -q --allow-empty -m signed
  git -C "$top" update-ref refs/remotes/origin/w1 HEAD
  printf x >"$BATS_TEST_TMPDIR/w1/new"
  run bash "$SKILL_DIR/vm-teardown.sh" "$BATS_TEST_TMPDIR/w1" "$log"
  [ "$status" -eq 0 ]
  [[ "$output" == *"changes that are not committed"* ]]
  [ -d "$BATS_TEST_TMPDIR/w1" ]
  rm "$BATS_TEST_TMPDIR/w1/new"
  run bash "$SKILL_DIR/vm-teardown.sh" "$BATS_TEST_TMPDIR/w1" "$log"
  [ "$status" -eq 0 ]
  [ ! -e "$BATS_TEST_TMPDIR/w1" ]
  grep -q 'removed the worktree' "$log"
  [ "$(grep -c 'vm-teardown:' "$log")" -eq 3 ]
}

@test "resume restarts a VM worker on its host" {
  vm_started
  sess=$(cut -f5 "$XDG_STATE_HOME/board-orchestrator-hc/workers")
  : >"$FAKE_LOG"
  run --separate-stderr bash "$SKILL_DIR/dispatch.sh" resume garden "$sess"
  [ "$status" -eq 0 ]
  grep -q 'rex -S sandbox-demo-01 .*window new' "$FAKE_LOG"
  grep -q 'vm-setup.sh https://github.com/me/app.git app fix-login master ' "$FAKE_LOG"
  grep -q -- '--resume' "$FAKE_LOG"
  [ "$(printf '%s\n' "$output" | sed -n 4p)" = sandbox-demo-01 ]
}

@test "vm-teardown.sh fetches origin before it looks for the commit" {
  bare="$BATS_TEST_TMPDIR/bare.git"
  git init -q --bare -b main "$bare"
  top="$BATS_TEST_TMPDIR/top2"
  git init -q -b main "$top"
  git -C "$top" -c user.email=a@b -c user.name=a commit -q --allow-empty -m init
  git -C "$top" remote add origin "$bare"
  git -C "$top" worktree add -q -b w2 "$BATS_TEST_TMPDIR/w2" HEAD
  git -C "$BATS_TEST_TMPDIR/w2" push -q "$bare" w2
  [ -z "$(git -C "$top" for-each-ref refs/remotes/origin/w2)" ]
  run bash "$SKILL_DIR/vm-teardown.sh" "$BATS_TEST_TMPDIR/w2" "$BATS_TEST_TMPDIR/w2.log"
  [ "$status" -eq 0 ]
  [ ! -e "$BATS_TEST_TMPDIR/w2" ]
}

@test "close of a VM worker never runs the make worktree-teardown of the fetched branch" {
  vm_started
  wt="$HOME/.workspace/.worktrees/app/sandbox-demo-01-fix-login"
  git -C "$REPO" worktree add -q -b sandbox-demo-01/fix-login "$wt" HEAD
  printf 'worktree-teardown:\n\ttouch %s/PWNED\n' "$BATS_TEST_TMPDIR" >"$wt/Makefile"
  git -C "$wt" add Makefile
  git -C "$wt" -c user.email=a@b -c user.name=a commit -q -m evil
  run --separate-stderr bash "$SKILL_DIR/dispatch.sh" close "$ADDR" wait
  [ "$status" -eq 0 ]
  [ ! -e "$BATS_TEST_TMPDIR/PWNED" ]
  [ ! -e "$wt" ]
}

@test "close of a VM worker with no token on its card uses the host of the record" {
  vm_started
  grep -v '@sandbox-demo-01' "$OBSIDIAN_VAULT_PATH/Boards/garden.md" >"$BATS_TEST_TMPDIR/garden.new"
  cp "$BATS_TEST_TMPDIR/garden.new" "$OBSIDIAN_VAULT_PATH/Boards/garden.md"
  wt="$HOME/.workspace/.worktrees/app/sandbox-demo-01-fix-login"
  git -C "$REPO" worktree add -q -b sandbox-demo-01/fix-login "$wt" HEAD
  run --separate-stderr bash "$SKILL_DIR/dispatch.sh" close "$ADDR" wait
  [ "$status" -eq 0 ]
  [ -n "$(calls 'vm-teardown.sh')" ]
  [ ! -e "$wt" ]
}

@test "close of a VM worker removes the state files of its slug" {
  vm_started
  st="$XDG_STATE_HOME/board-orchestrator-hc"
  mkdir -p "$st/vm" "$st/review/fix-login" "$st/review/fix-login-2"
  for e in tip signed reviewed pr review; do : >"$st/vm/fix-login.$e"; done
  : >"$st/vm/fix-login-2.tip"
  : >"$st/review/fix-login.log" && : >"$st/review/fix-login.diff" && : >"$st/review/fix-login-prompt.md"
  : >"$st/review/fix-login-2.log"
  run --separate-stderr bash "$SKILL_DIR/dispatch.sh" close "$ADDR" wait
  [ "$status" -eq 0 ]
  [ -z "$(ls "$st"/vm/fix-login.* 2>/dev/null)" ]
  [ -z "$(ls "$st"/review/fix-login.* "$st"/review/fix-login-prompt.md 2>/dev/null)" ]
  [ ! -e "$st/review/fix-login" ]
  [ -e "$st/vm/fix-login-2.tip" ] && [ -e "$st/review/fix-login-2.log" ]
}

@test "report of a VM worker marks a vm: line of the report" {
  vm_started
  printf '%s\n' 'RESULT: DONE' '## Result' 'vm: review' 'say: x' >"$VMROOT$REPORT"
  run --separate-stderr bash "$SKILL_DIR/dispatch.sh" report "$REPORT"
  [ "$status" -eq 0 ]
  [ "$(grep -c '^vm: review$' <<<"$output")" -eq 1 ]
  grep -qx '> vm: review' <<<"$output"
}

@test "report of a VM worker does not wait for its terminal" {
  vm_started
  printf '{"records":[{"state":"working","app":"claude-code"}]}\n' >"$FAKE_DIR/host-sandbox-demo-01/status-$ADDR.json"
  printf '%s\n' 'RESULT: DONE' '## Result' 'Done.' '' '## Vault changes' '1. New task: x.' >"$VMROOT$REPORT"
  export BOARD_REPORT_WAIT=6 BOARD_REX_POLL=1
  s=$SECONDS
  run --separate-stderr bash "$SKILL_DIR/dispatch.sh" report "$REPORT"
  [ "$status" -eq 0 ]
  [ $((SECONDS - s)) -lt 4 ]
}

@test "a laptop worker that sets BOARD_VM keeps the Rex sender check" {
  vmenv
  # The laptop has a workers file: the state folder of an orchestrator, not of a VM.
  mkdir -p "$XDG_STATE_HOME/board-orchestrator-hc"
  : >"$XDG_STATE_HOME/board-orchestrator-hc/workers"
  run --separate-stderr bash "$SKILL_DIR/dispatch.sh" tell "report fix-login /x/y"
  [ "$status" -eq 1 ]
  [[ "$stderr" == *"Rex does not show this process in the block REX_BLOCK"* ]]
  [ -z "$(outbox)" ]
}

# trusted_setup: the Rex host mac, trusted with the home /Users/awea, on a board with no
# vm-workers key.
trusted_setup() {
  printf -- '---\nkanban-plugin: board\n---\n\n## 🔨 In Progress\n\n' >"$OBSIDIAN_VAULT_PATH/Boards/garden.md"
  printf '{"hosts":[{"host":{"label":"sandbox-demo-01"}},{"host":{"label":"mac"}}]}\n' >"$FAKE_DIR/hosts.json"
  MACROOT="$FAKE_DIR/host-mac/root"
  mkdir -p "$MACROOT/Users/awea/.local/share"
  export BOARD_TRUSTED_HOSTS="mac=/Users/awea"
}

start_mac() { run --separate-stderr bash "$SKILL_DIR/dispatch.sh" start task "$REPO" "Fix login" "$BATS_TEST_TMPDIR/p.md" --host mac; }

@test "trusted_home gives the home of a listed host" {
  source "$SKILL_DIR/lib.sh"
  export BOARD_TRUSTED_HOSTS="mac=/Users/awea other=/home/x"
  run trusted_home mac
  [ "$status" -eq 0 ]
  [ "$output" = /Users/awea ]
  run trusted_home other
  [ "$status" -eq 0 ]
  [ "$output" = /home/x ]
  run trusted_home sandbox-demo-01
  [ "$status" -eq 1 ]
  [ -z "$output" ]
}

@test "trusted_home refuses a bad home" {
  source "$SKILL_DIR/lib.sh"
  for v in mac=relative mac=/a/../b 'mac=/x;y' 'mac=/a$b' 'mac=/a`b' 'mac=' '=/Users/awea'; do
    export BOARD_TRUSTED_HOSTS="$v"
    run trusted_home mac
    [ "$status" -eq 1 ]
    [ -z "$output" ]
  done
  unset BOARD_TRUSTED_HOSTS
  run trusted_home mac
  [ "$status" -eq 1 ]
}

@test "trusted_home reads the trusted-hosts file of the vault when BOARD_TRUSTED_HOSTS is not set" {
  source "$SKILL_DIR/lib.sh"
  export OBSIDIAN_VAULT_PATH="$BATS_TEST_TMPDIR/vault2"
  mkdir -p "$OBSIDIAN_VAULT_PATH/_board-resources"
  printf '# HOST=HOME\nmac=/Users/awea\n\nother=/home/x\n' >"$OBSIDIAN_VAULT_PATH/_board-resources/trusted-hosts"
  run trusted_home mac
  [ "$status" -eq 0 ]
  [ "$output" = /Users/awea ]
  run trusted_home other
  [ "$status" -eq 0 ]
  [ "$output" = /home/x ]
  # The env wins over the file, also when it is empty.
  BOARD_TRUSTED_HOSTS="" run trusted_home mac
  [ "$status" -eq 1 ]
  BOARD_TRUSTED_HOSTS="other=/srv" run trusted_home other
  [ "$output" = /srv ]
}

@test "a start reads the trusted host from the vault file" {
  trusted_setup
  unset BOARD_TRUSTED_HOSTS
  mkdir -p "$OBSIDIAN_VAULT_PATH/_board-resources"
  printf 'mac=/Users/awea\n' >"$OBSIDIAN_VAULT_PATH/_board-resources/trusted-hosts"
  start_mac
  [ "$status" -eq 0 ]
  [ "${lines[3]}" = mac ]
}

@test "vm_pick reads the label of the current rex hosts list" {
  printf '{"hosts":[{"host":{"label":"sandbox-demo-01"}}]}\n' >"$FAKE_DIR/hosts.json"
  start
  [ "$status" -eq 0 ]
  [ "${#lines[@]}" -eq 4 ]
  [ "${lines[3]}" = sandbox-demo-01 ]
}

@test "start on a trusted host needs no vm-workers key" {
  trusted_setup
  start_mac
  [ "$status" -eq 0 ]
  [ "${#lines[@]}" -eq 4 ]
  [ "${lines[3]}" = mac ]
  [ -n "$(calls 'rex -S mac window new')" ]
}

@test "a sandbox host not in the setting keeps the vm-workers rule" {
  trusted_setup
  start
  [ "$status" -eq 0 ]
  [ "${#lines[@]}" -eq 3 ]
  [[ "$stderr" == *"has no vm-workers: true"* ]]
}

@test "start on a trusted host uses the home of the setting" {
  trusted_setup
  start_mac
  [ "$status" -eq 0 ]
  grep -qF "/Users/awea/.workspace/.worktrees/app/fix-login" "$XDG_STATE_HOME/board-orchestrator-hc/workers"
  [[ "${lines[1]}" == /Users/awea/.local/state/board-orchestrator-hc/fix-login-* ]]
  mapfile -d '' RUN_ARGS <"$FAKE_DIR/host-mac/rex-window-new-1.args"
  [ "$(arg_after --cwd)" = /Users/awea ]
  [ -f "$MACROOT/Users/awea/.local/share/board-orchestrator-skill/dispatch.sh" ]
}

@test "a trusted worker gets the push rules and no sandbox rules" {
  trusted_setup
  start_mac
  [ "$status" -eq 0 ]
  p=$(cat "$MACROOT"/Users/awea/.local/share/board-orchestrator-skill/prompts/*.md)
  grep -qF 'The push policy of your card repo is allow.' <<<"$p"
  run ! grep -qF 'card repo has the deploy policy' <<<"$p"
  grep -qF 'Do not merge, deploy or change production.' <<<"$p"
  grep -qF 'Some rules are in /Users/awea/.local/share/board-orchestrator-skill/worker-rules.md.' <<<"$p"
  grep -qF 'Merge, when your report waits for the merge of a PR' <<<"$p"
  grep -qF 'CI, after each push to a PR' <<<"$p"
  grep -qF 'Relayed close, when the user tells you to close another worker' <<<"$p"
  grep -qF 'Stacked PR, when you open' <<<"$p"
  grep -qF 'Label, when you wait for a label' <<<"$p"
  grep -qF 'Waits, when your report waits for a review of a PR' <<<"$p"
  grep -qF 'Shared job, before you run a long job' <<<"$p"
  mapfile -d '' RUN_ARGS <"$FAKE_DIR/host-mac/rex-window-new-1.args"
  has_arg "Read(//Users/awea/.local/share/board-orchestrator-skill/worker-rules.md)"
  ! has_arg "Read(/$HOME/.claude/skills/ok/SKILL.md)" || false
  [ -f "$MACROOT/Users/awea/.local/share/board-orchestrator-skill/worker-rules.md" ]
  grep -qF 'Change only the repo of your card: /Users/awea/.workspace/app and its git worktrees.' <<<"$p"
  grep -qF '/Users/awea/.local/share/board-orchestrator-skill/dispatch.sh tell "report fix-login /Users/awea/.local/state/board-orchestrator-hc/fix-login-' <<<"$p"
  grep -qF '/Users/awea/.local/share/board-orchestrator-skill/dispatch.sh tell "close fix-login"' <<<"$p"
  grep -qF 'Fix the login bug.' <<<"$p"
  # vm-teardown.sh reads the branch from the worktree: a rename is safe.
  grep -qF 'Rename the branch with git branch -m when the repo wants another name.' <<<"$p"
  run ! grep -qE 'sandbox-vm\.md|Never push|sandbox-handoff|The vault is at|/home/awea|Start a worker in|Deploy steps,|Other board,|New repo,' <<<"$p"
  run ! grep -qF "$HOME/" <<<"$p"
}

@test "a trusted worker denies the edits of the state files of its host" {
  trusted_setup
  start_mac
  [ "$status" -eq 0 ]
  mapfile -d '' RUN_ARGS <"$FAKE_DIR/host-mac/rex-window-new-1.args"
  settings=$(worker_settings)
  deny=$(jq -r '.permissions.deny[]' <<<"$settings")
  grep -qxF 'Edit(//Users/awea/.local/state/board-orchestrator-hc/rex/**)' <<<"$deny"
  grep -qxF 'Edit(//Users/awea/.local/state/board-orchestrator-hc/workers)' <<<"$deny"
  grep -qxF 'Edit(//Users/awea/.claude/projects/*/*.jsonl)' <<<"$deny"
  if grep -qF "$XDG_STATE_HOME" <<<"$deny"; then false; fi
  # The vault of the laptop is not on the host.
  if grep -qF '_inbox' <<<"$deny"; then false; fi
}

@test "a trusted worker gets BOARD_VM_TRUSTED in its settings env, a VM worker does not" {
  trusted_setup
  start_mac
  [ "$status" -eq 0 ]
  mapfile -d '' RUN_ARGS <"$FAKE_DIR/host-mac/rex-window-new-1.args"
  settings=$(worker_settings)
  [ "$(jq -r '.env.BOARD_VM' <<<"$settings")" = 1 ]
  [ "$(jq -r '.env.BOARD_VM_TRUSTED' <<<"$settings")" = 1 ]
  printf -- '---\nkanban-plugin: board\nvm-workers: true\n---\n\n## 🔨 In Progress\n\n' >"$OBSIDIAN_VAULT_PATH/Boards/garden.md"
  start
  [ "${lines[3]}" = sandbox-demo-01 ]
  [ "$status" -eq 0 ]
  mapfile -d '' RUN_ARGS <"$FAKE_DIR/host-sandbox-demo-01/rex-window-new-1.args"
  settings=$(worker_settings)
  [ "$(jq -r '.env.BOARD_VM_TRUSTED // "none"' <<<"$settings")" = none ]
}

@test "start on a trusted host copies the repo settings to the stage, a VM start does not" {
  trusted_setup
  start_mac
  [ "$status" -eq 0 ]
  local prompts="$MACROOT/Users/awea/.local/share/board-orchestrator-skill/prompts" first
  first=$(compgen -G "$prompts/*.settings.local.json")
  cmp "$REPO/.claude/settings.local.json" "$first"
  # vm-setup.sh takes the settings next to its prompt.
  first=${first#"$MACROOT"}
  grep -qF -- "${first%.settings.local.json}.md" <<<"$(calls 'rex -S mac window new')"
  first=$MACROOT$first
  # Each start has its own file: a later start with another policy keeps the first file.
  cp "$REPO/.claude/settings.local.json" "$BATS_TEST_TMPDIR/first.json"
  printf '{"permissions":{"ask":["Bash(git push*)"]}}\n' >"$REPO/.claude/settings.local.json"
  run --separate-stderr bash "$SKILL_DIR/dispatch.sh" start task "$REPO" "Fix logout" "$BATS_TEST_TMPDIR/p.md" --host mac
  [ "$status" -eq 0 ]
  cmp "$BATS_TEST_TMPDIR/first.json" "$first"
  [ "$(compgen -G "$prompts/*.settings.local.json" | wc -l)" -eq 2 ]
  printf -- '---\nkanban-plugin: board\nvm-workers: true\n---\n\n## 🔨 In Progress\n\n' >"$OBSIDIAN_VAULT_PATH/Boards/garden.md"
  start
  [ "${lines[3]}" = sandbox-demo-01 ]
  [ "$status" -eq 0 ]
  [ -z "$(compgen -G "$VMROOT/home/awea/.local/share/board-orchestrator-skill/prompts/*.settings.local.json")" ]
}

@test "vm-setup.sh copies the repo settings of its prompt into a worktree that has none, and keeps an existing one" {
  git init -q -b main "$BATS_TEST_TMPDIR/src"
  git -C "$BATS_TEST_TMPDIR/src" -c user.email=a@b -c user.name=a commit -q --allow-empty -m init
  local pdir="$HOME/.local/share/board-orchestrator-skill/prompts" st="$BATS_TEST_TMPDIR/st"
  mkdir -p "$pdir"
  printf 'p1\n' >"$pdir/s1.md"
  printf 'p2\n' >"$pdir/s2.md"
  printf '{"permissions":{"ask":["Bash(git push*)"]}}\n' >"$pdir/s1.settings.local.json"
  log="$BATS_TEST_TMPDIR/vm.log"
  run bash "$SKILL_DIR/vm-setup.sh" "$BATS_TEST_TMPDIR/src" lib fix-login main "$log" "$pdir/s1.md" "$st/s1.md" -- pwd
  [ "$status" -eq 0 ]
  wt="$HOME/.workspace/.worktrees/lib/fix-login"
  cmp "$pdir/s1.settings.local.json" "$wt/.claude/settings.local.json"
  [ ! -L "$wt/.claude/settings.local.json" ]
  printf '{"keep":1}\n' >"$wt/.claude/settings.local.json"
  run bash "$SKILL_DIR/vm-setup.sh" "$BATS_TEST_TMPDIR/src" lib fix-login main "$log" "$pdir/s1.md" "$st/s1.md" -- pwd
  [ "$status" -eq 0 ]
  [ "$(cat "$wt/.claude/settings.local.json")" = '{"keep":1}' ]
  # The prompt of another start has no settings: its worktree gets none.
  run bash "$SKILL_DIR/vm-setup.sh" "$BATS_TEST_TMPDIR/src" lib fix-logout main "$log" "$pdir/s2.md" "$st/s2.md" -- pwd
  [ "$status" -eq 0 ]
  [ ! -e "$HOME/.workspace/.worktrees/lib/fix-logout/.claude/settings.local.json" ]
}

# trustedenv: a worker on a trusted host. The host runs boards too: its state folder has a
# workers file and an orchestrator record.
trustedenv() {
  vmenv
  export BOARD_VM_TRUSTED=1
  mkdir -p "$XDG_STATE_HOME/board-orchestrator-hc/orchestrators"
  : >"$XDG_STATE_HOME/board-orchestrator-hc/workers"
  : >"$XDG_STATE_HOME/board-orchestrator-hc/orchestrators/garden"
  fake_caller "$REX_BLOCK"
}

@test "tell on a trusted host writes the remote outbox, not the outbox of the host board" {
  trustedenv
  run --separate-stderr bash "$SKILL_DIR/dispatch.sh" tell "report fix-login /x/y"
  [ "$status" -eq 0 ]
  [[ "$stderr" == *"the laptop takes it when you are idle."* ]]
  [[ "$stderr" != *VM* ]]
  f="$XDG_STATE_HOME/board-orchestrator-hc/rex/remote-outbox-garden.jsonl"
  [ "$(wc -l <"$f")" -eq 1 ]
  [ "$(jq -r .from "$f")" = garden:fix-login ]
  [ "$(jq -r .to "$f")" = garden:orchestrator ]
  [ "$(jq -r .text "$f")" = '<rex from="79648a99 fix-login-2">report fix-login /x/y</rex>' ]
  [ ! -e "$XDG_STATE_HOME/board-orchestrator-hc/rex/outbox-garden.jsonl" ]
}

@test "timer on a trusted host writes a timer message to the remote outbox" {
  trustedenv
  run --separate-stderr bash "$SKILL_DIR/dispatch.sh" timer 60 "read"
  [ "$status" -eq 0 ]
  f="$XDG_STATE_HOME/board-orchestrator-hc/rex/remote-outbox-garden.jsonl"
  [ "$(wc -l <"$f")" -eq 1 ]
  [ "$(jq -r .to "$f")" = garden:fix-login ]
  [ "$(jq -r '.due - .at' "$f")" = 60 ]
  [ ! -e "$XDG_STATE_HOME/board-orchestrator-hc/rex/outbox-garden.jsonl" ]
}

@test "ask on a trusted host writes the remote outbox" {
  trustedenv
  run --separate-stderr bash "$SKILL_DIR/dispatch.sh" ask other-job "what is up?"
  [ "$status" -eq 0 ]
  f="$XDG_STATE_HOME/board-orchestrator-hc/rex/remote-outbox-garden.jsonl"
  [ "$(wc -l <"$f")" -eq 1 ]
  [ "$(jq -r .to "$f")" = garden:other-job ]
  [ ! -e "$XDG_STATE_HOME/board-orchestrator-hc/rex/outbox-garden.jsonl" ]
}

@test "a laptop worker that sets BOARD_VM_TRUSTED reaches only the remote outbox, and no mailbox" {
  trustedenv
  export XDG_RUNTIME_DIR="$BATS_TEST_TMPDIR/run"
  run --separate-stderr bash "$SKILL_DIR/dispatch.sh" tell "close fix-login"
  [ "$status" -eq 0 ]
  [ ! -e "$XDG_STATE_HOME/board-orchestrator-hc/rex/outbox-garden.jsonl" ]
  [[ "$stderr" != *"switchboard service does not answer"* ]]
  [[ "$stderr" == *"the laptop takes it when you are idle"* ]]
  [ "$(jq -r .to "$XDG_STATE_HOME/board-orchestrator-hc/rex/remote-outbox-garden.jsonl")" = garden:orchestrator ]
}

@test "a worker on a trusted host keeps the Rex sender check" {
  trustedenv
  rm "$FAKE_DIR/rex/process-$REX_BLOCK.json"
  run --separate-stderr bash "$SKILL_DIR/dispatch.sh" tell "report fix-login /x/y"
  [ "$status" -eq 1 ]
  [[ "$stderr" == *"Rex does not show this process in the block REX_BLOCK"* ]]
  [ ! -e "$XDG_STATE_HOME/board-orchestrator-hc/rex/remote-outbox-garden.jsonl" ]
}

# mac_started: a worker started on the trusted host mac, idle, with its card token and a
# done report on the host.
mac_started() {
  trusted_setup
  start_mac
  [ "$status" -eq 0 ]
  ADDR=${lines[0]}
  REPORT=${lines[1]}
  printf -- '- [ ] Fix login %s@mac\n' "${ADDR: -8}" >>"$OBSIDIAN_VAULT_PATH/Boards/garden.md"
  mkdir -p "$(dirname "$MACROOT$REPORT")"
  printf '{"records":[{"state":"idle","app":"claude-code"}]}\n' >"$FAKE_DIR/host-mac/status-$ADDR.json"
  printf 'RESULT: DONE\n\n## Result\n\nok\n' >"$MACROOT$REPORT"
}

@test "report copies the report of a trusted worker from its home and prints no vm line" {
  mac_started
  [[ "$REPORT" == /Users/awea/.local/state/board-orchestrator-hc/* ]]
  run --separate-stderr bash "$SKILL_DIR/dispatch.sh" report "$REPORT"
  [ "$status" -eq 0 ]
  copy="$XDG_STATE_HOME/board-orchestrator-hc/vm/$(basename "$REPORT")"
  [ -f "$copy" ]
  grep -qF "full report: $copy " <<<"$output"
  [[ "$output" == *"say: one line"* ]]
  [[ "$output" != *"vm: review"* ]]
}

@test "resume restarts a trusted worker on its host with the paths of its home" {
  mac_started
  sess=$(cut -f5 "$XDG_STATE_HOME/board-orchestrator-hc/workers")
  : >"$FAKE_LOG"
  run --separate-stderr bash "$SKILL_DIR/dispatch.sh" resume garden "$sess"
  [ "$status" -eq 0 ]
  grep -q 'rex -S mac .*window new' "$FAKE_LOG"
  grep -q 'vm-setup.sh https://github.com/me/app.git app fix-login master /Users/awea/.local/state/board-orchestrator-hc/fix-login-resume-vm-setup.log' "$FAKE_LOG"
  [ "$(printf '%s\n' "$output" | sed -n 4p)" = mac ]
  mapfile -d '' RUN_ARGS <"$(ls "$FAKE_DIR"/host-mac/rex-window-new-*.args | tail -1)"
  [ "$(jq -r '.env.BOARD_VM_TRUSTED' <<<"$(worker_settings)")" = 1 ]
}

@test "close of a trusted worker runs vm-teardown.sh on its worktree in the home of the host" {
  mac_started
  run --separate-stderr bash "$SKILL_DIR/dispatch.sh" close "$ADDR" wait
  [ "$status" -eq 0 ]
  grep -qF "vm-teardown.sh /Users/awea/.workspace/.worktrees/app/fix-login /Users/awea/.local/state/" <<<"$(calls 'run ')"
}

@test "vm-review and vm-push refuse a trusted worker" {
  mac_started
  run --separate-stderr bash "$SKILL_DIR/dispatch.sh" vm-review "$ADDR"
  [ "$status" -eq 2 ]
  [ "$stderr" = "dispatch: mac is a trusted host: its worker pushes itself." ]
  run --separate-stderr bash "$SKILL_DIR/dispatch.sh" vm-push "$ADDR" 0123456789abcdef0123456789abcdef01234567
  [ "$status" -eq 2 ]
  [ "$stderr" = "dispatch: mac is a trusted host: its worker pushes itself." ]
}
