#!/usr/bin/env bash
# Tool of the board orchestrator: read a vault board and its notes in one call. It only
# reads files, except start, which also runs the reads of dispatch.sh. The switchboard
# service answers cards, card, find, like, due and start over its socket (switchboard_scan
# of term.sh): the card parse, the due rule and the duplicate score are in the service.
# These subcommands exit 2 when the service does not answer. BOARD_SCAN_NOW ("YYYY-MM-DD
# HH:MM") sets today and now of the request in the tests. The README of the skill gives
# the fields of each line.
#
#   board-scan.sh cards BOARD
#       Print one JSON object per line for each card of <vault>/Boards/BOARD.md in the
#       open columns, with no card text, no null and no false field, then the summary
#       line of the board. Exit 2 when there is no such board or no kanban-plugin line.
#   board-scan.sh card BOARD TEXT
#       Print one line with all the fields for each card whose title has TEXT (a fixed
#       text, in any case), then the summary line. An empty TEXT ('') gives the full line
#       of each card: the triage worker names a card by its exact text.
#   board-scan.sh find BOARD TEXT
#       Print the line of card for each card whose title line or context line has TEXT,
#       also in ✅ Done, at most 10 cards, then the summary line with found.
#   board-scan.sh like BOARD TITLE [SKIP]
#       Print "ask «TITLE» (WHERE)" or "note «TITLE» (WHERE)" for the likely duplicate
#       of the new card TITLE, or nothing. A card with the exact title SKIP is never the
#       duplicate.
#   board-scan.sh prompt TASK
#       Print the text of the first fenced code block under ## Prompt of the task note
#       TASK (relative to the vault, for example Tasks/X.md), without the fence lines.
#       The orchestrator reads only this block: the ## Runs section grows each run.
#       Exit 1 when the note has no prompt block. Exit 2 when there is no vault path or
#       no such note.
#   board-scan.sh home PROJECT
#       Print the home board of the project PROJECT (NAME, Projects/NAME or
#       [[Projects/NAME]]): the board: field of its note, for example board:
#       [[Boards/perso]]. A project with a home board belongs to that board only: another
#       board sends its cards there (boards.md). Print nothing when the project has no
#       home board or no note. A card of cards, card and find has home BOARD when its
#       project has another home board, and start puts it in Cards that wait.
#   board-scan.sh inbox
#       Print one JSON object per line for each phone message in <vault>/_inbox (a
#       *.md file), oldest first: {file, text, truncated, board}. BOARD is the board
#       that the front matter of the note names (note_board_name), or null.
#       FILE is relative to the vault. TEXT is cut at 2000 characters. Then print one
#       line {"inbox": N, "boards": {BOARD: [project notes of its cards]}}, so that the
#       orchestrator can tell which board a message goes to. A project with a home board
#       is under its home board only.
#   board-scan.sh rules
#       Print the sections of the vault _CLAUDE.md that the orchestrator follows:
#       Section 0, Frontmatter and Do Not Touch. Print nothing when there is no file.
#   board-scan.sh start BOARD
#       Print the start lists of rules 1 to 4 of the orchestrator, as text sections. It
#       runs rules, inbox, and the reads queue, triage-check, workers, resumable and chain
#       show of dispatch.sh (BOARD_SCAN_DISPATCH in the tests). A failed read gives its
#       first stderr line. It sends their output to the switchboard service, which makes
#       the sections from them, the board and the state folder. Exit 2 when the board
#       scan fails.
#   board-scan.sh due BOARD TITLE...
#       Print only the sections Due automatic tasks and Due board tasks of start, with
#       the cards of these titles. It runs no dispatch.sh. With BOARD_SCAN_CHAIN=off, a
#       card that waits for its turn in the chain of the board is due too.
#   board-scan.sh merged BOARD
#       Read the PRs that the cards of ⏳ Waiting On wait for: each URL after "waits for
#       merge: " on a context line, read with forge-find (FORGE_FIND_BIN, default
#       ~/.bin/forge-find), at most 4 at once. Print one line {title, url, state, addresses}
#       for each merged or closed PR (addresses: the worker addresses of 8 hex characters
#       on the context line), and one line {title, url, error} for each failed read or URL
#       that is not a PR. Then the line {board, checked, merged, failed, skipped}. It only
#       reads. With BOARD_SCAN_FORGE_TOKENS_ONLY=1 a GitHub PR is read only with
#       GH_TOKEN_<OWNER> (the owner in capitals, - as _), and a PR of another host only
#       with FORGEJO_ACCESS_TOKEN: else it is skipped. A read
#       that has no answer in BOARD_SCAN_FORGE_TIMEOUT seconds (default 8) is stopped.
#       Exit 2 with no BOARD, or when card exits 2.
#   board-scan.sh ci BOARD
#       Read the CI that the cards of ⏳ Waiting On wait for: each URL of a PR or of a
#       commit (full SHA) after "waits for ci: " on a context line, read with forge-checks
#       (FORGE_CHECKS_BIN, default ~/.bin/forge-checks). Print one line
#       {title, url, sha, state, addresses} for each URL, with state green, red, running or
#       none (no checks) and sha the short SHA of the head commit. The other lines, the
#       tokens and the time limit are the same as for merged. The last line is
#       {board, checked, ended, failed, skipped}: ended counts green, red and none.
#   board-scan.sh label BOARD
#       Read the labels that the cards of ⏳ Waiting On wait for: each "waits for label:
#       <PR URL> <label>" on a context line, read with forge-find -i N -l. The label is one
#       word, in quotes or not, and its case does not count. A worker address (8 hex
#       characters) is no label. Print one line
#       {title, url, label, state, addresses} for each PR that has the label, with state
#       labeled and the label as the card gives it. A URL with no label word after it gives
#       the error "no label" and no read. The vault file _board-resources/deploy-label
#       gives a repo a deploy label, one line "BOARD HOST/OWNER/REPO LABEL" for each repo:
#       each other PR URL of that repo on a card of BOARD then waits for that label, with
#       no clause. The host, the owner and the repo match in any case. A line whose host is
#       not github.com and not in FORGE_FIND_FORGEJO_HOSTS of forge-find, or a bad line,
#       gives one stderr line and no wait. It is the rule of the label check of switchboard.
#       The other lines, the tokens and the time limit are the same as for merged. The last
#       line is {board, checked, labeled, failed, skipped}.
set -euo pipefail
here="$(cd "$(dirname "$(readlink -f "$0")")" && pwd)"
# shellcheck source=lib.sh source-path=SCRIPTDIR
source "$here/lib.sh"

if ! vault=$(vault_path); then
  printf 'board-scan: no vault path: set OBSIDIAN_VAULT_PATH.\n' >&2
  exit 2
fi

# Print the text of the first fenced code block under ## Prompt of file $1, before the
# next ## heading. Exit 1 when there is no such block.
prompt_block() {
  awk '/^## / && !f { p = ($0 ~ /^## Prompt[ \t]*$/); next }
    f && substr($0, 1, 3) == fence { exit }
    f { print; next }
    p && /^(```|~~~)/ { f = 1; fence = substr($0, 1, 3) }
    END { exit !f }' "$1"
}

case "${1:-}" in
  cards | card | find | like | due)
    rc=0
    switchboard_scan "$1" "${2:-}" "${@:3}" || rc=$?
    exit "$rc"
    ;;
  prompt)
    task="${2:-}"
    if [ -z "$task" ] || [ ! -f "$vault/$task" ]; then
      printf 'board-scan: no task note %s in %s.\n' "$task" "$vault" >&2
      exit 2
    fi
    if ! prompt_block "$vault/$task"; then
      printf 'board-scan: %s has no prompt block under ## Prompt.\n' "$task" >&2
      exit 1
    fi
    ;;
  home)
    # The project as a name, Projects/NAME, Projects/NAME.md or [[Projects/NAME]].
    project="${2:-}"
    project=${project#\[\[}
    project=${project%%\]\]*}
    project=${project%%|*}
    project=${project#Projects/}
    project=${project%.md}
    if [ -z "$project" ]; then
      printf 'usage: board-scan.sh home PROJECT\n' >&2
      exit 2
    fi
    project_board "$vault/Projects/$project.md"
    ;;
  inbox)
    # A message longer than this is cut: the output goes into the orchestrator context.
    max=2000
    count=0
    # A dot file is a Syncthing temp file of a message that is not complete: the glob
    # skips it.
    notes=("$vault"/_inbox/*.md)
    # Another computer reads the phone inbox (inbox_host): list no message.
    inbox_host || notes=()
    for path in ${notes[@]+"${notes[@]}"}; do
      [ -f "$path" ] || continue
      count=$((count + 1))
      jq -cn --arg file "_inbox/${path##*/}" --rawfile text "$path" --argjson max "$max" \
        --arg board "$(note_board_name "$vault" "_inbox/${path##*/}")" '
        {file: $file, text: $text[:$max], truncated: (($text | length) > $max),
          board: (if $board == "" then null else $board end)}'
    done
    # A project with a home board (project_board) is a project of that board only, also
    # when another board has a card of it or its board has none. HOMES goes in the env:
    # the awk of macOS refuses a newline in a -v value.
    homes=$(project_homes "$vault")
    boards=()
    for path in "$vault"/Boards/*.md; do
      if [ ! -f "$path" ] || sync_conflict "$path" || ! grep -q '^kanban-plugin: board' "$path"; then continue; fi
      name="${path##*/}"
      boards+=("${name%.md}" "$({ grep -o '\[\[Projects/[^]|#]*' "$path" | cut -c3- || true; } |
        HOMES=$homes awk -v b="${name%.md}" '
          BEGIN { n = split(ENVIRON["HOMES"], h, "\n"); for (i = 1; i <= n; i++) if (split(h[i], f, "\t") == 2) home[f[1]] = f[2] }
          !(($0 in home) && home[$0] != b) { print }
          END { for (p in home) if (home[p] == b) print p }' | sort -u)")
    done
    jq -cn --argjson n "$count" '$ARGS.positional as $a
      | {inbox: $n, boards: ([range(0; $a | length; 2) | {key: $a[.],
        value: ($a[. + 1] | split("\n") | map(select(. != "")))}] | from_entries)}' --args ${boards[@]+"${boards[@]}"}
    ;;
  rules)
    [ -f "$vault/_CLAUDE.md" ] || exit 0
    awk '/^## / { keep = (index($0, "## Section 0 ") == 1 || $0 ~ /Frontmatter/ || $0 ~ /Do Not Touch/) }
      keep' "$vault/_CLAUDE.md"
    ;;
  start)
    board="${2:-}"
    dispatch=${BOARD_SCAN_DISPATCH:-$here/dispatch.sh}
    tmp=$(mktemp -d "${TMPDIR:-/tmp}/board-scan.XXXXXX")
    trap 'rm -rf "$tmp"' EXIT
    # The reads of dispatch.sh, in the order of rule 1, while rules and inbox run. A failed
    # read gives its first stderr line, and start goes on: its section shows the failure.
    for cmd in queue triage-check workers resumable chain; do
      args=("$cmd")
      [ "$cmd" != chain ] || args+=(show)
      [ "$cmd" = queue ] || args+=("$board")
      if bash "$dispatch" "${args[@]}" >"$tmp/$cmd" 2>"$tmp/$cmd.err"; then
        : >"$tmp/$cmd.fail"
      else
        : >"$tmp/$cmd"
        sed -n '1p' "$tmp/$cmd.err" >"$tmp/$cmd.fail"
        [ -s "$tmp/$cmd.fail" ] || printf 'dispatch.sh %s failed\n' "$cmd" >"$tmp/$cmd.fail"
      fi
    done &
    bash "$here/board-scan.sh" rules >"$tmp/rules" 2>/dev/null || : >"$tmp/rules"
    bash "$here/board-scan.sh" inbox >"$tmp/inbox" 2>/dev/null || : >"$tmp/inbox"
    wait
    # The service makes all the sections from these reads, the board and its state folder.
    # It runs no dispatch.sh.
    jq -n --rawfile q "$tmp/queue" --rawfile qf "$tmp/queue.fail" \
      --rawfile t "$tmp/triage-check" --rawfile tf "$tmp/triage-check.fail" \
      --rawfile w "$tmp/workers" --rawfile wf "$tmp/workers.fail" \
      --rawfile r "$tmp/resumable" --rawfile rf "$tmp/resumable.fail" \
      --rawfile c "$tmp/chain" --rawfile cf "$tmp/chain.fail" \
      --rawfile rules "$tmp/rules" --rawfile inbox "$tmp/inbox" '
      {queue: {out: $q, fail: $qf}, "triage-check": {out: $t, fail: $tf},
        workers: {out: $w, fail: $wf}, resumable: {out: $r, fail: $rf},
        chain: {out: $c, fail: $cf}, rules: $rules, inbox: $inbox}' >"$tmp/inputs.json"
    rc=0
    BOARD_SCAN_INPUTS="$tmp/inputs.json" switchboard_scan start "$board" || rc=$?
    exit "$rc"
    ;;
  merged | ci | label)
    kind=$1
    board="${2:-}"
    if [ -z "$board" ]; then
      printf 'usage: board-scan.sh %s BOARD\n' "$kind" >&2
      exit 2
    fi
    forge_find="${FORGE_FIND_BIN:-$HOME/.bin/forge-find}"
    forge_checks="${FORGE_CHECKS_BIN:-$HOME/.bin/forge-checks}"
    cards=$(bash "$here/board-scan.sh" card "$board" '') || exit $?
    work=$(mktemp -d "${TMPDIR:-/tmp}/board-scan.XXXXXX")
    trap 'rm -rf "$work"' EXIT
    # scan_error N TITLE URL TEXT: the error line of read N.
    scan_error() {
      jq -nc --arg t "$2" --arg u "$3" --arg e "${4:0:200}" '{title: $t, url: $u, error: $e}' >"$work/$1.out"
    }
    # scan_err N: the stderr of read N on one line.
    scan_err() {
      local e
      e=$(tr '\n' ' ' <"$work/$1.err")
      printf '%s' "${e% }"
    }
    # scan_token N HOST OWNER: set tok to the token for HOST and OWNER. Exit 1, with the
    # kind skip, when the tokens-only mode has no token for them.
    scan_token() {
      local n=$1 host=$2 owner=$3 var
      tok=""
      if [ "$host" = github.com ]; then
        var="GH_TOKEN_${owner^^}"
        var=${var//[^A-Za-z0-9_]/_}
        tok=${!var:-}
        if [ -z "$tok" ] && [ "${BOARD_SCAN_FORGE_TOKENS_ONLY:-}" = 1 ]; then
          echo skip >"$work/$n.kind"
          return 1
        fi
      elif [ "${BOARD_SCAN_FORGE_TOKENS_ONLY:-}" = 1 ] && [ -z "${FORGEJO_ACCESS_TOKEN:-}" ]; then
        echo skip >"$work/$n.kind"
        return 1
      fi
      echo call >"$work/$n.kind"
    }
    # scan_call N CMD...: run CMD with tok as GH_TOKEN when it is set. Set out to its
    # output and rc to its exit code. A call with no output gets its error line, and exit 1.
    scan_call() {
      local n=$1 pid dog limit=${BOARD_SCAN_FORGE_TIMEOUT:-8}
      shift
      # A watchdog stops a call that has no answer: gh and curl have no time limit, and the
      # whole run must end before the 30 s limit of the switchboard service.
      if [ -n "$tok" ]; then
        GH_TOKEN=$tok "$@" </dev/null >"$work/$n.res" 2>"$work/$n.err" &
      else
        "$@" </dev/null >"$work/$n.res" 2>"$work/$n.err" &
      fi
      pid=$!
      (
        sleep "$limit"
        : >"$work/$n.timeout"
        kill "$pid"
      ) >/dev/null 2>&1 </dev/null &
      dog=$!
      rc=0
      wait "$pid" 2>/dev/null || rc=$?
      kill "$dog" 2>/dev/null || true
      out=$(cat "$work/$n.res")
      # A read that ends with its own exit code keeps its output, also when the watchdog
      # came late. A read that the watchdog stopped ends with a signal (128 or more).
      if [ "$rc" -ge 128 ] && [ -e "$work/$n.timeout" ]; then
        out=""
        echo "no answer in $limit s" >"$work/$n.err"
      fi
      if [ -z "$out" ]; then
        scan_error "$n" "$title" "$url" "$(scan_err "$n")"
        return 1
      fi
    }
    # Read one PR for merged: the JSON line goes to $work/N.out, the kind (none, skip,
    # call) to $work/N.kind.
    read_pr() {
      local n=$1 title=$2 url=$3 addrs=$4 host owner repo num tok out rc state
      if [[ ! "$url" =~ ^https://([^/]+)/([^/]+)/([^/]+)/pulls?/([0-9]+)$ ]]; then
        scan_error "$n" "$title" "$url" "not a PR URL"
        echo none >"$work/$n.kind"
        return
      fi
      host=${BASH_REMATCH[1]} owner=${BASH_REMATCH[2]} repo=${BASH_REMATCH[3]} num=${BASH_REMATCH[4]}
      scan_token "$n" "$host" "$owner" || return 0
      scan_call "$n" "$forge_find" -H "$host" -R "$owner/$repo" -i "$num" || return 0
      if [ "$rc" != 0 ]; then
        scan_error "$n" "$title" "$url" "$(scan_err "$n")"
        return
      fi
      state=$(sed -n '2p' <<<"$out" | awk '{print $2}')
      case "$state" in
        merged | closed)
          jq -nc --arg t "$title" --arg u "$url" --arg s "$state" --argjson a "$addrs" \
            '{title: $t, url: $u, state: $s, addresses: $a}' >"$work/$n.out"
          ;;
      esac
    }
    # Read the CI of one PR or commit for ci, with the same files as read_pr.
    read_ci() {
      local n=$1 title=$2 url=$3 addrs=$4 host owner repo id tok out rc state sha
      if [[ "$url" =~ ^https://([^/]+)/([^/]+)/([^/]+)/pulls?/([0-9]+)$ ]]; then
        id=${BASH_REMATCH[4]}
      elif [[ "$url" =~ ^https://([^/]+)/([^/]+)/([^/]+)/commit/([0-9a-f]{40})$ ]]; then
        id="-c ${BASH_REMATCH[4]}"
      else
        scan_error "$n" "$title" "$url" "not a PR or commit URL"
        echo none >"$work/$n.kind"
        return
      fi
      host=${BASH_REMATCH[1]} owner=${BASH_REMATCH[2]} repo=${BASH_REMATCH[3]}
      scan_token "$n" "$host" "$owner" || return 0
      # shellcheck disable=SC2086 # id is a number, or -c and a SHA: two words.
      scan_call "$n" "$forge_checks" -H "$host" -R "$owner/$repo" $id || return 0
      case "$rc" in
        0) state=green ;;
        3) state=red ;;
        4) state=running ;;
        5) state=none ;;
        *)
          scan_error "$n" "$title" "$url" "$(scan_err "$n")"
          return
          ;;
      esac
      sha=$(head -n 1 <<<"$out" | awk '{print $NF}')
      jq -nc --arg t "$title" --arg u "$url" --arg h "$sha" --arg s "$state" --argjson a "$addrs" \
        '{title: $t, url: $u, sha: $h, state: $s, addresses: $a}' >"$work/$n.out"
    }
    # Read the labels of one PR for label, with the same files as read_pr.
    read_label() {
      local n=$1 title=$2 url=$3 addrs=$4 label=$5 host owner repo num tok out rc name
      if [[ ! "$url" =~ ^https://([^/]+)/([^/]+)/([^/]+)/pulls?/([0-9]+)$ ]]; then
        scan_error "$n" "$title" "$url" "not a PR URL"
        echo none >"$work/$n.kind"
        return
      fi
      host=${BASH_REMATCH[1]} owner=${BASH_REMATCH[2]} repo=${BASH_REMATCH[3]} num=${BASH_REMATCH[4]}
      if [ -z "$label" ]; then
        scan_error "$n" "$title" "$url" "no label"
        echo none >"$work/$n.kind"
        return
      fi
      scan_token "$n" "$host" "$owner" || return 0
      scan_call "$n" "$forge_find" -H "$host" -R "$owner/$repo" -i "$num" -l || return 0
      if [ "$rc" != 0 ]; then
        scan_error "$n" "$title" "$url" "$(scan_err "$n")"
        return
      fi
      while IFS= read -r name; do
        if [ "${name,,}" = "label ${label,,}" ]; then
          jq -nc --arg t "$title" --arg u "$url" --arg l "$label" --argjson a "$addrs" \
            '{title: $t, url: $u, label: $l, state: "labeled", addresses: $a}' >"$work/$n.out"
          return
        fi
      done < <(tail -n +3 <<<"$out")
    }
    case $kind in
      merged)
        url_re='waits for merge: (https://[^])>`[:space:]]+)'
        reader=read_pr
        ;;
      ci)
        url_re='waits for ci: (https://[^])>`[:space:]]+)'
        reader=read_ci
        ;;
      label)
        # shellcheck disable=SC2016 # A regex: the backticks are text.
        url_re='waits for label: (https://[^])>`[:space:]]+)( [`"]?([^][)(<>`",[:space:]]+))?'
        reader=read_label
        ;;
    esac
    # The deploy label of each repo of the board: the vault file
    # _board-resources/deploy-label, one line "BOARD HOST/OWNER/REPO LABEL" for each repo,
    # with # for a comment. It is the rule of DeployLabel of switchboard. A line counts only
    # when its host is github.com or a Forgejo host of forge-find: a line of the vault alone
    # cannot send a token to a new host.
    declare -A deploy=()
    deploy_read() {
      local file hosts line n=0 cause
      local -a f
      file="$vault/_board-resources/deploy-label"
      [ -f "$file" ] || return 0
      # shellcheck source=/dev/null # A subshell: the names of forge.sh stay out of the script.
      hosts=$(source "$here/../../../bin.symlink/lib/forge.sh" && forge_config && printf '%s' "${FORGE_FIND_FORGEJO_HOSTS:-}")
      hosts=" $(tr -s '[:space:]' ' ' <<<"$hosts")"
      while IFS= read -r line || [ -n "$line" ]; do
        n=$((n + 1))
        line=${line%%#*}
        # As in switchboard, \v and \f also split the fields.
        read -ra f <<<"${line//[$'\r\v\f']/ }"
        cause=''
        if [ "${#f[@]}" -eq 0 ]; then
          continue
        elif [ "${#f[@]}" -ne 3 ]; then
          cause='not 3 fields'
        elif [ "${f[0]}" != "$board" ]; then
          continue
        elif [[ ! "${f[1]}" =~ ^[^/]*/[^/]*/[^/]*$ ]]; then
          cause='the repo is not HOST/OWNER/REPO'
        elif [[ ! "${f[1]}" =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$ || "/${f[1]}/" =~ /\.\.?/ || ! "${f[2]}" =~ $label_word ]]; then
          cause='a bad repo or label'
        elif [[ "${f[1]%%/*}" != github.com && "$hosts" != *" ${f[1]%%/*} "* ]]; then
          cause='the host is not github.com or a Forgejo host of forge-find'
        fi
        if [ -n "$cause" ]; then
          printf 'board-scan.sh: line %s of deploy-label is skipped: %s\n' "$n" "$cause" >&2
        else
          deploy[${f[1],,}]=${f[2]}
        fi
      done <"$file"
    }
    # The repo in lower case and the number of a PR URL, as "HOST/OWNER/REPO#N": in key.
    # Exit 1 for another URL.
    pr_key() {
      [[ "$1" =~ ^https://([^/]+)/([^/]+)/([^/]+)/pulls?/([0-9]+)$ ]] || return 1
      key="${BASH_REMATCH[1],,}/${BASH_REMATCH[2],,}/${BASH_REMATCH[3],,}#${BASH_REMATCH[4]}"
    }
    # Start the read of url and label for the card title, at most 4 at once.
    start_read() {
      n=$((n + 1))
      titles[n]=$title urls[n]=$url
      while [ "$(jobs -rp | wc -l)" -ge 4 ]; do wait -n || true; done
      "$reader" "$n" "$title" "$url" "$addrs" "$label" &
    }
    # shellcheck disable=SC2016 # A regex: the backticks are text.
    label_word='^[^][)(<>`",[:space:]]+$'
    # shellcheck disable=SC2016 # A regex: the backticks are text.
    any_url_re='(https://[^])>`[:space:]]+)'
    [ "$kind" != label ] || deploy_read
    n=0
    titles=() urls=()
    while IFS=$'\t' read -r -d $'\x1e' title addrs ctx; do
      rest=$ctx
      taken=' '
      while [[ "$rest" =~ $url_re ]]; do
        url=${BASH_REMATCH[1]}
        label=${BASH_REMATCH[3]:-}
        rest=${rest#*"${BASH_REMATCH[0]}"}
        # A URL that ends a clause ("URL, waits for ci: ...") has no label after it.
        [[ "$url" != *[.,] ]] || label=''
        url=${url%[.,]}
        label=${label%[.,]}
        # The next clause or a worker address is no label.
        [[ "$label" != waits && ! "$label" =~ ^[0-9a-f]{8}$ ]] || label=''
        ! pr_key "$url" || taken+="$key "
        start_read
      done
      # Each other PR URL of a deploy label repo waits for the label of its repo, once for
      # each card. A label clause of the PR on the card wins.
      rest=$ctx
      while [ "${#deploy[@]}" -gt 0 ] && [[ "$rest" =~ $any_url_re ]]; do
        url=${BASH_REMATCH[1]}
        rest=${rest#*"$url"}
        url=${url%[.,]}
        pr_key "$url" || continue
        [[ "$taken" != *" $key "* ]] || continue
        taken+="$key "
        label=${deploy[${key%#*}]:-}
        [ -z "$label" ] || start_read
      done
    done < <(jq -j 'select(.title != null and .column == "⏳ Waiting On")
      | [.title, (.context_line // "" | gsub("`[^`]*`"; " ") | [scan("(?<![0-9a-f-])[0-9a-f]{8}(?![0-9a-f-])")] | tojson),
         (.context_line // "" | gsub("[\t\n]"; " "))] | join("\t") + "\u001e"' <<<"$cards")
    wait
    checked=0 skipped=0
    for ((i = 1; i <= n; i++)); do
      [ -s "$work/$i.out" ] && cat "$work/$i.out"
      kind_i=lost
      [ -f "$work/$i.kind" ] && kind_i=$(cat "$work/$i.kind")
      case "$kind_i" in
        lost) jq -nc --arg t "${titles[i]}" --arg u "${urls[i]}" '{title: $t, url: $u, error: "no result"}' ;;
        call) checked=$((checked + 1)) ;;
        skip) skipped=$((skipped + 1)) ;;
      esac
    done >"$work/all"
    cat "$work/all"
    if [ "$kind" = merged ]; then
      jq -sc --arg b "$board" --argjson c "$checked" --argjson s "$skipped" \
        '{board: $b, checked: $c, merged: ([.[] | select(.state)] | length), failed: ([.[] | select(.error)] | length), skipped: $s}' "$work/all"
    elif [ "$kind" = label ]; then
      jq -sc --arg b "$board" --argjson c "$checked" --argjson s "$skipped" \
        '{board: $b, checked: $c, labeled: ([.[] | select(.state)] | length), failed: ([.[] | select(.error)] | length), skipped: $s}' "$work/all"
    else
      jq -sc --arg b "$board" --argjson c "$checked" --argjson s "$skipped" \
        '{board: $b, checked: $c, ended: ([.[] | select(.state and .state != "running")] | length), failed: ([.[] | select(.error)] | length), skipped: $s}' "$work/all"
    fi
    ;;
  *)
    printf 'usage: board-scan.sh cards BOARD | card BOARD TEXT | find BOARD TEXT | like BOARD TITLE [SKIP] | prompt TASK | home PROJECT | inbox | rules | start BOARD | due BOARD TITLE... | merged BOARD | ci BOARD | label BOARD\n' >&2
    exit 2
    ;;
esac
