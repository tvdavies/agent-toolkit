## Ad-hoc queries

Production VictoriaMetrics and Loki have no per-query bound that holds, so one
bad query takes them down for everyone:

- On 20 Oct 2026 a worker's hand-written range query,
  `max by (pod)(agent_sandbox_runner_output_sync_consecutive_failures) >= 3` over
  5 days at step 60, OOM-killed vmsingle. Its memory limiter estimated 2,000
  groups; the churning runner pods made about 27,600, about 3.2 GB
  ([LLE-16077](https://linear.app/lleverage/issue/LLE-16077)).
- On 14 Oct 2026 one LogQL query with an epoch-sized range OOM-killed Loki
  ([LLE-15393](https://linear.app/lleverage/issue/LLE-15393)).

So every ad-hoc query, in production or staging, goes through `scripts/query.sh`.
It opens and closes its own port-forward, checks the query before sending it, and
refuses unsafe shapes (exit 3) with the safe shape in the message. Never curl
VictoriaMetrics or Loki, open your own port-forward to them, or use logcli or
Grafana's API instead. When it refuses, reshape the query; don't split it into a
run of back-to-back smaller ones.

```bash
# Several days: one instant rollup, aggregated without pod.
scripts/query.sh vm 'count(max_over_time(agent_sandbox_runner_output_sync_consecutive_failures[5d]) >= 3)'
scripts/query.sh vm 'topk(10, max_over_time(agent_sandbox_runner_output_sync_consecutive_failures[5d]))'
# A trend: a range of 24h or less (the step defaults to about 360 points).
scripts/query.sh vm 'sum by (destination_namespace) (rate(hubble_http_requests_total{status=~"5.."}[5m]))' --range 6h
# Log lines (newest first) and log counts.
scripts/query.sh loki '{namespace="app"} |= "error"' --range 30m --limit 50
scripts/query.sh loki 'sum by (namespace) (count_over_time({namespace=~"org-.*", container="workflow-service"} |= "timeout" [1h]))'
# Check a query without sending it.
scripts/query.sh vm '<query>' --dry-run
```

| Question | Safe shape | Refused |
| --- | --- | --- |
| Anything over more than 24h | One instant `[Nd]` rollup (7d at most) under an aggregation without pod: `max(...)`, `count(... >= 3)`, `topk(10, ...)` for the worst pods | `--range` over 24h; `by (pod)`, `by (instance)` or another per-pod label, `without (...)`, or no aggregation on a window over 24h |
| A trend | `--range` of 24h or less, at most 1440 points per series | A step that makes more points; `[windows]` over 24h inside a range query; subqueries over 1440 points |
| Per pod | A window of 24h or less | Per-pod grouping over more than 24h |
| Metrics | A metric name in every selector | `{namespace="x"}` with no metric name; `__name__=~"..."` |
| Logs | `--range` and LogQL `[ranges]` of 24h or less; an exact namespace, container or app matcher; `--limit` up to 5000 (default 100) | Ranges over 24h; selectors that narrow nothing (`=~".+"`, negations, `job` or `level` alone); a regex-only selector such as `namespace=~"org-.*"` over more than 6h |

Output is one JSON line per series (`{metric, value}`, or `{metric, points, min,
max, last}` for a range) or per log line, at most `--max-series` (default 50)
series; `--raw` prints the API's JSON. The guard is a lint, not a full parser, and
errs towards refusing. If it refuses a query that is genuinely safe, reshape it
and mention it in your result; don't route around it.
