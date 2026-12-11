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

# records_dir: the folder of the orchestrator records, one file for each board. A worker
# report SLUG-….md in the state folder can start with orchestrator- too, so the records stay
# out of the state folder. The call that makes this folder moves each record still at
# orchestrator-BOARD there into it. Only that call moves: a worker can write such a file,
# and a later move would make it a record. A call at the same time can see the folder
# with no record yet for a few milliseconds.
records_dir() {
  local st dir f name board
  st=$(state_dir)
  dir="$st/orchestrators"
  if ! mkdir "$dir" 2>/dev/null; then
    printf '%s\n' "$dir"
    return 0
  fi
  for f in "$st"/orchestrator-*; do
    name=${f##*/orchestrator-}
    [ -f "$f" ] || continue
    [[ "$name" != *.* ]] || continue
    board=$(cut -f2 "$f")
    [ -n "$board" ] || continue
    [ "$(board_slug "$board")" = "$name" ] || continue
    mv -n "$f" "$dir/$name" 2>/dev/null || true
  done
  printf '%s\n' "$dir"
}

# record_file BOARD: "ADDRESS<tab>BOARD" of the orchestrator of BOARD.
record_file() { printf '%s/%s\n' "$(records_dir)" "$(board_slug "$1")"; }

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

# note_name TEXT: TEXT with a space for each character that cuts a wikilink or makes a
# folder (# / \ [ ] | ^ :), with no double, leading or trailing space.
note_name() {
  tr '#/\\[]|^:' '        ' <<<"$1" | tr -s ' ' | sed 's/^ //; s/ $//'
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
# deploy_policy, which deploy-run of ~/.bin reads too. The skill copy of a VM or a
# trusted host has no dotfiles: a worker there gets no deploy policy.
# shellcheck source=../../../bin.symlink/lib/deploy-policy.sh
[ ! -f "$board_lib_dir/../../../bin.symlink/lib/deploy-policy.sh" ] ||
  source "$board_lib_dir/../../../bin.symlink/lib/deploy-policy.sh"

# vault_path: the vault folder, from OBSIDIAN_VAULT_PATH, else the vault folder of this OS
# (claude/vault-path.sh) when it exists. A hook of Claude Code or a Rex key can run with no
# OBSIDIAN_VAULT_PATH. A Claude keeps the env of its start: after a move of the vault, its
# OBSIDIAN_VAULT_PATH names a folder that is gone.
vault_path() {
  local path=${OBSIDIAN_VAULT_PATH:-}
  [ -d "$path" ] || path=""
  if [ -z "$path" ]; then
    # shellcheck source=../../vault-path.sh source-path=SCRIPTDIR
    path=$(OBSIDIAN_VAULT_PATH="" && . "$board_lib_dir/../../vault-path.sh" && printf '%s' "$OBSIDIAN_VAULT_PATH")
    [ -d "$path" ] || path=""
  fi
  [ -n "$path" ] || return 1
  printf '%s\n' "$path"
}

# note_set_done FILE DAY: set status: done in the frontmatter of the task note FILE, with
# completed: DAY (no completed: line when DAY is empty) and updated: today. Exit 4: the
# note is done already, unchanged. Exit 3: no frontmatter, unchanged.
note_set_done() {
  local tmp rc=0
  # cp -p gives the temp file the mode of the note.
  tmp=$(mktemp "$(dirname "$1")/.note-done.XXXXXX") || return 1
  cp -p "$1" "$tmp" || { rm -f "$tmp"; return 1; }
  awk -v day="$2" -v today="$(date +%F)" '
    { line[++n] = $0 }
    END {
      if (line[1] != "---") exit 3
      for (i = 2; i <= n && line[i] != "---"; i++) {
        if (line[i] ~ /^status:/) s = i
        else if (line[i] ~ /^completed:/) d = i
        else if (line[i] ~ /^updated:/) u = i
      }
      if (i > n) exit 3
      st = line[s]; sub(/^status:[ \t]*/, "", st); gsub(/["\047\r \t]/, "", st)
      if (s && st == "done") exit 4
      if (s) line[s] = "status: done"
      if (u) line[u] = "updated: " today
      if (d && day != "") line[d] = "completed: " day
      for (k = 1; k < i; k++) print line[k]
      if (!s) print "status: done"
      if (!d && day != "") print "completed: " day
      for (k = i; k <= n; k++) print line[k]
    }' "$1" >"$tmp" || rc=$?
  if [ "$rc" -eq 0 ]; then mv "$tmp" "$1"; else rm -f "$tmp"; fi
  return "$rc"
}

# done_notes VAULT: the task note of each card of the Done column of each board, as
# "Tasks/NAME.md<tab>YYYY-MM-DD", with the date of the card ("-" for none). The task note
# of a card is its first [[Tasks/NAME]] link, as in the scan of the switchboard service. A
# note that a card of another column also has is not in the list: its work goes on.
done_notes() {
  local f boards=()
  for f in "$1"/Boards/*.md; do
    [ -f "$f" ] && ! sync_conflict "$f" && grep -qx 'kanban-plugin: board' "$f" && boards+=("$f")
  done
  [ ${#boards[@]} -gt 0 ] || return 0
  awk -v today="$(date +%F)" '
    function task(text,   i, j, c, t) {
      if (!(i = index(text, "[[Tasks/"))) return ""
      t = substr(text, i + 8)
      for (j = 1; j <= length(t); j++) { c = substr(t, j, 1); if (c == "]" || c == "|" || c == "#") break }
      t = substr(t, 1, j - 1)
      return t == "" ? "" : "Tasks/" t ".md"
    }
    # A Done card has the date as " ✅ 2026-10-19" or " ✅ Oct 22", with no year: the
    # last such day that is not after today.
    function when(title,   d, p, mm, y) {
      if (match(title, /✅ [0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]/)) {
        d = substr(title, RSTART, RLENGTH); sub(/^✅ /, "", d); return d
      }
      if (!match(title, /✅ [A-Z][a-z][a-z] [0-9][0-9]?/)) return "-"
      d = substr(title, RSTART, RLENGTH); sub(/^✅ /, "", d); split(d, p, " ")
      if (!((mm = p[1]) in mon)) return "-"
      d = mon[mm] "-" sprintf("%02d", p[2]); y = substr(today, 1, 4)
      if (d > substr(today, 6)) y--
      return y "-" d
    }
    function flush(   t) {
      if (card == "") return
      t = task(card); card = ""
      if (t == "") return
      if (col != "✅ Done") { open[t] = 1; return }
      if (t in seen) return
      seen[t] = 1; dn[++nd] = t; dd[nd] = when(title)
    }
    BEGIN {
      split("Jan Feb Mar Apr May Jun Jul Aug Sep Oct Nov Dec", m, " ")
      for (i = 1; i <= 12; i++) mon[m[i]] = sprintf("%02d", i)
    }
    FNR == 1 { flush(); col = "" }
    /^## / { flush(); col = substr($0, 4); sub(/[ \t\r]+$/, "", col); next }
    /^- \[.\] / { flush(); card = title = $0; next }
    /^\t/ && card != "" { card = card " " $0; next }
    { flush() }
    END {
      flush()
      for (k = 1; k <= nd; k++) if (!(dn[k] in open)) print dn[k] "\t" dd[k]
    }' "${boards[@]}"
}

# note_board_name VAULT REL: the board that the phone note VAULT/REL names, or nothing.
# The front matter of the note (a first line ---, up to the next line ---) names it on a
# line "board: NAME", NAME of a-z, 0-9 and -. NAME counts only when the vault has
# Boards/NAME.md. A front matter with no closing --- is no front matter. A CR at the end of
# a line does not count: the switchboard service splits the lines on \r?\n. It routes the
# note by the same strict rule, so this is not fm: fm also takes a value in quotes and a
# block with no --- on line 1.
note_board_name() {
  local name
  name=$(awk '
    { sub(/\r$/, "") }
    NR == 1 { if ($0 != "---") exit; next }
    $0 == "---" { if (b != "") print b; exit }
    b == "" && /^board:[ \t]*[a-z0-9-]+[ \t]*$/ { b = $0; sub(/^board:[ \t]*/, "", b); sub(/[ \t]*$/, "", b) }
  ' "$1/$2" 2>/dev/null) || name=""
  [ -z "$name" ] || [ ! -f "$1/Boards/$name.md" ] || printf '%s\n' "$name"
}

# note_board VAULT REL: the board of the phone note VAULT/REL: note_board_name, else perso.
note_board() {
  local name
  name=$(note_board_name "$1" "$2")
  printf '%s\n' "${name:-perso}"
}

# sync_conflict PATH: exit 0 when PATH is a Syncthing conflict copy
# (NAME.sync-conflict-DATE-TIME-DEVICE.md). A copy of a board keeps its kanban line, so
# each loop over Boards/*.md skips it.
sync_conflict() { case ${1##*/} in *.sync-conflict-*) return 0 ;; *) return 1 ;; esac; }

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

# envrc_blocked DIR: exit 0 when direnv does not allow the .envrc of DIR. direnv exec then
# exits at once with an error. The "Found RC allowed" value of direnv status is false in
# old direnv, 1 (not allowed) or 2 (denied) since direnv 2.33. An unknown status is not
# blocked.
envrc_blocked() {
  local allowed
  [ -f "$1/.envrc" ] && command -v direnv >/dev/null 2>&1 || return 1
  allowed=$(cd -- "$1" && direnv status 2>/dev/null | sed -n 's/^Found RC allowed //p' | head -n 1)
  case $allowed in false | 1 | 2) return 0 ;; *) return 1 ;; esac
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

# vault_board NAME: print the file of the board NAME of the vault, exit 1 when there is
# none. Only the exact name of a board file: a folder that ignores case (macOS) finds
# Boards/Garden.md for "garden", and the orchestrator label has the exact name.
vault_board() {
  local vault f found=""
  vault=$(vault_path) || return 1
  for f in "$vault"/Boards/*.md; do
    [ "$(basename "$f" .md)" != "$1" ] || found=$f
  done
  [ -n "$found" ] && grep -qx 'kanban-plugin: board' "$found" || return 1
  printf '%s\n' "$found"
}

# card_host ADDR: the Rex host of the token SHORT@HOST in the cards (the Done column too:
# a worker is closed after its card moves to Done) of the board file of the worker ADDR (the board of its workers line).
# SHORT is the last 8 characters of ADDR. The token starts at the line start, after a
# space, ( or a backtick, and ends with an optional ) or backtick, an optional . , or ;,
# then a space or the line end (the rule of Address.card_host of switchboard). Nothing
# when there is none. Memo for each process.
declare -gA _card_host_memo=()
card_host() {
  local addr=$1 board file short host
  [[ -v _card_host_memo[$addr] ]] && { printf '%s' "${_card_host_memo[$addr]}"; return 0; }
  host=""
  board=$(awk -F '\t' -v a="$addr" '$1 == a { print $3; exit }' "$(state_dir)/workers" 2>/dev/null) || board=""
  if [ -n "$board" ] && file=$(vault_board "$board"); then
    short=${addr: -8}
    host=$(awk -v tok="$short@" '
      {
        s = $0
        while ((i = index(s, tok)) > 0) {
          pre = (i == 1) ? " " : substr(s, i - 1, 1)
          rest = substr(s, i + length(tok))
          if ((pre == " " || pre == "(" || pre == "`") &&
              match(rest, /^[A-Za-z0-9]([A-Za-z0-9._-]*[A-Za-z0-9])?/)) {
            # The label is greedy: try the shorter ones when the end does not fit.
            lbl = substr(rest, 1, RLENGTH)
            for (n = length(lbl); n > 0; n--) {
              h = substr(lbl, 1, n)
              if (h !~ /[A-Za-z0-9]$/) continue
              t = substr(rest, n + 1)
              sub(/^[)`]/, "", t); sub(/^[.,;]/, "", t)
              if (t == "" || substr(t, 1, 1) == " ") { print h; exit }
            }
          }
          s = substr(s, i + 1)
        }
      }' "$file")
    host=${host%%$'\n'*}
  fi
  _card_host_memo[$addr]=$host
  printf '%s' "$host"
}

# board_key BOARD KEY: the frontmatter value of KEY in the file of the board BOARD.
board_key() {
  local file
  file=$(vault_board "$1") || return 0
  fm "$2" "$file"
}

# board_list BOARD KEY: the items of the flow list KEY: [a, b] of the board, one for each line.
board_list() {
  local v
  v=$(board_key "$1" "$2")
  v=${v#\[}
  v=${v%\]}
  tr ',' '\n' <<<"$v" | sed 's/^[ \t]*//; s/[ \t]*$//' | grep -v '^$' || true
}

# trusted_hosts: the HOST=HOME pairs of the trusted hosts, from BOARD_TRUSTED_HOSTS (space
# separated) when it is set, else from _board-resources/trusted-hosts in the vault (one pair
# a line, # for a comment). The vault keeps the private hosts and homes out of the dotfiles.
trusted_hosts() {
  local vault
  if [ -n "${BOARD_TRUSTED_HOSTS+set}" ]; then
    printf '%s\n' "$BOARD_TRUSTED_HOSTS"
  elif vault=$(vault_path) && [ -f "$vault/_board-resources/trusted-hosts" ]; then
    sed 's/#.*//' "$vault/_board-resources/trusted-hosts"
  fi
}

# trusted_home HOST: the home of HOST when trusted_hosts names it. Exit 1 when HOST is not
# there, or when its home is not an absolute path with no .. and no space or shell
# character: the home goes into paths and commands.
trusted_home() {
  local pair home
  local -a pairs=()
  [ -n "${1:-}" ] || return 1
  read -r -d '' -a pairs < <(trusted_hosts) || true
  for pair in ${pairs[@]+"${pairs[@]}"}; do
    [ "${pair%%=*}" = "$1" ] || continue
    home=${pair#*=}
    [[ "$pair" == *=* && "$home" == /* && "$home" != *..* ]] || return 1
    [[ "$home" =~ ^[A-Za-z0-9_./@+-]+$ ]] || return 1
    printf '%s\n' "$home"
    return 0
  done
  return 1
}

# vm_pick BOARD CWD MODE FROM HOST: HOST when it is a sandbox VM that answers, for a
# worker of the board BOARD. dispatch.sh start calls it only for a start with --host HOST
# (not localhost). Nothing, with a stderr line that tells why, when the board does not
# opt in (vm-workers: true), FROM is set, the origin of CWD is not on github.com, the
# repo of CWD is not at the top of ~/.workspace or is in the board list vm-laptop-repos,
# HOST is not a sandbox VM for workers or not a Rex host, or HOST does not answer.
# Nothing when MODE is not task. A trusted host (trusted_home) needs no vm-workers key and
# no sandbox- name.
vm_pick() {
  local board=$1 cwd=$2 mode=$3 from=${4:-} host=${5:-} common top ws rel labels trusted=""
  local laptop=': the worker starts on the laptop.'
  [ "$mode" = task ] || return 0
  ! trusted_home "$host" >/dev/null || trusted=1
  if [ -z "$trusted" ] && [ "$(board_key "$board" vm-workers)" != true ]; then
    printf 'dispatch: the board %s has no vm-workers: true%s\n' "$board" "$laptop" >&2
    return 0
  fi
  if [ -n "$from" ]; then
    printf 'dispatch: a start with --from runs on the laptop.\n' >&2
    return 0
  fi
  if ! git -C "$cwd" remote get-url origin 2>/dev/null | grep -q 'github\.com'; then
    printf 'dispatch: the origin of %s is not on github.com%s\n' "$cwd" "$laptop" >&2
    return 0
  fi
  common=$(cd -- "$cwd" && git rev-parse --path-format=absolute --git-common-dir 2>/dev/null) || common=""
  top=$(dirname "${common:-/}")
  ws=$(cd -- "$HOME/.workspace" 2>/dev/null && pwd -P) || ws="$HOME/.workspace"
  rel=${top#"$ws"/}
  # The fetch of the server playbooks takes a REPO with no /.
  if [ -z "$common" ] || [ "$rel" = "$top" ] || [[ "$rel" == */* ]]; then
    printf 'dispatch: %s is not a repo at the top of ~/.workspace%s\n' "$cwd" "$laptop" >&2
    return 0
  fi
  if board_list "$board" vm-laptop-repos | grep -qxF -- "$rel"; then
    printf 'dispatch: the board %s keeps %s on the laptop (vm-laptop-repos)%s\n' "$board" "$rel" "$laptop" >&2
    return 0
  fi
  # sandbox-vmdev and the sandbox-test hosts run no worker.
  if [ -z "$trusted" ] && { [[ "$host" != sandbox-* ]] || [ "$host" = sandbox-vmdev ] || [[ "$host" == sandbox-test* ]]; }; then
    printf 'dispatch: %s is not a sandbox VM for workers%s\n' "$host" "$laptop" >&2
    return 0
  fi
  labels=$("${REX[@]}" hosts list --json 2>/dev/null |
    jq -r '(if type == "object" then .hosts else . end)[]? | (.host.label // .label) // empty' 2>/dev/null) || labels=""
  if ! grep -qxF -- "$host" <<<"$labels"; then
    printf 'dispatch: Rex has no host %s%s\n' "$host" "$laptop" >&2
    return 0
  fi
  if _rex "$host" --timeout 10s api call session.list '{}' >/dev/null; then
    printf '%s\n' "$host"
    return 0
  fi
  printf 'dispatch: the host %s does not answer%s\n' "$host" "$laptop" >&2
}

# text_hash: the SHA-256 of stdin. Exit 1 when the host has no tool for it.
text_hash() {
  if command -v sha256sum >/dev/null 2>&1; then
    sha256sum | cut -d' ' -f1
  elif command -v shasum >/dev/null 2>&1; then
    shasum -a 256 | cut -d' ' -f1
  else
    return 1
  fi
}

# skill_hash: 12 hex characters of the text of the skill that an orchestrator reads: SKILL.md
# and its parts, each *.md of the skill folder but README.md and triage-worker.md. Exit 1
# when the folder has no SKILL.md.
skill_hash() {
  local f h
  [ -f "$board_lib_dir/SKILL.md" ] || return 1
  h=$(skill_files | while IFS= read -r f; do
    printf '%s\n' "${f##*/}"
    cat "$f"
  done | text_hash) || return 1
  printf '%s\n' "${h:0:12}"
}

# skill_files: the path of each file of skill_hash, one on each line.
skill_files() {
  local f
  for f in "$board_lib_dir"/*.md; do
    case "${f##*/}" in README.md | triage-worker.md | worker-rules.md) continue ;; esac
    printf '%s\n' "$f"
  done
}

# notice_settling: exit 0 while a file of the notices (the skill, dispatch.sh, term.sh,
# ~/.claude/CLAUDE.md) changed in the last BOARD_NOTICE_SETTLE minutes, 30 by default (a
# guess: a run of edits gave 4 notices in 70 minutes). The notices then wait for the end of
# the run. 0 turns the wait off.
notice_settling() {
  local m=${BOARD_NOTICE_SETTLE:-30} f
  [ "$m" -gt 0 ] 2>/dev/null || return 1
  # -L: CLAUDE.md and the skill folder can be links into the dotfiles checkout.
  { printf '%s\n' "$board_lib_dir/dispatch.sh" "$board_lib_dir/term.sh" "$HOME/.claude/CLAUDE.md"; skill_files; } |
    while IFS= read -r f; do
      find -L "$f" -prune -mmin "-$m" 2>/dev/null || true
    done | grep -q .
}

# skill_parts: one line "NAME HASH" for each file of skill_hash, HASH 12 hex characters of
# its text, so that a notice can name the files that changed.
skill_parts() {
  local f h
  skill_files | while IFS= read -r f; do
    h=$(text_hash <"$f") || return 1
    printf '%s %s\n' "${f##*/}" "${h:0:12}"
  done
}

# claude_hash: 12 hex characters of the text of ~/.claude/CLAUDE.md, the rules of each claude.
claude_hash() {
  local h f="$HOME/.claude/CLAUDE.md"
  [ -r "$f" ] || f=/dev/null
  h=$(text_hash <"$f") || return 1
  printf '%s\n' "${h:0:12}"
}

# rules_hash: 12 hex characters of the code that writes the board rules of a worker prompt:
# the functions footer, ask_text, close_text and rules_index of dispatch.sh and
# rex_tell_cmd of term.sh, with no comment line. A worker reads worker-rules.md on need, so
# a change of that file needs no notice.
rules_hash() {
  local dir h
  dir=$board_lib_dir
  h=$(awk '/^(footer|ask_text|close_text|rules_index|rex_tell_cmd)\(\) \{/ { on = 1 }
    on && $0 !~ /^[[:space:]]*#/ { print }
    on && /^}/ { on = 0 }
    /^rex_tell_cmd\(\) \{.*\}$/ { on = 0 }' "$dir/dispatch.sh" "$dir/term.sh" | text_hash) || return 1
  printf '%s\n' "${h:0:12}"
}

# skill_file BOARD: the file "SKILL_HASH CLAUDE_HASH" of the skill and the CLAUDE.md that
# the orchestrator of BOARD read, then the lines of skill_parts.
skill_file() { printf '%s/skill/%s\n' "$(state_dir)" "$(board_slug "$1")"; }

# skill_seen BOARD [skill]: the orchestrator of BOARD read the skill and CLAUDE.md now: write
# their hashes. With skill, it read only the skill: keep the CLAUDE.md hash of the file.
skill_seen() {
  local f s c p old_s="" old_c=""
  f=$(skill_file "$1")
  s=$(skill_hash) && c=$(claude_hash) && p=$(skill_parts) || return 1
  if [ "${2:-}" = skill ] && [ -f "$f" ]; then
    read -r old_s old_c <"$f" || true
    c=${old_c:-$c}
  fi
  mkdir -p "${f%/*}"
  # A new file and a mv: a reader never sees a half-written file.
  printf '%s %s\n%s\n' "$s" "$c" "$p" >"$f.$$" && mv -f "$f.$$" "$f"
}

# skill_notice BOARD: when the skill or CLAUDE.md changed since the orchestrator of BOARD read
# them, print one notice for it. Exit 1 when nothing changed. The caller writes the new
# hashes with skill_seen once the notice is queued. With no file, the time of the read is
# not known: write the hashes and print nothing.
skill_notice() {
  local f s c old_s="" old_c="" text="" names
  f=$(skill_file "$1")
  s=$(skill_hash) && c=$(claude_hash) || return 1
  if [ ! -f "$f" ]; then
    skill_seen "$1" || true
    return 1
  fi
  read -r old_s old_c <"$f" || true
  if [ "$old_s" != "$s" ]; then
    text="The board-orchestrator skill changed since you read it (skill $old_s to $s)."
    # An orchestrator reads a part again only when the notice names it: with "read each
    # part again before you use it", it keeps the old text of a part.
    names=""
    if [ -n "$(sed -n 2p "$f")" ]; then
      names=$(skill_parts | awk 'NR == FNR { if (FNR > 1) old[$1] = $2; next } old[$1] != $2 { print $1 }' "$f" - |
        LC_ALL=C sort | sed 's|^|~/.claude/skills/board-orchestrator/|' | paste -s -d ' ' -)
      # Only a removed part: SKILL.md tells which parts are left.
      names=${names:-"~/.claude/skills/board-orchestrator/SKILL.md"}
    fi
    if [ -n "$names" ]; then
      text="$text Read these files again now: $names."
    else
      text="$text Read ~/.claude/skills/board-orchestrator/SKILL.md again now, and read each part again before you use it."
    fi
  fi
  [ "$old_c" = "$c" ] ||
    text="$text${text:+ }~/.claude/CLAUDE.md changed since your start (CLAUDE.md $old_c to $c). Read it again now."
  [ -n "$text" ] || return 1
  printf '<rex from="dispatch">%s</rex>\n' "$text"
}

# The terminal layer: it needs REX.
# shellcheck source=term.sh
source "$(dirname "${BASH_SOURCE[0]}")/term.sh"
