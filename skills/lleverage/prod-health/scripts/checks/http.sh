#!/usr/bin/env bash
# HTTP: 5xx and unexpected 4xx (401/403/404/429) by service and by route.
# Usage: http.sh [--env production|staging] [--window 30m] [--end ISO] [--json] [--raw]
# Sources:
#   - Hubble L7 metrics in VictoriaMetrics (hubble_http_requests_total): status by
#     destination namespace/workload for ingress traffic. No paths.
#   - Loki structured request logs: JSON lines with status/statusCode plus
#     endpoint/url/path/route (app, credential-service, gotenberg, ...), and
#     uvicorn access lines ("GET /path HTTP/1.1" 401). Routes are normalised.
#     JSON lines with a status but no path and no method aren't requests
#     (Kubernetes API retries, outbound-call failures, metric lines) and are skipped,
#     counted in data.http_skipped_no_path(_by) but never series.
# Health checks, metrics scrapes and kube probes are excluded.
set -uo pipefail
. "$(dirname "$0")/../lib/common.sh"
[[ " $* " == *" -h "* || " $* " == *" --help "* ]] && { ph_usage "$0"; exit 0; }
ph_parse_common "$@"
ph_result_init http
ph_have_kube || ph_bail "$(ph_kube_why)"
W="${PH_WIN_S}s"

# --- Hubble: status by destination ------------------------------------------------
if ph_ensure_vm; then
  hub="$(ph_vm_query "sum by (destination_namespace, destination_workload, status) (increase(hubble_http_requests_total{status=~\"4..|5..\"}[$W])) >= 1")"
  tot="$(ph_vm_query "sum by (destination_namespace) (increase(hubble_http_requests_total[$W]))")"
  if [ -n "$hub" ]; then
    # workflow-service's 421s get their own key that is recorded but never raised (TASK-11652,
    # Tom's call on 9 Dec 2026). Since LLE-15823 (lleverage-ai/lleverage#11283, 8 Dec 2026) it
    # answers requests for made-up subdomains and scanner paths on unknown hosts with 421
    # instead of 404, so internet scanner sweeps landed in http.svc:workflow-service|4xx and
    # raised it from 8 Dec 16:06Z (645 in 15m at 11:40-11:55Z on 9 Dec, all GET 421 from
    # public ingress) while the service's daily 4xx total stayed flat. Alertmanager's
    # WorkflowUnknownOrgSweep covers the sweeps. Only workflow-service and only 421: its
    # 400/403/404 and other 4xx, and 421s from any other service, still count as before.
    while IFS='|' read -r n ns wl st; do
      [ -n "$ns" ] || continue
      case "$st" in 5*) cls="$st"; o='{"min_new":5,"min_spike":10,"hint":"high"}' ;;
        401|403|404|429) cls="$st"; o='{"min_new":20,"min_spike":30,"hint":"low"}' ;;
        421) cls=421; o='{"rules":[],"hint":"low"}' ;;
        *) cls=4xx; o='{"min_new":30,"min_spike":50,"hint":"low"}' ;; esac
      ph_series "http.svc:$ns${wl:+/$wl}|$cls" "$n" "HTTP $cls to $ns${wl:+/$wl} (hubble)" \
        "$(jq -c --arg ns "$ns" '{rules:["new","spike"]} + . + {namespace:$ns}' <<<"$o")"
    done < <(echo "$hub" | jq -r '.[] | "\(.value[1] | tonumber | round)|\(.metric.destination_namespace // "")|\(.metric.destination_workload // "")|\(.metric.status)"' \
      | awk -F'|' '{ k=$2 FS $3 FS (($4 ~ /^5/ || $4=="401" || $4=="403" || $4=="404" || $4=="429" || ($4=="421" && $2=="workflow-service")) ? $4 : "4xx"); s[k]+=$1 } END { for (k in s) print s[k] FS k }' | sort -rn)
    ph_data hubble_5xx "$(echo "$hub" | jq '[.[] | select(.metric.status | startswith("5")) | .value[1] | tonumber] | add // 0 | round')"
    ph_data hubble_total "$(echo "$tot" | jq '[.[].value[1] | tonumber] | add // 0 | round')"
  else
    ph_unavailable "hubble_http_requests_total query failed"
  fi
else
  ph_unavailable "VictoriaMetrics port-forward failed"
fi

# --- Loki: routes ------------------------------------------------------------------
if ph_ensure_loki; then
  SEL='{job="loki.source.kubernetes.pod_logs", namespace!~"loki|monitoring|kube-system"}'
  PROBE='(?i)"(url|path|endpoint|uri)":"/(health|healthz|ready|readyz|live|livez|metrics)[/"?]'
  # Skip expired Lleverage MCP device sign-ins polling /api/v1/me/projects (TASK-5853, Tom's call
  # on 9 Nov 2026). The MCP probes /me/projects on every tools/list while it holds a device
  # credential and keeps it after a 401, so one client past the 24h idle timeout logs 4 401s a
  # minute: http.route:app|GET /api/v1/me/projects|401 raised High on 1 Nov (392 in 24h) and
  # 8 Nov (58 in a 15m window), both Noise. Only app v1 request lines on that exact route with
  # status 401, a lleverage-mcp/… (claude-code-plugin/…) user agent and principal, userId and
  # tokenId all null: other /me/projects 401s, other routes and user agents still count, and
  # Hubble's http.svc:app|401 can't see user agents so it still counts these too.
  # LogQL can't test the line inside a label filter, so a label_format template marks them.
  MCPDROP='| label_format ph_mcp=`{{ if and (eq .namespace "app") (contains "\"route\":\"/api/v1/me/projects\"" __line__) (contains "\"status\":401" __line__) (contains "\"userAgent\":\"lleverage-mcp/" __line__) (contains "(claude-code-plugin/" __line__) (contains "\"principal\":null" __line__) (contains "\"userId\":null" __line__) (contains "\"tokenId\":null" __line__) }}1{{ end }}` | ph_mcp="" | drop ph_mcp'
  # Skip actions-gateway approval challenges (TASK-11132, Tom's call on 7 Dec 2026). Since #12289 put
  # table writes behind the gateway, every write that needs a person's approval first gets a 409
  # APPROVAL_REQUIRED, the normal approval handshake: http.route:actions-gateway|POST /|409 raised
  # on 7 Dec (114 in 15m) with all 275 of the day's 409s being approval challenges. Only
  # actions-gateway lines with statusCode 409 and errorCode APPROVAL_REQUIRED are dropped (the
  # gateway logs errorCode from lleverage-ai/lleverage#12454); CONFLICT and APPROVAL_REPLAYED 409s,
  # lines without an errorCode and other services still count, and so does Hubble's http.svc.
  APPROVALDROP='| label_format ph_approval=`{{ if and (eq .namespace "actions-gateway") (contains "\"statusCode\":409" __line__) (contains "\"errorCode\":\"APPROVAL_REQUIRED\"" __line__) }}1{{ end }}` | ph_approval="" | drop ph_approval'
  json_q="sum by (namespace, method, endpoint, url, path, route, uri, status, statusCode) (count_over_time($SEL |~ \`\"(status|statusCode)\":\\s*\"?[45][0-9]{2}\\b\` !~ \`$PROBE\` $MCPDROP $APPROVALDROP | json method=\"method\", endpoint=\"endpoint\", url=\"url\", path=\"path\", route=\"route\", uri=\"uri\", status=\"status\", statusCode=\"statusCode\" | __error__=\"\" [$W]))"
  acc_q="sum by (namespace, method, path, status) (count_over_time($SEL |~ \`\" [45][0-9]{2} \` !~ \`/(health|metrics|ready|live)\` | regexp \`\"(?P<method>[A-Z]+) (?P<path>\\S+) HTTP/[0-9.]+\" (?P<status>[45][0-9]{2})\` | __error__=\"\" [$W]))"
  jres="$(ph_tmp)/routes-json.json"; ares="$(ph_tmp)/routes-access.json"
  ph_loki_metric "$json_q" >"$jres" || { echo '[]' >"$jres"; ph_unavailable "Loki structured request-log query failed"; }
  ph_loki_metric "$acc_q" >"$ares" || { echo '[]' >"$ares"; ph_unavailable "Loki access-log query failed"; }
  out="$(PYTHONDONTWRITEBYTECODE=1 python3 "$PH_LIB_DIR/normalise.py" http-routes "$jres" "$ares")"
  agg="$(grep -v '"skipped_no_path"' <<<"$out")"
  skip="$(grep '"skipped_no_path"' <<<"$out")"
  # Counted for the record only: these are data, never series, so they can't raise.
  sn="$(jq '.skipped_no_path // 0' <<<"$skip" 2>/dev/null)"; sby="$(jq -c '.skipped_no_path_by // {}' <<<"$skip" 2>/dev/null)"
  ph_data http_skipped_no_path "${sn:-0}"
  ph_data http_skipped_no_path_by "${sby:-"{}"}"
  nroutes=0
  while read -r a; do
    [ -n "$a" ] || continue
    nroutes=$((nroutes + 1))
    st="$(jq -r .status <<<"$a")"; ns="$(jq -r .ns <<<"$a")"; cls="$(jq -r .cls <<<"$a")"
    # Auth failures on one route are usually a broken client or capability flow (LLE-13962).
    case "$st" in 5*) o='{"min_new":5,"min_spike":10,"hint":"high"}' ;; 401|403) o='{"min_new":20,"min_spike":30,"hint":"high"}' ;;
      *) o='{"min_new":20,"min_spike":30,"hint":"low"}' ;; esac
    ph_series "http.route:$cls|$(jq -r '"\(.method) \(.route)|\(.status)"' <<<"$a" | sed 's/^ //')" "$(jq -r .n <<<"$a")" \
      "$(jq -r '"HTTP \(.status) on \(if (.nss | length) > 1 then "\(.cls) (\(.nss | length) ns)" else .ns end) \(.method) \(.route)"' <<<"$a" | sed 's/  / /')" \
      "$(jq -c --arg ns "$ns" --arg q "$(jq -r .query <<<"$a")" --argjson nss "$(jq -c .nss <<<"$a")" \
        '. + {rules:["new","spike"], namespace:$ns, evidence:{query:$q, namespaces:$nss}}' <<<"$o")"
  done <<<"$agg"
  ph_data routes "$(echo "$agg" | jq -sc '[.[:15][] | del(.query)]')"
else
  ph_unavailable "Loki port-forward failed; route-level view skipped"
fi

ph_data summary "$(jq -nc --argjson d "$(cat "$PH_DATA")" --arg r "${nroutes:-0}" \
  '"hubble: \($d.hubble_5xx // "?") 5xx of \($d.hubble_total // "?") requests; logged 4xx/5xx routes: \($r)" +
   (if ($d.routes // []) | length > 0 then " (top: " + ([$d.routes[:3][] | "\(.status) \(.route) x\(.n)"] | join(", ")) + ")" else "" end)')"
ph_emit
