#!/usr/bin/env bash
# PreToolUse hook (Bash) of the board orchestrator on Renux. A worker of a board must
# not change the Renux window: the user sees only what the orchestrator shows.
# A worker can start other agents (a subagent, or a claude in another terminal), for
# example for an independent review. Exit 2 blocks the call.
#
# In each repo, the hook checks each git push of a worker: a review in the session saw
# the changes of the branch. The check fails when no reviewer agent ran in the session,
# when the branch changed after the last review, or when the same call makes a commit
# before the push. A review is a reviewer agent call, or a SendMessage call to a reviewer
# agent. The check adds no question for the user: the push policy decides when the user
# answers. When the push asks the user (the ask policy), the question also tells the
# review reason, and the yes lets the push run. Else the hook refuses the push and tells
# the worker how to get the review. A branch delete has no review check.
set -uo pipefail
# Decide only on Renux (REX_BLOCK set): the role is in the env of the pane. The hook never
# reads a record and never calls rex, so that it stays fast when Rex is slow.
if [ -z "${REX_BLOCK:-}" ] || [ -z "${BOARD:-}" ] || [ "${BOARD_ROLE:-}" != worker ]; then
  exit 0
fi
hooks=$(dirname "$(readlink -f "$0")")
# shellcheck source=SCRIPTDIR/../lib.sh
source "$hooks/../lib.sh"

input=$(cat)
command=$(jq -r '.tool_input.command // empty' 2>/dev/null <<<"$input") || exit 0
[ -n "$command" ] || exit 0

# block REASON [HINT]: refuse the call. HINT is a line that tells the allowed way.
block() {
  printf 'board-orchestrator: a board worker cannot %s. Write it in the report: the orchestrator does it.\n' "$1" >&2
  [ -z "${2:-}" ] || printf 'board-orchestrator: %s\n' "$2" >&2
  exit 2
}

# review_reason: the reason of the review question, empty when the push needs no review.
# review_fix: the text for the worker when the hook refuses the push for the review.
# policy: the push policy of the repo, empty before the hook reads it.
review_reason="" review_fix="" policy=""
review_tail="When the user wants the push with no review, give the user the push command to run."

# decide ask|deny REASON: the permission decision for the call.
decide() {
  local d=$1 r=$2
  jq -cn --arg d "$d" --arg r "board-orchestrator: $r" \
    '{hookSpecificOutput: {hookEventName: "PreToolUse", permissionDecision: $d, permissionDecisionReason: $r}}'
  exit 0
}

# delete_only WORD...: exit 0 when the words after "push" only delete branches: an
# option --delete or -d, or only :DST refspecs after the remote.
delete_only() {
  local w n=0 refs=0 dels=0
  for w in "$@"; do
    case "$w" in
      --delete | -d) return 0 ;;
      -*) ;;
      *)
        n=$((n + 1))
        [ "$n" -gt 1 ] || continue
        refs=$((refs + 1))
        [[ "$w" != :* ]] || dels=$((dels + 1))
        ;;
    esac
  done
  [ "$refs" -gt 0 ] && [ "$refs" -eq "$dels" ]
}

# The scan of the command in hooks/scan.awk (bash reads a big command too slowly). It
# follows the quotes of the shell, and blocks a rex call that changes the Renux window.
# A command with no rex, after quote removal, needs no scan. An awk error lets the
# command run, as an unreadable call does.
plain=${command//[\"\'\\]/}
if [[ "$plain" == *rex* ]]; then
  sessfree=""
  # shellcheck disable=SC2016 # the text of the command, not expanded
  rest=${command//\$REX_SESSION/}
  [[ "$rest" == *REX_SESSION* ]] || sessfree=1
  # The Bash tool runs the command with the shell of the user.
  zsh=""
  [ "${SHELL##*/}" != zsh ] || zsh=1
  reason=$(LC_ALL=C awk -v sess="${REX_SESSION:-}" -v sessfree="$sessfree" -v zsh="$zsh" -f "$hooks/scan.awk" <<<"$command" 2>/dev/null) || reason=""
  if [ -n "$reason" ]; then
    # A rex run with --split wants a pane: rex-pane open shows a file in one. A rex run
    # with no --split wants a job tab: it gets no hint.
    hint=""
    if [[ "$reason" == *"(rex run)" ]] && [[ "$command" == *--split* ]]; then
      hint="To show a file to the user in a pane on the right, run ~/.bin/rex-pane open PATH [LINE]."
    fi
    block "$reason" "$hint"
  fi
fi

# pass: end the hook with no decision. With a review reason, the ask policy gets the
# review question, and another policy refuses the push with the text for the worker. The
# deny policy needs no review: its rule refuses the push.
pass() {
  local r=$review_reason
  [ -n "$r" ] || exit 0
  [ "$policy" != deny ] || exit 0
  [ "$policy" != ask ] || decide ask "$r"
  decide deny "$review_fix $review_tail"
}

# dir_of BASE TARGET: the folder TARGET of a cd or a -C, from the folder BASE. The hook
# removes the quotes around TARGET and reads ~ as HOME. Empty when BASE is empty, or when
# TARGET has a variable, a quote or another shell mark: the hook cannot read the folder.
dir_of() {
  local base=$1 t=$2
  if [[ "$t" =~ ^\"([^\"]*)\"$ ]] || [[ "$t" =~ ^\'([^\']*)\'$ ]]; then t=${BASH_REMATCH[1]}; fi
  # shellcheck disable=SC2088 # the text of the command: the hook expands the tilde
  case "$t" in
    "~") t=$HOME ;;
    "~/"*) t=$HOME/${t#"~/"} ;;
  esac
  if [ -z "$base" ] || [ -z "$t" ] || [[ "$t" == *[\$\`\"\'\\]* ]]; then
    printf '\n'
    return
  fi
  [[ "$t" == /* ]] || t="$base/$t"
  printf '%s\n' "$t"
}

# Each part of the command between ; & | and newlines. review: a push that needs a review.
# For the review check of the first push:
# - rdir: its folder, from the cwd, the cd parts before it and its -C options. Empty when
#   the hook cannot read it.
# - made: a part before it makes a commit, which no review saw.
# - pushargs: its words after "push".
rdir=$(jq -r '.cwd // empty' <<<"$input")
[ -n "$rdir" ] || rdir=$PWD
push="" review="" made="" pushargs=()
gitre='(^|[[:space:]])git(([[:space:]]+-[^[:space:]]+([[:space:]]+[^-[:space:]][^[:space:]]*)?)*)[[:space:]]+'
while IFS= read -r part; do
  # A git push, also after git options.
  if [[ "$part" =~ ${gitre}push([[:space:]]|$) ]]; then
    after=${part#*"${BASH_REMATCH[0]}"}
    read -ra args <<<"$after"
    if [ -z "$push" ]; then
      pushargs=(${args[@]+"${args[@]}"})
      read -ra opts <<<"${BASH_REMATCH[2]}"
      for ((j = 0; j < ${#opts[@]}; j++)); do
        case "${opts[$j]}" in
          -C)
            j=$((j + 1))
            rdir=$(dir_of "$rdir" "${opts[$j]:-}")
            ;;
          --git-dir* | --work-tree* | --namespace*) rdir="" ;;
        esac
      done
    fi
    push=1
    delete_only ${args[@]+"${args[@]}"} || review=1
  elif [ -z "$push" ]; then
    if [[ "$part" =~ ^[[:space:]]*cd[[:space:]]+([^[:space:]]+)[[:space:]]*$ ]]; then
      rdir=$(dir_of "$rdir" "${BASH_REMATCH[1]}")
    fi
    [[ ! "$part" =~ ${gitre}(commit|merge|cherry-pick|revert|am)([[:space:]]|$) ]] || made=1
  fi
done < <(tr ';&|' '\n' <<<"$command")
[ -n "$push" ] || exit 0

# changes REV: one ID of the changes of the branch at REV: a checksum of the diff from
# the default branch of origin, with no line numbers and no blob IDs, so that a squash or
# a clean rebase keeps the ID. The diff keeps the whitespace, the modes and the binary
# content. With no default branch, the tree of REV. Uses the git command in rg.
changes() {
  local base
  if [ -n "$default_ref" ] && base=$("${rg[@]}" merge-base "$1" "$default_ref" 2>/dev/null); then
    "${rg[@]}" diff --no-ext-diff --no-color --no-textconv --binary "$base" "$1" 2>/dev/null |
      sed -e '/^index /d' -e 's/^@@ [^@]* @@/@@/' | cksum
  else
    "${rg[@]}" rev-parse -q --verify "$1^{tree}"
  fi
}

# reviewed DIR EPOCH: exit 0 when the changes of the pushed branch in DIR are equal to its
# changes at EPOCH, the time of the last review, from its reflog. The pushed branch is
# the local branch of the first refspec, else HEAD. A commit up to 30 s after the review
# call ran in the same batch of calls, so the review saw it. Exit 1 when the changes
# differ, or when the reflog has no entry at EPOCH. Exit 2 when DIR is not a repo.
reviewed() {
  local old new ref=HEAD src w n=0 at=$(($2 + 30))
  [ -n "$1" ] || return 2
  rg=(git -C "$1")
  "${rg[@]}" rev-parse -q --verify HEAD >/dev/null 2>&1 || return 2
  for w in ${pushargs[@]+"${pushargs[@]}"}; do
    case "$w" in -*) continue ;; esac
    n=$((n + 1))
    [ "$n" -eq 2 ] || continue
    src=${w#+}
    src=${src%%:*}
    if [ -n "$src" ] && "${rg[@]}" rev-parse -q --verify "refs/heads/$src" >/dev/null 2>&1; then
      ref=refs/heads/$src
    fi
    break
  done
  new=$("${rg[@]}" rev-parse -q --verify "$ref" 2>/dev/null) || return 1
  old=$("${rg[@]}" log -g --date=unix --format='%gd %H' "$ref" 2>/dev/null |
    awk -v t="$at" '{ s = $1; sub(/.*@\{/, "", s); gsub(/[^0-9]/, "", s); if (s != "" && s + 0 <= t) { print $2; exit } }')
  [ -n "$old" ] || return 1
  [ "$old" != "$new" ] || return 0
  default_ref=$("${rg[@]}" symbolic-ref -q refs/remotes/origin/HEAD 2>/dev/null) || default_ref=""
  for w in refs/remotes/origin/main refs/remotes/origin/master; do
    [ -z "$default_ref" ] || break
    "${rg[@]}" rev-parse -q --verify "$w" >/dev/null 2>&1 && default_ref=$w
  done
  [ "$(changes "$old")" = "$(changes "$new")" ]
}

# The review: the time of the last review in the transcript of the session. A reviewer
# Agent call is a review. A SendMessage call to the agent ID (from the call result) or to
# the name of a reviewer is a review too: the review loop sends the new commits to the
# same reviewer. A line that is not JSON does not count. With no transcript, the hook
# does not check. The copy of an old session at the top of a fork (fork-compact.sh) does
# not count.
transcript=$(jq -r '.transcript_path // empty' <<<"$input")
if [ -n "$review" ] && [ -n "$transcript" ]; then
  skip=$(fork_lines "$(basename "$transcript" .jsonl)")
  last=$( (tail -n +"$((skip + 1))" "$transcript" 2>/dev/null |
    grep -E '"subagent_type":"reviewer"|"agentId"|"name":"SendMessage"' || true) | jq -Rrn '
    def at: try ((.timestamp // null) | if . == null then "now" else sub("\\.[0-9]+Z$"; "Z") | fromdateiso8601 | floor end) catch null;
    reduce (inputs | fromjson? | objects) as $l ({ids: {}, agents: {}, t: null};
      if $l.type == "assistant" then
        reduce ($l.message.content[]? | objects | select(.type == "tool_use")) as $u (.;
          if ($u.name == "Agent" or $u.name == "Task") and $u.input.subagent_type? == "reviewer" then
            .ids[$u.id // ""] = true | .t = (($l | at) // .t)
            | if ($u.input.name? | type) == "string" then .agents[$u.input.name] = true else . end
          elif $u.name == "SendMessage" and (.agents[($u.input.to? // "") | tostring] // false) then
            .t = (($l | at) // .t)
          else . end)
      elif $l.type == "user" and ($l.toolUseResult | type) == "object"
        and ($l.toolUseResult.agentId | type) == "string" then
        .ids as $ids
        | if any($l.message.content[]? | objects; .type == "tool_result" and ($ids[.tool_use_id // ""] // false))
          then .agents[$l.toolUseResult.agentId] = true else . end
      else . end)
    | .t // "none"' 2>/dev/null) || last=none
  [ "$last" != now ] || last=$(date +%s)
  if ! [[ "$last" =~ ^[0-9]+$ ]]; then
    review_reason="no reviewer agent ran in this session. Yes pushes with no agent review."
    review_fix="no reviewer agent ran in this session. Start the reviewer agent (subagent_type reviewer) on the commit range of the branch, with the goal. Wait for its answer, then run the push again in a call of its own."
  elif [ -n "$made" ]; then
    review_reason="the call makes a commit before the push, and no review saw it. Yes pushes it with no agent review."
    review_fix="the call makes a commit before the push, and no review saw it. Make the commit in a call of its own. Send the new commit range to the same reviewer with SendMessage, or start a new reviewer on it. Wait for its answer, then run the push again in a call of its own."
  else
    reviewed "$rdir" "$last"
    case $? in
      0) ;;
      2)
        review_reason="the hook cannot find the repo of the push, so it cannot check the review. Yes pushes with no check."
        review_fix="the hook cannot find the repo of the push, so it cannot check the review. Run the push from the folder of the repo, or with git -C and a plain folder: no variable, no quote, and no --git-dir or --work-tree."
        ;;
      *)
        review_reason="the branch changed after the last review in this session. Yes pushes the new commits with no agent review."
        review_fix="the branch changed after the last review in this session. Send the commit range that no review saw to the same reviewer with SendMessage, or start a new reviewer on it. Wait for its answer, then run the push again in a call of its own."
        ;;
    esac
  fi
fi

# A push that needs no review gets no decision.
[ -n "$review_reason" ] || exit 0

# The policy of the folder of the push, or of a parent folder up to the top of the repo:
# the card folder can be a sub-folder. With no folder of the push, the cwd of the call.
dir=$rdir
[ -n "$dir" ] || dir=$(jq -r '.cwd // empty' <<<"$input")
[ -n "$dir" ] || dir=$PWD
top=$(git -C "$dir" rev-parse --show-toplevel 2>/dev/null) || pass

at=$(cd -- "$dir" 2>/dev/null && pwd -P) || at=$top
top=$(cd -- "$top" && pwd -P)
while :; do
  policy=$( (push_policy "$at") 2>/dev/null) || { policy=""; pass; }
  if [ "$policy" != missing ] || [ "$at" = "$top" ] || [ "$at" = / ]; then break; fi
  at=$(dirname "$at")
done
pass
