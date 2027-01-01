#!/usr/bin/env bash
# Offline tests for the prod-health assessment and normalisation (no network).
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"; lib="$here/../scripts/lib"
state="$(mktemp -d)"; trap 'rm -rf "$state"' EXIT
mkdir -p "$state/production"; cp "$here/fixtures/baseline.json" "$state/production/baseline.json"
fail() { echo "FAIL: $*" >&2; exit 1; }
# Checks that reach the cluster use a stubbed kubectl and this placeholder OIDC kubeconfig.
export LLEVERAGE_KUBECONFIG="$state/sal-oidc.yaml"; : >"$LLEVERAGE_KUBECONFIG"
unset LLEVERAGE_KUBE_CONTEXT PH_KUBE_CHECKED PH_KUBE_ERROR

report="$(PH_STATE_ROOT="$state" python3 "$lib/assess.py" --env production --json "$here/fixtures/results.jsonl")"
keys="$(jq -r '.findings[].key' <<<"$report")"
for k in 'k8s.waiting:org-gehfngf/workflow-deployment:CrashLoopBackOff' \
         'http.route:app|/api/public/workflow-session|401' \
         'wf.category:platform_error' 'wf.failed' 'posthog.pageviews' \
         'alert:KubePodCrashLooping|session-service' 'http.svc:app|404'; do
  grep -qxF "$k" <<<"$keys" || fail "expected finding $k; got: $keys"
done
for k in 'wf.category:upstream_rejected' 'loki.error:workflow-service' 'alert:KubeJobFailed|minio'; do
  ! grep -qxF "$k" <<<"$keys" || fail "unexpected finding $k"
done
jq -e '.suppressed | map(.key) | index("loki.error:argocd")' <<<"$report" >/dev/null || fail "argocd should be suppressed as noise"
jq -e '.verdict == "urgent"' <<<"$report" >/dev/null || fail "verdict should be urgent, got $(jq -r .verdict <<<"$report")"
jq -e '[.findings[].hint] | all(. == "urgent" or . == "high" or . == "medium" or . == "low")' <<<"$report" >/dev/null \
  || fail "hints must use Linear priority names: $(jq -c '[.findings[].hint]' <<<"$report")"
jq -e '.findings[0].key == "wf.category:platform_error"' <<<"$report" >/dev/null || fail "urgent finding should sort first"
jq -e '.findings[] | select(.key == "http.route:app|/api/public/workflow-session|401") | .kind == "spike" and (.candidates[0] | test("#7395"))' <<<"$report" >/dev/null \
  || fail "401 spike should be a spike with the app deploy as first candidate"
jq -e '.findings[] | select(.key | startswith("k8s.waiting")) | .candidates[0] | test("workflow-service")' <<<"$report" >/dev/null \
  || fail "crashloop in an org namespace should point at the workflow-service rollout"
jq -e '.sources.sentry.status == "unavailable"' <<<"$report" >/dev/null || fail "unavailable source must be reported"

text="$(PH_STATE_ROOT="$state" python3 "$lib/assess.py" --env production "$here/fixtures/results.jsonl")"
grep -q 'VERDICT: Urgent?' <<<"$text" || fail "text verdict missing"
! grep -qi 'sev[0-9]' <<<"$text" || fail "text report must not say SEVn"

# Output from an older check (sevN hints) is read in the new names.
old='{"check":"k8s","window":"30m","start":"a","end":"b","window_s":1800,"status":"ok","series":[],"notes":[],"data":{},"findings":[
  {"hint":"sev3","key":"k.low","title":"l"},{"hint":"sev1","key":"k.urgent","title":"u"},{"hint":"sev2","key":"k.high","title":"h"}]}'
lr="$(PH_STATE_ROOT="$state" python3 "$lib/assess.py" --env production --json - <<<"$old")"
jq -e '.verdict == "urgent" and ([.findings[] | "\(.key)=\(.hint)"] | join(" ")) == "k.urgent=urgent k.high=high k.low=low"' <<<"$lr" >/dev/null \
  || fail "legacy hints: $(jq -c '{verdict, f: [.findings[] | {key, hint}]}' <<<"$lr")"
grep -q -- '-- sentry: unavailable' <<<"$text" || fail "text must show the unavailable source"

# No baseline: absolute findings only.
nb="$(PH_STATE_ROOT="$state" python3 "$lib/assess.py" --env production --no-baseline --json "$here/fixtures/results.jsonl")"
[ "$(jq '.findings | length' <<<"$nb")" = 1 ] || fail "without a baseline only the crashloop should be reported"

# Capture then merge: peak rates and running means.
PH_STATE_ROOT="$state" python3 "$lib/assess.py" --capture --env staging "$here/fixtures/results.jsonl" >/dev/null
PH_STATE_ROOT="$state" python3 "$lib/assess.py" --capture --merge --env staging "$here/fixtures/results.jsonl" >/dev/null
b="$state/staging/baseline.json"
jq -e '.slices == 2 and .rates["http.route:app|/api/public/workflow-session|401"] == 372 and .means["wf.total"] == 440' "$b" >/dev/null \
  || fail "capture/merge produced unexpected rates: $(jq -c '{slices, r: .rates["http.route:app|/api/public/workflow-session|401"], m: .means["wf.total"]}' "$b")"

# Duplicate keys (org namespaces collapsed to org-*) are summed, not overwritten.
dup='{"check":"http","window":"30m","start":"a","end":"b","window_s":1800,"status":"ok","findings":[],"data":{},"notes":[],"series":[
  {"key":"http.route:org-*|GET /x|500","count":200,"title":"t","rules":["new"],"min_new":5},
  {"key":"http.route:org-*|GET /x|500","count":1,"title":"t","rules":["new"],"min_new":5}]}'
c="$(PH_STATE_ROOT="$state" python3 "$lib/assess.py" --env production --json - <<<"$dup" | jq '.findings[] | select(.key == "http.route:org-*|GET /x|500") | .evidence.count')"
[ "$c" = 201 ] || fail "duplicate series should sum to 201, got $c"

# Nothing found + an unavailable source = incomplete (exit 4), never healthy.
inc='{"check":"k8s","window":"30m","start":"a","end":"b","window_s":1800,"status":"ok","findings":[],"series":[],"notes":[],"data":{}}
{"check":"sentry","window":"30m","start":"a","end":"b","window_s":1800,"status":"unavailable","findings":[],"series":[],"notes":["unavailable: x"],"data":{}}'
set +e
v="$(PH_STATE_ROOT="$state" python3 "$lib/assess.py" --env production --json --exit-code - <<<"$inc" | jq -r .verdict)"; rc=$?
PH_STATE_ROOT="$state" python3 "$lib/assess.py" --env production --exit-code - <<<"$inc" >/dev/null; rc=$?
set -e
[ "$v" = incomplete ] && [ "$rc" = 4 ] || fail "expected incomplete/4, got $v/$rc"

# Partial capture: an unavailable check's keys keep their values; ratios are paired.
s2="$state/s2"; mkdir -p "$s2/production"
a='{"check":"workflows","window":"6h","window_s":3600,"status":"ok","findings":[],"notes":[],"data":{},"series":[
  {"key":"wf.total","count":1000,"title":"t"},{"key":"wf.failed","count":100,"title":"t","ratio_of":"wf.total"}]}'
b='{"check":"workflows","window":"6h","window_s":3600,"status":"ok","findings":[],"notes":[],"data":{},"series":[
  {"key":"wf.total","count":100,"title":"t"},{"key":"wf.failed","count":50,"title":"t","ratio_of":"wf.total"}]}'
u='{"check":"workflows","window":"6h","window_s":3600,"status":"unavailable","findings":[],"notes":[],"data":{},"series":[]}'
PH_STATE_ROOT="$s2" python3 "$lib/assess.py" --capture --env production - <<<"$a" >/dev/null
PH_STATE_ROOT="$s2" python3 "$lib/assess.py" --capture --merge --env production - <<<"$b" >/dev/null
PH_STATE_ROOT="$s2" python3 "$lib/assess.py" --capture --merge --env production - <<<"$u" >/dev/null
jq -e '.means["wf.total"] == 550 and .samples["wf.total"] == 2 and .ratios["wf.failed"] == 0.5' "$s2/production/baseline.json" >/dev/null \
  || fail "partial merge or paired ratio wrong: $(jq -c '{m: .means["wf.total"], n: .samples["wf.total"], r: .ratios}' "$s2/production/baseline.json")"
# Replaying the already-baselined 50% slice must not raise a failure-rate finding.
n="$(PH_STATE_ROOT="$s2" python3 "$lib/assess.py" --env production --json - <<<"${b//\"window\":\"6h\"/\"window\":\"6h\",\"start\":\"a\",\"end\":\"b\"}" | jq '[.findings[] | select(.key == "wf.failed")] | length')"
[ "$n" = 0 ] || fail "baselined failure share flagged as a regression"

# Watch state: new, unchanged, escalated, reraise, forgotten; a long-unavailable source.
ws="$state/watch.json"
w1='{"check":"loki-errors","window":"15m","start":"a","end":"b","window_s":900,"status":"ok","series":[],"notes":[],"data":{},"findings":[
  {"hint":"low","key":"k.one","title":"one"}]}
{"check":"sentry","window":"15m","start":"a","end":"b","window_s":900,"status":"unavailable","series":[],"findings":[],"notes":["unavailable: token"],"data":{}}'
w2="${w1/\"hint\":\"low\"/\"hint\":\"high\"}"
watch() {  # watch NOW INPUT -> prints "key=change ..." and the exit status
  local out rc
  set +e; out="$(PH_STATE_ROOT="$state" python3 "$lib/assess.py" --env production --watch --state "$ws" --now "$1" - <<<"$2")"; rc=$?; set -e
  echo "$(jq -r '[.items[] | "\(.key)=\(.change)"] | join(" ")' <<<"$out") rc=$rc"
}
r="$(watch 2026-10-08T00:05:00Z "$w1")"; [ "$r" = "k.one=new rc=3" ] || fail "first watch run: $r"
r="$(watch 2026-10-08T00:15:00Z "$w1")"; [ "$r" = "k.one=unchanged rc=3" ] || fail "repeat should be unchanged: $r"
r="$(watch 2026-10-08T00:25:00Z "$w2")"; [ "$r" = "k.one=escalated rc=3" ] || fail "low -> high should escalate: $r"
r="$(watch 2026-10-08T01:10:00Z "$w2")"; [ "$r" = "k.one=unchanged source-unavailable:sentry=new rc=3" ] || fail "sentry unavailable an hour should be raised once: $r"
r="$(watch 2026-10-08T01:20:00Z "$w2")"; [ "$r" = "k.one=unchanged source-unavailable:sentry=unchanged rc=3" ] || fail "no second raise: $r"
r="$(watch 2026-10-08T06:30:00Z "$w2")"; [ "$r" = "k.one=reraise source-unavailable:sentry=unchanged rc=3" ] || fail "re-raise after 6h: $r"
jq -e '.keys["k.one"].first_seen == "2026-10-08T00:05:00Z"' "$ws" >/dev/null || fail "first_seen must survive escalation and re-raise"
# Watcher contract: findings == items, each with status (== change), first_seen and
# last_raised; per-source status with notes for the sources that weren't ok.
set +e; out="$(PH_STATE_ROOT="$state" python3 "$lib/assess.py" --env production --watch --state "$ws" --now 2026-10-08T06:35:00Z - <<<"$w2")"; set -e
jq -e '.findings == .items and (.findings[] | select(.key == "k.one") | .status == "unchanged" and .first_seen == "2026-10-08T00:05:00Z"
       and .last_raised == "2026-10-08T06:30:00Z" and .severity == "high" and (.summary | test("one")))
       and .sources.sentry == "unavailable" and (.source_notes.sentry[0] | test("token")) and (.source_notes | has("loki-errors") | not)' <<<"$out" >/dev/null \
  || fail "watch contract fields: $(jq -c '{findings, sources, source_notes}' <<<"$out")"
healthy='{"check":"k8s","window":"15m","start":"a","end":"b","window_s":900,"status":"ok","series":[],"notes":[],"data":{},"findings":[]}'
r="$(watch 2026-10-08T06:40:00Z "$healthy")"; [ "$r" = " rc=0" ] || fail "healthy watch run should print no items and exit 0: $r"
r="$(watch 2026-10-08T13:00:00Z "$w1")"; [ "$r" = "k.one=new source-unavailable:sentry=new rc=3" ] || fail "keys unseen for 6h are new again: $r"
# The full report carries the same marks.
PH_STATE_ROOT="$state" python3 "$lib/assess.py" --env production --state "$state/other.json" --now 2026-10-08T00:00:00Z - <<<"$w1" | grep -q 'one (new since 2026-10-08T00:00:00Z)' \
  || fail "text report should mark new findings"

# Watch state written before the rename (sevN severities) keeps working: the same
# finding in the new names is unchanged, not new or escalated, and a real
# escalation is still caught. The stored values are rewritten in the new names.
legacy="$state/legacy-watch.json"
cat >"$legacy" <<'JSON'
{"version": 1, "updated_at": "2026-10-12T09:00:00Z", "sources": {}, "keys": {
  "k.high": {"first_seen": "2026-10-12T08:00:00Z", "announced_at": "2026-10-12T08:00:00Z", "announced_severity": "sev2",
             "last_seen": "2026-10-12T09:00:00Z", "severity": "sev2", "summary": "x"},
  "k.low": {"first_seen": "2026-10-12T08:00:00Z", "announced_at": "2026-10-12T08:00:00Z", "announced_severity": "sev3",
            "last_seen": "2026-10-12T09:00:00Z", "severity": "sev3", "summary": "x"},
  "k.urgent": {"first_seen": "2026-10-12T08:00:00Z", "announced_at": "2026-10-12T08:00:00Z", "announced_severity": "sev1",
               "last_seen": "2026-10-12T09:00:00Z", "severity": "sev1", "summary": "x"},
  "k.worse": {"first_seen": "2026-10-12T08:00:00Z", "announced_at": "2026-10-12T08:00:00Z", "announced_severity": "sev3",
              "last_seen": "2026-10-12T09:00:00Z", "severity": "sev3", "summary": "x"}}}
JSON
lw='{"check":"k8s","window":"15m","start":"a","end":"b","window_s":900,"status":"ok","series":[],"notes":[],"data":{},"findings":[
  {"hint":"urgent","key":"k.urgent","title":"u"},{"hint":"high","key":"k.high","title":"h"},
  {"hint":"low","key":"k.low","title":"l"},{"hint":"high","key":"k.worse","title":"w"}]}'
set +e; out="$(PH_STATE_ROOT="$state" python3 "$lib/assess.py" --env production --watch --state "$legacy" --now 2026-10-12T09:15:00Z - <<<"$lw")"; set -e
r="$(jq -r '[.items[] | "\(.key)=\(.status)"] | sort | join(" ")' <<<"$out")"
[ "$r" = "k.high=unchanged k.low=unchanged k.urgent=unchanged k.worse=escalated" ] \
  || fail "legacy watch state should map sev1/2/3 to urgent/high/low: $r"
jq -e '.raise_count == 1' <<<"$out" >/dev/null || fail "only the real escalation should be raised: $(jq -c .raise_count <<<"$out")"
jq -e '[.keys[] | .severity, .announced_severity] | all(test("^(urgent|high|medium|low)$"))' "$legacy" >/dev/null \
  || fail "legacy state should be rewritten in the new names: $(jq -c .keys "$legacy")"

# PostHog: a zero is never "ok". An empty window with pageviews earlier in the day
# is quiet but unconfirmed (partial); no pageviews for 2h of working hours is a
# low posthog.silent, and none in 24h a high one (same key, so it escalates).
bin="$state/bin"; mkdir -p "$bin"
cat >"$bin/curl" <<'SH'
#!/usr/bin/env bash
cat >/dev/null
while [ "$#" -gt 0 ]; do [ "$1" = --data-binary ] && body="$2"; shift; done
case "$body" in
  *"max(timestamp)"*) echo "{\"results\":[[${FAKE_PV24:-0}, \"2026-10-07T21:12:03.5Z\", ${FAKE_PV2H:-0}]]}" ;;
  *countIf*) echo "{\"results\":${FAKE_VOL:-[[0,0,0]]}}" ;;
  *"GROUP BY t, m, p"*) echo "{\"results\":${FAKE_ROWS:-[]}}" ;;
  *) echo '{"results":[]}' ;;
esac
SH
chmod +x "$bin/curl"
ph() {  # ph PV24 PV2H END
  PATH="$bin:$PATH" POSTHOG_PERSONAL_API_KEY=x PH_STATE_ROOT="$state" FAKE_PV24="$1" FAKE_PV2H="$2" \
    "$here/../scripts/checks/posthog.sh" --raw --window 30m --end "$3"
}
# 8 Oct 2026 01:46 CEST: the night the check reported 0 pageviews as ok.
q="$(ph 40 0 2026-10-07T23:46:46Z)"
jq -e '.status == "partial" and (.findings | length) == 0 and (.data.summary | test("quiet window; last pageview 2026-10-07T21:12:03Z, 40 in 24h"))
       and any(.notes[]; test("browser health can.t be confirmed"))' <<<"$q" >/dev/null \
  || fail "quiet PostHog window must be partial, not ok: $(jq -c '{status, findings, notes, s: .data.summary}' <<<"$q")"
# Thursday 8 Oct 14:00 CEST, nothing for 2h: a low silence.
q="$(ph 40 0 2026-10-08T12:00:00Z)"
jq -e '.status == "partial" and .findings[0].key == "posthog.silent" and .findings[0].hint == "low" and .findings[0].evidence.lookback == "2h"' <<<"$q" >/dev/null \
  || fail "working-hours PostHog silence: $(jq -c '{status, findings}' <<<"$q")"
# Same time with traffic in the last 2h but none in the window: quiet, no finding.
q="$(ph 40 7 2026-10-08T12:00:00Z)"
jq -e '.status == "partial" and (.findings | length) == 0' <<<"$q" >/dev/null || fail "working-hours quiet window: $(jq -c '{status, findings}' <<<"$q")"
# Saturday afternoon, nothing for 2h: quiet, not a finding.
q="$(ph 40 0 2026-10-10T12:00:00Z)"
jq -e '(.findings | length) == 0' <<<"$q" >/dev/null || fail "weekend 2h silence should not be a finding: $(jq -c '{findings}' <<<"$q")"
q="$(ph 0 0 2026-10-07T23:46:46Z)"
jq -e '.status == "partial" and .findings[0].key == "posthog.silent" and .findings[0].hint == "high"' <<<"$q" >/dev/null \
  || fail "silent PostHog: $(jq -c '{status, findings}' <<<"$q")"
# 12 Oct 2026: one user's ResizeObserver loop held posthog.exceptions at ~7x for
# hours. Signatures matching a noise pattern stay in the per-signature series but
# are left out of the total, and the excluded count is reported next to it.
export FAKE_VOL='[[40,23,3]]' FAKE_ROWS='[["Error","ResizeObserver loop completed with undelivered notifications.","/lsq3oanefp/projects/oy7cot4w/workflows/wrk-1",15,1],
  ["Error","ResizeObserver loop limit exceeded","/abc1234/agent",3,1],["TypeError","Cannot read properties of null (reading 0)","/abc1234/agent",5,2]]'
noisecheck() {  # noisecheck WHAT: total 5 of 23, 18 excluded, RO series still emitted
  jq -e '(.series[] | select(.key == "posthog.exceptions") | .count == 5 and .evidence == {all_exceptions: 23, excluded_noise: 18})
    and .data.exceptions == {all: 23, excluded_noise: 18, counted: 5} and (.data.summary | test("5 browser exceptions plus 18 known noise"))
    and ([.series[] | select(.key | startswith("posthog.exc:Error|ResizeObserver loop"))] | length) == 2' <<<"$2" >/dev/null \
    || fail "$1: $(jq -c '{s: .series, d: .data}' <<<"$2")"
}
jq '.noise = [{"pattern": "posthog.exc:Error|ResizeObserver loop*"}]' "$here/fixtures/baseline.json" >"$state/production/baseline.json"
noisecheck "baseline noise left out of the total" "$(ph 40 7 2026-10-12T13:25:00Z)"
rm "$state/production/baseline.json"   # no baseline yet: the seed list applies
noisecheck "seed noise left out of the total" "$(ph 40 7 2026-10-12T13:25:00Z)"
cp "$here/fixtures/baseline.json" "$state/production/baseline.json"   # its noise list has no PostHog pattern
q="$(ph 40 7 2026-10-12T13:25:00Z)"
jq -e '.data.exceptions == {all: 23, excluded_noise: 0, counted: 23}' <<<"$q" >/dev/null || fail "no matching pattern: $(jq -c .data <<<"$q")"
unset FAKE_VOL FAKE_ROWS
# 21 Nov 2026: Friday night to Saturday morning reads 0-1 pageviews every week, and
# the flat-mean drop rule raised posthog.pageviews High all night. The drop rule
# applies only in Dutch working hours; outside them the series is still recorded.
ph2h() { PATH="$bin:$PATH" POSTHOG_PERSONAL_API_KEY=x PH_STATE_ROOT="$state" FAKE_PV24=40 FAKE_PV2H=7 \
  "$here/../scripts/checks/posthog.sh" --raw --window 2h --end "$1"; }
pvdrop() {  # pvdrop END -> number of posthog.pageviews drop findings (baseline mean 60/h, 0 in 2h)
  ph2h "$1" | PH_STATE_ROOT="$state" python3 "$lib/assess.py" --env production --json - \
    | jq '[.findings[] | select(.key == "posthog.pageviews" and .kind == "drop")] | length'
}
q="$(ph2h 2026-11-21T06:20:00Z)"   # Saturday 07:20 Amsterdam
jq -e '.series[] | select(.key == "posthog.pageviews") | .rules == [] and .count == 0' <<<"$q" >/dev/null \
  || fail "weekend pageviews should carry no rules: $(jq -c '.series[] | select(.key == "posthog.pageviews")' <<<"$q")"
[ "$(pvdrop 2026-11-21T06:20:00Z)" = 0 ] || fail "Saturday-morning zero pageviews should not raise a drop"
[ "$(pvdrop 2026-11-17T22:20:00Z)" = 0 ] || fail "weeknight zero pageviews should not raise a drop"
q="$(ph2h 2026-11-17T12:20:00Z)"   # Tuesday 13:20 Amsterdam
jq -e '.series[] | select(.key == "posthog.pageviews") | .rules == ["drop"] and .drop_hint == "high"' <<<"$q" >/dev/null \
  || fail "working-hours pageviews should carry the drop rule: $(jq -c '.series[] | select(.key == "posthog.pageviews")' <<<"$q")"
[ "$(pvdrop 2026-11-17T12:20:00Z)" = 1 ] || fail "working-hours zero pageviews should raise a drop"

# k8s live pods: a pod that a rolling update is draining fails readiness on purpose
# and is skipped; one still present >5m after its grace period is stuck-terminating;
# an ordinary pod not ready for >5m is still k8s.notready.
kbin="$state/kbin"; mkdir -p "$kbin"
now="$(date -u +%s)"; at() { date -u -d "@$(( now + $1 ))" +%FT%TZ; }
pod() {  # pod NS NAME READY_SINCE_S [DELETION_S GRACE_S]
  jq -nc --arg ns "$1" --arg name "$2" --arg created "$(at -7200)" --arg since "$(at "$3")" \
    --arg del "${4:+$(at "${4:-0}")}" --argjson grace "${5:-null}" '
    {metadata: ({namespace: $ns, name: $name, creationTimestamp: $created,
                 ownerReferences: [{kind: "ReplicaSet", name: "x"}]}
                + (if $del != "" then {deletionTimestamp: $del, deletionGracePeriodSeconds: $grace} else {} end)),
     spec: {nodeName: "node-1", terminationGracePeriodSeconds: ($grace // 30)},
     status: {phase: "Running", conditions: [{type: "Ready", status: "False", reason: "ContainersNotReady", lastTransitionTime: $since}],
              containerStatuses: [{name: "service", ready: false, state: {running: {}}}]}}'
}
{
  # Deleted 10m ago with a 2100 s grace period: draining, deadline 25m away.
  pod agent-service agent-service-deployment-ff447cc49-vjxzq -600 1500 2100
  # Grace period ended 2m ago: within the 5m allowance, still skipped.
  pod org-aaaa workflow-deployment-6d8f7b9c5d-abcde -540 -120 420
  # Grace period ended 20m ago: stuck in Terminating.
  pod org-bbbb workflow-deployment-6d8f7b9c5d-fghij -1620 -1200 420
  # Not terminating, not ready for 10m: a real not-ready pod.
  pod credential-service credential-service-deployment-7c9d8f6b5-klmno -600
} | jq -sc '{items: .}' >"$state/pods.json"
cat >"$kbin/kubectl" <<'SH'
#!/usr/bin/env bash
case " $* " in
  *" config get-contexts lleverage-bm-production-oidc "*|*" --context lleverage-bm-production-oidc "*" auth whoami "*) exit 0 ;;
  *" get pods "*) cat "$FAKE_PODS" ;;
  *" get deploy "*) if [ -n "${FAKE_DEPS:-}" ]; then cat "$FAKE_DEPS"; else echo '{"items":[]}'; fi ;;
  *" get rollouts"*) echo '{"items":[]}' ;;
  *) exit 1 ;;
esac
SH
chmod +x "$kbin/kubectl"
k="$(PATH="$kbin:$PATH" FAKE_PODS="$state/pods.json" "$here/../scripts/checks/k8s.sh" --raw --window 30m)"
kk="$(jq -r '[.findings[].key] | sort | join(" ")' <<<"$k")"
[ "$kk" = "k8s.notready:credential-service/credential-service-deployment k8s.stuck-terminating:org-*/workflow-deployment" ] \
  || fail "k8s terminating pods: expected notready for credential-service and stuck-terminating for org-bbbb only; got: $kk"
jq -e '.findings[] | select(.key == "k8s.stuck-terminating:org-*/workflow-deployment") | .hint == "low" and .namespace == "org-bbbb"
       and .evidence.pods[0].pod == "workflow-deployment-6d8f7b9c5d-fghij" and .evidence.pods[0].grace_s == 420 and (.title | test("20m after"))' <<<"$k" >/dev/null \
  || fail "stuck-terminating finding: $(jq -c '.findings' <<<"$k")"
jq -e '.findings[] | select(.key == "k8s.notready:credential-service/credential-service-deployment") | .hint == "high"' <<<"$k" >/dev/null \
  || fail "core-namespace not-ready pod should stay high: $(jq -c '.findings' <<<"$k")"
jq -e 'any(.notes[]; test("^2 pod\\(s\\) terminating within their grace period"))' <<<"$k" >/dev/null \
  || fail "skipped terminating pods should be counted in a note: $(jq -c '.notes' <<<"$k")"

# k8s deployments: Progressing's lastUpdateTime is the end of the last rollout, and HPA
# scaling or a readiness flap never moves it. Once the rollout is complete a shortfall
# is timed from Available going False, so a scale-up caught mid-flight or a brief flap
# is no finding (TASK-0221, TASK-0639, TASK-1185); a stalled rollout is still
# rollout-stuck, and a shortfall that lasts after a complete rollout is
# replicas-unavailable, high at most.
dep() {  # dep NS NAME WANT PODS UPDATED AVAIL REASON PROGRESSED_S AVAILABLE AVAILABLE_SINCE_S
  jq -nc --arg ns "$1" --arg name "$2" --argjson want "$3" --argjson pods "$4" --argjson upd "$5" --argjson avail "$6" \
    --arg reason "$7" --arg prog "$(at "$8")" --arg av "$9" --arg avsince "$(at "${10}")" --arg created "$(at -864000)" '
    {metadata: {namespace: $ns, name: $name, generation: 7, creationTimestamp: $created},
     spec: {replicas: $want, template: {spec: {containers: [{image: "r/\($name):abc"}]}}},
     status: {observedGeneration: 7, replicas: $pods, updatedReplicas: $upd, readyReplicas: $avail, availableReplicas: $avail,
              conditions: [{type: "Available", status: $av, lastTransitionTime: $avsince, lastUpdateTime: $avsince},
                           {type: "Progressing", status: "True", reason: $reason, lastUpdateTime: $prog, lastTransitionTime: $prog}]}}'
}
{
  # TASK-1185: the HPA's 8th pod, 1 s old; the rollout ended 28m ago.
  dep session-service session-service-deployment 8 8 8 7 NewReplicaSetAvailable -1731 False -1
  # The same scale-up before the ReplicaSet has created the pod.
  dep agent-service agent-service-deployment 8 7 7 7 NewReplicaSetAvailable -1731 False -1
  # A single-replica org deployment whose pod failed readiness a minute ago.
  dep org-cccc workflow-deployment 1 1 1 0 NewReplicaSetAvailable -3600 False -60
  # A flap within maxUnavailable: Available stays True (its pod is k8s.notready's job).
  dep app app-deployment 4 4 4 3 NewReplicaSetAvailable -3600 True -86400
  # A rollout stalled for 20m with an old pod still serving.
  dep workflow-service workflow-service-deployment 3 4 1 3 ReplicaSetUpdated -1200 True -86400
  # Rollout done 2h ago, one replica unavailable for 25m.
  dep data-service data-service-deployment 2 2 2 1 NewReplicaSetAvailable -7200 False -1500
} | jq -sc '{items: .}' >"$state/deps.json"
echo '{"items":[]}' >"$state/nopods.json"
k="$(PATH="$kbin:$PATH" FAKE_PODS="$state/nopods.json" FAKE_DEPS="$state/deps.json" "$here/../scripts/checks/k8s.sh" --raw --window 30m)"
kk="$(jq -r '[.findings[] | "\(.key)=\(.hint)"] | sort | join(" ")' <<<"$k")"
[ "$kk" = "k8s.replicas-unavailable:data-service/data-service-deployment=high k8s.rollout-stuck:workflow-service/workflow-service-deployment=urgent" ] \
  || fail "k8s deployments: expected only the stalled rollout (urgent) and the sustained shortfall (high); got: $kk"
jq -e '.findings[] | select(.key | startswith("k8s.replicas-unavailable")) | .title | test("1/2 available, 2 updated, for 25m")' <<<"$k" >/dev/null \
  || fail "replicas-unavailable should be timed from Available going False: $(jq -c '.findings' <<<"$k")"
jq -e '.findings[] | select(.key | startswith("k8s.rollout-stuck")) | .title | test("1/3 updated, 3 available, ReplicaSetUpdated for 20m")' <<<"$k" >/dev/null \
  || fail "rollout-stuck should still be timed from Progressing: $(jq -c '.findings' <<<"$k")"
[ "$(jq '[.notes[] | select(startswith("scaling: "))] | length' <<<"$k")" = 4 ] \
  || fail "scale-ups and flaps should be notes: $(jq -c '.notes' <<<"$k")"

# Loki signatures: the per-namespace unlabelled samples are fetched in parallel.
# On 20 Oct 2026 their concurrent appends to one shared file spliced long lines
# together, so app's "Cache fetch failed" lines were counted under
# notification-service and raised a false new signature (TASK-2029). Each sample
# here is long JSON whose message comes last, so a spliced record would pair one
# namespace with another's message.
lbin="$state/lbin"; ldata="$state/loki"; mkdir -p "$lbin" "$ldata"
lns=(alpha bravo charlie delta echo foxtrot golf hotel)
pad="$(head -c 6000 /dev/zero | tr '\0' x)"
for ns in "${lns[@]}"; do
  python3 - "$ns" "$pad" >"$ldata/$ns.json" <<'PY'
import json, sys
ns, pad = sys.argv[1], sys.argv[2]
line = json.dumps({"pad": pad, "message": f"Error: cache fetch failed in {ns}"})
vals = [[str(1792486800 - i) + "000000000", line] for i in range(200)]
print(json.dumps({"data": {"result": [{"stream": {"namespace": ns, "pod": f"{ns}-pod", "container": "service"}, "values": vals}]}}))
PY
done
jq -nc --args '{data: {result: [$ARGS.positional[] | {metric: {namespace: .}, value: [0, "200"]}]}}' "${lns[@]}" >"$ldata/volume.json"
cat >"$lbin/curl" <<'SH'
#!/usr/bin/env bash
while [ "$#" -gt 0 ]; do case "$1" in http*) url="$1" ;; query=*) q="${1#query=}" ;; esac; shift; done
empty='{"data":{"result":[]}}'
case "$url" in
  */query_range) [[ "$q" =~ namespace=\"([a-z]+)\" ]] && cat "$FAKE_LOKI/${BASH_REMATCH[1]}.json" || echo "$empty" ;;
  */query) if [[ "$q" == *'level=""'* ]]; then cat "$FAKE_LOKI/volume.json"; else echo "$empty"; fi ;;
  *) exit 22 ;;
esac
SH
chmod +x "$lbin/curl"
for run in 1 2; do
  l="$(PATH="$lbin:$PATH" PH_LOKI_URL=http://loki.invalid FAKE_LOKI="$ldata" \
    "$here/../scripts/checks/loki-errors.sh" --raw --end 2026-10-20T09:00:00Z --window 15m)"
  jq -e --argjson n "${#lns[@]}" '[.series[] | select(.key | startswith("loki.sig:"))] as $s
      | ($s | length) == $n and all($s[]; .namespace as $ns | .count == 200 and (.evidence.namespaces | keys) == [$ns]
        and (.evidence.sample | endswith(" in \($ns)")) and (.key | endswith(" in \($ns)")))
      and (.data.summary | endswith("\($n) signatures from \($n * 200) lines"))' <<<"$l" >/dev/null \
    || fail "loki signatures mixed namespaces (run $run): $(jq -c '{s: [.series[] | select(.key | startswith("loki.sig:")) | {key, count, ns: .evidence.namespaces}], sum: .data.summary}' <<<"$l" | head -c 2000)"
done

# HTTP routes: a status with no path and no method isn't a request (agent-sandbox-service
# "Retrying Kubernetes API operation" 409s, agent-service metadata-lookup 404s,
# workflow-service search_provider_unavailable 503 warns, app outbound Outlook 500s) and
# makes no route key; real requests to / still do. Real 5xx (Hubble by service, request
# logs and access lines with a path) still raise. Loki, VictoriaMetrics and kubectl are stubbed.
hbin="$state/hbin"; mkdir -p "$hbin"
printf '#!/usr/bin/env bash\nexit 0\n' >"$hbin/kubectl"
cat >"$hbin/curl" <<SH
#!/usr/bin/env bash
q=""; for a in "\$@"; do case "\$a" in query=*) q="\$a" ;; esac; done
printf '%s\n' "\$q" >>"$state/http-queries"
case "\$q" in
  *"| json method="*) cat "$here/fixtures/http-loki-json.json" ;;
  *"| regexp "*) cat "$here/fixtures/http-loki-access.json" ;;
  *"hubble_http_requests_total{status=~"*) cat "$here/fixtures/http-vm-hubble.json" ;;
  *"hubble_http_requests_total["*) echo '{"data":{"result":[{"metric":{"destination_namespace":"app"},"value":[1791752400,"90000"]}]}}' ;;
  *) echo '{"data":{"result":[]}}' ;;
esac
SH
chmod +x "$hbin/kubectl" "$hbin/curl"
http="$(PATH="$hbin:$PATH" PH_STATE_ROOT="$state" PH_LOKI_URL=http://loki.invalid PH_VM_URL=http://vm.invalid \
  "$here/../scripts/checks/http.sh" --raw --window 2h --end 2026-10-11T20:20:00Z)"
hk="$(jq -r '.series[] | "\(.key)=\(.count)"' <<<"$http" | sort | tr '\n' ' ')"
[ "$hk" = 'http.route:actions-gateway|POST /|400=2 http.route:app|POST /api/public/workflow-session|401=12 http.route:credential-service|GET /|404=52 http.route:example-api|POST /|409=25 http.route:example-api|PUT /|409=21 http.route:gotenberg|POST /forms/chromium/convert/html|503=6 http.route:litellm|POST /v1/chat/completions|500=7 http.svc:app|4xx=35 http.svc:app|502=115 http.svc:workflow-service|421=645 http.svc:workflow-service|4xx=40 http.svc:workflow-service|500=110 ' ] \
  || fail "http route keys: $hk"
# workflow-service's unknown-host/scanner 421s (LLE-15823, TASK-11652) get their own key that
# is recorded with no rules; its 400s and another service's 421s still count under |4xx.
jq -e '.series[] | select(.key == "http.svc:workflow-service|421") | .rules == [] and .namespace == "workflow-service"' <<<"$http" >/dev/null \
  || fail "workflow-service 421s should be recorded with no rules: $(jq -c '[.series[] | select(.key | contains("421"))]' <<<"$http")"
jq -e '.data.http_skipped_no_path == 801' <<<"$http" >/dev/null || fail "pathless non-request lines should be counted as skipped: $(jq -c .data <<<"$http")"
jq -e '.data.http_skipped_no_path_by == {"agent-service|404":721,"org-*|400":40,"agent-sandbox-service|409":30,"workflow-service|503":5,"app|500":5}' <<<"$http" >/dev/null \
  || fail "skipped lines should be broken down by service and status: $(jq -c .data.http_skipped_no_path_by <<<"$http")"
jq -e '.series[] | select(.key == "http.route:example-api|POST /|409") | .evidence.query == "{namespace=\"example-api\"} |~ `\"(status|statusCode)\":\\s*\"?409\\b|\" 409 `"' <<<"$http" >/dev/null \
  || fail "evidence query for / should match the status field: $(jq -c '[.series[].evidence.query]' <<<"$http")"
jq -e '.series[] | select(.key == "http.route:app|POST /api/public/workflow-session|401") | .evidence.query | startswith("{namespace=\"app\"} |= \"/api/public/workflow-session\" |~ ")' <<<"$http" >/dev/null \
  || fail "evidence query should keep the route prefix: $(jq -c '[.series[].evidence.query]' <<<"$http")"
hf="$(PH_STATE_ROOT="$state" python3 "$lib/assess.py" --env production --json - <<<"$http" | jq -r '.findings[].key')"
for k in 'http.route:example-api|POST /|409' 'http.route:example-api|PUT /|409' \
         'http.route:gotenberg|POST /forms/chromium/convert/html|503' 'http.route:litellm|POST /v1/chat/completions|500' \
         'http.svc:workflow-service|500' 'http.svc:app|502' 'http.svc:workflow-service|4xx' 'http.svc:app|4xx'; do
  grep -qxF "$k" <<<"$hf" || fail "a real request error should still raise $k; got: $hf"
done
! grep -qxF 'http.svc:workflow-service|421' <<<"$hf" || fail "workflow-service scanner 421s should never raise: $hf"
! grep -q '|/|' <<<"$hf" || fail "no route key without a method should be raised: $hf"
# Expired MCP device sign-ins polling /api/v1/me/projects (TASK-5853): only app lines on that
# route with status 401, a lleverage-mcp/… (claude-code-plugin/…) user agent and null principal,
# userId and tokenId are dropped, and only from the request-log query.
jq_q="$(grep -F '| json method=' "$state/http-queries")"
for s in '(eq .namespace "app")' '(contains "\"route\":\"/api/v1/me/projects\"" __line__)' '(contains "\"status\":401" __line__)' \
         '(contains "\"userAgent\":\"lleverage-mcp/" __line__)' '(contains "(claude-code-plugin/" __line__)' \
         '(contains "\"principal\":null" __line__)' '(contains "\"userId\":null" __line__)' '(contains "\"tokenId\":null" __line__)' \
         '}}1{{ end }}` | ph_mcp="" | drop ph_mcp |'; do
  grep -qF -- "$s" <<<"$jq_q" || fail "the request-log query should drop only expired MCP /me/projects 401s (missing $s): $jq_q"
done
! grep -v -F '| json method=' "$state/http-queries" | grep -qF 'ph_mcp' || fail "only the request-log query should carry the MCP drop"
# actions-gateway approval challenges (TASK-11132): only its 409 lines with errorCode
# APPROVAL_REQUIRED are dropped, and only from the request-log query.
for s in '(eq .namespace "actions-gateway")' '(contains "\"statusCode\":409" __line__)' \
         '(contains "\"errorCode\":\"APPROVAL_REQUIRED\"" __line__)' '}}1{{ end }}` | ph_approval="" | drop ph_approval | json method='; do
  grep -qF -- "$s" <<<"$jq_q" || fail "the request-log query should drop only actions-gateway APPROVAL_REQUIRED 409s (missing $s): $jq_q"
done
! grep -v -F '| json method=' "$state/http-queries" | grep -qF 'ph_approval' || fail "only the request-log query should carry the approval drop"

# Recurring slots (experimental). Customers' scheduled workflows fire at 10:00
# Europe/Amsterdam on weekdays and ~10 fail in their own nodes, which raised
# http.svc:workflow-service|500 (High) and loki.error:workflow-service (Low) on the
# 15m watch most weekdays from 9 Oct 2026 (TASK-3354). The fixture is that burst,
# 08:50-09:05Z on Tue 27 Oct, against the live baseline's 11.33/h and 12.17/h.
rs="$state/slots"; mkdir -p "$rs/production"
jq '.rates["http.svc:workflow-service|500"] = 11.333 | .rates["loki.error:workflow-service"] = 12.167' \
  "$here/fixtures/baseline.json" >"$rs/production/baseline.json"
burst() {  # burst START END [HTTP_COUNT]: the fixture moved to another window
  jq -c --arg s "$1" --arg e "$2" --argjson n "${3:-10}" '.start = $s | .end = $e
    | .series |= map(if .key == "http.svc:workflow-service|500" then .count = $n else . end)' "$here/fixtures/recurring-burst.jsonl"; }
slotrun() {  # slotrun START END [HTTP_COUNT] [assess args...] -> "key=hint ... | recurring: key ..."
  local s="$1" e="$2" n="${3:-10}"; shift 3 2>/dev/null || shift "$#"
  burst "$s" "$e" "$n" | PH_STATE_ROOT="$rs" python3 "$lib/assess.py" --env production --json "$@" - \
    | jq -r '([.findings[] | "\(.key)=\(.hint)"] | join(" ")) + " | recurring: " + ([.recurring[].key] | join(" "))'; }
http500='http.svc:workflow-service|500'; lerr='loki.error:workflow-service'
raised="$http500=high $lerr=low | recurring: "; expected=" | recurring: $http500 $lerr"
# No slots file: unchanged behaviour, both raise.
r="$(slotrun 2026-10-27T08:50:00Z 2026-10-27T09:05:00Z)"; [ "$r" = "$raised" ] || fail "no slots file should raise as before: $r"
cp "$here/fixtures/slots.json" "$rs/production/slots.json"
# Tue 27 Oct 09:00Z is 10:00 CET: inside the weekday slot, so not raised but listed as recurring.
r="$(slotrun 2026-10-27T08:50:00Z 2026-10-27T09:05:00Z)"; [ "$r" = "$expected" ] || fail "weekday 09:00Z burst should be recurring: $r"
r="$(slotrun 2026-10-27T09:00:00Z 2026-10-27T09:15:00Z)"; [ "$r" = "$expected" ] || fail "the next 15m window also overlaps the slot: $r"
# The same burst at 14:00Z: the slot doesn't widen the rest of the day.
r="$(slotrun 2026-10-27T13:50:00Z 2026-10-27T14:05:00Z)"; [ "$r" = "$raised" ] || fail "14:00Z burst must still raise High: $r"
r="$(slotrun 2026-10-27T09:10:00Z 2026-10-27T09:25:00Z)"; [ "$r" = "$raised" ] || fail "a window after the slot ends must raise: $r"
# Weekend: the slot is weekdays only, so Saturday's 10:00 CEST (08:00Z) raises.
r="$(slotrun 2026-10-24T07:50:00Z 2026-10-24T08:05:00Z)"; [ "$r" = "$raised" ] || fail "weekend burst should raise (weekday slot): $r"
# DST: before 25 Oct 10:00 Amsterdam was 08:00Z, so Fri 23 Oct 08:00Z is the slot
# and 09:00Z (11:00 CEST) is not; after it, Tue 27 Oct 08:00Z is 09:00 CET, not the slot.
r="$(slotrun 2026-10-23T07:50:00Z 2026-10-23T08:05:00Z)"; [ "$r" = "$expected" ] || fail "CEST 08:00Z should be the slot: $r"
r="$(slotrun 2026-10-23T08:50:00Z 2026-10-23T09:05:00Z)"; [ "$r" = "$raised" ] || fail "CEST 09:00Z is 11:00 local and must raise: $r"
r="$(slotrun 2026-10-27T07:50:00Z 2026-10-27T08:05:00Z)"; [ "$r" = "$raised" ] || fail "CET 08:00Z is 09:00 local and must raise: $r"
# A burst well beyond the usual one still raises inside the slot (threshold 10 + allowance 12).
r="$(slotrun 2026-10-27T08:50:00Z 2026-10-27T09:05:00Z 21)"; [ "$r" = "$expected" ] || fail "21 is within 10 + 12: $r"
f="$(burst 2026-10-27T08:50:00Z 2026-10-27T09:05:00Z 22 | PH_STATE_ROOT="$rs" python3 "$lib/assess.py" --env production --json - \
  | jq -c --arg k "$http500" '.findings[] | select(.key == $k)')"
jq -e '.hint == "high" and .evidence.slot_allowance == 12 and .evidence.threshold == 10 and (.title | test("x22 .*above recurring slot 10:00\\+10m Europe/Amsterdam weekdays \\(allows \\+12 over 10.0\\)"))
       and .evidence.slot[0].slot == "10:00+10m Europe/Amsterdam weekdays"' <<<"$f" >/dev/null \
  || fail "a burst past the allowance should raise, labelled with the slot: $f"
# The switch: --no-slots or PH_SLOTS=off ignore the file.
r="$(slotrun 2026-10-27T08:50:00Z 2026-10-27T09:05:00Z 10 --no-slots)"; [ "$r" = "$raised" ] || fail "--no-slots: $r"
r="$(burst 2026-10-27T08:50:00Z 2026-10-27T09:05:00Z | PH_SLOTS=off PH_STATE_ROOT="$rs" python3 "$lib/assess.py" --env production --json - | jq -r '[.findings[].key] | join(" ")')"
[ "$r" = "$http500 $lerr" ] || fail "PH_SLOTS=off: $r"
# Watch: a recurring burst is no item (exit 0) but is listed under recurring.
set +e; out="$(burst 2026-10-27T08:50:00Z 2026-10-27T09:05:00Z | PH_STATE_ROOT="$rs" python3 "$lib/assess.py" --env production --watch \
  --state "$rs/watch.json" --now 2026-10-27T09:05:30Z -)"; rc=$?; set -e
[ "$rc" = 0 ] && jq -e '.items == [] and .raise_count == 0 and ([.recurring[] | "\(.key)=\(.count)/\(.threshold)+\(.slot_allowance)"] | join(" "))
  == "http.svc:workflow-service|500=10/10+12 loki.error:workflow-service=10/10+19"' <<<"$out" >/dev/null \
  || fail "watch should raise nothing and list the recurring burst (rc=$rc): $out"
text="$(burst 2026-10-27T08:50:00Z 2026-10-27T09:05:00Z | PH_STATE_ROOT="$rs" python3 "$lib/assess.py" --env production -)"
grep -q -- '-- recurring slot, not raised: \[high\] http: HTTP 500 to workflow-service (hubble) x10 .*within recurring slot 10:00+10m Europe/Amsterdam weekdays (allows +12 over 10.0)' <<<"$text" \
  || fail "text report should list the recurring burst: $text"

# Learning a slot: the owning checks run once per matching local day, at the right
# UTC time either side of the clock change, and the slot is stored only when the key
# would have raised there on --min-days of them.
runner="$state/fake-runner"
cat >"$runner" <<'SH'
#!/usr/bin/env bash
while [ "$#" -gt 0 ]; do case "$1" in --end) end="$2"; shift 2 ;; --window) win="$2"; shift 2 ;; --only) only="$2"; shift 2 ;; *) shift ;; esac; done
echo "$end $win $only" >>"$FAKE_LOG"
n="$(jq -r --arg e "$end" '.[$e] // 3' <<<"$FAKE_COUNTS")"
printf '{"check":"http","status":"ok","window_s":600,"series":[{"key":"http.svc:workflow-service|500","count":%s,"min_spike":10,"rules":["new","spike"]}]}\n' "$n"
printf '{"check":"loki-errors","status":"unavailable","window_s":600,"series":[]}\n'
SH
chmod +x "$runner"
export FAKE_LOG="$state/runner.log" FAKE_COUNTS='{"2026-10-27T09:10:00Z":10,"2026-10-26T09:10:00Z":12,"2026-10-23T08:10:00Z":11,"2026-10-22T08:10:00Z":4}'
learn() { PH_STATE_ROOT="$rs" python3 "$lib/slots.py" learn --env production --file "$rs/learned.json" --runner "$runner" \
  --key "$http500" --key "$lerr" --at 10:00 --minutes 10 --days weekdays --lookback 4 --now 2026-10-27T12:00:00Z "$@" 2>/dev/null; }
set +e; out="$(learn --min-days 4)"; rc=$?; set -e
[ "$rc" = 1 ] && [ ! -e "$rs/learned.json" ] && grep -q 'not recurring: 3 of 4 measured days reached its threshold 10' <<<"$out" \
  || fail "3 of 4 days must not store a slot when 4 are needed (rc=$rc): $out"
[ "$(cut -d' ' -f1 "$FAKE_LOG" | tr '\n' ' ')" = "2026-10-27T09:10:00Z 2026-10-26T09:10:00Z 2026-10-23T08:10:00Z 2026-10-22T08:10:00Z " ] \
  || fail "learn should query 10:00-10:10 local on the last 4 weekdays, across the clock change: $(cat "$FAKE_LOG")"
grep -qxF '2026-10-27T09:10:00Z 10m http,loki-errors' "$FAKE_LOG" || fail "learn should run only the owning checks: $(cat "$FAKE_LOG")"
out="$(learn --min-days 3 --note test)" || fail "3 of 4 days should store a slot: $out"
jq -e --arg k "$http500" '.slots | length == 1 and (.[0] | .key == $k and .allowance == 12 and .learned.seen == 3 and .learned.measured == 4
       and .learned.counts["2026-10-22"] == 4 and .tz == "Europe/Amsterdam" and .days == "weekdays")' "$rs/learned.json" >/dev/null \
  || fail "learned slot: $(cat "$rs/learned.json")"
grep -q "$lerr: 2026-10-27=?" <<<"$out" || fail "an unavailable check's days are unmeasured, not zero: $out"
PH_STATE_ROOT="$rs" python3 "$lib/slots.py" rm --env production --file "$rs/learned.json" --key "$http500" >/dev/null
jq -e '.slots == []' "$rs/learned.json" >/dev/null || fail "slot rm"
unset FAKE_LOG FAKE_COUNTS

# Own port-forwards. ph_port_forward logs each forward to a pod with this kubectl's
# user agent; alerts.sh skips a KubePodPortForwardToDataNamespace instance only when
# its pod and user agent match a logged forward and it starts within the hour after
# it. Anyone else's forward (another pod, user agent or time) and the bulk alert raise.
abin="$state/abin"; ast="$state/astate"
mkdir -p "$abin"
cat >"$abin/kubectl" <<'SH'
#!/usr/bin/env bash
case " $* " in
  *" config get-contexts "*|*" auth whoami "*) exit 0 ;;
  *" version --client -o json "*) echo '{"clientVersion":{"gitVersion":"v1.37.2","gitCommit":"c50e5395f1ae2d4a2c05f28fdcc38c0916cc1a32","platform":"linux/amd64"}}' ;;
  *" version "*) exit 0 ;;
  *) exit 1 ;;
esac
SH
cat >"$abin/curl" <<SH
#!/usr/bin/env bash
cat "\$FAKE_AM"
SH
chmod +x "$abin/kubectl" "$abin/curl"
ua='kubectl/v1.37.2 (linux/amd64) kubernetes/c50e539'
# The log is written by ph_port_forward's recorder; a malformed line and a day-old entry are dropped.
mkdir -p "$ast/production"
printf '%s\n' 'not json' "{\"at\":$(( $(date -u +%s) - 90000 )),\"ns\":\"app\",\"pod\":\"old\",\"ua\":\"x\"}" >"$ast/production/port-forwards.jsonl"
PATH="$abin:$PATH" PH_STATE_DIR="$ast/production" bash -c ". '$lib/common.sh'; ph_pf_record app app-deployment-aaa-1"
jq -se --arg ua "$ua" 'length == 1 and (.[0] | .ns == "app" and .pod == "app-deployment-aaa-1" and .ua == $ua and (.at | type) == "number")' \
  "$ast/production/port-forwards.jsonl" >/dev/null || fail "port-forward log: $(cat "$ast/production/port-forwards.jsonl")"
now="$(jq -r .at "$ast/production/port-forwards.jsonl")"
iso() { date -u -d "@$(( now + $1 ))" +%FT%T.123456789Z; }
pf() { jq -nc --arg pod "$1" --arg ua "$2" --arg s "$3" --arg scope "${4:-}" '{labels: ({alertname: "KubePodPortForwardToDataNamespace",
  severity: "warning", user: "admin", target_namespace: "app", pod: $pod, source_ip: "195.201.175.42", user_agent: $ua}
  + (if $scope != "" then {scope: $scope} else {} end)), startsAt: $s, annotations: {summary: "admin port-forwarded to app/\($pod)"}}'; }
alerts() { PATH="$abin:$PATH" PH_STATE_ROOT="$ast" PH_AM_URL=http://am.invalid PH_VM_URL=http://vm.invalid \
  FAKE_AM="$1" "$here/../scripts/checks/alerts.sh" --raw --window 15m; }
{ pf app-deployment-aaa-1 "$ua" "$(iso 50)"                                         # ours: skipped
  pf app-deployment-aaa-1 'kubectl/v1.35.0 (linux/amd64) kubernetes/6645204' "$(iso 50)"  # someone else, same pod and time
  pf app-deployment-bbb-2 "$ua" "$(iso 50)"                                         # another pod
  pf app-deployment-aaa-1 "$ua" "$(iso 7200)"                                       # same pod two hours later
  pf app-deployment-aaa-1 "$ua" "$(iso 50)" bulk                                    # the bulk alert
  jq -nc --arg s "$(iso 0)" '{labels: {alertname: "KubePodCrashLooping", severity: "warning", namespace: "app"}, startsAt: $s, annotations: {}}'
} | jq -sc . >"$state/am-mixed.json"
a="$(alerts "$state/am-mixed.json")"
jq -e '([.data.firing[] | select(.name == "KubePodPortForwardToDataNamespace")] | length) == 4
  and ([.data.firing[] | select(.name == "KubePodCrashLooping")] | length) == 1
  and (.data.own_port_forwards | length) == 1 and .data.own_port_forwards[0].pod == "app/app-deployment-aaa-1"
  and any(.notes[]; startswith("skipped KubePodPortForwardToDataNamespace: prod-health'\''s own port-forward to app/app-deployment-aaa-1"))' \
  <<<"$a" >/dev/null || fail "own port-forward should be the only one skipped: $(jq -c '{firing: .data.firing, own: .data.own_port_forwards, notes}' <<<"$a")"
# Only our own forward is firing: no alert key at all.
pf app-deployment-aaa-1 "$ua" "$(iso 50)" | jq -sc . >"$state/am-own.json"
a="$(alerts "$state/am-own.json")"
jq -e '.data.presence == [] and .data.firing == [] and .status == "ok"' <<<"$a" >/dev/null || fail "own forward alone should raise nothing: $a"
# Without the log, the same alert raises.
rm "$ast/production/port-forwards.jsonl"
a="$(alerts "$state/am-own.json")"
jq -e '[.data.presence[].key] == ["alert:KubePodPortForwardToDataNamespace|cluster"]' <<<"$a" >/dev/null || fail "no log, should raise: $a"

# Cluster access: Sal's OIDC kubeconfig only. A missing kubeconfig or context, or a
# kubelogin waiting for an interactive sign-in, makes the cluster checks unavailable
# with a message saying what to fix. Nothing falls back to the static admin kubeconfig.
pbin="$state/pbin"; mkdir -p "$pbin"
cat >"$pbin/kubectl" <<'SH'
#!/usr/bin/env bash
echo "$*" >>"$FAKE_KLOG"
case " $* " in
  *" config get-contexts "*) [ "${FAKE_CTX_MISSING:-}" = 1 ] && { echo "error: context not found" >&2; exit 1; }; exit 0 ;;
  *" auth whoami "*)
    case "${FAKE_WHOAMI:-ok}" in
      ok) exit 0 ;;
      # kubelogin's authcode flow with no cached tokens: prints the URL and waits.
      wait) echo 'Please visit the following URL in your browser: http://localhost:8000' >&2; exec sleep 30 ;;
      expired) echo 'error: get-token: could not refresh the token: oauth2: "invalid_grant" "Refresh token is invalid or has already been claimed"' >&2; exit 1 ;;
      rejected) echo 'error: You must be logged in to the server (Unauthorized)' >&2; exit 1 ;;
      down) echo 'Unable to connect to the server: dial tcp 10.0.0.1:6443: connect: connection refused' >&2; exit 1 ;;
    esac ;;
  *) exit 1 ;;
esac
SH
chmod +x "$pbin/kubectl"
export FAKE_KLOG="$state/kubectl.log"
k8s_err() { PATH="$pbin:$PATH" LLEVERAGE_KUBE_PREFLIGHT_TIMEOUT=2 "$@" "$here/../scripts/checks/k8s.sh" --raw --window 30m | jq -r '.notes[0]'; }
n="$(k8s_err env LLEVERAGE_KUBECONFIG="$state/nope.yaml")"
[[ "$n" == "unavailable: no OIDC kubeconfig at $state/nope.yaml. Set up Sal's Dex OIDC kubeconfig there (context lleverage-bm-production-oidc,"* ]] \
  || fail "missing kubeconfig message: $n"
[ ! -e "$FAKE_KLOG" ] || fail "kubectl should not run without the kubeconfig: $(cat "$FAKE_KLOG")"
n="$(k8s_err env FAKE_CTX_MISSING=1)"
[[ "$n" == "unavailable: context lleverage-bm-production-oidc is not in $LLEVERAGE_KUBECONFIG. Add the production OIDC context"* ]] || fail "missing context message: $n"
started="$(date +%s)"
n="$(k8s_err env FAKE_WHOAMI=wait)"
[ $(( $(date +%s) - started )) -lt 15 ] || fail "a waiting kubelogin should be cut off by the preflight timeout"
[ "$n" = "unavailable: the Dex OIDC session for production needs re-seeding by Tom: kubelogin wants an interactive sign-in for context lleverage-bm-production-oidc in $LLEVERAGE_KUBECONFIG (sign-in URL: http://localhost:8000). Don't sign in or fall back to the static admin kubeconfig; ask Tom to re-seed it." ] \
  || fail "re-seed message: $n"
n="$(k8s_err env FAKE_WHOAMI=expired)"
[[ "$n" == "unavailable: the Dex OIDC session for production needs re-seeding by Tom:"* ]] || fail "expired refresh token should need re-seeding: $n"
n="$(k8s_err env FAKE_WHOAMI=rejected)"
[[ "$n" == "unavailable: the production API server rejected the OIDC token"*"needs re-seeding by Tom, or the cluster doesn't accept Dex client kubernetes-tom-sal yet."* ]] \
  || fail "a rejected token message: $n"
n="$(k8s_err env FAKE_WHOAMI=down)"
[[ "$n" == "unavailable: kubectl can't reach the production cluster as context lleverage-bm-production-oidc"*"connection refused" ]] \
  || fail "unreachable cluster message: $n"
# Staging gets its own context; LLEVERAGE_KUBE_CONTEXT overrides it, <env> filled in.
: >"$FAKE_KLOG"
PATH="$pbin:$PATH" "$here/../scripts/checks/k8s.sh" --raw --env staging --window 30m >/dev/null
grep -q -- '--context lleverage-bm-staging-oidc .*auth whoami' "$FAKE_KLOG" || fail "staging should use lleverage-bm-staging-oidc: $(cat "$FAKE_KLOG")"
: >"$FAKE_KLOG"
PATH="$pbin:$PATH" LLEVERAGE_KUBE_CONTEXT='other-<env>' "$here/../scripts/checks/k8s.sh" --raw --env staging --window 30m >/dev/null
grep -q -- '--context other-staging .*auth whoami' "$FAKE_KLOG" || fail "LLEVERAGE_KUBE_CONTEXT should fill in <env>: $(cat "$FAKE_KLOG")"
! grep -q 'generated/' "$FAKE_KLOG" || fail "nothing should touch the static admin kubeconfig"
# query.sh stops at once with the same message (exit 1), rather than waiting for a sign-in.
set +e; qerr="$(PATH="$pbin:$PATH" LLEVERAGE_KUBE_PREFLIGHT_TIMEOUT=2 FAKE_WHOAMI=wait "$here/../scripts/query.sh" loki '{namespace="app"}' 2>&1 >/dev/null)"; rc=$?; set -e
[ "$rc" = 1 ] && [[ "$qerr" == "query.sh: the Dex OIDC session for production needs re-seeding by Tom:"*"(sign-in URL: http://localhost:8000)"* ]] \
  || fail "query.sh re-seed (rc=$rc): $qerr"

# Normalisation.
[ "$(python3 "$lib/normalise.py" route /lsq3oanefp/w/my-public-app)" = "/:org/w/:id" ] || fail "public app route"
[ "$(python3 "$lib/normalise.py" route '/api/public/workflow-session?sessionId=1')" = "/api/public/workflow-session" ] || fail "query string"
[ "$(python3 "$lib/normalise.py" route /api/sessions/c612b195-5139-493a-b369-5db8bb0a1da8/events)" = "/api/sessions/:id/events" ] || fail "uuid route"
m="$(python3 "$lib/normalise.py" mask 'Run 4d5c887ac8b3 for org-03d41203-8517-4f8e-aced-321e67d9bd45 failed after 300ms, Org=abc123xyz')"
[ "$m" = "Run <hex> for org-<id> failed after Nms, Org=<v>" ] || fail "mask: $m"
# Error lines that start at column zero are kept; continuation lines are not.
sig="$(printf '%s\n' '{"ns":"x","line":"Error: connection refused","strict":true}' '{"ns":"x","line":"panic: runtime error","strict":true}' \
  '{"ns":"x","line":"  at Error: frame","strict":true}' | python3 "$lib/normalise.py" loki-signatures | jq -s length)"
[ "$sig" = 2 ] || fail "strict filter kept $sig of 2 column-zero errors"

# Ad-hoc query guard (dry run: nothing is sent). Unsafe shapes exit 3 with the safe shape;
# safe ones exit 0 with the plan.
q="$here/../scripts/query.sh"
refused() { local want="$1" err rc=0; shift
  err="$("$q" "$@" --dry-run 2>&1 >/dev/null)" || rc=$?
  [ "$rc" = 3 ] || fail "expected refusal (exit 3, got $rc) for: $*"
  grep -q -- "$want" <<<"$err" || fail "refusal for '$*' should mention '$want': $err"
  grep -q 'safe shape:' <<<"$err" || fail "refusal for '$*' gives no safe shape"; }
allowed() { local want="$1" out; shift
  out="$("$q" "$@" --dry-run)" || fail "expected '$*' to pass the guard"
  jq -e "$want" <<<"$out" >/dev/null || fail "plan for '$*' doesn't match $want: $out"; }
m=agent_sandbox_runner_output_sync_consecutive_failures
refused 'range query over 5d' vm "max by (pod)($m) >= 3" --range 5d --step 60   # the LLE-16077 query
refused 'by (pod) on a 5d window' vm "max by (pod)(max_over_time(${m}[5d])) >= 3"
refused 'by (instance) on a 2d window' vm "max(max_over_time(${m}[2d])) by (instance)"
refused 'without aggregation' vm "max_over_time(${m}[5d]) >= 3"
refused 'without (...)' vm 'sum without (le) (rate(foo_bucket[2d]))'
refused '5760 points' vm 'sum(up)' --range 24h --step 15s
refused 'subquery makes 7200 points' vm 'max(max_over_time(rate(foo[5m])[5d:1m]))'
refused 'no metric name' vm 'sum({namespace="app"})'
refused '__name__=~' vm 'sum({__name__=~"agent_.*"})'
refused 'limit is 7d' vm 'max(max_over_time(up[30d]))'
# shellcheck disable=SC2016 # a literal Grafana variable
refused "can't read the range" vm 'sum(rate(up[$__rate_interval]))'
refused 'limit is 24h (LLE-15393' loki 'sum(count_over_time({namespace="app"}[1790640242s]))'
refused 'a 3d query range' loki '{namespace="app"} |= "error"' --range 3d
refused "doesn't narrow anything" loki '{namespace=~".+"} |= "OOM"'
refused "doesn't narrow anything" loki '{job="loki.source.kubernetes.pod_logs"}'
refused 'narrowed only by a regex' loki 'sum(count_over_time({namespace=~"org-.*"} |= "x" [24h]))'
refused '--limit 20000' loki '{namespace="app"}' --limit 20000
allowed '.mode == "instant" and .window_s == 432000' vm "count(max_over_time(${m}[5d]) >= 3)"
allowed '.mode == "instant"' vm "topk(10, max_over_time(${m}[5d]))"
allowed '.mode == "instant"' vm 'histogram_quantile(0.99, sum by (le) (rate(http_duration_seconds_bucket{job="x", code=~"5.."}[3d])))'
allowed '.mode == "range" and .step_s == 240' vm "max by (pod)($m)" --range 24h
allowed '.mode == "logs" and .limit == 50 and .path == "/loki/api/v1/query_range"' \
  loki '{namespace="app"} |= "error" | json | line_format "{{.msg}}"' --range 30m --limit 50
allowed '.mode == "instant" and .window_s == 86400' \
  loki 'sum(count_over_time({namespace=~"org-.*", container="workflow-service"} |= "x" [24h]))'
allowed '.mode == "range" and .step_s == 60' loki 'sum by (namespace) (count_over_time({namespace="app"} [5m]))' --range 6h

# The DB checks log in as the agent service account's IAM user and never read a
# service Secret.
fakebin="$state/fakebin"; mkdir -p "$fakebin"
printf '#!/bin/sh\n[ "$1 $2 $3" = "config get-value account" ] && echo "$FAKE_ACCT"\n' >"$fakebin/gcloud"; chmod +x "$fakebin/gcloud"
iam_user() { PATH="$fakebin:$PATH" FAKE_ACCT="$1" bash -c ". '$lib/common.sh'; . '$lib/pgro.sh'; ph_pg_iam_user" 2>&1; }
[ "$(iam_user sal-agent@lleverage.iam.gserviceaccount.com)" = "sal-agent@lleverage.iam" ] || fail "IAM user from the service account"
out="$(iam_user tom@lleverage.ai)" && fail "a human gcloud account must fail"
grep -q "not a service account" <<<"$out" || fail "a human gcloud account must be refused clearly"
[ "$(PH_PG_IAM_USER=x@y.iam iam_user tom@lleverage.ai)" = "x@y.iam" ] || fail "PH_PG_IAM_USER overrides"
# With no CLOUDSDK_CONFIG (a shell or runbook outside Sal's service), gcloud runs
# with Sal's own gcloud setup when it exists; with one set, it's left alone.
printf '#!/bin/sh\necho "$CLOUDSDK_CONFIG|$CLOUDSDK_AUTH_CREDENTIAL_FILE_OVERRIDE"\n' >"$fakebin/gcloud"
gdir="$state/sal-gcloud"; mkdir -p "$gdir/config"; : >"$gdir/sal.json"
ph_gc() { # ph_gc ENV-ARGS...: ph_gcloud under `env ENV-ARGS`
  env "$@" PATH="$fakebin:$PATH" PH_GCLOUD_DIR="$gdir" bash -c ". '$lib/common.sh'; . '$lib/pgro.sh'; ph_gcloud x"
}
[ "$(ph_gc -u CLOUDSDK_CONFIG -u CLOUDSDK_AUTH_CREDENTIAL_FILE_OVERRIDE)" = "$gdir/config|$gdir/sal.json" ] \
  || fail "ph_gcloud falls back to Sal's gcloud setup when CLOUDSDK_CONFIG is unset"
[ "$(ph_gc CLOUDSDK_CONFIG=/own CLOUDSDK_AUTH_CREDENTIAL_FILE_OVERRIDE=/own.json)" = "/own|/own.json" ] \
  || fail "ph_gcloud keeps an environment that names a gcloud config"
! grep -rn "service-secrets" "$lib" "$here/../scripts/checks" || fail "prod-health must not read service-secrets"

# Tracing never prints credentials.
trace="$(CLAUDE_CH_PASSWORD=sentinel-secret-123 bash -x -c ". '$lib/common.sh'; ph_secret CLAUDE_CH_PASSWORD >/dev/null; printf 'user = \"%s\"' \"\$(ph_secret CLAUDE_CH_PASSWORD)\" >/dev/null" 2>&1)"
! grep -q sentinel-secret-123 <<<"$trace" || fail "xtrace leaked a secret"
echo "prod-health tests passed"
