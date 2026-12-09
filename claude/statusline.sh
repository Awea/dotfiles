#!/usr/bin/env bash
# Claude Code status line: the context size of the session, for example "ctx 46k/200k 23%".
# Claude Code sends the session JSON on stdin. The used tokens are the input, cache write
# and cache read tokens of the last API call. The used tokens and the percent are green
# below 100k tokens, yellow to 150k and red over 150k, for each window size: past 150k
# the model gets worse. The thresholds use the rounded count of the line, so "150k" is
# yellow and "151k" is red. Before the first message, the line shows 0 tokens.
#
# The script also writes the plan limits of the input (rate_limits: the 5-hour and 7-day
# percents and reset times) to a Prometheus text file. The Alloy of the leader reads it
# and pushes it to Grafana. The file goes to $CLAUDE_USAGE_STATE_DIR, by default
# ~/.local/state/claude-usage. With no rate_limits, the old file stays. A temp file and a
# mv keep a half-written file from Alloy. An error of this write does not change the line.
#
# It also writes "<cost> <tokens>" of the session to claude-budget/<session_id> in the
# state folder, for the hook budget-warn.sh: the model does not see the status line.
# Runs on Linux and macOS: it needs only bash and jq.
input=$(cat)

dir=${CLAUDE_USAGE_STATE_DIR:-$HOME/.local/state/claude-usage}
plan=$(jq -r '
  def samples($name):
    [(.rate_limits // {}) | to_entries[]
     | select(.key == "five_hour" or .key == "seven_day")
     | (.value // {})[$name] as $v | select($v | type == "number")
     | "\(.key)\t\($v)"];
  def block($metric; $rows):
    if ($rows | length) == 0 then empty
    else "# TYPE \($metric) gauge",
      ($rows[] | split("\t") | "\($metric){window=\"\(.[0])\"} \(.[1])")
    end;
  block("claude_plan_used_percent"; samples("used_percentage")),
  block("claude_plan_resets_at_seconds"; samples("resets_at"))' <<<"$input" 2>/dev/null)
if [ -n "$plan" ]; then
  {
    mkdir -p "$dir" &&
      tmp=$(mktemp "$dir/.plan.XXXXXX") &&
      printf '%s\n' "$plan" >"$tmp" &&
      mv -f "$tmp" "$dir/plan.prom"
  } 2>/dev/null || rm -f "${tmp:-}" 2>/dev/null
fi

jq -r '
  def size: (. / 1000 | round) as $k
            | if $k >= 1000 then (($k / 100 | round) / 10 | tostring) + "M"
              else ($k | tostring) + "k" end;
  .context_window as $c
  | if ($c.context_window_size // null) == null then "ctx ?"
    else
      ($c.current_usage // {}) as $u
      | (($u.input_tokens // 0) + ($u.cache_creation_input_tokens // 0)
         + ($u.cache_read_input_tokens // 0)) as $used
      | ($c.used_percentage // 0 | round) as $pct
      | ($used / 1000 | round) as $k
      | (if $k < 100 then 32 elif $k <= 150 then 33 else 31 end) as $color
      | "ctx \u001b[\($color)m\($used | size)\u001b[0m/\($c.context_window_size | size) "
        + "\u001b[\($color)m\($pct)%\u001b[0m"
    end' <<<"$input"

budget=$(jq -r '
  (.session_id // "" | tostring) as $id
  | select($id | test("^[A-Za-z0-9-]+$"))
  | (.context_window.current_usage // {}) as $u
  | "\($id) \(.cost.total_cost_usd // 0) \(($u.input_tokens // 0)
      + ($u.cache_creation_input_tokens // 0) + ($u.cache_read_input_tokens // 0))"
  ' <<<"$input" 2>/dev/null)
[ -n "$budget" ] || exit 0
budget_dir="${XDG_STATE_HOME:-$HOME/.local/state}/claude-budget"
id=${budget%% *}
# The temp file and the mv keep a half line from the hook.
{ mkdir -p "$budget_dir" && chmod 700 "$budget_dir" &&
  printf '%s\n' "${budget#* }" >"$budget_dir/$id.$$" &&
  mv "$budget_dir/$id.$$" "$budget_dir/$id"; } 2>/dev/null
exit 0
