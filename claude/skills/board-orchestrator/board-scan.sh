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
#       and no repo for each card. A card is due when it has no date, a date before
#       today, or the date of today and no time or a time of now or earlier. The time is
#       the @@{HH:MM} token (24 h) of the Kanban plugin, in the field time. The env
#       BOARD_SCAN_NOW ("YYYY-MM-DD HH:MM") sets today and now in the tests.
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
#   board-scan.sh like BOARD TITLE [SKIP]
#       Print "«TITLE» (WHERE)" for the likely duplicate of the new card TITLE, or
#       nothing. It compares the rare words of the titles with the cards of the open
#       columns (WHERE is the column) and of Done of the last 7 days (WHERE is "Done
#       YYYY-MM-DD", from ✅ YYYY-MM-DD or ✅ Mon D). It prints only the best card, at
#       a score of 0.45 or more and with 2 or more shared words. A card with the exact
#       title SKIP is never the duplicate.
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
#       runs rules, card BOARD '', inbox, and the reads queue, triage-check, workers,
#       resumable and chain show of dispatch.sh (BOARD_SCAN_DISPATCH in the tests). Each section is a
#       line "== NAME ==", its lines and a blank line. A section with no line is not
#       printed. The sections, in this order: Rules, Running workers and Closed workers
#       (each with its card), Chain (the status line of a running chain), Due automatic tasks, Due board tasks (the numbered list of
#       rule 4, the queue cards at the end), Cards that wait (and the done count), Long
#       cards (rule 8), Queue cards (the queue lines), Inbox (one line for each message,
#       with "board NAME" when its front matter names a board, only the messages of no
#       board or of this board, and the projects of each board), Triage and Other headings. A card of a running
#       or closed worker is in no due list, nor a card that waits for its turn in the
#       chain of the board (with BOARD_SCAN_CHAIN=off it is). A failed dispatch.sh read gives a line
#       "failed: <stderr>" in its section. The orchestrator copies the lists: it builds
#       no list of its own.
#       Exit 2 when card exits 2.
#   board-scan.sh due BOARD TITLE...
#       Print only the sections Due automatic tasks and Due board tasks of start, with
#       the cards of these titles. The board tasks are numbered from 1, with no queue
#       card. A section with no line is not printed. It runs no dispatch.sh: the
#       switchboard service runs it, and dispatch.sh resumable closes the terminal of a lost
#       worker. It reads the workers file of the state folder: the card of each record of
#       the board, live or not, is in no due list, as in start, nor a card of the chain.
#       Exit 2 with no TITLE, or when card exits 2.
#   board-scan.sh merged BOARD
#       Read the PRs that the cards of ⏳ Waiting On wait for: each URL after "waits for
#       merge: " on a context line, read with forge-find (FORGE_FIND_BIN, default
#       ~/.bin/forge-find), at most 4 at once. Print one line {title, url, state, addresses}
#       for each merged or closed PR (addresses: the worker addresses of 8 hex characters
#       on the context line), and one line {title, url, error} for each failed read or URL
#       that is not a PR. Then the line {board, checked, merged, failed, skipped}. It only
#       reads. The switchboard service runs it. With BOARD_SCAN_FORGE_TOKENS_ONLY=1 a
#       GitHub PR is read only with GH_TOKEN_<OWNER> (the owner in capitals, - as _), and
#       a PR of another host only with FORGEJO_ACCESS_TOKEN: else it is skipped. A read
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

# like_matches TITLES BOARD_FILE TODAY [SKIP]: each line of the file TITLES is "LINE<TAB>TITLE",
# with LINE the line of that card in BOARD_FILE (0 for a title that is not on the
# board). Print "LINE<TAB>TITLE<TAB>MATCH<TAB>WHERE" for each title with a likely
# duplicate: the card with the best score, in an open column (WHERE is the column) or
# in Done of the last 7 days (WHERE is "Done YYYY-MM-DD"), never the card at LINE, and
# never a card with the title SKIP ($4, optional).
like_matches() {
  # SKIP goes in the env: awk -v changes the backslashes of a value.
  LIKE_SKIP="${4:-}" awk -v today="$3" '
    BEGIN {
      skip = ENVIRON["LIKE_SKIP"]
      n = split("a an the and or of to in on for with by at from is are be it its this that as do does not no now why how what when which who can into than then only all any each one two our we you your i my me after before get set add make use run new old more less same", a, " ")
      for (i = 1; i <= n; i++) stop[a[i]] = 1
      split("Jan Feb Mar Apr May Jun Jul Aug Sep Oct Nov Dec", a, " ")
      for (i = 1; i <= 12; i++) mon[a[i]] = i
      split("📥 Backlog|📋 This Week|🔨 In Progress|⏳ Waiting On|✅ Done", a, "|")
      for (i = 1; i <= 5; i++) known[a[i]] = 1
      split(today, a, "-")
      ty = a[1] + 0
      tday = days(ty, a[2] + 0, a[3] + 0)
    }
    # A day number: the difference of two is the count of days between them.
    function days(y, m, d) {
      if (m <= 2) { y--; m += 12 }
      return 365 * y + int(y / 4) - int(y / 100) + int(y / 400) + int((153 * (m - 3) + 2) / 5) + d
    }
    # Cut an s (not the s of ss or us: process, status), then ing or ed, then a final e,
    # so that cache, cached, caches and caching give one word. 3 or more letters stay.
    function stem(w,   n) {
      n = length(w)
      if (n >= 4 && substr(w, n) == "s" && substr(w, n - 1, 1) != "s" && substr(w, n - 1, 1) != "u") n--
      if (n >= 6 && substr(w, n - 2, 3) == "ing") n -= 3
      else if (n >= 5 && substr(w, n - 1, 2) == "ed") n -= 2
      if (n >= 4 && substr(w, n, 1) == "e") n--
      return substr(w, 1, n)
    }
    # The words of a title, each once: no [project] mark, no link target, no stop word,
    # no word of less than 3 characters.
    function words(s,   n, k, w, out, seen, p) {
      s = tolower(s)
      if (substr(s, 1, 1) == "[" && (k = index(s, "] ")) > 0) s = substr(s, k + 2)
      gsub(/\]\([^)]*\)/, " ", s)
      gsub(/[^a-z0-9]+/, " ", s)
      n = split(s, p, " ")
      for (k = 1; k <= n; k++) {
        w = p[k]
        if (length(w) < 3 || (w in stop)) continue
        w = stem(w)
        if (w in seen) continue
        seen[w] = 1
        out = out " " w
      }
      return substr(out, 2)
    }
    function idf(w) { return log((nc + 1) / (((w in df) ? df[w] : 0) + 0.5)) }
    FILENAME == ARGV[1] {
      if ((k = index($0, "\t")) > 0) { nq++; ql[nq] = substr($0, 1, k - 1); qt[nq] = substr($0, k + 1) }
      next
    }
    /^## / { col = substr($0, 4); sub(/[ \t\r]+$/, "", col); next }
    /^- \[.\] / && (col in known) {
      title = substr($0, 7)
      if ((i = index($0, "**")) > 0 && (j = index(substr($0, i + 2), "**")) > 1) title = substr($0, i + 2, j - 1)
      nc++
      ct[nc] = title
      cline[nc] = FNR
      cw[nc] = words(title)
      n = split(cw[nc], p, " ")
      for (k = 1; k <= n; k++) df[p[k]]++
      if (col != "✅ Done") { where[nc] = col; next }
      y = 0
      if (match($0, /✅ [0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]/)) {
        split(substr($0, RSTART + RLENGTH - 10, 10), d, "-")
        y = d[1] + 0; m = d[2] + 0; dd = d[3] + 0
      } else if (match($0, /✅ [A-Z][a-z][a-z] [0-9][0-9]?/) && split(substr($0, RSTART, RLENGTH), d, " ") == 3 && (d[2] in mon)) {
        # The Kanban plugin date with no year: the last such day up to today.
        y = ty; m = mon[d[2]]; dd = d[3] + 0
        if (days(y, m, dd) > tday) y--
      }
      if (y > 0 && tday - days(y, m, dd) >= 0 && tday - days(y, m, dd) <= 7) where[nc] = sprintf("Done %04d-%02d-%02d", y, m, dd)
    }
    END {
      for (i = 1; i <= nc; i++) {
        n = split(cw[i], p, " ")
        for (k = 1; k <= n; k++) csum[i] += idf(p[k])
      }
      for (q = 1; q <= nq; q++) {
        split("", qs)
        qsum = 0
        n = split(words(qt[q]), p, " ")
        for (k = 1; k <= n; k++) { qs[p[k]] = 1; qsum += idf(p[k]) }
        best = 0; bi = 0
        for (i = 1; i <= nc; i++) {
          if (!(i in where) || cline[i] == ql[q] || (skip != "" && ct[i] == skip)) continue
          shared = 0; ssum = 0
          n = split(cw[i], p, " ")
          for (k = 1; k <= n; k++) if (p[k] in qs) { shared++; ssum += idf(p[k]) }
          if (shared < 2) continue
          score = ssum / ((qsum + csum[i]) / 2)
          if (score >= 0.45 && score > best) { best = score; bi = i }
        }
        if (bi) printf "%s\t%s\t%s\t%s\n", ql[q], qt[q], ct[bi], where[bi]
      }
    }' "$1" "$2"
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
    # The day and the time of now. BOARD_SCAN_NOW ("YYYY-MM-DD HH:MM") sets them in the tests.
    now=${BOARD_SCAN_NOW:-$(date '+%F %H:%M')}
    today=${now% *}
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
        --arg today "$today" --arg hhmm "${now#* }" --arg task "$task" --argjson task_exists "$task_exists" --arg mode "$mode" \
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
          # The planned time of the Kanban plugin: @@{HH:MM}, 24 h. Another form is no time.
          time: ([$tl | match("@@\\{((?:[01]\\d|2[0-3]):[0-5]\\d)\\}").captures[0].string][0] // null),
          title: ($tl | [match("\\*\\*(.*?)\\*\\*").captures[0].string][0] // null),
          owner: ($tl + "\n" + $cl | after("owner:([^,·\n]*)") | n),
          waits: ($tl + "\n" + $cl | after("waits for([^,·\n]*)") | n),
          # The orchestrator shows these links in its lists. A [[...]] link is not a URL.
          links: ([$tl + "\n" + $cl | match("\\[[^]\\[\n]*\\]\\([a-z][a-z0-9+.-]*://[^)\\s]+\\)"; "g").string]
            | if length == 0 then null else . end),
          task: ($task | n), task_exists: $task_exists}
        # A card of today with a time is due from that time. A time with no date changes
        # nothing.
        | .due = (.date == null or .date < $today
            or (.date == $today and (.time == null or .time <= $hhmm)))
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
    vmw=false
    [ "$(board_key "$board" vm-workers)" != true ] || vmw=true
    jq -cn --argjson vmw "$vmw" --argjson n "${summary[0]}" --arg dt "${summary[1]}" --arg dc "${summary[2]}" --arg flags "${summary[3]}" \
      --argjson other "${summary[4]}" --arg board "$board" --arg today "$today" --arg subcmd "$subcmd" \
      --argjson found "${summary[6]}" '
      ["📥 Backlog", "📋 This Week", "🔨 In Progress", "⏳ Waiting On", "✅ Done"] as $cols
      | $ARGS.positional as $p
      | {done: $n, board: $board, today: $today, vm_workers: $vmw,
        blank_after: ([range(5) | {key: $cols[.], value: ($flags[.:.+1] == "1")}] | from_entries),
        done_top: (if $dt == "" then null else {title_line: $dt, context_line: $dc} end),
        other: $other,
        projects: ([range(0; $p | length; 4) | {key: $p[.], value: (if $p[. + 1] == "" then {repo: null}
          else {repo: $p[. + 1], policy: $p[. + 2], readonly: ($p[. + 3] | tonumber)} end)}]
          | sort_by(.key) | from_entries)}
      | if $subcmd == "find" then .found = $found else . end' --args ${projects[@]+"${projects[@]}"}
    ;;
  like)
    board="${2:-}" title="${3:-}"
    if [ -z "$title" ]; then
      printf 'usage: board-scan.sh like BOARD TITLE\n' >&2
      exit 2
    fi
    file="$vault/Boards/$board.md"
    if [ -z "$board" ] || [ ! -f "$file" ]; then
      printf 'board-scan: no board %s in %s/Boards.\n' "$board" "$vault" >&2
      exit 2
    fi
    now=${BOARD_SCAN_NOW:-$(date '+%F %H:%M')}
    like_matches <(printf '0\t%s\n' "$title") "$file" "${now% *}" "${4:-}" |
      while IFS=$'\t' read -r _ _ match where; do printf '«%s» (%s)\n' "$match" "$where"; done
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
  start | due)
    subcmd=$1 board="${2:-}"
    if [ "$subcmd" = due ] && [ $# -lt 3 ]; then
      printf 'usage: board-scan.sh due BOARD TITLE...\n' >&2
      exit 2
    fi
    # The titles of due, as a JSON list. start takes all due cards.
    only=$(jq -cn '$ARGS.positional' --args "${@:3}")
    dispatch=${BOARD_SCAN_DISPATCH:-$here/dispatch.sh}
    tmp=$(mktemp -d "${TMPDIR:-/tmp}/board-scan.XXXXXX")
    trap 'rm -rf "$tmp"' EXIT
    if [ "$subcmd" = start ]; then
      # The reads of dispatch.sh, in the order of rule 1, while the board scan below runs.
      # A failed read gives its first stderr line, and start goes on: its section shows
      # the failure.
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
    else
      # due runs no dispatch.sh: the switchboard service runs it, and resumable closes the
      # terminal of a lost worker. The cards of all the worker records of the board, live
      # or not, are in no due list, as in start. So a name and a mode for each record is
      # enough.
      for cmd in queue triage-check workers resumable chain; do : >"$tmp/$cmd" && : >"$tmp/$cmd.fail"; done
      workers="$(state_dir)/workers"
      if [ -f "$workers" ]; then
        while IFS=$'\t' read -r _ mode wboard _ _ _ name; do
          [ "$wboard" = "$board" ] || continue
          jq -cn --arg name "$name" --arg mode "$mode" '{name: $name, mode: $mode}'
        done <"$workers" >"$tmp/workers"
      fi
    fi
    # The full line of each card: start needs the task path, the repo and the read-only
    # count of each card.
    if ! BOARD_SCAN_OTHER=1 bash "$here/board-scan.sh" card "$board" '' >"$tmp/cards" 2>"$tmp/cards.err"; then
      cat "$tmp/cards.err" >&2
      wait
      exit 2
    fi
    : >"$tmp/rules"
    : >"$tmp/inbox"
    if [ "$subcmd" = start ]; then
      bash "$here/board-scan.sh" rules >"$tmp/rules" 2>/dev/null || : >"$tmp/rules"
      bash "$here/board-scan.sh" inbox >"$tmp/inbox" 2>/dev/null || : >"$tmp/inbox"
    fi
    # The titles of the Done cards: a worker that is done can have its card there.
    awk '/^## / { d = ($0 ~ /^## ✅ Done[ \t\r]*$/); next }
      d && /^- \[.\] / && (i = index($0, "**")) {
        rest = substr($0, i + 2)
        if ((j = index(rest, "**")) > 1) print substr(rest, 1, j - 1)
      }' \
      "$vault/Boards/$board.md" >"$tmp/done"
    # Wait for the reads of dispatch.sh.
    wait
    # The cards of a running chain (chain.sh) that wait for their turn: the orchestrator
    # starts them one by one, so they are in no due list. chain next of dispatch.sh reads
    # due with BOARD_SCAN_CHAIN=off.
    chainf="$(state_dir)/chain/$(board_slug "$board").tsv"
    { [ "${BOARD_SCAN_CHAIN:-}" != off ] && [ -f "$chainf" ]; } || chainf=/dev/null
    # The repo of each queue card, from its project note.
    while IFS= read -r q; do
      project=$(jq -r '(.title_line + " " + (.context_line // ""))
        | [match("\\[\\[Projects/([^]|#]+)").captures[0].string][0] // empty' <<<"$q") || project=""
      repo=""
      [ -z "$project" ] || repo=$(project_repo "$vault/Projects/$project.md")
      jq -c --arg repo "$repo" '. + {repo: (if $repo == "" then null else $repo end)}' <<<"$q" || true
    done <"$tmp/queue" >"$tmp/queue.json"
    # The likely duplicate of each open card and each queue card.
    now=${BOARD_SCAN_NOW:-$(date '+%F %H:%M')}
    { jq -r 'select(.line and (.checked | not)) | "\(.line)\t\(.title // (.title_line | sub("^- \\[.\\] "; "")))"' "$tmp/cards"
      jq -r '"0\t" + ((.title_line | [match("\\*\\*(.*?)\\*\\*").captures[0].string][0]) // .title_line)' "$tmp/queue.json"
    } >"$tmp/titles"
    like_matches "$tmp/titles" "$vault/Boards/$board.md" "${now% *}" >"$tmp/like"
    slugs="$(state_dir)/cards"
    [ -f "$slugs" ] || slugs=/dev/null
    jq -rn --slurpfile cards "$tmp/cards" --slurpfile inbox "$tmp/inbox" --rawfile rules "$tmp/rules" \
      --rawfile other "$tmp/cards.err" --rawfile donecards "$tmp/done" --rawfile slugs "$slugs" --rawfile likes "$tmp/like" \
      --slurpfile workers "$tmp/workers" --slurpfile resumable "$tmp/resumable" \
      --slurpfile queue "$tmp/queue.json" --rawfile triage "$tmp/triage-check" \
      --rawfile wfail "$tmp/workers.fail" --rawfile rfail "$tmp/resumable.fail" \
      --rawfile qfail "$tmp/queue.fail" --rawfile tfail "$tmp/triage-check.fail" --arg vault "$vault" \
      --rawfile chain "$tmp/chain" --rawfile cfail "$tmp/chain.fail" --rawfile chained "$chainf" \
      --arg bslug "$(board_slug "$board")" --arg subcmd "$subcmd" --argjson only "$only" '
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
      # The mark of the likely duplicate of the card at line $l, or of the queue title $t.
      ([lines_of($likes)[] | split("\t") | select(length == 4)
        | {line: (.[0] | tonumber), title: .[1], text: " — likely duplicate of «\(.[2])» (\(.[3]))"}]) as $like
      | def dup($l; $t): [$like[] | select(if $l > 0 then .line == $l else .title == $t end) | .text][0] // "";
      [$workers[] | . + who] as $w
      | [$resumable[] | . + who] as $r
      | [($w + $r)[] | .card | select(.) | .line | select(.)] as $taken
      | [$cards[:-1][] | select(.checked | not) | select(.line as $l | $taken | index($l) | not)
        | .reason = (if .home then "project of the board \(.home): send it there (boards.md)"
            elif .waits then "waits for \(.waits)"
            elif .owner and (.owner | test("^claude"; "i") | not) then "owner \(.owner)"
            elif .column == "⏳ Waiting On" then "in Waiting On"
            else null end)] as $open
      | [lines_of($chained)[] | split("\t") | select(.[0] == "wait" or .[0] == "next") | .[1]] as $inchain
      | [$open[] | select(.reason == null and .due)
        | select(title as $t | $inchain | index([$t]) | not)
        # due: only the cards of the given titles.
        | select($subcmd == "start" or (title as $t | any($only[]; . == $t)))] as $due
      | [$due[] | select(.mode == "auto" and .repo != null and (.readonly // 0) > 0)] as $auto
      | ([$due[] | select(.mode != "auto" or .repo == null or (.readonly // 0) == 0)
          | (if .priority then .priority + " " else "" end) + title + " — "
            # A read card with no repo runs in the vault.
            + (if .repo then "[\(.repo)](file://\(.repo))"
              elif isread then "[\($vault)](file://\($vault))" else "no folder" end) + links
            + (if isread then " — read"
              elif .mode == "auto" and .repo == null then " — auto, no repo"
              elif .mode == "auto" then " — auto, no read-only list"
              else "" end) + dup(.line; "")]
        # A queue card that is on the board already: boards.md adds nothing for it.
        + [$queue[] | select(((.title_line | [match("\\*\\*(.*?)\\*\\*").captures[0].string][0]) // "") as $qt
            | keys_of($qt) as $qk | [$all[] | select(.checked | not) | .keys[] | select(. as $k | $qk | index($k))] | length == 0)
          | ([.title_line | match("🔴|🟠|🟡|🟢").string][0]) as $p
          | ((.title_line | [match("\\*\\*(.*?)\\*\\*").captures[0].string][0]) // .title_line) as $t
          | (if $p then $p + " " else "" end) + $t + " — "
            + (if .repo then "[\(.repo)](file://\(.repo))" else "no folder" end)
            + " — from \(.from)" + (if .instruction == "start" then ", to start" else "" end) + dup(0; $t)]) as $board
      | ($inbox | last) as $isum
      | [$auto[] | "- \(title) — task \(.task) — repo \(.repo) — prompt \(if .prompt then "yes" else "no" end)"] as $autolines
      # due: the two due lists only, with no line when a list is empty.
      | if $subcmd == "due" then
          section("Due automatic tasks"; $autolines),
          section("Due board tasks"; [$board | to_entries[] | "\(.key + 1). \(.value)"])
        else
        section("Rules"; lines_of($rules)),
        section("Running workers"; if $wfail != "" then failed($wfail)
          elif ($w | length) == 0 then ["No running worker."] else
          [$w[] | "- \(.label) — \(if .waits then "waits for you" elif .status == "working" then "works" else .status // "no status" end) — [\(short)](renux://block/\(short))",
            "  report: \(.first_line // "none")\(if .card then " · column \(.card.column)" else "" end)"] end),
        section("Closed workers"; if $rfail != "" then failed($rfail) else
          ([$r[] | select(.done | not)] | to_entries | map("\(.key + 1). \(.value.label) — session \(.value.session) — report: \(if (.value.first_line // "") == "" then "none" else .value.first_line end)"))
          + [$r[] | select(.done) | "- \(.label) — session \(.session) — done"] end),
        section("Chain"; if $cfail != "" then failed($cfail) else lines_of($chain) | map(select(. != "No chain.")) end),
        section("Due automatic tasks"; $autolines),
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
        # A message with a board (its front matter names it) shows only on that board.
        ([$inbox[:-1][] | select(.board == null or .board == $bslug)]) as $mine |
        section("Inbox"; if ($mine | length) == 0 then [] else
          [($mine[]
            | (.file | ltrimstr("_inbox/") | rtrimstr(".md")) as $name
            | (($name | capture("^(?<d>\\d{4}-\\d{2}-\\d{2})-(?<h>\\d{2})(?<m>\\d{2})\\d{2}$")
              | "\(.d) \(.h):\(.m)") // $name) as $when
            | (.text | gsub("\\s+"; " ") | sub("^ "; "") | sub(" $"; "")) as $t
            | (if .board then "board \(.board) — " else "" end) as $for
            | "- \(.file) — \($when) — \($for)\(if ($t | length) > 100 then $t[:100] + "…" else $t end)"),
          "Projects of each board: " + ([$isum.boards | to_entries[]
            | "\(.key): \(.value | map(ltrimstr("Projects/") | rtrimstr(".md")) | join(", "))"] | join("; "))] end),
        section("Triage"; if $tfail != "" then failed($tfail) else lines_of($triage) end),
        section("Other headings"; lines_of($other))
        end'
    ;;
  merged | ci)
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
    if [ "$kind" = merged ]; then
      url_re='waits for merge: (https://[^])>`[:space:]]+)'
      reader=read_pr
    else
      url_re='waits for ci: (https://[^])>`[:space:]]+)'
      reader=read_ci
    fi
    n=0
    titles=() urls=()
    while IFS=$'\t' read -r -d $'\x1e' title addrs ctx; do
      rest=$ctx
      while [[ "$rest" =~ $url_re ]]; do
        url=${BASH_REMATCH[1]}
        rest=${rest#*"${BASH_REMATCH[0]}"}
        url=${url%[.,]}
        n=$((n + 1))
        titles[n]=$title urls[n]=$url
        while [ "$(jobs -rp | wc -l)" -ge 4 ]; do wait -n || true; done
        "$reader" "$n" "$title" "$url" "$addrs" &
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
    else
      jq -sc --arg b "$board" --argjson c "$checked" --argjson s "$skipped" \
        '{board: $b, checked: $c, ended: ([.[] | select(.state and .state != "running")] | length), failed: ([.[] | select(.error)] | length), skipped: $s}' "$work/all"
    fi
    ;;
  *)
    printf 'usage: board-scan.sh cards BOARD | card BOARD TEXT | find BOARD TEXT | like BOARD TITLE [SKIP] | prompt TASK | home PROJECT | inbox | rules | start BOARD | due BOARD TITLE... | merged BOARD | ci BOARD\n' >&2
    exit 2
    ;;
esac
