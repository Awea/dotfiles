# shellcheck shell=bash
# The deploy policy of a repo: deny, ask or allow, from the Bash rules of its Claude
# settings. deploy-run reads it before a run with --yes, and the board orchestrator
# tells it to a worker. A repo with no rule has the ask policy: the user confirms each
# run of deploy-run in the pane below.
#
# deny: a deny rule that starts with Bash(deploy-run or Bash(~/.bin/deploy-run.
# ask: an ask rule that starts with the same text.
# allow: an allow rule that starts with Bash(deploy-run --yes or Bash(~/.bin/deploy-run --yes.
# The kinds come in this order, over the two files: the first match wins.

# deploy_policy DIR: print deny, ask or allow for the repo DIR. Exit 2 when a settings
# file of DIR is not one JSON object.
deploy_policy() {
  local dir=$1 f kind out
  local -a files=()
  for f in "$dir/.claude/settings.json" "$dir/.claude/settings.local.json"; do
    if [ ! -e "$f" ]; then
      files+=('{}')
      continue
    fi
    if ! out=$(jq -cs 'if length == 0 then {} elif length == 1 and (.[0] | type) == "object" then .[0] else error("not one object") end' "$f" 2>/dev/null) || [ -z "$out" ]; then
      printf 'deploy-policy: %s is not valid JSON.\n' "$f" >&2
      return 2
    fi
    files+=("$out")
  done
  for kind in deny ask allow; do
    for out in "${files[@]}"; do
      if [ "$(jq -r --arg k "$kind" \
        '[(.permissions | objects | .[$k]) // [] | arrays | .[] | strings
          | select(if $k == "allow"
            then startswith("Bash(deploy-run --yes") or startswith("Bash(~/.bin/deploy-run --yes")
            else startswith("Bash(deploy-run") or startswith("Bash(~/.bin/deploy-run") end)]
          | length > 0' <<<"$out")" = true ]; then
        printf '%s\n' "$kind"
        return 0
      fi
    done
  done
  printf 'ask\n'
}
