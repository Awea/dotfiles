# shellcheck shell=sh
# The Claude Code telemetry of the vault leader host: its Claude Code sessions send their
# token, cost and active time metrics to the local Alloy (system/claude-usage), which
# pushes them to Grafana. Only counters: no logs, no traces, no prompt. The leader
# is the host that the first line of ~/second-brain/.vault-leader names, as vault_host
# of bin.symlink/lib/vault.sh tells it. The other hosts (the sandboxes) get nothing.
# ~/.zshenv sources this file. Port 14318, not 4318: a dev stack can hold 4318. Only the
# metrics vars: the traces and logs of another OTel program keep their default endpoint.
if [ -r "$HOME/second-brain/.vault-leader" ]; then
  IFS= read -r _claude_otel_leader <"$HOME/second-brain/.vault-leader" || true
  if [ "$(uname)" = Darwin ]; then
    _claude_otel_host=$(scutil --get LocalHostName 2>/dev/null)
  else
    _claude_otel_host=$(hostname -s 2>/dev/null)
  fi
  if [ -n "$_claude_otel_host" ] && [ "$_claude_otel_leader" = "$_claude_otel_host" ]; then
    export CLAUDE_CODE_ENABLE_TELEMETRY=1
    export OTEL_METRICS_EXPORTER=otlp
    export OTEL_EXPORTER_OTLP_METRICS_PROTOCOL=http/protobuf
    export OTEL_EXPORTER_OTLP_METRICS_ENDPOINT=http://127.0.0.1:14318/v1/metrics
    export OTEL_EXPORTER_OTLP_METRICS_TEMPORALITY_PREFERENCE=cumulative
    export OTEL_METRICS_INCLUDE_REPOSITORY=true
    export OTEL_METRICS_INCLUDE_ACCOUNT_UUID=false
  fi
  unset _claude_otel_leader _claude_otel_host
fi
