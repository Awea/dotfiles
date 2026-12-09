---
name: live-data
description: Read the live data of a board - its databases with board-ro sql, TzKT, Nomad, Loki, AppSignal, Aiven and the board MCP servers - and test a query or a data rule on live data before a claim or a push. Keeps the results of these reads small.
---

# Live data

- To read live data, run `board-ro list`. It shows the databases, the MCP servers, the
  notebooks folder, the TzKT networks and the Nomad address of the board of the current
  folder.
- Run a read-only SQL query with `board-ro sql <db> "<query>"`. Write long output to a file.
- Read the TzKT API of the board with `board-ro tzkt <network> <path>` (GET only, for
  example `/v1/head`). Write long output to a file.
- Read the Nomad of the board with `board-ro nomad <path>` (GET only), not with the
  `nomad` command. It reads the jobs, allocations, deployments, evaluations and services,
  for example `/v1/job/<job>` for the running rev in `.Meta.rev`. It refuses the
  variables, the ACL and the logs. Write long output to a file.
- When an MCP server, a database or a TzKT login of the board fails, run `board-ro check`.
  It gives each login that fails, with its fix, for example `/mcp` or `gpg-unlock`.
- Run a read-only query without asking the user: SQL, an MCP read, an API read. Ask first
  only when the query is expensive, for example a full scan of a big table.
- Use the board MCP servers (for example Cloudflare, AppSignal) for the other live data.
- When you explore an idea on live data, run `board-ro notebook <topic>`. Write the
  queries and the result in that notebook, then commit it in the notebooks folder.

## Before a claim

- Before you claim that a query or a data rule works, and before you push it, run it on
  the live data with `board-ro sql`. Give the numbers in the claim: the rows it finds or
  changes. For a rule that writes, run a SELECT with the same conditions and give the
  count of rows it would change. When the board has no database for it, write "local
  test only" in the claim. When `board-ro sql` fails, run `board-ro check`, give its fix
  to the user and do not push.
- Agents only read a shared database: a read-only role with a `statement_timeout`, and no
  write credentials in the environment or in a file. The project `CLAUDE.md` has a short
  schema note.

## Keep the results small

A Loki read or an AppSignal log read gives 20 KB to 58 KB and fills the context.

- Loki: count the lines with `count_over_time` first. Then read with a `limit` of 20 or
  less, and keep only the fields you need with `line_format` or `regexp`.
- AppSignal logs: give a `limit` of 20 or less, and a time range of 1 hour or less.
- AppSignal metrics: use a daily resolution for a range of more than 2 days. Give a `*`
  tag only when you need a series for each value, for example for each host.
- AppSignal `get_app_resources` gives 22 KB: read it once in a session.
- Aiven `aiven_service_metrics_fetch`: call it with no `metrics` first. It gives the
  minimum, average, maximum and latest value of each metric, about 4 KB. A `metrics` list
  gives each data point, about 100 KB for one metric over a day. Give `metrics` only when
  you need the points in time, for example to find the start of a peak.
