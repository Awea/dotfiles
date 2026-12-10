#!/usr/bin/env bats
# dispatch.sh start task: the worker claude starts in its own git worktree, so Renux
# and herdr-reviewr see the folder of its work.

bats_require_minimum_version 1.5.0
load helper

O=block:01a1ef15-4833-735e-9530-226d79648a16

setup() {
  rex_setup
  export GIT_CONFIG_GLOBAL="$BATS_TEST_TMPDIR/gitconfig" GIT_CONFIG_NOSYSTEM=1
  git config --global user.name test
  git config --global user.email test@example.com
  git config --global init.defaultBranch main
  ORIGIN="$BATS_TEST_TMPDIR/origin.git"
  REPO="$BATS_TEST_TMPDIR/repo"
  git init -q --bare "$ORIGIN"
  git clone -q "$ORIGIN" "$REPO" 2>/dev/null
  git -C "$REPO" commit -q --allow-empty -m first
  git -C "$REPO" push -q origin main
  git -C "$REPO" remote set-head origin main
  # The main checkout is on another branch, with a local commit: the worktree starts
  # from origin/HEAD, not from it.
  git -C "$REPO" checkout -q -b other
  git -C "$REPO" commit -q --allow-empty -m local
  repo_with_push_policy "$REPO"
  printf 'Fix the login bug.\n' >"$BATS_TEST_TMPDIR/p.md"
  # The test repos are outside ~/.workspace: their worktrees go in _ext.
  WTS="$HOME/.workspace/.worktrees/_ext$BATS_TEST_TMPDIR"
  WT="$WTS/repo/fix-login"
  rex_orchestrator "$O" garden
}

# rex_args N: the arguments of the Nth worker window call, in RUN_ARGS.
rex_args() { mapfile -d '' RUN_ARGS <"$FAKE_DIR/rex/rex-$1-${2:-1}.args"; }

start() { run bash "$SKILL_DIR/dispatch.sh" start "${1:-task}" "${2:-$REPO}" "${3:-Fix login}" "$BATS_TEST_TMPDIR/p.md"; }

@test "start task runs the worker in a new worktree in ~/.workspace/.worktrees" {
  start
  [ "$status" -eq 0 ]
  rex_args window-new
  [ "$(arg_after --cwd)" = "$WT" ]
  [ "$(git -C "$WT" rev-parse --abbrev-ref HEAD)" = fix-login ]
  [ "$(git -C "$WT" rev-parse HEAD)" = "$(git -C "$REPO" rev-parse origin/main)" ]
  [ "$(git -C "$WT" rev-parse --path-format=absolute --git-common-dir)" = "$REPO/.git" ]
}

@test "start task keeps the path of a repo of ~/.workspace in ~/.workspace/.worktrees" {
  APP="$HOME/.workspace/org/app"
  git clone -q "$ORIGIN" "$APP" 2>/dev/null
  git -C "$APP" remote set-head origin main
  repo_with_push_policy "$APP"
  start task "$APP"
  [ "$status" -eq 0 ]
  rex_args window-new
  [ "$(arg_after --cwd)" = "$HOME/.workspace/.worktrees/org/app/fix-login" ]
  [ "$(git -C "$HOME/.workspace/.worktrees/org/app/fix-login" rev-parse --abbrev-ref HEAD)" = fix-login ]
}

@test "start task uses the real folder of ~/.workspace when it is a link" {
  mkdir -p "$BATS_TEST_TMPDIR/ws"
  ln -s "$BATS_TEST_TMPDIR/ws" "$HOME/.workspace"
  APP="$BATS_TEST_TMPDIR/ws/app"
  git clone -q "$ORIGIN" "$APP" 2>/dev/null
  git -C "$APP" remote set-head origin main
  repo_with_push_policy "$APP"
  start task "$HOME/.workspace/app"
  [ "$status" -eq 0 ]
  touch "$BATS_TEST_TMPDIR/ws/.worktrees/app/fix-login/work"
  end_workers
  start task "$HOME/.workspace/app"
  [ "$status" -eq 0 ]
  rex_args window-new 2
  [ "$(arg_after --cwd)" = "$BATS_TEST_TMPDIR/ws/.worktrees/app/fix-login" ]
}

@test "start task links the push policy of the repo into the worktree" {
  start
  [ "$status" -eq 0 ]
  [ -L "$WT/.claude/settings.local.json" ]
  [ "$(readlink "$WT/.claude/settings.local.json")" = "$REPO/.claude/settings.local.json" ]
}

@test "start task records the worktree, so resume opens it again" {
  start
  [ "$status" -eq 0 ]
  [ "$(cut -f6 "$XDG_STATE_HOME/board-orchestrator-hc/workers")" = "$WT" ]
}

@test "start task tells the worker its worktree, branch and repo" {
  start
  rex_args window-new
  prompt=${RUN_ARGS[-1]}
  [[ "$prompt" == *"Your git worktree is $WT, on the branch fix-login."* ]]
  [[ "$prompt" == *"Change only the repo of your card: $REPO and its git worktrees."* ]]
}

@test "start task uses the worktree again for the same card" {
  start
  [ "$status" -eq 0 ]
  end_workers
  touch "$WT/work"
  start
  [ "$status" -eq 0 ]
  rex_args window-new 2
  [ "$(arg_after --cwd)" = "$WT" ]
  [ -f "$WT/work" ]
}

# Two card titles that give the same board slug: fix-login-bug-in-the-signup.
FORM="Fix login bug in the signup form"
PAGE="Fix login bug in the signup page"

@test "start task gives a card its own branch and worktree when another card has the same slug" {
  start task "$REPO" "$FORM"
  [ "$status" -eq 0 ]
  touch "$WTS/repo/fix-login-bug-in-the-signup/form"
  start task "$REPO" "$PAGE"
  [ "$status" -eq 0 ]
  rex_args window-new 2
  [ "$(arg_after --cwd)" = "$WTS/repo/fix-login-bug-in-the-signup-2" ]
  [ "$(git -C "$WTS/repo/fix-login-bug-in-the-signup-2" rev-parse --abbrev-ref HEAD)" = fix-login-bug-in-the-signup-2 ]
  [ ! -e "$WTS/repo/fix-login-bug-in-the-signup-2/form" ]
  [ "$(arg_after -n)" = fix-login-bug-in-the-signup-2 ]
  [[ "${RUN_ARGS[-1]}" == *"\"report fix-login-bug-in-the-signup-2 $XDG_STATE_HOME/board-orchestrator-hc/fix-login-bug-in-the-signup-2-"* ]]
  [ "$(tail -n 1 "$XDG_STATE_HOME/board-orchestrator-hc/workers" | cut -f7)" = fix-login-bug-in-the-signup-2 ]
}

@test "start task gives each card its slug again after another card took the next one" {
  start task "$REPO" "$FORM"
  start task "$REPO" "$PAGE"
  end_workers
  start task "$REPO" "$FORM"
  [ "$status" -eq 0 ]
  rex_args window-new 3
  [ "$(arg_after --cwd)" = "$WTS/repo/fix-login-bug-in-the-signup" ]
  start task "$REPO" "$PAGE"
  [ "$status" -eq 0 ]
  rex_args window-new 4
  [ "$(arg_after --cwd)" = "$WTS/repo/fix-login-bug-in-the-signup-2" ]
}

@test "start task gives a card its slug again when its title comes in another case or with other marks" {
  start task "$REPO" "$FORM"
  end_workers
  start task "$REPO" "fix login bug in the signup form. "
  [ "$status" -eq 0 ]
  rex_args window-new 2
  [ "$(arg_after --cwd)" = "$WTS/repo/fix-login-bug-in-the-signup" ]
}

@test "start task finds a slug of another card in a long cards file" {
  mkdir -p "$XDG_STATE_HOME/board-orchestrator-hc"
  {
    printf 'fix-login\tanother-card\n'
    for i in $(seq 8000); do printf 'old-card-number-%s\told-card-number-%s\n' "$i" "$i"; done
  } >"$XDG_STATE_HOME/board-orchestrator-hc/cards"
  start
  [ "$status" -eq 0 ]
  rex_args window-new
  [ "$(arg_after --cwd)" = "$WT-2" ]
}

@test "start task gives the other repos of the board the slug of the card" {
  board_vault
  start task "$REPO" "$FORM"
  start task "$REPO" "$PAGE"
  [ "$status" -eq 0 ]
  rex_args window-new 2
  [[ "${RUN_ARGS[-1]}" == *"(push policy ask, deploy policy ask, worktree $WTS/api/fix-login-bug-in-the-signup-2, base origin/HEAD)"* ]]
  [[ "${RUN_ARGS[-1]}" == *"worktree add -b fix-login-bug-in-the-signup-2 <worktree> <base>,"* ]]
}

@test "start task takes another folder when the name is used by something else" {
  mkdir -p "$WT"
  start
  [ "$status" -eq 0 ]
  rex_args window-new
  [ "$(arg_after --cwd)" = "$WT-2" ]
  [ "$(git -C "$WT-2" rev-parse --abbrev-ref HEAD)" = fix-login ]
}

@test "start task checks out a branch of the card that exists" {
  git -C "$REPO" branch fix-login origin/main
  git -C "$REPO" commit -q --allow-empty -m more
  git -C "$REPO" branch -f fix-login HEAD
  git -C "$REPO" checkout -q other
  start
  [ "$status" -eq 0 ]
  [ "$(git -C "$WT" rev-parse HEAD)" = "$(git -C "$REPO" rev-parse fix-login)" ]
}

@test "start task in a linked worktree makes no other worktree" {
  git -C "$REPO" worktree add -q -b mine "$BATS_TEST_TMPDIR/mine" origin/main
  repo_with_push_policy "$BATS_TEST_TMPDIR/mine"
  start task "$BATS_TEST_TMPDIR/mine"
  [ "$status" -eq 0 ]
  rex_args window-new
  [ "$(arg_after --cwd)" = "$BATS_TEST_TMPDIR/mine" ]
  [ ! -e "$WT" ]
}

@test "start auto runs in the repo, with no worktree" {
  printf '{"permissions":{"allow":["Bash(make test)"]}}\n' >"$REPO/.claude/settings.readonly.json"
  start auto
  [ "$status" -eq 0 ]
  rex_args window-new
  [ "$(arg_after --cwd)" = "$REPO" ]
  [ ! -e "$WT" ]
}

@test "start task loads the direnv environment of the main checkout" {
  printf 'use flake\n' >"$REPO/.envrc"
  # lib.sh puts ~/.local/bin before /usr/bin: the fake goes there. It gives no status.
  mkdir -p "$HOME/.local/bin"
  printf '#!/bin/sh\n' >"$HOME/.local/bin/direnv"
  chmod +x "$HOME/.local/bin/direnv"
  start
  [ "$status" -eq 0 ]
  rex_args window-new
  [ "$(arg_after direnv)" = exec ]
  [ "$(arg_after exec)" = "$REPO" ]
}

@test "start task waits in the worker tab when direnv blocks the .envrc of the main checkout" {
  printf 'use flake\n' >"$REPO/.envrc"
  mkdir -p "$HOME/.local/bin"
  printf '#!/bin/sh\n[ "$1" != status ] || echo "Found RC allowed false"\n' >"$HOME/.local/bin/direnv"
  chmod +x "$HOME/.local/bin/direnv"
  start
  [ "$status" -eq 0 ]
  [[ "$output" == *"dispatch: direnv blocks $REPO/.envrc: the worker tab waits until the user runs direnv allow $REPO."* ]]
  rex_args window-new
  [ "$(arg_after "$SKILL_DIR/direnv-wait.sh")" = "$REPO" ]
  [[ "$(arg_after "$REPO")" == "$XDG_STATE_HOME"/board-orchestrator-hc/fix-login-*-direnv-wait.log ]]
  [[ " ${RUN_ARGS[*]} " != *" exec "* ]]
}

@test "start task fails and starts nothing when git cannot make the worktree" {
  # A file in place of the worktrees folder of git.
  touch "$REPO/.git/worktrees"
  start
  [ "$status" -eq 1 ]
  [[ "$output" == *"could not make a worktree"* ]]
  [ -z "$(calls '^rex window new')" ]
}

# board_vault: a vault whose board garden links the card repo, another git repo of the
# board (api, ask policy), a plain folder (notes) and a missing folder (gone). The board
# work links a repo of another board only.
board_vault() {
  local v="$BATS_TEST_TMPDIR/vault"
  export OBSIDIAN_VAULT_PATH="$v"
  OTHER="$BATS_TEST_TMPDIR/api"
  git clone -q "$ORIGIN" "$OTHER" 2>/dev/null
  git -C "$OTHER" remote set-head origin main
  mkdir -p "$OTHER/.claude" "$BATS_TEST_TMPDIR/notes" "$BATS_TEST_TMPDIR/work/.git" "$v/Boards" "$v/Projects"
  printf '{"permissions":{"ask":["Bash(git push*)"]}}\n' >"$OTHER/.claude/settings.local.json"
  printf -- '---\nrepo: %s\n---\n' "$REPO" >"$v/Projects/card.md"
  printf -- '---\nrepo: "%s"\n---\n' "$OTHER" >"$v/Projects/api.md"
  printf -- '---\nrepo: %s\n---\n' "$BATS_TEST_TMPDIR/notes" >"$v/Projects/notes.md"
  printf -- '---\nrepo: %s\n---\n' "$BATS_TEST_TMPDIR/gone" >"$v/Projects/gone.md"
  printf -- '---\nrepo: %s\n---\n' "$BATS_TEST_TMPDIR/work" >"$v/Projects/work.md"
  printf -- '---\nkanban-plugin: board\n---\n\n## 📥 Backlog\n\n- [ ] 🟢 **[card] Fix login**\n\tA. [[Projects/card]]\n- [ ] 🟢 **[api] One**\n\tB. [[Projects/api]]\n- [ ] 🟢 **[api] Two**\n\tC. [[Projects/api|the api]]\n- [ ] 🟢 **[notes] N**\n\t[[Projects/notes]] [[Projects/gone]]\n' >"$v/Boards/garden.md"
  printf -- '---\nkanban-plugin: board\n---\n\n## 📥 Backlog\n\n- [ ] 🟢 **[work] W**\n\t[[Projects/work]]\n' >"$v/Boards/work.md"
}

@test "start task lets the worker change the other git repos of its board" {
  board_vault
  start
  [ "$status" -eq 0 ]
  rex_args window-new
  prompt=${RUN_ARGS[-1]}
  [[ "$prompt" == *"Change only the repo of your card: $REPO and its git worktrees, and the other repos of your board below. When the work needs a repo that is not in that list, do not change that repo: stop that work."* ]]
  [[ "$prompt" == *"Propose it to the user as a new card"*"and write it under ## Vault changes only after a yes."* ]]
  [[ "$prompt" == *"The other repos of your board: $OTHER (push policy ask, deploy policy ask, worktree $WTS/api/fix-login, base origin/HEAD)."* ]]
  [[ "$prompt" == *"run git -C <repo> worktree add -b fix-login <worktree> <base>, with the worktree and the base of that repo, or use that worktree when it exists."* ]]
  [[ "$prompt" == *"Follow the push policy of that repo, not the policy of your card. Give the PR"* ]]
  [[ "$prompt" == *"Each push policy: allow, push and open a PR; ask, push, open, close or edit a PR only when the user asks, and never write a comment or a review on the forge; deny, missing or invalid, do not push"* ]]
  [ "$(grep -o "$OTHER " <<<"$prompt" | wc -l)" -eq 1 ]
  [[ "$prompt" != *"$BATS_TEST_TMPDIR/notes"* ]]
  [[ "$prompt" != *"$BATS_TEST_TMPDIR/gone"* ]]
  [[ "$prompt" != *"$BATS_TEST_TMPDIR/work"* ]]
  [[ "$prompt" != *"$REPO (push policy"* ]]
}

@test "start task sets origin/HEAD of the card repo when it has none" {
  git -C "$REPO" remote set-head origin -d
  start
  [ "$status" -eq 0 ]
  [ "$(git -C "$REPO" symbolic-ref refs/remotes/origin/HEAD)" = refs/remotes/origin/main ]
  [ "$(git -C "$WT" rev-parse HEAD)" = "$(git -C "$REPO" rev-parse origin/main)" ]
}

@test "start task sets origin/HEAD of another repo of the board when it has none" {
  board_vault
  git -C "$OTHER" remote set-head origin -d
  start
  [ "$status" -eq 0 ]
  rex_args window-new
  [[ "${RUN_ARGS[-1]}" == *"(push policy ask, deploy policy ask, worktree $WTS/api/fix-login, base origin/HEAD)"* ]]
  [ "$(git -C "$OTHER" symbolic-ref refs/remotes/origin/HEAD)" = refs/remotes/origin/main ]
}

@test "start task gives HEAD as the base of a repo with no origin/HEAD and no reachable origin" {
  board_vault
  git -C "$OTHER" remote set-head origin -d
  git -C "$OTHER" remote set-url origin "$BATS_TEST_TMPDIR/gone.git"
  start
  [ "$status" -eq 0 ]
  rex_args window-new
  [[ "${RUN_ARGS[-1]}" == *"(push policy ask, deploy policy ask, worktree $WTS/api/fix-login, base HEAD)"* ]]
}

@test "start task from a linked worktree does not list the card repo as another repo" {
  board_vault
  git -C "$REPO" worktree add -q -b mine "$BATS_TEST_TMPDIR/mine" origin/main
  repo_with_push_policy "$BATS_TEST_TMPDIR/mine"
  start task "$BATS_TEST_TMPDIR/mine"
  [ "$status" -eq 0 ]
  rex_args window-new
  [[ "${RUN_ARGS[-1]}" != *"$REPO (push policy"* ]]
  [[ "${RUN_ARGS[-1]}" == *"$OTHER (push policy ask"* ]]
}

@test "start task with no other repo on the board keeps the worker in its repo" {
  board_vault
  printf -- '---\nkanban-plugin: board\n---\n\n## 📥 Backlog\n\n- [ ] 🟢 **[card] Fix login**\n\tA. [[Projects/card]]\n' >"$OBSIDIAN_VAULT_PATH/Boards/garden.md"
  start
  [ "$status" -eq 0 ]
  rex_args window-new
  [[ "${RUN_ARGS[-1]}" == *"Change only the repo of your card: $REPO and its git worktrees. When the work needs another repo"* ]]
  [[ "${RUN_ARGS[-1]}" == *"Propose it to the user as a new card"*"and write it under ## Vault changes only after a yes."* ]]
  [[ "${RUN_ARGS[-1]}" != *"other repos of your board"* ]]
}

@test "start auto gives no other repo of the board" {
  board_vault
  printf '{"permissions":{"allow":["Bash(make test)"]}}\n' >"$REPO/.claude/settings.readonly.json"
  start auto
  [ "$status" -eq 0 ]
  rex_args window-new
  [[ "${RUN_ARGS[-1]}" != *"other repos of your board"* ]]
}

@test "start refuses a repo whose projects all have another home board, and starts nothing" {
  board_vault
  printf -- '---\nrepo: %s\nboard: "[[Boards/work]]"\n---\n' "$REPO" >"$OBSIDIAN_VAULT_PATH/Projects/card.md"
  printf -- '---\nrepo: %s\nboard: work\n---\n' "$REPO" >"$OBSIDIAN_VAULT_PATH/Projects/deck.md"
  for mode in task read; do
    start "$mode"
    [ "$status" -eq 2 ]
    [[ "$output" == *"dispatch: $REPO is the repo of Projects/card, Projects/deck, a project of the board work only. Send the card to work with boards.md, and start no worker for it here."* ]]
  done
  [ -z "$(calls '^rex window new')" ]
  [ ! -d "$WT" ]
}

@test "start refuses a plain folder whose project has another home board" {
  board_vault
  printf -- '---\nrepo: %s\nboard: work\n---\n' "$BATS_TEST_TMPDIR/notes" >"$OBSIDIAN_VAULT_PATH/Projects/notes.md"
  start read "$BATS_TEST_TMPDIR/notes"
  [ "$status" -eq 2 ]
  [[ "$output" == *"is the repo of Projects/notes, a project of the board work only"* ]]
  [ -z "$(calls '^rex window new')" ]
}

@test "start refuses a linked worktree of a repo of another board too" {
  board_vault
  printf -- '---\nrepo: %s\nboard: work\n---\n' "$REPO" >"$OBSIDIAN_VAULT_PATH/Projects/card.md"
  git -C "$REPO" worktree add -q -b mine "$BATS_TEST_TMPDIR/mine" origin/main
  repo_with_push_policy "$BATS_TEST_TMPDIR/mine"
  start task "$BATS_TEST_TMPDIR/mine"
  [ "$status" -eq 2 ]
  [[ "$output" == *"a project of the board work only"* ]]
}

@test "start runs the worker when a project of the repo has this board or no home board" {
  board_vault
  printf -- '---\nrepo: %s\nboard: work\n---\n' "$REPO" >"$OBSIDIAN_VAULT_PATH/Projects/card.md"
  printf -- '---\nrepo: %s\nboard: garden\n---\n' "$REPO" >"$OBSIDIAN_VAULT_PATH/Projects/mine.md"
  start
  [ "$status" -eq 0 ]
  printf -- '---\nrepo: %s\n---\n' "$REPO" >"$OBSIDIAN_VAULT_PATH/Projects/mine.md"
  start task "$REPO" "Fix more"
  [ "$status" -eq 0 ]
}

@test "start task gives no other repo whose project has another home board" {
  board_vault
  printf -- '---\nrepo: "%s"\nboard: [[Boards/work]]\n---\n' "$OTHER" >"$OBSIDIAN_VAULT_PATH/Projects/api.md"
  start
  [ "$status" -eq 0 ]
  rex_args window-new
  [[ "${RUN_ARGS[-1]}" != *"other repos of your board"* ]]
}

# with_setup_target: origin/main gets a Makefile with a worktree-setup target. Its recipe
# leaves a file, so a test sees when make ran.
with_setup_target() {
  git -C "$REPO" checkout -q main
  printf 'worktree-setup:\n\ttouch setup-ran\n' >"$REPO/Makefile"
  git -C "$REPO" add Makefile
  git -C "$REPO" commit -q -m make
  git -C "$REPO" push -q origin main
  git -C "$REPO" checkout -q other
}

# setup_index: the index in RUN_ARGS of the worktree-setup.sh command, else -1.
setup_index() {
  local i
  for i in "${!RUN_ARGS[@]}"; do
    [ "${RUN_ARGS[$i]}" != "$SKILL_DIR/worktree-setup.sh" ] || { echo "$i"; return 0; }
  done
  echo -1
}

@test "start task runs make worktree-setup in the worker terminal, before claude" {
  with_setup_target
  start
  [ "$status" -eq 0 ]
  # dispatch opens the terminal at once: make runs there, not in dispatch.
  [ ! -e "$WT/setup-ran" ]
  rex_args window-new
  i=$(setup_index)
  [ "$i" -ge 0 ]
  [ "${RUN_ARGS[$((i + 1))]}" = "$WT" ]
  [[ "${RUN_ARGS[$((i + 2))]}" == "$XDG_STATE_HOME/board-orchestrator-hc/fix-login-"*-worktree-setup.log ]]
  [ "${RUN_ARGS[$((i + 3))]}" = -- ]
  [ "${RUN_ARGS[$((i + 4))]}" = claude ]
}

@test "start task tells the worker about the worktree-setup log" {
  with_setup_target
  start
  rex_args window-new
  i=$(setup_index)
  log=${RUN_ARGS[$((i + 2))]}
  [[ "${RUN_ARGS[-1]}" == *"Your terminal ran make worktree-setup in $WT before claude started. Its output is in $log."* ]]
}

@test "start task runs no worktree-setup when the repo has no such target" {
  start
  [ "$status" -eq 0 ]
  rex_args window-new
  [ "$(setup_index)" = -1 ]
  [[ "${RUN_ARGS[-1]}" != *"worktree-setup"* ]]
}

@test "start task runs no worktree-setup for a worktree it uses again" {
  with_setup_target
  start
  [ "$status" -eq 0 ]
  end_workers
  start
  [ "$status" -eq 0 ]
  rex_args window-new 2
  [ "$(setup_index)" = -1 ]
}

@test "start task runs worktree-setup of the worktree root when the start folder has no target" {
  with_setup_target
  mkdir -p "$REPO/sub"
  repo_with_push_policy "$REPO/sub"
  start task "$REPO/sub"
  [ "$status" -eq 0 ]
  rex_args window-new
  i=$(setup_index)
  [ "$i" -ge 0 ]
  [ "${RUN_ARGS[$((i + 1))]}" = "$WT" ]
}

@test "start task does not run make in dispatch for an included makefile" {
  git -C "$REPO" checkout -q main
  printf 'include gen.mk\ngen.mk:\n\ttouch gen-ran; echo X=1 >gen.mk\nworktree-setup:\n\ttouch setup-ran\n' >"$REPO/Makefile"
  git -C "$REPO" add Makefile
  git -C "$REPO" commit -q -m make
  git -C "$REPO" push -q origin main
  git -C "$REPO" checkout -q other
  start
  [ "$status" -eq 0 ]
  [ ! -e "$WT/gen-ran" ]
  rex_args window-new
  [ "$(setup_index)" -ge 0 ]
}

@test "start task runs no worktree-setup when the Makefile only names the target" {
  git -C "$REPO" checkout -q main
  printf '.PHONY: worktree-setup\nall:\n\ttrue\n' >"$REPO/Makefile"
  git -C "$REPO" add Makefile
  git -C "$REPO" commit -q -m make
  git -C "$REPO" push -q origin main
  git -C "$REPO" checkout -q other
  start
  [ "$status" -eq 0 ]
  rex_args window-new
  [ "$(setup_index)" = -1 ]
}

@test "start task runs worktree-setup of the start folder when it has the target" {
  with_setup_target
  git -C "$REPO" checkout -q main
  mkdir -p "$REPO/sub"
  printf 'worktree-setup:\n\ttrue\n' >"$REPO/sub/Makefile"
  git -C "$REPO" add sub/Makefile
  git -C "$REPO" commit -q -m sub
  git -C "$REPO" push -q origin main
  git -C "$REPO" checkout -q other
  repo_with_push_policy "$REPO/sub"
  start task "$REPO/sub"
  [ "$status" -eq 0 ]
  rex_args window-new
  i=$(setup_index)
  [ "${RUN_ARGS[$((i + 1))]}" = "$WT/sub" ]
}

@test "worktree-setup.sh runs the command after a Ctrl-C stops make" {
  d="$BATS_TEST_TMPDIR/d"
  mkdir -p "$d"
  # On Ctrl-C the terminal sends SIGINT to the script, make and tee. The recipe sends it to
  # the script (the parent of make) and its children, not to bats.
  printf 'worktree-setup:\n\t@s=$$(ps -o ppid= -p $$PPID); pkill -INT -P $$s; kill -INT $$s; sleep 5\n' >"$d/Makefile"
  run bash "$SKILL_DIR/worktree-setup.sh" "$d" "$BATS_TEST_TMPDIR/s.log" -- echo next
  [ "${lines[-1]}" = next ]
}

@test "worktree-setup.sh runs make, keeps its output, then runs the command" {
  d="$BATS_TEST_TMPDIR/d"
  mkdir -p "$d"
  printf 'worktree-setup:\n\t@echo deps ok\n' >"$d/Makefile"
  run bash "$SKILL_DIR/worktree-setup.sh" "$d" "$BATS_TEST_TMPDIR/s.log" -- echo next
  [ "$status" -eq 0 ]
  [[ "$output" == *"deps ok"* ]]
  [ "${lines[-1]}" = next ]
  grep -q 'deps ok' "$BATS_TEST_TMPDIR/s.log"
  [ "$(tail -n 1 "$BATS_TEST_TMPDIR/s.log")" = "worktree-setup: exit 0" ]
}

@test "worktree-setup.sh runs the command when make fails" {
  d="$BATS_TEST_TMPDIR/d"
  mkdir -p "$d"
  printf 'worktree-setup:\n\t@echo broken; exit 3\n' >"$d/Makefile"
  run bash "$SKILL_DIR/worktree-setup.sh" "$d" "$BATS_TEST_TMPDIR/s.log" -- echo next
  [ "$status" -eq 0 ]
  [ "${lines[-1]}" = next ]
  [ "$(tail -n 1 "$BATS_TEST_TMPDIR/s.log")" = "worktree-setup: exit 2" ]
}

# A follow-up from the session of an old worker: start --from.

OLD=9a1b2c3d-1111-4222-8333-444455556666

# approve_start [SESSION] [REPO]: the mark that report makes for an approved: line of a
# start in REPO from a yes typed in SESSION.
approve_start() {
  local key="${1:-$OLD}-${2:-$REPO}" mark
  mark="$XDG_STATE_HOME/board-orchestrator-hc/approved/${key//[^A-Za-z0-9._-]/_}"
  mkdir -p "$mark"
  printf '%s\t%s\n' "${1:-$OLD}" "${2:-$REPO}" >"$mark/start"
}

# old_session [nolabel]: the transcript of OLD, with the question of the old worker and the
# yes of the user, the approval of that yes, and a workers line for OLD with the slug
# old-card (none with nolabel).
old_session() {
  local t="$HOME/.claude/projects/-old/$OLD.jsonl"
  mkdir -p "$(dirname "$t")"
  jq -cn --arg t "Start a worker in $REPO for Fix login?" '{type: "assistant", isSidechain: false,
    message: {role: "assistant", content: [{type: "text", text: $t}]}}' >"$t"
  jq -cn '{type: "user", isSidechain: false, message: {role: "user", content: "yes"},
    origin: {kind: "human"}, promptSource: "typed"}' >>"$t"
  approve_start
  [ "${1:-}" = nolabel ] && return 0
  mkdir -p "$XDG_STATE_HOME/board-orchestrator-hc"
  printf 'block:old\ttask\tgarden\t%s\t%s\t%s\told-card\n' "$XDG_STATE_HOME/board-orchestrator-hc/old-card-1.md" \
    "$OLD" "$REPO" >>"$XDG_STATE_HOME/board-orchestrator-hc/workers"
}

start_from() {
  run --separate-stderr bash "$SKILL_DIR/dispatch.sh" start "${1:-task}" "$REPO" "Fix login" \
    "$BATS_TEST_TMPDIR/p.md" --from "${2:-$OLD}"
}

# fork_index: the index in RUN_ARGS of the fork-compact.sh command, else -1.
fork_index() {
  local i
  for i in "${!RUN_ARGS[@]}"; do
    [ "${RUN_ARGS[$i]}" != "$SKILL_DIR/fork-compact.sh" ] || { echo "$i"; return 0; }
  done
  echo -1
}

@test "start --from puts fork-compact.sh after the worktree setup and before claude" {
  with_setup_target
  old_session
  start_from
  [ "$status" -eq 0 ]
  report=$(sed -n 2p <<<"$output")
  rex_args window-new
  s=$(setup_index) f=$(fork_index)
  [ "$s" -ge 0 ]
  [ "$f" -eq $((s + 4)) ]
  [ "${RUN_ARGS[$((f + 1))]}" = "$OLD" ]
  [ "${RUN_ARGS[$((f + 2))]}" = "$(arg_after --session-id)" ]
  [ "${RUN_ARGS[$((f + 3))]}" = "${report%.md}-fork-compact.log" ]
  [ "${RUN_ARGS[$((f + 4))]}" = "Fix login" ]
  [ "${RUN_ARGS[$((f + 5))]}" = -- ]
  [ "${RUN_ARGS[$((f + 6))]}" = claude ]
}

@test "start --from without a setup still forks" {
  old_session
  start
  [ "$status" -eq 0 ]
  end_workers
  start_from
  [ "$status" -eq 0 ]
  rex_args window-new 2
  [ "$(setup_index)" = -1 ]
  f=$(fork_index)
  [ "$f" -ge 0 ]
  [ "${RUN_ARGS[$((f + 6))]}" = claude ]
}

@test "start --from tells the worker about the fork" {
  old_session
  start_from
  [ "$status" -eq 0 ]
  report=$(sed -n 2p <<<"$output")
  rex_args window-new
  [[ "${RUN_ARGS[-1]}" == *"Your terminal tried to start you from a compacted copy of the session of the worker of old-card, with the focus \"Fix login\". Its log is in ${report%.md}-fork-compact.log."* ]]
  [[ "${RUN_ARGS[-1]}" == *"Do not continue the old card."* ]]
}

@test "start --from names the session when the old worker has no record" {
  old_session nolabel
  start_from
  [ "$status" -eq 0 ]
  rex_args window-new
  [[ "${RUN_ARGS[-1]}" == *"the session of the worker of $OLD, with the focus"* ]]
}

@test "start --from with no transcript starts fresh" {
  approve_start
  start_from
  [ "$status" -eq 0 ]
  [ "$stderr" = "dispatch: no transcript of the session $OLD: the worker starts fresh." ]
  rex_args window-new
  [ "$(fork_index)" = -1 ]
  [[ "${RUN_ARGS[-1]}" != *"compacted copy"* ]]
}

@test "start --from with no approved start from the session is refused" {
  old_session
  rm -r "$XDG_STATE_HOME/board-orchestrator-hc/approved"
  start_from
  [ "$status" -eq 2 ]
  [ "$stderr" = "dispatch: no approved start in $REPO from the session $OLD: only an approved: line of report gives --from, once. Start it with no --from." ]
  [ ! -e "$FAKE_DIR/rex/rex-window-new-1.args" ]
}

@test "start --from with an approved start from the session for another repo is refused" {
  old_session
  rm -r "$XDG_STATE_HOME/board-orchestrator-hc/approved"
  mkdir -p "$BATS_TEST_TMPDIR/other"
  approve_start "$OLD" "$BATS_TEST_TMPDIR/other"
  start_from
  [ "$status" -eq 2 ]
  [ ! -e "$FAKE_DIR/rex/rex-window-new-1.args" ]
}

@test "start --from runs after the approved: line of report" {
  old_session
  rm -r "$XDG_STATE_HOME/board-orchestrator-hc/approved"
  report="$XDG_STATE_HOME/board-orchestrator-hc/old-card-1.md"
  printf '%s\n' 'RESULT: DONE' '## Result' 'Done.' '' '## Vault changes' \
    '1. New task: Fix login, project repo, 🟢.' >"$report"
  run --separate-stderr bash "$SKILL_DIR/dispatch.sh" report "$report"
  [ "$status" -eq 0 ]
  [[ "$output" == *"approved: policy=ask repo=$REPO from=$OLD title=Fix login"* ]]
  start_from
  [ "$status" -eq 0 ]
  rex_args window-new
  [ "$(fork_index)" -ge 0 ]
}

@test "a yes gives one start --from" {
  old_session
  start_from
  [ "$status" -eq 0 ]
  start_from
  [ "$status" -eq 2 ]
  [ "$stderr" = "dispatch: no approved start in $REPO from the session $OLD: only an approved: line of report gives --from, once. Start it with no --from." ]
  [ ! -e "$FAKE_DIR/rex/rex-window-new-2.args" ]
}

@test "start --from that rex did not start keeps the approval" {
  old_session
  export FAKE_REX_WINDOW_FAIL=1
  start_from
  [ "$status" -eq 1 ]
  [ -f "$(ls "$XDG_STATE_HOME"/board-orchestrator-hc/approved/*/start)" ]
}

@test "start --from that stops before the worker keeps the approval" {
  old_session
  rm "$REPO/.claude/settings.local.json"
  start_from
  [ "$status" -eq 2 ]
  [[ "$stderr" == *"no push policy"* ]]
  [ -f "$(ls "$XDG_STATE_HOME"/board-orchestrator-hc/approved/*/start)" ]
}

@test "start --from with auto mode is a usage error" {
  old_session
  mkdir -p "$REPO/.claude"
  printf '{"permissions":{"allow":["Bash(make test)"]}}\n' >"$REPO/.claude/settings.readonly.json"
  start_from auto
  [ "$status" -eq 2 ]
}

@test "start --from with a bad session ID is a usage error" {
  start_from task '../x'
  [ "$status" -eq 2 ]
  [ ! -e "$FAKE_DIR/rex/rex-window-new-1.args" ]
}

@test "a yes that the fork copied gives no second approved line, and a new yes does" {
  old_session
  start_from
  [ "$status" -eq 0 ]
  report=$(sed -n 2p <<<"$output")
  rex_args window-new
  new=$(arg_after --session-id)
  mkdir -p "$HOME/.claude/projects/-wt"
  cp "$HOME/.claude/projects/-old/$OLD.jsonl" "$HOME/.claude/projects/-wt/$new.jsonl"
  # fork-compact.sh keeps the line count of the copy.
  mkdir -p "$XDG_STATE_HOME/board-orchestrator-hc/forks"
  wc -l <"$HOME/.claude/projects/-wt/$new.jsonl" | tr -d ' ' >"$XDG_STATE_HOME/board-orchestrator-hc/forks/$new.lines"
  printf '%s\n' 'RESULT: DONE' '## Result' 'Done.' '' '## Vault changes' \
    '1. New task: Fix login, project repo, 🟢.' >"$report"
  run --separate-stderr bash "$SKILL_DIR/dispatch.sh" report "$report"
  [ "$status" -eq 0 ]
  [[ "$output" != *"approved: "* ]]
  # A yes after the fork, typed in the new worker, counts.
  jq -cn --arg t "Start a worker in $REPO for Fix login?" '{type: "assistant", isSidechain: false,
    message: {role: "assistant", content: [{type: "text", text: $t}]}}' >>"$HOME/.claude/projects/-wt/$new.jsonl"
  jq -cn '{type: "user", isSidechain: false, message: {role: "user", content: "yes"},
    origin: {kind: "human"}, promptSource: "typed"}' >>"$HOME/.claude/projects/-wt/$new.jsonl"
  run --separate-stderr bash "$SKILL_DIR/dispatch.sh" report "$report"
  [[ "$output" == *"approved: policy=ask repo=$REPO from=$new title=Fix login"* ]]
}

@test "start task refuses a second worker in the worktree of a live worker of the card" {
  start
  [ "$status" -eq 0 ]
  first=$(sed -n 3p <<<"$output")
  run --separate-stderr bash "$SKILL_DIR/dispatch.sh" start task "$REPO" "Fix login" "$BATS_TEST_TMPDIR/p.md"
  [ "$status" -eq 2 ]
  [[ "$stderr" == *"the worker $first still works on Fix login."* ]]
  [ ! -f "$FAKE_DIR/rex/rex-window-new-2.args" ]
  [ "$(wc -l <"$XDG_STATE_HOME/board-orchestrator-hc/workers")" -eq 1 ]
}

@test "start task refuses a second worker when only the Rex record names the live worker of the card" {
  start
  [ "$status" -eq 0 ]
  first=$(sed -n 3p <<<"$output")
  : >"$XDG_STATE_HOME/board-orchestrator-hc/workers"
  run --separate-stderr bash "$SKILL_DIR/dispatch.sh" start task "$REPO" "Fix login" "$BATS_TEST_TMPDIR/p.md"
  [ "$status" -eq 2 ]
  [[ "$stderr" == *"the worker $first still works on Fix login"* ]]
  [ ! -f "$FAKE_DIR/rex/rex-window-new-2.args" ]
}

@test "start task refuses a second worker in the worktree of a live worker whose record has another slug" {
  start
  [ "$status" -eq 0 ]
  first=$(sed -n 1p <<<"$output")
  rec="$XDG_STATE_HOME/board-orchestrator-hc/rex/$first.json"
  jq -c '.slug = "other" | .name = "other"' "$rec" >"$rec.new" && mv "$rec.new" "$rec"
  run --separate-stderr bash "$SKILL_DIR/dispatch.sh" start task "$REPO" "Fix login" "$BATS_TEST_TMPDIR/p.md"
  [ "$status" -eq 2 ]
  [[ "$stderr" == *"the worker ${first: -8} still works on Fix login in $WT."* ]]
}

@test "start task gives a card a new worker while the worker of the card with the next slug runs" {
  start task "$REPO" "$FORM"
  form=$(sed -n 1p <<<"$output")
  start task "$REPO" "$PAGE"
  [ "$status" -eq 0 ]
  cp "$SKILL_DIR/test/fixtures/rex/process-shell.json" "$FAKE_DIR/rex/process-$form.json"
  start task "$REPO" "$FORM"
  [ "$status" -eq 0 ]
  rex_args window-new 3
  [ "$(arg_after --cwd)" = "$WTS/repo/fix-login-bug-in-the-signup" ]
}
