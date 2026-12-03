# shellcheck shell=bash
# Shared helpers for the board-orchestrator scripts. Source this file, do not run it.

# A hook or a script can run with a small PATH. Add the system paths for jq. On macOS,
# Homebrew puts jq and bash 5 in /opt/homebrew/bin (Apple silicon) or /usr/local/bin.
export PATH="$HOME/.local/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:${PATH:-}"

# /bin/bash on macOS is bash 3.2. When a script that sources this file runs under bash
# 3.2, run it again with the bash in PATH if that bash is newer.
# shellcheck disable=SC2016 # The other bash expands BASH_VERSINFO.
if [ "${BASH_VERSINFO[0]}" -lt 4 ] && [ "${BASH_SOURCE[1]:-}" = "$0" ] &&
  "$(command -v bash)" -c '[ "${BASH_VERSINFO[0]}" -ge 4 ]' 2>/dev/null; then
  # ${1+"$@"}: bash 3.2 with set -u stops on "$@" when there is no argument.
  exec "$(command -v bash)" "$0" ${1+"$@"}
fi

# The tests point these at fakes.
# --autostart=false: a call from a script must not start a Rex server.
# shellcheck disable=SC2034 # Used by term.sh.
REX=("${REX_BIN:-rex}" --autostart=false)

# Rex 0.1.0-preview.23 sets no REX_SESSION in a new terminal, only REX_BLOCK. The scripts
# and the Rex API still need the session ID: rex whoami gives the session of REX_BLOCK.
if [ -z "${REX_SESSION:-}" ] && [ -n "${REX_BLOCK:-}" ]; then
  REX_SESSION=$("${REX[@]}" whoami --json 2>/dev/null | jq -r '.session_id // empty' 2>/dev/null) || REX_SESSION=""
  [ -z "$REX_SESSION" ] || export REX_SESSION
fi

# The state folder: the worker and orchestrator records, and the report files.
state_dir() {
  # The folder name board-orchestrator-hc is old: it holds live state, so it stays.
  local dir="${XDG_STATE_HOME:-$HOME/.local/state}/board-orchestrator-hc"
  mkdir -p "$dir"
  printf '%s\n' "$dir"
}

# inbox_host: exit 0 when this computer reads the phone inbox. The vault syncs to each
# computer, so only one computer may read it: the file board-orchestrator/no-inbox in the
# config folder turns it off. home.nix writes that file on macOS.
inbox_host() { [ ! -e "${XDG_CONFIG_HOME:-$HOME/.config}/board-orchestrator/no-inbox" ]; }

# fork_lines_path SESSION: the file that keeps the line count of the transcript of SESSION
# right after fork-compact.sh made it. These lines are a copy of the old worker session:
# its yes words and its reviewer calls do not count for SESSION. Exit 1 for a session that
# is not a plain ID.
fork_lines_path() {
  [[ "$1" =~ ^[A-Za-z0-9_-]+$ ]] || return 1
  printf '%s/forks/%s.lines\n' "$(state_dir)" "$1"
}

# fork_lines SESSION: that line count, or 0 when SESSION is no fork.
fork_lines() {
  local f n=""
  f=$(fork_lines_path "$1") && [ -f "$f" ] && n=$(tr -dc '0-9' <"$f")
  printf '%s\n' "${n:-0}"
}

# prompt_path SESSION: the file that keeps the full first prompt of the worker SESSION
# (dispatch.sh start). After a compact, hooks/compact.sh gives the worker this path.
# Exit 1 for a session that is not a plain ID.
prompt_path() {
  [[ "$1" =~ ^[A-Za-z0-9_-]+$ ]] || return 1
  printf '%s/prompts/%s.md\n' "$(state_dir)" "$1"
}

# term_labels ADDR: the labels (a JSON object) of a live terminal. Exit 1 when the
# terminal is gone or finished.
term_labels() {
  local json
  json=$(term_get "$1") || return 1
  jq -e '.state == "live"' <<<"$json" >/dev/null 2>&1 || return 1
  jq -c '.labels // {}' <<<"$json"
}

# has_labels ADDR BOARD ROLE: exit 0 when the live terminal ADDR belongs to BOARD with
# that role. A recorded address can be gone, or can belong to another terminal now.
has_labels() {
  local labels
  labels=$(term_labels "$1") || return 1
  jq -e --arg b "$2" --arg r "$3" '.board == $b and .["board.role"] == $r' \
    <<<"$labels" >/dev/null 2>&1
}

# record_file BOARD: "ADDRESS<tab>BOARD" of the orchestrator of BOARD.
record_file() { printf '%s/orchestrator-%s\n' "$(state_dir)" "$(board_slug "$1")"; }

# orchestrator_of BOARD: the address of the live orchestrator of BOARD, or exit 1.
orchestrator_of() {
  local f addr
  f=$(record_file "$1")
  [ -f "$f" ] || return 1
  addr=$(cut -f1 "$f")
  [ -n "$addr" ] && has_labels "$addr" "$1" orchestrator || return 1
  printf '%s\n' "$addr"
}

# queue_dir BOARD: the folder of the cards that other boards sent to BOARD. Make it.
queue_dir() {
  local dir
  dir="$(state_dir)/queue/$(board_slug "$1")"
  mkdir -p "$dir"
  printf '%s\n' "$dir"
}

# board_slug NAME: a short lowercase name of a-z, 0-9 and -.
board_slug() {
  local text
  text=$(tr '[:upper:]' '[:lower:]' <<<"$1" | tr -cs 'a-z0-9' '-')
  text=$(sed 's/^[^a-z]*//; s/-*$//' <<<"$text")
  if [ "${#text}" -gt 30 ]; then
    text="${text:0:30}"
    [[ "$text" != *-* ]] || text="${text%-*}"
  fi
  printf '%s\n' "$text"
}

# new_uuid: a lowercase UUID. uuidgen prints uppercase on macOS.
new_uuid() {
  if command -v uuidgen >/dev/null 2>&1; then
    uuidgen | tr '[:upper:]' '[:lower:]'
  else
    python3 -c 'import uuid; print(uuid.uuid4())'
  fi
}

read_settings() {
  local out
  if [ ! -e "$1" ]; then
    printf '{}\n'
    return
  fi
  if ! out=$(jq -cs 'if length == 0 then {} elif length == 1 and (.[0] | type) == "object" then .[0] else error("not one object") end' "$1" 2>/dev/null) || [ -z "$out" ]; then
    printf 'dispatch: %s is not valid JSON.\n' "$1" >&2
    exit 2
  fi
  printf '%s\n' "$out"
}

# The folder of this file, with the links resolved: ~/.claude/skills/board-orchestrator is a
# link to the dotfiles.
board_lib_dir=$(cd -P "$(dirname "${BASH_SOURCE[0]}")" && pwd)

# vault_path: the vault folder, from OBSIDIAN_VAULT_PATH, else the vault folder of this OS
# (claude/vault-path.sh) when it exists. A hook of Claude Code or a Rex key can run with no
# OBSIDIAN_VAULT_PATH.
vault_path() {
  local path=${OBSIDIAN_VAULT_PATH:-}
  if [ -z "$path" ]; then
    # shellcheck source=../../vault-path.sh source-path=SCRIPTDIR
    path=$(. "$board_lib_dir/../../vault-path.sh" && printf '%s' "$OBSIDIAN_VAULT_PATH")
    [ -d "$path" ] || path=""
  fi
  [ -n "$path" ] || return 1
  printf '%s\n' "$path"
}

# Print the frontmatter value of key $1 in file $2: the text after "key:" in the block
# between the first two --- lines, trimmed, without surrounding quotes. Print nothing
# when the key is absent.
fm() {
  awk -v key="$1" '
    $0 == "---" { n++; if (n == 2) exit; next }
    n == 1 && index($0, key ":") == 1 {
      v = substr($0, length(key) + 2)
      gsub(/^[ \t]+|[ \t\r]+$/, "", v)
      if (v ~ /^".*"$/ || v ~ /^\x27.*\x27$/) v = substr(v, 2, length(v) - 2)
      print v
      exit
    }' "$2"
}

# project_repo NOTE: the repo: folder of the project note NOTE, with ~/ expanded. Print
# nothing when the note or the folder does not exist.
project_repo() {
  local repo
  [ -f "$1" ] || return 0
  repo=$(fm repo "$1")
  [[ "$repo" != \~/* ]] || repo="$HOME/${repo#"~/"}"
  [ -z "$repo" ] || [ ! -d "$repo" ] || printf '%s\n' "$repo"
}

# project_board NOTE: the home board of the project note NOTE, from its board: field
# ([[Boards/perso]], Boards/perso.md or perso). A project with a home board belongs to
# that board only: the other boards send its cards there (boards.md). Print nothing when
# the note or the field does not exist.
project_board() {
  local b
  [ -f "$1" ] || return 0
  b=$(fm board "$1")
  b=${b#\[\[}
  b=${b%%\]\]*}
  b=${b%%|*}
  b=${b#Boards/}
  b=${b%.md}
  [ -z "$b" ] || printf '%s\n' "$b"
}

# project_homes VAULT: one "Projects/NAME<tab>BOARD" line for each project note of VAULT
# with a home board (project_board).
project_homes() {
  local path home
  for path in "$1"/Projects/*.md; do
    [ -f "$path" ] || continue
    home=$(project_board "$path")
    [ -z "$home" ] || printf 'Projects/%s\t%s\n' "$(basename "$path" .md)" "$home"
  done
}

# push_policy CWD: deny, ask, allow or missing, from the git push rules of the repo. A
# deny counts only when it refuses each push: a deny of a deploy remote, for example
# Bash(git push mainnet*), leaves the push to origin to the ask or allow rules.
push_policy() {
  local cwd="$1" f kind json
  local -a files=()
  if [ ! -d "$cwd" ]; then
    printf 'dispatch: %s is not a folder.\n' "$cwd" >&2
    exit 2
  fi
  for f in "$cwd/.claude/settings.json" "$cwd/.claude/settings.local.json"; do
    json=$(read_settings "$f") || exit 2
    files+=("$json")
  done
  for kind in deny ask allow; do
    for json in "${files[@]}"; do
      if [ "$(jq -r --arg k "$kind" \
        '[(.permissions | objects | .[$k]) // [] | arrays | .[] | strings
          | select(if $k == "deny" then . == "Bash(git push*)" or . == "Bash(git push:*)"
            else startswith("Bash(git push") end)] | length > 0' \
        <<<"$json")" = true ]; then
        printf '%s\n' "$kind"
        return
      fi
    done
  done
  printf 'missing\n'
}

# claude_dir: the config folder of Claude Code.
claude_dir() { printf '%s\n' "${CLAUDE_CONFIG_DIR:-$HOME/.claude}"; }

# pane_session PID: the Claude session ID of the claude process PID, from the file that
# Claude Code keeps while it runs. Exit 1 when there is none.
pane_session() {
  local f
  f="$(claude_dir)/sessions/$1.json"
  [ -n "$1" ] && [ -f "$f" ] || return 1
  jq -er '.sessionId // empty' "$f" 2>/dev/null
}

# transcript_of SESSION: the transcript file of the Claude session SESSION.
transcript_of() {
  local f
  for f in "$(claude_dir)"/projects/*/"$1.jsonl"; do
    [ -f "$f" ] || continue
    printf '%s\n' "$f"
    return 0
  done
  return 1
}

# turn_cut FILE: exit 0 when the transcript FILE ends in a turn that did not end: its last
# user or assistant entry is not an end of turn, or the turn waits for a background task
# (a background Bash or an async agent) with no task notification yet: the restart killed
# the task, so no notification comes. An Esc of the user, the output of a local command and
# a compact summary end no turn of the agent: no cut. Only the end of the file is read: a
# transcript can be large.
turn_cut() {
  local entries launched notified
  entries=$(tail -n 200 "$1" 2>/dev/null | jq -cR 'fromjson? | objects
      | select((.type == "user" or .type == "assistant") and (.isMeta | not))') || return 1
  [ -n "$entries" ] || return 1
  launched=$(jq -r 'select(.type == "user") | .message.content | arrays | .[]
      | select(.type? == "tool_result") | .content
      | if type == "string" then . else ([.[]? | .text? // empty] | join("\n")) end' <<<"$entries" |
    grep -oE 'Command running in background with ID: [A-Za-z0-9_-]+|agentId: [A-Za-z0-9_-]+' |
    awk '{ print $NF }' | sort -u)
  if [ -n "$launched" ]; then
    notified=$(jq -r 'select(.type == "user") | .message.content
        | if type == "string" then . else ([.[]? | .text? // empty] | join("\n")) end' <<<"$entries" |
      grep -oE '<task-id>[A-Za-z0-9_-]+</task-id>' | sed 's/<[^>]*>//g' | sort -u)
    [ -z "$(comm -23 <(printf '%s\n' "$launched") <(printf '%s\n' "$notified" | sed '/^$/d'))" ] || return 0
  fi
  tail -n 1 <<<"$entries" | jq -e '
      def text: .message.content | if type == "string" then . else ([.[]? | .text? // empty] | first // "") end;
      if .type == "assistant" then (.message.stop_reason | IN("end_turn", "stop_sequence") | not)
      elif .isCompactSummary then false
      else (text | startswith("[Request interrupted by user") or startswith("<local-command")
              or startswith("<command-name>")) | not
      end' >/dev/null 2>&1
}

# The terminal layer: it needs REX.
# shellcheck source=term.sh
source "$(dirname "${BASH_SOURCE[0]}")/term.sh"
