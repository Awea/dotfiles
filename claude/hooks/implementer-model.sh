#!/usr/bin/env bash
# PreToolUse hook (Agent): an implementation subagent runs on Sonnet. In 3 board sessions
# the main agent passed model "opus" to each superpowers implementer and fix wave, because
# the Model Selection of subagent-driven-development asks for the most capable model on
# multi-file work. Those subagents cost $358.
#
# The hook refuses an Agent call with an Opus or Fable model when the call is an
# implementer: its description has an implement or fix word (implement, fix, apply,
# address...), its effort is low (the CLAUDE.md effort of an implementer), or its prompt
# starts like the superpowers implementer template ("You are implementing"). It leaves a
# review to review-agent-type.sh, so a call never gets 2 refusals with other advice. A call with
# no model runs on CLAUDE_CODE_SUBAGENT_MODEL, so it passes. The Explore, Plan, reviewer
# and claude-code-guide types do not write code, and a fork ignores the model: they pass.
# Exit 2 refuses the call and tells the model to use Sonnet.
# Runs on Linux and macOS (bash 3.2, POSIX grep -E).
set -uo pipefail

command -v jq >/dev/null 2>&1 || exit 0
input=$(cat)
tool=$(jq -r '.tool_name // ""' <<<"$input" 2>/dev/null) || exit 0
case "$tool" in Agent | Task) ;; *) exit 0 ;; esac

model=$(jq -r '.tool_input.model // ""' <<<"$input" | tr '[:upper:]' '[:lower:]')
case "$model" in *opus* | *fable*) ;; *) exit 0 ;; esac
type=$(jq -r '.tool_input.subagent_type // "general-purpose"' <<<"$input")
case "$type" in Explore | Plan | reviewer | claude-code-guide | fork) exit 0 ;; esac

description=$(jq -r '.tool_input.description // ""' <<<"$input" | tr '[:upper:]' '[:lower:]')
effort=$(jq -r '.tool_input.effort // ""' <<<"$input")
prompt_start=$(jq -r '.tool_input.prompt // "" | .[0:200]' <<<"$input" | tr '[:upper:]' '[:lower:]')

has() { printf '%s\n' "$description" | grep -Eq "$1"; }
word='(^|[^[:alnum:]])'
end='([^[:alnum:]]|$)'
review="(re-?)?review(s|ing)?$end"
# The fix words of review-agent-type.sh, and the same words with their other forms.
fixes='fix|fixes|fixing|fixed|apply|applying|address|addressing|implement|rebase|resolve|resolves|resolving|handle|handling|respond|responding'
implements='implement|implements|implementing|implemented|implementation|fix|fixes|fixing|fixed|apply|applying|applied|address|addressing|addressed|rebase|resolve|resolves|resolving|handle|handling|respond|responding'

# A review is not an implementer. review-agent-type.sh refuses a review with a type other
# than reviewer: a code-reviewer type, a description that starts with review, or one with
# the word review and no fix word of its list. "<word> review of" is a review too, when
# that word is not a fix word ("Fable review of cost-fix commits"). "Final review fix wave" and
# "Fix review of tasks 3-4" are implementers.
case "$type" in *code-reviewer) exit 0 ;; esac
if has "^[^[:alnum:]]*$review" || { has "$word$review" && ! has "$word($fixes)$end"; } ||
  { has "^[^[:alnum:]]*([[:alnum:]-]+ )?review of$end" && ! has "^[^[:alnum:]]*($implements)$end"; }; then
  exit 0
fi

if has "$word($implements)$end" || [ "$effort" = low ] ||
  printf '%s\n' "$prompt_start" | grep -Eq '^[[:space:]]*you are implementing'; then
  printf 'implementer-model: an implementation subagent runs on Sonnet, not "%s". Pass model "sonnet" and effort "low", or leave out the model. When Sonnet is stuck on a task, do the task in the main agent. When the subagent only searches, use the Explore type.\n' "$model" >&2
  exit 2
fi
exit 0
