#!/usr/bin/env bash
# Tool of the board orchestrator: read a vault board and its notes in one call. It only
# reads files, except start, which also runs the reads of dispatch.sh.
#
#   board-scan.sh cards BOARD
#       Print one JSON object per line for each card of <vault>/Boards/BOARD.md in the
#       columns 📥 Backlog, 📋 This Week, 🔨 In Progress and ⏳ Waiting On: the card
#       fields and the fields of its task note, with no null or false field. Then print
#       one line {"done": N, "board": BOARD, "today": YYYY-MM-DD, "projects": {...}}
#       with the repo of each project note, its push policy and the number of read-only
#       rules of the repo. A context line longer than 200 characters, with no count for
#       its [[Tasks/...]] and [[Projects/...]] links, has context_long true. The output
#       goes into the orchestrator context, and the Claude Code Bash
#       tool shows only 30000 characters of it: so it has no card text, no task path
#       and no repo for each card.
#       Exit 2 when there is no vault path, no such board, or no kanban-plugin line.
#   board-scan.sh card BOARD TEXT
#       Print one line with all the fields for each card whose title has TEXT (a fixed
#       text, in any case): also the exact title and context lines, the task note path,
#       the repo, the push policy and the read-only rule count. Then the summary line of
#       cards. An empty TEXT ('') gives the full line of each card: the triage worker
#       names a card by its exact text. The orchestrator uses it to check one card just before an edit, and for
#       the text of a prompt. The summary line gives the board layout at that time,
#       after the edits of the user.
#   board-scan.sh find BOARD TEXT
#       Print the line of card for each card whose title line or context line has TEXT
#       (a fixed text, in any case), also in ✅ Done, with match "title" or "context".
#       The title matches come first, each group in board order (Done newest first).
#       Print at most 10 cards. Then the summary line of cards with found, the count of
#       all the matches. TEXT must not be empty: the Done column can have 500 cards.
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
#       *.md file), oldest first: {file, text, truncated}.
#       FILE is relative to the vault. TEXT is cut at 2000 characters. Then print one
#       line {"inbox": N, "boards": {BOARD: [project notes of its cards]}}, so that the
#       orchestrator can tell which board a message goes to. A project with a home board
#       is under its home board only.
#   board-scan.sh rules
#       Print the sections of the vault _CLAUDE.md that the orchestrator follows:
#       Section 0, Frontmatter and Do Not Touch. Print nothing when there is no file.
#   board-scan.sh start BOARD
#       Print the start lists of rules 1 to 4 of the orchestrator, as text sections. It
#       runs rules, card BOARD '', inbox, and the reads queue, triage-check, workers and
#       resumable of dispatch.sh (BOARD_SCAN_DISPATCH in the tests). Each section is a
#       line "== NAME ==", its lines and a blank line. A section with no line is not
#       printed. The sections, in this order: Rules, Running workers and Closed workers
#       (each with its card), Due automatic tasks, Due board tasks (the numbered list of
#       rule 4, the queue cards at the end), Cards that wait (and the done count), Long
#       cards (rule 8), Queue cards (the queue lines), Inbox (one line for each message,
#       and the projects of each board), Triage and Other headings. A card of a running
#       or closed worker is in no due list. A failed dispatch.sh read gives a line
#       "failed: <stderr>" in its section. The orchestrator copies the lists: it builds
#       no list of its own.
#       Exit 2 when card exits 2.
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
  cards | card | find)
    subcmd=$1 board="${2:-}" match=""
    if [ "$subcmd" = card ]; then
      match="${3:-}"
      # An empty TEXT matches each card: the triage worker gets the full text of all cards.
      if [ $# -lt 3 ]; then
        printf 'usage: board-scan.sh card BOARD TEXT\n' >&2
        exit 2
      fi
    fi
    if [ "$subcmd" = find ]; then
      match="${3:-}"
      if [ -z "$match" ]; then
        printf 'usage: board-scan.sh find BOARD TEXT\n' >&2
        exit 2
      fi
    fi
    # find prints at most this many cards: its output goes into the orchestrator context.
    find_max=10
    file="$vault/Boards/$board.md"
    if [ -z "$board" ] || [ ! -f "$file" ]; then
      printf 'board-scan: no board %s in %s/Boards.\n' "$board" "$vault" >&2
      exit 2
    fi
    if ! grep -q '^kanban-plugin: board' "$file"; then
      printf 'board-scan: %s has no kanban-plugin: board line.\n' "$file" >&2
      exit 2
    fi
    today=$(date +%F)
    # The most characters of a context line (the orchestrator rule).
    context_max=200
    summary=()
    declare -A policies=() readonly_counts=() project_repos=() project_board_of=()
    # One record for each card: column, line number, title line, context line.
    # Field 5 is the blank flags in the summary record, and the match kind (t or c) in a
    # card record of find.
    while IFS=$'\x1f' read -r -d $'\x1e' column line title_line context_line field5 other other_heads found; do
      if [ "$column" = $'\x1d' ]; then
        # The summary record: done count, Done top title and context, blank flags,
        # other count, other headings, find match count.
        summary=("$line" "$title_line" "$context_line" "$field5" "$other" "$other_heads" "$found")
        continue
      fi
      links="$title_line $context_line"
      task="" task_exists=false mode="" recurrence="" prompt=false
      project="" repo="" policy="" readonly="" home=""
      if [[ "$links" =~ \[\[Tasks/([^]|#]+) ]]; then
        task="Tasks/${BASH_REMATCH[1]}.md"
        if [ -f "$vault/$task" ]; then
          task_exists=true
          mode=$(fm mode "$vault/$task")
          recurrence=$(fm recurrence "$vault/$task")
          if prompt_block "$vault/$task" >/dev/null; then
            prompt=true
          fi
        fi
      fi
      if [[ "$links" =~ \[\[Projects/([^]|#]+) ]]; then
        project="Projects/${BASH_REMATCH[1]}.md"
        repo=$(project_repo "$vault/$project")
        [ -n "${project_board_of[$project]+x}" ] || project_board_of[$project]=$(project_board "$vault/$project")
        # The card of a project of another board: the orchestrator sends it there.
        [ "${project_board_of[$project]}" = "$board" ] || home=${project_board_of[$project]}
      fi
      if [ -n "$repo" ]; then
        if [ -z "${policies[$repo]:-}" ]; then
          policies[$repo]=$(push_policy "$repo" 2>/dev/null) || policies[$repo]=invalid
          # read_settings gives one JSON object, or fails for an invalid file.
          readonly_counts[$repo]=$(read_settings "$repo/.claude/settings.readonly.json" 2>/dev/null |
            jq '[(.permissions | objects | .allow) // [] | arrays | .[] | strings | select(. != "")] | length' 2>/dev/null) ||
            readonly_counts[$repo]=0
          [[ "${readonly_counts[$repo]}" =~ ^[0-9]+$ ]] || readonly_counts[$repo]=0
        fi
        policy=${policies[$repo]}
        readonly=${readonly_counts[$repo]}
      fi
      [ -z "$project" ] || project_repos[$project]=$repo
      jq -cn --arg column "$column" --argjson line "$line" --arg tl "$title_line" --arg cl "$context_line" \
        --arg today "$today" --arg task "$task" --argjson task_exists "$task_exists" --arg mode "$mode" \
        --arg recurrence "$recurrence" --argjson prompt "$prompt" --arg project "$project" --arg repo "$repo" --arg home "$home" \
        --arg policy "$policy" --arg readonly "$readonly" --arg match "$match" --arg kind "$field5" --arg subcmd "$subcmd" --argjson max "$context_max" '
        def n: if . == "" then null else . end;
        def after($re): ([match($re).captures[0].string] | first // null)
          | if . == null then null else sub("^\\s+"; "") | sub("\\s+$"; "") end;
        # The tab at the start of each line is not part of the text. The task and project
        # links do not count: a card must keep both, and a long task note title alone
        # can take most of the 200 characters.
        ($cl | gsub("(^|\n)\t+"; "\n") | ltrimstr("\n")
          | gsub(" ?\\[\\[(Tasks|Projects)/[^]]*\\]\\]"; "") | length > $max) as $long
        | {column: $column, line: $line, title_line: $tl, context_line: $cl, context_long: $long,
          checked: ($tl | test("^- \\[[xX]\\]")),
          priority: ($tl | [match("🔴|🟠|🟡|🟢").string][0] // null),
          recurring: ($tl | contains("🔁")),
          date: (if $tl | test("@\\{\\d{4}-\\d{2}-\\d{2}\\}") then ($tl | capture("@\\{(?<d>\\d{4}-\\d{2}-\\d{2})\\}").d) else null end),
          title: ($tl | [match("\\*\\*(.*?)\\*\\*").captures[0].string][0] // null),
          owner: ($tl + "\n" + $cl | after("owner:([^,·\n]*)") | n),
          waits: ($tl + "\n" + $cl | after("waits for([^,·\n]*)") | n),
          # The orchestrator shows these links in its lists. A [[...]] link is not a URL.
          links: ([$tl + "\n" + $cl | match("\\[[^]\\[\n]*\\]\\([a-z][a-z0-9+.-]*://[^)\\s]+\\)"; "g").string]
            | if length == 0 then null else . end),
          task: ($task | n), task_exists: $task_exists}
        | .due = (.date == null or .date <= $today)
        | if $task_exists then .mode = ($mode | n) | .recurrence = ($recurrence | n) | .prompt = $prompt else . end
        | .project = ($project | n) | .repo = ($repo | n) | .home = ($home | n)
        | if $repo != "" then .policy = $policy | .readonly = ($readonly | tonumber) else . end
        # find: awk kept only the cards with the text, and tells where it is.
        | if $subcmd == "find" then
            .match = (if $kind == "t" then "title" else "context" end)
          else select($match == "" or ((.title // "") | ascii_downcase | contains($match | ascii_downcase))) end
        # The full scan goes into the orchestrator context: keep only the fields that
        # classify a card. The repo of each project is on the summary line.
        | if $subcmd == "cards" then
            del(.title_line, .context_line, .task, .task_exists, .repo, .policy, .readonly)
            | with_entries(select(.value != null and .value != false))
          else . end'
    done < <(FIND_TEXT=$([ "$subcmd" != find ] || printf '%s' "$match") awk -v max="$find_max" '
      BEGIN {
        ncols = split("📥 Backlog|📋 This Week|🔨 In Progress|⏳ Waiting On|✅ Done", cols, "|")
        for (i = 1; i <= ncols; i++) known[cols[i]] = i
        # find: only the first max cards with the text go to jq, which runs once for each
        # card. The title matches come first.
        find = tolower(ENVIRON["FIND_TEXT"])
      }
      function rec() { return sprintf("%s\x1f%d\x1f%s\x1f%s", col, tline, title, ctx) }
      function emit() {
        # "\x1f" "c": the awk of macOS reads each hex digit after \x, so "\x1fc" is one byte.
        if (find == "") printf "%s\x1e", rec()
        else if (index(tolower(title), find)) tm[++nt] = rec() "\x1ft\x1e"
        else if (index(tolower(ctx), find)) cm[++nc] = rec() "\x1f" "c\x1e"
      }
      function flush() {
        if (title == "") return
        if (col in known && col != "✅ Done") emit()
        else if (col == "✅ Done") { if (done++ == 0) { dtitle = title; dctx = ctx }; if (find != "") emit() }
        else { other++; if (!(col in seen)) { seen[col]; heads = heads (heads == "" ? "" : "\n") col } }
        title = ""; ctx = ""
      }
      /^## / { flush(); col = substr($0, 4); sub(/[ \t\r]+$/, "", col); hline = NR; next }
      NR == hline + 1 && col in known { blank[col] = ($0 ~ /^[ \t\r]*$/) }
      title != "" && NR == cend + 1 && /^\t/ { ctx = (ctx == "" ? $0 : ctx "\n" $0); cend = NR; next }
      /^- \[.\] / { flush(); title = $0; tline = NR; cend = NR }
      END {
        flush()
        for (i = 1; i <= nt + nc && i <= max; i++) printf "%s", (i <= nt ? tm[i] : cm[i - nt])
        for (i = 1; i <= ncols; i++) flags = flags (blank[cols[i]] ? 1 : 0)
        printf "\x1d\x1f%d\x1f%s\x1f%s\x1f%s\x1f%d\x1f%s\x1f%d\x1e", done, dtitle, dctx, flags, other, heads, nt + nc
      }' "$file")
    # start reads the lines of card and the stderr line of cards in one scan.
    if { [ "$subcmd" = cards ] || [ -n "${BOARD_SCAN_OTHER:-}" ]; } && [ "${summary[4]}" -gt 0 ]; then
      printf 'board-scan: %s cards under other headings: %s\n' "${summary[4]}" "${summary[5]//$'\n'/, }" >&2
    fi
    # Project, repo, policy and read-only count for each project of the board.
    projects=()
    for project in "${!project_repos[@]}"; do
      repo=${project_repos[$project]}
      if [ -n "$repo" ]; then
        projects+=("$project" "$repo" "${policies[$repo]}" "${readonly_counts[$repo]}")
      else
        projects+=("$project" "" "" 0)
      fi
    done
    jq -cn --argjson n "${summary[0]}" --arg dt "${summary[1]}" --arg dc "${summary[2]}" --arg flags "${summary[3]}" \
      --argjson other "${summary[4]}" --arg board "$board" --arg today "$today" --arg subcmd "$subcmd" \
      --argjson found "${summary[6]}" '
      ["📥 Backlog", "📋 This Week", "🔨 In Progress", "⏳ Waiting On", "✅ Done"] as $cols
      | $ARGS.positional as $p
      | {done: $n, board: $board, today: $today,
        blank_after: ([range(5) | {key: $cols[.], value: ($flags[.:.+1] == "1")}] | from_entries),
        done_top: (if $dt == "" then null else {title_line: $dt, context_line: $dc} end),
        other: $other,
        projects: ([range(0; $p | length; 4) | {key: $p[.], value: (if $p[. + 1] == "" then {repo: null}
          else {repo: $p[. + 1], policy: $p[. + 2], readonly: ($p[. + 3] | tonumber)} end)}]
          | sort_by(.key) | from_entries)}
      | if $subcmd == "find" then .found = $found else . end' --args ${projects[@]+"${projects[@]}"}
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
      jq -cn --arg file "_inbox/${path##*/}" --rawfile text "$path" --argjson max "$max" '
        {file: $file, text: $text[:$max], truncated: (($text | length) > $max)}'
    done
    # A project with a home board (project_board) is a project of that board only, also
    # when another board has a card of it or its board has none. HOMES goes in the env:
    # the awk of macOS refuses a newline in a -v value.
    homes=$(project_homes "$vault")
    boards=()
    for path in "$vault"/Boards/*.md; do
      if [ ! -f "$path" ] || ! grep -q '^kanban-plugin: board' "$path"; then continue; fi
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
    # The reads of dispatch.sh, in the order of rule 1, while the board scan below runs.
    # A failed read gives its first stderr line, and start goes on: its section shows the
    # failure.
    for cmd in queue triage-check workers resumable; do
      args=("$cmd")
      [ "$cmd" = queue ] || args+=("$board")
      if bash "$dispatch" "${args[@]}" >"$tmp/$cmd" 2>"$tmp/$cmd.err"; then
        : >"$tmp/$cmd.fail"
      else
        : >"$tmp/$cmd"
        sed -n '1p' "$tmp/$cmd.err" >"$tmp/$cmd.fail"
        [ -s "$tmp/$cmd.fail" ] || printf 'dispatch.sh %s failed\n' "$cmd" >"$tmp/$cmd.fail"
      fi
    done &
    # The full line of each card: start needs the task path, the repo and the read-only
    # count of each card.
    if ! BOARD_SCAN_OTHER=1 bash "$here/board-scan.sh" card "$board" '' >"$tmp/cards" 2>"$tmp/cards.err"; then
      cat "$tmp/cards.err" >&2
      wait
      exit 2
    fi
    bash "$here/board-scan.sh" rules >"$tmp/rules" 2>/dev/null || : >"$tmp/rules"
    bash "$here/board-scan.sh" inbox >"$tmp/inbox" 2>/dev/null || : >"$tmp/inbox"
    # The titles of the Done cards: a worker that is done can have its card there.
    awk '/^## / { d = ($0 ~ /^## ✅ Done[ \t\r]*$/); next }
      d && /^- \[.\] / && (i = index($0, "**")) {
        rest = substr($0, i + 2)
        if ((j = index(rest, "**")) > 1) print substr(rest, 1, j - 1)
      }' \
      "$vault/Boards/$board.md" >"$tmp/done"
    # Wait for the reads of dispatch.sh.
    wait
    # The repo of each queue card, from its project note.
    while IFS= read -r q; do
      project=$(jq -r '(.title_line + " " + (.context_line // ""))
        | [match("\\[\\[Projects/([^]|#]+)").captures[0].string][0] // empty' <<<"$q") || project=""
      repo=""
      [ -z "$project" ] || repo=$(project_repo "$vault/Projects/$project.md")
      jq -c --arg repo "$repo" '. + {repo: (if $repo == "" then null else $repo end)}' <<<"$q" || true
    done <"$tmp/queue" >"$tmp/queue.json"
    slugs="$(state_dir)/cards"
    [ -f "$slugs" ] || slugs=/dev/null
    jq -rn --slurpfile cards "$tmp/cards" --slurpfile inbox "$tmp/inbox" --rawfile rules "$tmp/rules" \
      --rawfile other "$tmp/cards.err" --rawfile donecards "$tmp/done" --rawfile slugs "$slugs" \
      --slurpfile workers "$tmp/workers" --slurpfile resumable "$tmp/resumable" \
      --slurpfile queue "$tmp/queue.json" --rawfile triage "$tmp/triage-check" \
      --rawfile wfail "$tmp/workers.fail" --rawfile rfail "$tmp/resumable.fail" \
      --rawfile qfail "$tmp/queue.fail" --rawfile tfail "$tmp/triage-check.fail" --arg vault "$vault" '
      # A section: its heading, its lines and a blank line. No section with no line.
      def section($name; $lines): if ($lines | length) > 0 then "== \($name) ==", $lines[], "" else empty end;
      def lines_of($text): $text | split("\n") | map(select(. != ""));
      def failed($text): lines_of($text) | map("failed: " + .);
      def links: if .links then " " + (.links | join(" ")) else "" end;
      def title: .title // (.title_line | sub("^- \\[.\\] "; ""));
      # The key of a title, as card_slug of dispatch.sh makes it.
      def key: ascii_downcase | gsub("[^a-z0-9]+"; "-") | sub("^-+"; "") | sub("-+$"; "");
      # The keys of a card: of its title with and with no [project] mark.
      def keys_of($t): [($t | sub("^\\[[^]]*\\] "; "") | key), ($t | key)] | unique;
      ($cards | last) as $sum
      | [$cards[:-1][] | .keys = keys_of(title)] as $all
      | ($all + [lines_of($donecards)[] | {title: ., column: "✅ Done", keys: keys_of(.)}]) as $known
      | ([lines_of($slugs)[] | split("\t") | select(length == 2) | {key: .[0], value: .[1]}] | from_entries) as $slug
      # The card of the worker name $n: the key of its slug in the cards file, or the one
      # card whose key is the name, or starts with it (with no -2 suffix) and a dash.
      | def card_of($n):
          ($n | sub("-[0-9]+$"; "")) as $base
          | [$known[] | select(.keys | index($slug[$n] // "\u0000"))] as $exact
          # Of more cards, take the one open card: a card can be in Done with the same title.
          | def one: if length == 1 then .[0]
              else [.[] | select(.column != "✅ Done")] | if length == 1 then .[0] else null end end;
          if ($exact | length) > 0 then $exact | one
          else [$known[] | select(.keys | any(. == $n or . == $base or startswith($base + "-")))] | one end;
      def who: if .mode == "triage" then {label: "triage"}
        else (card_of(.name // "")) as $c
          | if $c then {label: ($c | title), card: $c} else {label: "no card: \(.name)"} end end;
      def short: (.address // "") | .[-8:];
      # A read card: mode read, or the Answer: card of a research question (SKILL.md).
      def isread: .mode == "read" or (title | sub("^\\[[^]]*\\] "; "") | startswith("Answer: "));
      [$workers[] | . + who] as $w
      | [$resumable[] | . + who] as $r
      | [($w + $r)[] | .card | select(.) | .line | select(.)] as $taken
      | [$cards[:-1][] | select(.checked | not) | select(.line as $l | $taken | index($l) | not)
        | .reason = (if .home then "project of the board \(.home): send it there (boards.md)"
            elif .waits then "waits for \(.waits)"
            elif .owner and (.owner | test("^claude"; "i") | not) then "owner \(.owner)"
            elif .column == "⏳ Waiting On" then "in Waiting On"
            else null end)] as $open
      | [$open[] | select(.reason == null and .due)] as $due
      | [$due[] | select(.mode == "auto" and .repo != null and (.readonly // 0) > 0)] as $auto
      | ([$due[] | select(.mode != "auto" or .repo == null or (.readonly // 0) == 0)
          | (if .priority then .priority + " " else "" end) + title + " — "
            # A read card with no repo runs in the vault.
            + (if .repo then "[\(.repo)](file://\(.repo))"
              elif isread then "[\($vault)](file://\($vault))" else "no folder" end) + links
            + (if isread then " — read"
              elif .mode == "auto" and .repo == null then " — auto, no repo"
              elif .mode == "auto" then " — auto, no read-only list"
              else "" end)]
        # A queue card that is on the board already: boards.md adds nothing for it.
        + [$queue[] | select(((.title_line | [match("\\*\\*(.*?)\\*\\*").captures[0].string][0]) // "") as $qt
            | keys_of($qt) as $qk | [$all[] | select(.checked | not) | .keys[] | select(. as $k | $qk | index($k))] | length == 0)
          | ([.title_line | match("🔴|🟠|🟡|🟢").string][0]) as $p
          | ((.title_line | [match("\\*\\*(.*?)\\*\\*").captures[0].string][0]) // .title_line) as $t
          | (if $p then $p + " " else "" end) + $t + " — "
            + (if .repo then "[\(.repo)](file://\(.repo))" else "no folder" end)
            + " — from \(.from)" + (if .instruction == "start" then ", to start" else "" end)]) as $board
      | ($inbox | last) as $isum
      | section("Rules"; lines_of($rules)),
        section("Running workers"; if $wfail != "" then failed($wfail)
          elif ($w | length) == 0 then ["No running worker."] else
          [$w[] | "- \(.label) — \(if .waits then "waits for you" elif .status == "working" then "works" else .status // "no status" end) — [\(short)](renux://block/\(short))",
            "  report: \(.first_line // "none")\(if .card then " · column \(.card.column)" else "" end)"] end),
        section("Closed workers"; if $rfail != "" then failed($rfail) else
          ([$r[] | select(.done | not)] | to_entries | map("\(.key + 1). \(.value.label) — session \(.value.session) — report: \(if (.value.first_line // "") == "" then "none" else .value.first_line end)"))
          + [$r[] | select(.done) | "- \(.label) — session \(.session) — done"] end),
        section("Due automatic tasks"; [$auto[]
          | "- \(title) — task \(.task) — repo \(.repo) — prompt \(if .prompt then "yes" else "no" end)"]),
        # The numbers go on after the closed workers of the resume question: one answer
        # covers both lists.
        ([$r[] | select(.done | not)] | if $rfail != "" then 0 else length end) as $off
        | section("Due board tasks"; if ($board | length) == 0 then ["No due board task."] else
          [$board | to_entries[] | "\(.key + 1 + $off). \(.value)"] end),
        section("Cards that wait"; [($open[] | select(.reason) | "- \(title) — \(.reason)\(links)"),
          "Done: \($sum.done) cards."]),
        section("Long cards"; [$cards[:-1][] | select((.checked | not) and .context_long) | "- \(title)"]),
        section("Queue cards"; if $qfail != "" then failed($qfail) else
          # The lines of queue as they are: the steps of boards.md read them.
          [$queue[] | del(.repo) | tojson] end),
        section("Inbox"; if ($isum.inbox // 0) == 0 then [] else
          [($inbox[:-1][]
            | (.file | ltrimstr("_inbox/") | rtrimstr(".md")) as $name
            | (($name | capture("^(?<d>\\d{4}-\\d{2}-\\d{2})-(?<h>\\d{2})(?<m>\\d{2})\\d{2}$")
              | "\(.d) \(.h):\(.m)") // $name) as $when
            | (.text | gsub("\\s+"; " ") | sub("^ "; "") | sub(" $"; "")) as $t
            | "- \(.file) — \($when) — \(if ($t | length) > 100 then $t[:100] + "…" else $t end)"),
          "Projects of each board: " + ([$isum.boards | to_entries[]
            | "\(.key): \(.value | map(ltrimstr("Projects/") | rtrimstr(".md")) | join(", "))"] | join("; "))] end),
        section("Triage"; if $tfail != "" then failed($tfail) else lines_of($triage) end),
        section("Other headings"; lines_of($other))'
    ;;
  *)
    printf 'usage: board-scan.sh cards BOARD | card BOARD TEXT | find BOARD TEXT | prompt TASK | home PROJECT | inbox | rules | start BOARD\n' >&2
    exit 2
    ;;
esac
