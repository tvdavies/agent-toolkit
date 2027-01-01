#!/usr/bin/env bash
# Loki: error and warn volume by namespace, plus normalised error signatures
# (ids, numbers and hashes masked) so new or sharply increased messages stand out.
# Usage: loki-errors.sh [--env production|staging] [--window 30m] [--end ISO] [--json] [--raw]
#        [--limit N]   max lines fetched per query for signatures (default 5000, Loki's cap)
# Signatures come from lines with a level=error/fatal label plus unlabelled lines
# that look like errors (Error:, Unhandled, Traceback, panic, prisma:error).
set -uo pipefail
. "$(dirname "$0")/../lib/common.sh"
[[ " $* " == *" -h "* || " $* " == *" --help "* ]] && { ph_usage "$0"; exit 0; }
ph_parse_common "$@"
LIMIT=5000
set -- "${PH_ARGS[@]+"${PH_ARGS[@]}"}"
while [ "$#" -gt 0 ]; do case "$1" in --limit) LIMIT="$2"; shift 2 ;; *) shift ;; esac; done
ph_result_init loki-errors
ph_ensure_loki || ph_bail "${PH_KUBE_ERROR:-Loki port-forward failed}"

SEL='job="loki.source.kubernetes.pod_logs"'
EXCL='namespace!~"loki|monitoring"'
W="${PH_WIN_S}s"
ERR_LVL='(?i)(error|err|fatal|crit.*|panic)'
# Skip Gotenberg's Chromium pinning-proxy denials in the warn count (TASK-5521, Tom's call):
# `CONNECT blocked for 'www.google.com:443' … matches the expression from the denied list`
# (also optimizationguide-pa, gstatic) from logger chromium.browser.pinning-proxy. Since the
# Chrome 156 image (infrastructure#724) every conversion logs 3-6 of them, so the count tracks
# PDF traffic: 552/h on 6 Nov 14:00-14:15Z for 30 healthy conversions. Only those lines, only
# in gotenberg-service: its `'cid:…'` denials and every other warn still count.
# Also skip workflow-service's "Recovered structured output with a relaxed JSON extraction after
# a strict parse failure" in every org (TASK-10535, Tom's call): it is logged when the LLM node's
# relaxed-JSON fallback succeeds, so it tracks builders' LLM traffic, not failures (Houdijk
# 151 lines on 3 Dec 20:02-21:26Z, about 8% of 1,915 healthy calls). Only that exact message,
# only from the workflow-service container: its other warns still count.
# Also skip memory-service's "Permitted unscoped internal token while
# REQUIRE_SCOPED_INTERNAL_TOKENS is false" (TASK-10914): added on purpose in
# lleverage#12285 (LLE-13532) and logged once per internal request with an unscoped token, so
# it tracks traffic (744 of 782 memory-service warns on 4 Dec 19:00Z-5 Dec 09:20Z, up to
# 162/h against the 37.5/h baseline). Only that exact message, only in memory-service.
# Remove it once REQUIRE_SCOPED_INTERNAL_TOKENS is on in production.
# LogQL can't test the line inside a label filter, so a label_format template marks matching lines.
WARNDROP='| label_format ph_pp=`{{ if or (and (eq .namespace "gotenberg-service") (contains "chromium.browser.pinning-proxy" __line__) (contains "CONNECT blocked for " __line__) (contains "matches the expression from the denied list" __line__)) (and (eq .container "workflow-service") (contains "Recovered structured output with a relaxed JSON extraction after a strict parse failure" __line__)) (and (eq .namespace "memory-service") (contains "Permitted unscoped internal token while REQUIRE_SCOPED_INTERNAL_TOKENS is false" __line__)) }}1{{ end }}` | ph_pp="" | drop ph_pp'

for lvl in error warn; do
  re="$ERR_LVL"; drop=''
  [ "$lvl" = warn ] && { re='(?i)(warn|warning)'; drop=" $WARNDROP"; }
  res="$(ph_loki_metric "sum by (namespace) (count_over_time({$SEL, level=~\"$re\"}$drop [$W]))")" \
    || { ph_unavailable "Loki $lvl volume query failed"; continue; }
  while IFS=$'\t' read -r n ns; do
    [ -n "$ns" ] || continue
    if [ "$lvl" = error ]; then o='{"rules":["new","spike"],"min_new":5,"min_spike":10,"hint":"low"}'
    else o='{"rules":["new","spike"],"min_new":50,"min_spike":100,"hint":"low"}'; fi
    ph_series "loki.$lvl:$ns" "$n" "$lvl lines in $ns" "$(jq -c --arg ns "$ns" '. + {namespace:$ns}' <<<"$o")"
  done < <(echo "$res" | jq -r '.[] | "\(.value[1])\t\(.metric.namespace // "")"' | sort -rn)
  ph_data "by_ns_$lvl" "$(echo "$res" | jq -c 'map({(.metric.namespace // "?"): (.value[1] | tonumber)}) | add // {}')"
done

lines="$(ph_tmp)/lines.jsonl"; : >"$lines"
# Loki caps a query at 5000 lines. When a sample hits its cap it covers only the
# newest part of the window, so each line carries its query's covered span
# (cover) and signature counts are compared at that span.
# Samples run in parallel, so each writes its lines and notes to files of its own
# (annot.NAME.jsonl, notes.NAME) and merge_fetches joins them after `wait`.
# Parallel appends to one shared file splice lines longer than PIPE_BUF together
# and pair one namespace with another's message (TASK-2029).
FETCHED=()
fetch() {   # fetch NAME LIMIT QUERY [STRICT] [TIMEOUT]
  local id out c; id="${1//[^a-z0-9-]/_}"; out="$(ph_tmp)/q.$id.jsonl"; c="$PH_WIN_S"
  local PH_NOTES; PH_NOTES="$(ph_tmp)/notes.$id"; : >"$PH_NOTES"
  ph_loki_lines "$3" "$2" "${5:-90}" >"$out" || { ph_unavailable "Loki $1 sample query failed or timed out"; return; }
  if [ "$(wc -l <"$out")" -ge "$2" ]; then
    c=$(( PH_END_S - $(jq -s 'map(.ts) | min' "$out") )); [ "$c" -lt 60 ] && c=60
    ph_note "$1: sample hit the $2-line cap; its signature counts cover the last $(( c / 60 ))m"
  fi
  jq -c --argjson c "$c" --argjson strict "${4:-false}" '. + {cover: $c, strict: $strict}' "$out" >"$(ph_tmp)/annot.$id.jsonl"
}
# Append each fetch's lines and notes in the order the fetches were started.
merge_fetches() {
  local n id
  for n in "${FETCHED[@]+"${FETCHED[@]}"}"; do
    id="${n//[^a-z0-9-]/_}"
    [ -f "$(ph_tmp)/annot.$id.jsonl" ] && cat "$(ph_tmp)/annot.$id.jsonl" >>"$lines"
    [ -f "$(ph_tmp)/notes.$id" ] && cat "$(ph_tmp)/notes.$id" >>"$PH_NOTES"
  done
}
FETCHED+=(labelled)
fetch labelled "$LIMIT" "{$SEL, level=~\"$ERR_LVL\"}"

# Many services log errors without a level label. A cheap literal filter counts
# them per namespace; then each namespace is sampled separately (so one noisy
# namespace cannot crowd out the rest) and normalise.py applies a stricter regex.
ERRLIKE='Error|ERROR|Unhandled|Traceback|panic|FATAL|Exception|prisma:error'
# Skip the tailscale bridges' nginx access logs (tls sidecar): HTTP 200 Grafana-proxied Loki queries containing isError matched `Error` (3 Nov 16:52-17:05Z, 4 Nov 11:09-11:10Z).
ULDROP='| namespace!="tailscale" or container!="tls"'
# Skip the minio-backup-to-gcs race (TASK-5282): rclone lists milvus/wp/…/<n>.blk, woodpecker's WAL
# compaction deletes them, and each copy logs `Failed to copy … StatusCode: 404 … NoSuchKey` before
# the retry heals it (26 Oct 37 lines, 5 Nov 60). Only that line, only from the backup's rclone
# container: other minio errors and rclone's own summaries (Attempt N/3 …, not deleting …) still count.
# LogQL can't test the line inside a label filter, so a label_format template marks matching lines.
ULDROP+=' | label_format ph_race=`{{ if and (eq .namespace "minio") (eq .container "rclone") (hasPrefix "minio-backup-to-gcs-" .pod) (contains "ERROR : milvus/wp/" __line__) (contains ".blk: Failed to copy: " __line__) (contains "StatusCode: 404" __line__) (contains "NoSuchKey" __line__) }}1{{ end }}` | ph_race="" | drop ph_race'
# Skip data-service's SerpAPI retry field lines (TASK-8031, Tom's call, 20 Nov 2026). Search Web logs each
# retry (`SerpAPI search failed, retrying {`) and each final failure (`Search web provider failed: {`) as
# a multi-line object, one Loki line per field, and `  providerError: undefined,` is the only line of
# them that matches `Error`. Bosch's daily ~05:00Z newsletter run logs 50-120 of them for SerpAPI
# timeouts that data-service retries and the node absorbs into empty results (LLE-14021, LLE-16056);
# it raised loki.errlike:data-service on 20 Nov (78 lines in 05:00-05:30Z). Only that exact line, only
# from data-service's service container: a providerError carrying SerpAPI's own text and every other
# data-service error still count, and a misconfigured SerpAPI still fails the node (workflow checks).
ULDROP+=' | label_format ph_serp=`{{ if and (eq .namespace "data-service") (eq .container "service") (eq (trim __line__) "providerError: undefined,") }}1{{ end }}` | ph_serp="" | drop ph_serp'
UL="{$SEL, level=\"\", $EXCL, namespace!=\"kube-system\"} |~ \`$ERRLIKE\` $ULDROP"
res="$(ph_loki_metric "sum by (namespace) (count_over_time($UL [$W]))")" || ph_unavailable "Loki unlabelled error volume query failed"
while IFS=$'\t' read -r n ns; do
  [ -n "$ns" ] || continue
  ph_series "loki.errlike:$ns" "$n" "unlabelled error-like lines in $ns" \
    "$(jq -nc --arg ns "$ns" '{rules:["new","spike"], min_new:20, min_spike:50, hint:"low", namespace:$ns}')"
done < <(echo "${res:-[]}" | jq -r '.[] | "\(.value[1])\t\(.metric.namespace // "")"' | sort -rn)
# Namespaces whose raw log volume makes line sampling time out are counted only.
SKIP_SAMPLE="${PH_LOKI_SAMPLE_SKIP:-litellm}"
for ns in $(echo "${res:-[]}" | jq -r --arg skip "$SKIP_SAMPLE" '($skip | split(",")) as $s
    | map(select(.metric.namespace as $n | $s | index($n) | not)) | sort_by(-(.value[1] | tonumber)) | .[:10][] | .metric.namespace'); do
  FETCHED+=("unlabelled:$ns")
  fetch "unlabelled:$ns" 1000 "{$SEL, namespace=\"$ns\", level=\"\"} |~ \`$ERRLIKE\` $ULDROP" true 45 &
done
wait
merge_fetches
nlines="$(wc -l <"$lines")"

sigs="$(python3 "$PH_LIB_DIR/normalise.py" loki-signatures <"$lines")"
nsig=0
while read -r s; do
  [ -n "$s" ] || continue
  nsig=$((nsig + 1))
  ns1="$(jq -r '.namespaces | keys_unsorted[0]' <<<"$s")"
  ph_series "loki.sig:$(jq -r .key <<<"$s")" "$(jq -r .count <<<"$s")" \
    "error signature in $(jq -r '.namespaces | keys_unsorted | if length > 3 then (.[:3] | join(",")) + ",+\(length - 3)" else join(",") end' <<<"$s"): $(jq -r .signature <<<"$s")" \
    "$(jq -c --arg ns "$ns1" '{rules:["new","spike"], min_new:3, min_spike:10, window_s:.cover, hint:(if (.namespaces | length) >= 5 then "high" else "low" end),
        namespace:$ns, evidence:{namespaces:.namespaces, sample:.sample}}' <<<"$s")"
done <<<"$sigs"

ph_data summary "$(jq -nc --arg e "$(jq -r '(.by_ns_error // {}) | to_entries | sort_by(-.value) | .[:6] | map("\(.key)=\(.value)") | join(" ")' "$PH_DATA")" \
  --arg w "$(jq -r '(.by_ns_warn // {}) | to_entries | sort_by(-.value) | .[:4] | map("\(.key)=\(.value)") | join(" ")' "$PH_DATA")" \
  --arg n "$nsig" --arg l "$nlines" '"errors: \($e); warn: \($w); \($n) signatures from \($l) lines"')"
ph_emit
