#!/usr/bin/env bash
# A GET of the GitHub API for a worker that only reads (a triage or read worker).
#   gh-get.sh PATH [--jq EXPR | -q EXPR] [--paginate] [--slurp]
# PATH is an API path with an optional query, for example repos/OWNER/REPO/pulls/12/comments.
# A permission rule cannot make gh api read only: a field, an input or a method option
# makes it write, and a shell can quote an option so that no rule sees it. So the worker
# gets an allow rule for this script, which fixes the method and refuses each other option.
# A URL with a host is refused: gh api would send it the request.
# Exit 2: a wrong use. Else the exit code of gh.
set -euo pipefail

usage() {
  printf 'usage: gh-get.sh PATH [--jq EXPR | -q EXPR] [--paginate] [--slurp]\n' >&2
  exit 2
}

path="" opts=()
while [ $# -gt 0 ]; do
  case $1 in
    --jq | -q)
      [ $# -ge 2 ] || usage
      # One argument, so that gh cannot read EXPR as an option.
      opts+=("--jq=$2")
      shift 2
      ;;
    --paginate | --slurp)
      opts+=("$1")
      shift
      ;;
    -*) usage ;;
    *)
      [ -z "$path" ] || usage
      path=$1
      shift
      ;;
  esac
done
case $path in '' | *://*) usage ;; esac
exec gh api --method GET ${opts[@]+"${opts[@]}"} -- "$path"
