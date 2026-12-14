# shellcheck shell=sh
# The Claude Code telemetry of a usage host: its Claude Code sessions send their token,
# cost and active time metrics to the local Alloy (system/claude-usage), which pushes them
# to Grafana. Only counters: no logs, no traces, no prompt. A usage host is a host with a
# push password in ~/.config/claude-usage (server-playbooks gives it). The other hosts get
# nothing. ~/.zshenv sources this file. Port 14318, not 4318: a dev stack can hold 4318.
# Only the metrics vars: the traces and logs of another OTel program keep their default
# endpoint.
if [ -r "$HOME/.config/claude-usage/push-password" ]; then
  export CLAUDE_CODE_ENABLE_TELEMETRY=1
  export OTEL_METRICS_EXPORTER=otlp
  export OTEL_EXPORTER_OTLP_METRICS_PROTOCOL=http/protobuf
  export OTEL_EXPORTER_OTLP_METRICS_ENDPOINT=http://127.0.0.1:14318/v1/metrics
  export OTEL_EXPORTER_OTLP_METRICS_TEMPORALITY_PREFERENCE=cumulative
  export OTEL_METRICS_INCLUDE_REPOSITORY=true
  export OTEL_METRICS_INCLUDE_ACCOUNT_UUID=false
fi
