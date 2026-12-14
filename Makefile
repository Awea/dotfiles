# Find all the files/folders ending with .symlink
files_to_symlink := $(shell find . -name '*.symlink')
# Extract just the name.symlink from the previous list
symlinks := $(patsubst %.symlink, %, $(shell basename -a $(files_to_symlink)))
# Generate the complete list of symlink target we need
symlink_paths := $(addprefix $(HOME)/., $(symlinks))

# VPATH tells Make to search this list of folders when using the % pattern
# Documentation: https://www.gnu.org/software/make/manual/html_node/General-Search.html
VPATH = $(shell dirname $(files_to_symlink))

# Sublime Text/Merge keep their user packages in ~/Library on macOS
ifeq ($(shell uname),Darwin)
os := macos
sublime_links := sublime-links
# Antibody is archived and gone from Homebrew; antidote reads the same plugin list
bundle_plugins := zsh -c 'source $$(brew --prefix antidote)/share/antidote/antidote.zsh && antidote bundle'
else
os := linux
sublime_links := $(HOME)/.config/sublime-merge/Packages/User $(HOME)/.config/sublime-text/Packages/User
bundle_plugins := antibody bundle
endif

# The pre-push hook that refuses a push of a private name (git/hooks/pre-push), in the
# hooks folder of the main checkout, so that it also checks the pushes of each worktree.
git_common := $(abspath $(shell git rev-parse --git-common-dir 2>/dev/null))
git_pre_push := $(if $(git_common),$(git_common)/hooks/pre-push)

## Create symbolic links for files/folders with a .symlink suffix
.PHONY: links
links: $(symlink_paths) $(sublime_links) antibody/zsh_plugins.sh $(HOME)/.config/direnv $(HOME)/.config/nix config/nix/os.conf $(HOME)/.config/zed/settings.json $(HOME)/.config/zed/keymap.json $(HOME)/.config/fresh/config.json $(HOME)/.config/fresh/themes/herdr-graphite.json $(HOME)/.config/leaf/config.toml $(HOME)/.claude/CLAUDE.md $(HOME)/.claude/rules/elixir.md $(HOME)/.claude/settings.json $(HOME)/.claude/statusline.sh $(HOME)/.claude/agents/reviewer.md $(HOME)/.claude/hooks/plugin-skill-overrides.sh $(HOME)/.claude/hooks/when-free-guard.py $(HOME)/.claude/hooks/superpowers-commit-guard.py $(HOME)/.claude/hooks/disk-search-guard.py $(HOME)/.claude/hooks/review-agent-type.sh $(HOME)/.claude/hooks/implementer-model.sh $(HOME)/.claude/hooks/plugin-file-overrides.sh $(HOME)/.claude/hooks/turn-status.sh $(HOME)/.claude/hooks/session-env.sh $(HOME)/.claude/hooks/settings-link-check.sh $(HOME)/.claude/hooks/tmp-link-guard.py $(HOME)/.claude/hooks/reviewr-follow.sh $(HOME)/.claude/hooks/budget-warn.sh $(HOME)/.claude/hooks/vault-name-guard.sh $(HOME)/.config/obsidian-second-brain/.env $(HOME)/.claude/plugin-overrides $(HOME)/.config/ghostty/config.ghostty $(HOME)/.config/ghostty/os.ghostty $(HOME)/.claude/skills/handoff $(HOME)/.claude/skills/ste-writing $(HOME)/.claude/skills/writing-for-agents $(HOME)/.claude/skills/retro $(HOME)/.claude/skills/grilling $(HOME)/.claude/skills/domain-modeling $(HOME)/.claude/skills/prototype $(HOME)/.claude/skills/wayfinder $(HOME)/.claude/skills/project-tool-check $(HOME)/.claude/skills/board-orchestrator $(HOME)/.claude/skills/ok $(HOME)/.claude/skills/rex-workflow $(HOME)/.claude/skills/review-loop $(HOME)/.claude/skills/live-data $(HOME)/.claude/skills/branch-review $(HOME)/.config/rex $(git_pre_push)

# Create all symlink
# Documentation: https://www.gnu.org/software/make/manual/html_node/Automatic-Variables.html#Automatic-Variables
$(HOME)/.%: %.symlink
	ln -s $(abspath $<) $@

# A plain ~/.zshenv or ~/.profile (from /etc/skel or an installer) moves to
# <file>.before-dotfiles, then the link takes its place. FORCE runs the rule also when the
# plain file is newer than the .symlink file.
$(HOME)/.zshenv $(HOME)/.profile: $(HOME)/.%: %.symlink FORCE
	@if [ -e $@ ] && [ ! -L $@ ]; then mv $@ $@.before-dotfiles; echo "$@ moved to $@.before-dotfiles"; fi
	ln -sfn $(abspath $<) $@

.PHONY: FORCE
FORCE:

# The pre-push hook of git_pre_push. The link goes to the file of the main checkout, so the
# main checkout stays on master: on a commit with no git/hooks/pre-push, git skips the check.
# A plain hook (an old Git LFS hook) moves to pre-push.before-dotfiles.
ifneq ($(git_common),)
$(git_common)/hooks/pre-push: FORCE
	@mkdir -p $(@D)
	@if [ -e $@ ] && [ ! -L $@ ]; then mv $@ $@.before-dotfiles; echo "$@ moved to $@.before-dotfiles"; fi
	ln -sfn $(dir $(git_common))git/hooks/pre-push $@
endif

$(HOME)/.config/sublime-merge/Packages/User:
	ln -s $(PWD)/sublime-merge $@

$(HOME)/.config/sublime-text/Packages/User:
	ln -s $(PWD)/sublime-text-3 $@

# macOS: the scripts replace the default User folder with a link to this repo
# They wait for the user with read, and make -j (MAKEFLAGS on macOS) gives the input
# to one job only: run all recipes one at a time.
.NOTPARALLEL:
.PHONY: sublime-links
sublime-links:
	./scripts/symlinks/sublime-merge
	./scripts/symlinks/sublime-text

# nix.conf reads os.conf: the settings of this OS only, such as auto-optimise-store.
# ~/.config/nix links to config/nix, so the link is in the repo (git-ignored).
config/nix/os.conf:
	ln -s $(os).conf $@

$(HOME)/.config/zed/settings.json:
	@mkdir -p $(dir $@)
	ln -s $(PWD)/zed/settings.json $@

$(HOME)/.config/zed/keymap.json:
	@mkdir -p $(dir $@)
	ln -s $(PWD)/zed/keymap.json $@

# Fresh, the editor of the Renux file peek: link only config.json. Fresh keeps its
# themes and plugins in the same folder. A setting changed in Fresh replaces the link
# with a file: copy that file to config/fresh, remove it and run make links again.
$(HOME)/.config/fresh/config.json:
	@mkdir -p $(dir $@)
	ln -s $(PWD)/config/fresh/config.json $@

# The herdr-graphite theme of Fresh: the terminal colors of Renux, and its selection color
$(HOME)/.config/fresh/themes/herdr-graphite.json:
	@mkdir -p $(dir $@)
	ln -s $(PWD)/config/fresh/themes/herdr-graphite.json $@

# Leaf, the markdown view of the Renux file peek. It reads ~/.config/leaf, also on macOS.
$(HOME)/.config/leaf/config.toml:
	@mkdir -p $(dir $@)
	ln -s $(PWD)/config/leaf/config.toml $@

$(HOME)/.claude/CLAUDE.md:
	@mkdir -p $(dir $@)
	ln -s $(PWD)/claude/CLAUDE.md $@

$(HOME)/.claude/rules/elixir.md:
	@mkdir -p $(dir $@)
	ln -s $(PWD)/claude/rules/elixir.md $@

# A plain ~/.claude/settings.json (a copy, or a write of Claude Code) moves to
# settings.json.before-dotfiles-<date>, then the link takes its place. FORCE runs the rule
# also when the plain file exists. A working link stays: a make in a worktree must not
# point the live settings at the worktree.
$(HOME)/.claude/settings.json: FORCE
	@mkdir -p $(dir $@)
	@if [ -e $@ ] && [ ! -L $@ ]; then b=$@.before-dotfiles-$$(date +%Y%m%d-%H%M%S); mv $@ $$b; echo "$@ moved to $$b"; fi
	@if [ ! -L $@ ] || [ ! -e $@ ]; then ln -sfn $(PWD)/claude/settings.json $@; echo "$@ links to $(PWD)/claude/settings.json"; fi

# The status line command of claude/settings.json: the context size of the session
$(HOME)/.claude/statusline.sh:
	@mkdir -p $(dir $@)
	ln -s $(PWD)/claude/statusline.sh $@

$(HOME)/.claude/agents/reviewer.md:
	@mkdir -p $(dir $@)
	ln -s $(PWD)/claude/agents/reviewer.md $@

# A SessionStart hook: skillOverrides "user-invocable-only" for plugin entries
$(HOME)/.claude/hooks/plugin-skill-overrides.sh:
	@mkdir -p $(dir $@)
	ln -s $(PWD)/claude/hooks/plugin-skill-overrides.sh $@

# A PreToolUse hook: refuse a heavy mix build or test without when-free
$(HOME)/.claude/hooks/when-free-guard.py:
	@mkdir -p $(dir $@)
	ln -s $(PWD)/claude/hooks/when-free-guard.py $@

# A PreToolUse hook: refuse a git add or commit of a superpowers spec or plan
$(HOME)/.claude/hooks/superpowers-commit-guard.py:
	@mkdir -p $(dir $@)
	ln -s $(PWD)/claude/hooks/superpowers-commit-guard.py $@

# A PreToolUse hook: refuse a search of the whole disk
$(HOME)/.claude/hooks/disk-search-guard.py:
	@mkdir -p $(dir $@)
	ln -s $(PWD)/claude/hooks/disk-search-guard.py $@

# A PreToolUse hook: a review runs with the reviewer agent type
$(HOME)/.claude/hooks/review-agent-type.sh:
	@mkdir -p $(dir $@)
	ln -s $(PWD)/claude/hooks/review-agent-type.sh $@

# A PreToolUse hook: an implementation subagent runs on Sonnet
$(HOME)/.claude/hooks/implementer-model.sh:
	@mkdir -p $(dir $@)
	ln -s $(PWD)/claude/hooks/implementer-model.sh $@

# A SessionStart hook: copy our own versions of plugin files over the plugin cache
$(HOME)/.claude/hooks/plugin-file-overrides.sh:
	@mkdir -p $(dir $@)
	ln -s $(PWD)/claude/hooks/plugin-file-overrides.sh $@

# Stop, StopFailure, UserPromptSubmit and PreToolUse hooks: tell Rex when the turn ended
$(HOME)/.claude/hooks/turn-status.sh:
	@mkdir -p $(dir $@)
	ln -s $(PWD)/claude/hooks/turn-status.sh $@

# A SessionStart hook: give the vault path of this OS to the Bash tool of Claude Code
$(HOME)/.claude/hooks/session-env.sh:
	@mkdir -p $(dir $@)
	ln -s $(PWD)/claude/hooks/session-env.sh $@

# A SessionStart hook: warn when ~/.claude/settings.json is not the link to the dotfiles
$(HOME)/.claude/hooks/settings-link-check.sh:
	@mkdir -p $(dir $@)
	ln -s $(PWD)/claude/hooks/settings-link-check.sh $@

# A Stop hook: block a reply that links a file in /tmp, because a reboot deletes it
$(HOME)/.claude/hooks/tmp-link-guard.py:
	@mkdir -p $(dir $@)
	ln -s $(PWD)/claude/hooks/tmp-link-guard.py $@

# PostToolUse and SessionStart hooks: point ctrl+b d of Renux at the worktree of the last edit
$(HOME)/.claude/hooks/reviewr-follow.sh:
	@mkdir -p $(dir $@)
	ln -s $(PWD)/claude/hooks/reviewr-follow.sh $@

# PostToolUse hook: warn a session once at $30 and once at 150k context tokens
$(HOME)/.claude/hooks/budget-warn.sh:
	@mkdir -p $(dir $@)
	ln -s $(PWD)/claude/hooks/budget-warn.sh $@

# A PreToolUse hook: refuse a vault note name with a link or path character, or a Dev Logs subfolder
$(HOME)/.claude/hooks/vault-name-guard.sh:
	@mkdir -p $(dir $@)
	ln -s $(PWD)/claude/hooks/vault-name-guard.sh $@

# The obsidian-second-brain plugin reads the vault path in this file when its hook has no
# OBSIDIAN_VAULT_PATH, for example in a Claude that Rex started. Made once: the file can
# hold other keys of the plugin.
$(HOME)/.config/obsidian-second-brain/.env:
	@mkdir -p $(dir $@)
	. ./claude/vault-path.sh && printf 'OBSIDIAN_VAULT_PATH=%s\n' "$$OBSIDIAN_VAULT_PATH" >$@

# Our own versions of plugin files, read by the plugin-file-overrides hook
$(HOME)/.claude/plugin-overrides:
	@mkdir -p $(dir $@)
	ln -s $(PWD)/claude/plugin-overrides $@

$(HOME)/.config/ghostty/config.ghostty:
	@mkdir -p $(dir $@)
	ln -s $(PWD)/ghostty/config.ghostty $@

# config.ghostty reads os.ghostty: the settings of this OS only, such as the font size
$(HOME)/.config/ghostty/os.ghostty:
	@mkdir -p $(dir $@)
	ln -s $(PWD)/ghostty/$(os).ghostty $@

$(HOME)/.claude/skills/handoff:
	@mkdir -p $(dir $@)
	ln -s $(PWD)/claude/skills/handoff $@

$(HOME)/.claude/skills/ste-writing:
	@mkdir -p $(dir $@)
	ln -s $(PWD)/claude/skills/ste-writing $@

$(HOME)/.claude/skills/writing-for-agents:
	@mkdir -p $(dir $@)
	ln -s $(PWD)/claude/skills/writing-for-agents $@

$(HOME)/.claude/skills/retro:
	@mkdir -p $(dir $@)
	ln -s $(PWD)/claude/skills/retro $@

$(HOME)/.claude/skills/grilling:
	@mkdir -p $(dir $@)
	ln -s $(PWD)/claude/skills/grilling $@

$(HOME)/.claude/skills/domain-modeling:
	@mkdir -p $(dir $@)
	ln -s $(PWD)/claude/skills/domain-modeling $@

$(HOME)/.claude/skills/prototype:
	@mkdir -p $(dir $@)
	ln -s $(PWD)/claude/skills/prototype $@

$(HOME)/.claude/skills/wayfinder:
	@mkdir -p $(dir $@)
	ln -s $(PWD)/claude/skills/wayfinder $@

$(HOME)/.claude/skills/project-tool-check:
	@mkdir -p $(dir $@)
	ln -s $(PWD)/claude/skills/project-tool-check $@

$(HOME)/.claude/skills/ok:
	@mkdir -p $(dir $@)
	ln -s $(PWD)/claude/skills/ok $@

$(HOME)/.claude/skills/rex-workflow:
	@mkdir -p $(dir $@)
	ln -s $(PWD)/claude/skills/rex-workflow $@

$(HOME)/.claude/skills/review-loop:
	@mkdir -p $(dir $@)
	ln -s $(PWD)/claude/skills/review-loop $@

$(HOME)/.claude/skills/live-data:
	@mkdir -p $(dir $@)
	ln -s $(PWD)/claude/skills/live-data $@

$(HOME)/.claude/skills/branch-review:
	@mkdir -p $(dir $@)
	ln -s $(PWD)/claude/skills/branch-review $@

$(HOME)/.claude/skills/board-orchestrator:
	@mkdir -p $(dir $@)
	ln -s $(PWD)/claude/skills/board-orchestrator $@

## Give Renux, the Rex client, its look and keys: link the Rex config,
## link the graphite theme and set the look keys in settings.ini (Linux and macOS).
RENUX_HOME ?= $(HOME)/.config/renux
.PHONY: renux
renux: $(HOME)/.config/rex
	@mkdir -p $(RENUX_HOME)/themes
	ln -sfn $(PWD)/renux/themes/herdr-graphite $(RENUX_HOME)/themes/herdr-graphite
	renux/look.sh

$(HOME)/.config/%:
	@mkdir -p $(dir $@)
	ln -s $(PWD)/config/$* $@

antibody/zsh_plugins.sh: antibody/zsh_plugins.txt
	$(bundle_plugins) < $< > $@

## Install the vault-sync timer, disabled: vault-leader take starts it on the leader host.
## A copy, not a link: systemctl disable removes a linked unit file.
.PHONY: vault-units
vault-units:
ifeq ($(os),macos)
	@mkdir -p $(HOME)/Library/LaunchAgents
	cp system/vault-sync/fr.awea.vault-sync.plist $(HOME)/Library/LaunchAgents/
else
	@mkdir -p $(HOME)/.config/systemd/user
	cp system/vault-sync/vault-sync.service system/vault-sync/vault-sync.timer $(HOME)/.config/systemd/user/
	systemctl --user daemon-reload
endif

## Install the Alloy of the Claude usage, and start it again when the host has a push password.
## It reads ~/.config/claude-usage/push-url and push-password (server-playbooks, scripts/claude-push-password.sh).
## launchctl bootstrap fails while the old agent is still loaded: wait for its end, 10 s at most.
.PHONY: claude-usage-units
claude-usage-units:
	@mkdir -p $(HOME)/.config/claude-usage
	cp system/claude-usage/config.alloy $(HOME)/.config/claude-usage/
ifeq ($(os),macos)
	@mkdir -p $(HOME)/Library/LaunchAgents
	cp system/claude-usage/fr.awea.claude-usage-alloy.plist $(HOME)/Library/LaunchAgents/
	@dom=gui/$$(id -u); label=fr.awea.claude-usage-alloy; \
	launchctl bootout $$dom/$$label 2>/dev/null || true; \
	i=0; while launchctl print $$dom/$$label >/dev/null 2>&1 && [ $$i -lt 10 ]; do sleep 1; i=$$((i + 1)); done; \
	if [ -r $(HOME)/.config/claude-usage/push-password ]; then \
	  launchctl bootstrap $$dom $(HOME)/Library/LaunchAgents/$$label.plist; \
	else echo "claude-usage-units: no push password, the Alloy does not run"; fi
else
	@mkdir -p $(HOME)/.config/systemd/user
	cp system/claude-usage/claude-usage-alloy.service $(HOME)/.config/systemd/user/
	systemctl --user daemon-reload
	@if [ -r $(HOME)/.config/claude-usage/push-password ]; then \
	  systemctl --user enable claude-usage-alloy.service && \
	  systemctl --user restart --no-block claude-usage-alloy.service; \
	else \
	  systemctl --user disable --now claude-usage-alloy.service; \
	  echo "claude-usage-units: no push password, the Alloy does not run"; \
	fi
endif

## Run the bats tests of the board orchestrator
.PHONY: test-orchestrator
test-orchestrator:
	bats claude/skills/board-orchestrator/test

define primary
\033[38;2;166;204;112;1m$(1)\033[0m
endef

define title
\033[38;2;255;204;102m$(1)\033[0m\n
endef

.DEFAULT_GOAL := help
## List available commands
.PHONY: help
help:
	@printf "$(call primary,dotfiles)\n"
	@printf "My local configuration\n\n"
	@printf "$(call title,USAGE)"
	@printf "    make <SUBCOMMAND>\n\n"
	@printf "$(call title,SUBCOMMANDS)"
	@awk '{ \
		line = $$0; \
		while((n = index(line, "http")) > 0) { \
			if (match(line, "https?://[^ ]+")) { \
			  url = substr(line, RSTART, RLENGTH); \
			  sub(url, "\033[38;2;119;168;217m"url"\033[0m", $$0);  \
			  line = substr(line, n + RLENGTH); \
			} else {\
				break; \
			} \
		}\
		\
		if ($$0 ~ /^.PHONY: [a-zA-Z0-9_-]+$$/) { \
			helpCommand = substr($$0, index($$0, ":") + 2); \
			if (helpMessage) { \
				printf "    $(call primary,%-18s)%s\n", \
					helpCommand, helpMessage; \
				helpMessage = ""; \
			} \
		} else if ($$0 ~ /^[a-zA-Z\-\_0-9.]+:/) { \
			helpCommand = substr($$0, 0, index($$0, ":")); \
			if (helpMessage) { \
				printf "    $(call primary,%-18s)%s\n", \
					helpCommand, helpMessage; \
				helpMessage = ""; \
			} \
		} else if ($$0 ~ /^##/) { \
			if (helpMessage) { \
				helpMessage = helpMessage "\n                      " substr($$0, 3); \
			} else { \
				helpMessage = substr($$0, 3); \
			} \
		} \
	}' \
	$(MAKEFILE_LIST)
