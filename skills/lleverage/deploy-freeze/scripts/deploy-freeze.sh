#!/usr/bin/env bash
# Pause and resume Lleverage deployments at the Argo CD level.
#
# Deploys flow: merge to main -> Cloud Build image -> update-infra-repo.sh bumps
# the overlay in lleverage-ai/infrastructure -> Argo CD auto-sync rolls it out.
# Freezing removes `automated` from the ApplicationSet templates, so the
# generated Applications stop auto-syncing. CI keeps building and bumping the
# infra repo; on resume Argo syncs every app to the latest commit, so nothing
# merged during the freeze is lost.
#
# Patching Applications directly does not work: the ApplicationSet controller
# reverts them. The ApplicationSets themselves are applied by hand (kubectl),
# not by Argo, so a patch on them sticks until the next manual apply.
#
# Cluster access is Sal's Dex OIDC kubeconfig, signed in as tom@lleverage.ai on
# Dex client kubernetes-tom-sal. The static admin kubeconfigs
# (infrastructure/generated/<env>/kubeconfig) are break-glass only and page people
# when used (LLE-20676), so they are never a fallback.
set -euo pipefail

SELF=$(realpath "$0")
KCFG=${LLEVERAGE_KUBECONFIG:-$HOME/.kube/sal-oidc.yaml}
CTX_TEMPLATE=${LLEVERAGE_KUBE_CONTEXT:-lleverage-bm-<env>-oidc}
PREFLIGHT_TIMEOUT=${LLEVERAGE_KUBE_PREFLIGHT_TIMEOUT:-20}
ANN=lleverage.ai/deploy-freeze-automated
ANN_REASON=lleverage.ai/deploy-freeze-reason
ANN_UNTIL=lleverage.ai/deploy-freeze-until
ANN_SINCE=lleverage.ai/deploy-freeze-since
# First deployments of new organisations during a freeze (LLE-22968). On the
# organisations ApplicationSet, pause records the frozen baseline here as JSON
# ({revision, images, template, since}) or {"off": "<reason>"}.
ANN_FIRST=lleverage.ai/deploy-freeze-first-deploy
CLAIM_PREFIX=deploy-freeze-first-deploy
FIRST_DEPLOY_TIMEOUT=${DEPLOY_FREEZE_FIRST_DEPLOY_TIMEOUT:-600}
FIRST_DEPLOY_POLL=${DEPLOY_FREEZE_FIRST_DEPLOY_POLL:-10}
ENV=production

usage() {
  cat <<'EOF'
Usage: deploy-freeze.sh <command> [--env production|staging] [options]

Commands:
  status                     Show freeze state of each ApplicationSet and app auto-sync counts
  pause [--until "TIME ZONE"] [--reason TEXT] [--no-first-deploy]
                             Remove auto-sync from every ApplicationSet template.
                             Records the frozen organisation baseline (overlay revision,
                             workflow-service images, template hash) and, unless
                             --no-first-deploy, schedules `first-deploy` every 2 minutes.
                             --until schedules `resume` with a systemd user timer. It must
                             name its time zone or offset; a bare time is refused, e.g.
                               --until "2026-12-02 17:00 Europe/London"
                               --until "2026-12-02 17:00 UTC"
                               --until "2026-12-02T17:00:00+00:00"
                               --until "17:00 UTC"   (today, by this host's date)
  resume                     Restore the saved auto-sync policy and cancel any scheduled resume
  sync <application>         One-off sync of a single app during a freeze (urgent fixes)
  first-deploy [<application>]
                             First deployment of new organisations created during the
                             freeze, pinned to the frozen overlay and image. Each app is
                             deployed at most once (durable claim); anything uncertain is
                             refused and left for manual review. No app: scan them all.

Env (cluster access through Sal's Dex OIDC kubeconfig; no static admin fallback):
  LLEVERAGE_KUBECONFIG    kubeconfig (default ~/.kube/sal-oidc.yaml)
  LLEVERAGE_KUBE_CONTEXT  context; <env> becomes production or staging
                          (default lleverage-bm-<env>-oidc)
If the OIDC session needs re-seeding, it stops with kubelogin's sign-in URL
instead of waiting for a sign-in.
EOF
}

die() { echo "error: $*" >&2; exit 1; }

UNTIL_EXAMPLES='Give the zone explicitly, e.g. --until "2026-12-02 17:00 Europe/London", --until "2026-12-02 17:00 UTC", --until "2026-12-02 17:00 +00:00" or --until "17:00 UTC" (today). Tom'\''s times are UK time (Europe/London).'

# parse_until: set UNTIL_EPOCH from --until, refusing a time with no explicit zone.
# A bare time would be read in this host's zone (Europe/Berlin), which is how a
# freeze meant to lift at 17:00 UK time lifted at 16:00 UTC on 2 Dec 2026.
# A trailing IANA zone name ("... Europe/London") is rewritten to date's
# TZ="Europe/London" prefix. The zone check parses the input under two fixed
# zones 14 hours apart: an explicit zone gives the same instant (or one a whole
# day apart, when a time-only input lands on different dates), a bare time doesn't.
parse_until() {
  local raw=$1 spec=$1 zone a b
  zone=${raw##*[[:space:]]}
  if [ "$zone" != "$raw" ] && [[ $zone == */* ]]; then
    [[ $zone =~ ^[A-Za-z0-9_+-]+(/[A-Za-z0-9_+-]+)+$ ]] && [ -f "${TZDIR:-/usr/share/zoneinfo}/$zone" ] \
      || die "unknown time zone '$zone' in --until '$raw'. $UNTIL_EXAMPLES"
    spec="TZ=\"$zone\" ${raw%[[:space:]]*}"
  fi
  a=$(TZ=UTC date -d "$spec" +%s 2>/dev/null) || die "cannot parse --until '$raw'. $UNTIL_EXAMPLES"
  b=$(TZ=Etc/GMT-14 date -d "$spec" +%s 2>/dev/null) || die "cannot parse --until '$raw'. $UNTIL_EXAMPLES"
  (( (a - b) % 86400 == 0 )) \
    || die "--until '$raw' has no time zone, so it would be read in this host's zone ($(date +%Z)). $UNTIL_EXAMPLES"
  UNTIL_EPOCH=$(date -d "$spec" +%s)
  [ "$UNTIL_EPOCH" -gt "$(date +%s)" ] || die "--until '$raw' is in the past ($(show_time "$UNTIL_EPOCH"))"
}

# show_time EPOCH: the instant in UTC, UK time and this host's zone, so a wrong zone stands out.
show_time() {
  echo "$(TZ=UTC date -d "@$1" '+%F %H:%M %Z') = $(TZ=Europe/London date -d "@$1" '+%F %H:%M %Z') Europe/London = $(date -d "@$1" '+%F %H:%M %Z') host"
}

# kube_preflight: prove kubectl can sign in as the OIDC user, without waiting for
# an interactive sign-in (stdin closed, short timeout). Dies saying what to fix.
kube_preflight() {
  local err rc url
  [ -r "$KUBECONFIG" ] || die "no OIDC kubeconfig at $KUBECONFIG. Set up Sal's Dex OIDC kubeconfig there (context $CTX, Dex client kubernetes-tom-sal, signed in as tom@lleverage.ai) or point LLEVERAGE_KUBECONFIG at it. The static admin kubeconfig is break-glass only and is not used as a fallback."
  kubectl config get-contexts "$CTX" </dev/null >/dev/null 2>&1 \
    || die "context $CTX is not in $KUBECONFIG. Add the $ENV OIDC context (Dex client kubernetes-tom-sal) or set LLEVERAGE_KUBE_CONTEXT. The static admin kubeconfig is break-glass only and is not used as a fallback."
  rc=0; err=$(timeout -k 5 "$PREFLIGHT_TIMEOUT" kubectl --context "$CTX" \
    --request-timeout="$(( PREFLIGHT_TIMEOUT > 5 ? PREFLIGHT_TIMEOUT - 5 : PREFLIGHT_TIMEOUT ))s" auth whoami </dev/null 2>&1 >/dev/null) || rc=$?
  [ "$rc" = 0 ] && return 0
  url=$(grep -iE 'browser|visit' <<<"$err" | grep -oE 'https?://[^[:space:]"<>]+' | head -n 1) || true
  if [ "$rc" = 124 ] || [ "$rc" = 137 ] || [ -n "$url" ] \
     || grep -qiE 'invalid_grant|refresh.?token|token.*expired' <<<"$err"; then
    die "the Dex OIDC session for $ENV needs re-seeding by Tom: kubelogin wants an interactive sign-in for context $CTX in $KUBECONFIG${url:+ (sign-in URL: $url)}. Don't sign in or fall back to the static admin kubeconfig; ask Tom to re-seed it."
  elif grep -qiE 'unauthori[sz]ed|must be logged in' <<<"$err"; then
    die "the $ENV API server rejected the OIDC token for context $CTX in $KUBECONFIG (Unauthorized): the session needs re-seeding by Tom, or the cluster doesn't accept Dex client kubernetes-tom-sal yet. Don't sign in or fall back to the static admin kubeconfig."
  elif grep -qiE 'getting credentials|oidc-login|kubelogin|get-token' <<<"$err"; then
    die "the Dex OIDC sign-in for $ENV failed (context $CTX in $KUBECONFIG): $(tail -n 1 <<<"$err" | cut -c1-300). If Dex is up, the session probably needs re-seeding by Tom. Don't sign in or fall back to the static admin kubeconfig."
  fi
  die "kubectl can't reach the $ENV cluster as context $CTX in $KUBECONFIG: $(tail -n 1 <<<"$err" | cut -c1-300)"
}

CMD=${1:-}; [ -n "$CMD" ] || { usage; exit 1; }; shift
case "$CMD" in -h|--help|help) usage; exit 0 ;; esac
UNTIL="" REASON="" APP="" FIRST_DEPLOY=1
while [ $# -gt 0 ]; do
  case "$1" in
    --env) ENV=$2; shift 2 ;;
    --until) UNTIL=$2; shift 2 ;;
    --reason) REASON=$2; shift 2 ;;
    --no-first-deploy) FIRST_DEPLOY=0; shift ;;
    --from-timer) FROM_TIMER=1; shift ;;
    -h|--help) usage; exit 0 ;;
    -*) die "unknown option $1" ;;
    *) APP=$1; shift ;;
  esac
done
case "$ENV" in production|staging) ;; *) die "--env must be production or staging" ;; esac
# Check --until before touching the cluster, so a bad time never freezes anything.
if [ -n "$UNTIL" ]; then
  [ "$CMD" = pause ] || die "--until only applies to pause"
  parse_until "$UNTIL"
fi

export KUBECONFIG=$KCFG
CTX=${CTX_TEMPLATE//<env>/$ENV}
kube_preflight
K() { kubectl --context "$CTX" --request-timeout=30s -n argocd "$@" </dev/null; }
UNIT=deploy-freeze-resume-$ENV
FIRST_UNIT=deploy-freeze-first-deploy-$ENV
ORG_APPSET=organisations-$ENV

appsets() { K get applicationsets -o json; }

LOKI=bare-metal-loki-helm
HOLD=logging-service.production.hold

logging_hold() {
  local listing
  listing=$(gh api 'repos/lleverage-ai/infrastructure/contents/deploy-gate?ref=main') || return 1
  jq -er --arg file "$HOLD" 'if type != "array" then error("expected directory")
    elif any(.[]; .name == $file) then "held" else "open" end' <<<"$listing"
}

# This child watches main independently. Change only automation, with an
# optimistic lock so a concurrent edit cannot be lost. Restore before the
# parent can self-heal the child. Older freezes have no child annotation.
loki_policy() {
  local action=$1 app saved current patch
  app=$(K get application "$LOKI" -o json)
  saved=$(jq -r --arg a "$ANN" '.metadata.annotations[$a] // empty' <<<"$app")
  current=$(jq -c '.spec.syncPolicy.automated' <<<"$app")
  if [ "$action" = pause ]; then
    K get application production-monitoring -o json | jq -e '
      .spec.syncPolicy.automated == null and .operation == null and
      (.status.operationState.phase != "Running") and
      any(.metadata.ownerReferences[]?; .kind == "ApplicationSet" and .name == "platform-production")
    ' >/dev/null || die "production-monitoring is not idle and paused"
    jq -e '.operation == null and .status.operationState.phase != "Running"' <<<"$app" >/dev/null ||
      die "$LOKI sync in flight, retry after it finishes"
    if [ -n "$saved" ]; then
      [ "$current" = null ] || die "$LOKI automation changed during freeze"
      return 0
    fi
    saved=$current
    current=null
  else
    [ -n "$saved" ] || return 0
    [ "$current" = null ] || die "$LOKI automation changed, inspect before restoring"
    current=$saved
    saved=""
  fi
  patch=$(jq -ce --arg a "$ANN" --arg s "$saved" --argjson policy "$current" '
    select(.metadata.resourceVersion and ($policy == null or ($policy | type) == "object")) |
    {metadata: {resourceVersion: .metadata.resourceVersion,
                annotations: {($a): (if $s == "" then null else $s end)}},
     spec: {syncPolicy: {automated: $policy}}}' <<<"$app")
  if [ "$action" = pause ] && [ -n "$UNTIL" ] && [ "$(date +%s)" -ge "$UNTIL_EPOCH" ]; then
    die "deadline passed before Loki pause, verify resume"
  fi
  K patch application "$LOKI" --type merge -p "$patch" >/dev/null
  K get application "$LOKI" -o json | jq -e --arg a "$ANN" --arg s "$saved" --argjson policy "$current" '
    (.metadata.annotations[$a] // "") == $s and .spec.syncPolicy.automated == $policy
  ' >/dev/null || die "$LOKI $action did not stick, inspect and retry"
  echo "$LOKI: $action verified (automated=$current)"
}

status() {
  echo "Environment: $ENV"
  if [ "$ENV" = production ]; then
    echo "Production logging-service marker: $(logging_hold || echo unknown) (manual thaw and catch-up)"
    K get application "$LOKI" -o json | jq -r --arg a "$ANN" '
      "Loki automated=\(.spec.syncPolicy.automated) saved=\(.metadata.annotations[$a] // "none")"'
  fi
  appsets | jq -r --arg a "$ANN" --arg r "$ANN_REASON" --arg u "$ANN_UNTIL" '
    .items[] | [ .metadata.name,
      (if .metadata.annotations[$a] then "FROZEN" else "live" end),
      "auto=" + (.spec.template.spec.syncPolicy.automated | tostring),
      "until=" + (.metadata.annotations[$u] // "-"),
      "reason=" + (.metadata.annotations[$r] // "-") ] | @tsv' | column -t -s $'\t'
  K get applications -o json | jq -r '
    (.items | length) as $all
    | ([.items[] | select(.spec.syncPolicy.automated != null)] | length) as $auto
    | "Applications with auto-sync: \($auto)/\($all)"'
  appsets | jq -r --arg n "$ORG_APPSET" --arg f "$ANN_FIRST" '.items[] | select(.metadata.name == $n)
    | .metadata.annotations[$f] // empty | fromjson
    | "First deployments of new organisations: "
      + (if .off then "off (" + .off + ")" else "on, pinned to overlay " + .revision + ", images " + (.images | keys | join(", ")) end)' 2>/dev/null || true
  K get configmaps -l app.kubernetes.io/managed-by=deploy-freeze -o json 2>/dev/null | jq -r '
    .items[] | "  claim \(.metadata.name): \(.data.state) (\(.data.application), \(.data.updatedAt)\(if .data.note then ", " + .data.note else "" end))"' 2>/dev/null || true
  if systemctl --user list-timers --all --no-legend "$UNIT.timer" 2>/dev/null | grep -q .; then
    echo "Scheduled resume:"; systemctl --user list-timers --all --no-legend "$UNIT.timer"
    local next epoch
    next=$(systemctl --user show "$UNIT.timer" -p NextElapseUSecRealtime --value 2>/dev/null) || next=""
    if [ -n "$next" ] && epoch=$(date -d "$next" +%s 2>/dev/null); then
      echo "  resumes at $(show_time "$epoch")"
    fi
  else
    echo "Scheduled resume: none"
  fi
}

schedule_resume() {
  local epoch=$UNTIL_EPOCH
  [ "$epoch" -gt "$(date +%s)" ] || die "--until '$UNTIL' is now in the past ($(show_time "$epoch")); run resume by hand"
  systemctl --user stop "$UNIT.timer" 2>/dev/null || true
  systemd-run --user --unit="$UNIT" --on-calendar="$(TZ=UTC date -d "@$epoch" '+%F %T UTC')" \
    --timer-property=AccuracySec=1s \
    --setenv=PATH="$PATH" --setenv=LLEVERAGE_KUBECONFIG="$KUBECONFIG" --setenv=LLEVERAGE_KUBE_CONTEXT="$CTX" \
    "$SELF" resume --env "$ENV" --from-timer >/dev/null
  echo "Resume scheduled for $(show_time "$epoch") (systemd user unit $UNIT; logs: journalctl --user -u $UNIT)"
}

# template_hash APPSET_JSON: hash of the template with auto-sync removed, so it
# is the same before and after the freeze patch and any later edit shows as drift.
template_hash() { jq -cS '.spec.template | del(.spec.syncPolicy.automated)' <<<"$1" | sha256sum | cut -d' ' -f1; }

# capture_baseline APPSET_JSON SINCE: the frozen runtime of the organisations
# ApplicationSet, from its Synced and Healthy apps. Synced means the live
# workflow-service image is the one in the app spec. It needs one overlay
# revision across those apps; anything missing or mixed turns first deployments
# off for this freeze rather than guessing.
capture_baseline() {
  local as=$1 since=$2 uid apps
  uid=$(jq -r '.metadata.uid' <<<"$as")
  apps=$(K get applications -o json) || { jq -nc '{off: "could not list applications at freeze start"}'; return; }
  jq -c --arg uid "$uid" --arg t "$(template_hash "$as")" --arg since "$since" '
    [.items[] | select(any(.metadata.ownerReferences[]?; .kind == "ApplicationSet" and .uid == $uid))
      | select(.status.sync.status == "Synced" and .status.health.status == "Healthy")] as $live
    | ([$live[].status.sync.revision] | unique) as $revs
    | ([$live[] | [.spec.source.kustomize.images[]? | select(startswith("workflow-service=")) | sub("^workflow-service="; "")]
        | if length == 1 then .[0] else null end]) as $imgs
    | if ($live | length) == 0 then {off: "no Synced and Healthy organisation apps at freeze start"}
      elif ($revs | length) != 1 or $revs[0] == null then {off: "organisation apps were on mixed overlay revisions at freeze start"}
      elif any($imgs[]; . == null) then {off: "an organisation app had no single workflow-service image at freeze start"}
      else {revision: $revs[0], images: ($imgs | group_by(.) | map({key: .[0], value: length}) | from_entries),
            template: $t, since: $since} end' <<<"$apps"
}

schedule_first_deploy() {
  systemctl --user stop "$FIRST_UNIT.timer" 2>/dev/null || true
  systemd-run --user --unit="$FIRST_UNIT" --on-calendar='*:0/2' \
    --setenv=PATH="$PATH" --setenv=LLEVERAGE_KUBECONFIG="$KUBECONFIG" --setenv=LLEVERAGE_KUBE_CONTEXT="$CTX" \
    "$SELF" first-deploy --env "$ENV" --from-timer >/dev/null
  echo "First deployments of new organisations: checked every 2 minutes (systemd user unit $FIRST_UNIT; logs: journalctl --user -u $FIRST_UNIT)"
}

pause() {
  local until_label="" since first_on=0
  if [ "$ENV" = production ]; then
    [ "$(logging_hold)" = held ] || die "confirm deploy-gate/$HOLD on infrastructure main and drain earlier builds first (see SKILL.md)"
  fi
  since=$(TZ=UTC date '+%FT%TZ')
  [ -n "$UNTIL" ] && until_label=$(TZ=UTC date -d "@$UNTIL_EPOCH" '+%FT%TZ')
  local names; names=$(appsets | jq -r '.items[].metadata.name')
  [ -n "$names" ] || die "no ApplicationSets found in $ENV"
  for name in $names; do
    local as; as=$(K get applicationset "$name" -o json)
    if jq -e --arg a "$ANN" '.metadata.annotations[$a]' <<<"$as" >/dev/null; then
      echo "$name: already frozen"; continue
    fi
    local saved; saved=$(jq -c '.spec.template.spec.syncPolicy.automated' <<<"$as")
    local first=""
    if [ "$name" = "$ORG_APPSET" ]; then
      if [ "$FIRST_DEPLOY" = 1 ]; then first=$(capture_baseline "$as" "$since")
      else first=$(jq -nc '{off: "pause --no-first-deploy"}'); fi
    fi
    local patch; patch=$(jq -nc --arg a "$ANN" --arg s "$saved" --arg r "$ANN_REASON" --arg rv "$REASON" \
      --arg u "$ANN_UNTIL" --arg uv "$until_label" --arg si "$ANN_SINCE" --arg siv "$since" \
      --arg f "$ANN_FIRST" --arg fv "$first" '
      {metadata: {annotations: ({($a): $s, ($si): $siv}
        + (if $rv != "" then {($r): $rv} else {} end)
        + (if $uv != "" then {($u): $uv} else {} end)
        + (if $fv != "" then {($f): $fv} else {} end))},
       spec: {template: {spec: {syncPolicy: {automated: null}}}}}')
    K patch applicationset "$name" --type merge -p "$patch" >/dev/null
    echo "$name: frozen (saved automated=$saved)"
    if [ -n "$first" ]; then
      if jq -e '.off' <<<"$first" >/dev/null; then
        echo "$name: first deployments of new organisations are off for this freeze: $(jq -r '.off' <<<"$first")"
      else
        first_on=1
        echo "$name: first deployments of new organisations pinned to $(jq -r '"overlay " + .revision + ", images " + (.images | keys | join(", "))' <<<"$first")"
      fi
    fi
  done
  [ -n "$UNTIL" ] && schedule_resume "$UNTIL"
  [ "$first_on" = 1 ] && schedule_first_deploy
  echo "Waiting for the ApplicationSet controller to propagate..."
  for _ in $(seq 1 12); do
    local n; n=$(K get applications -o json | jq '[.items[] | select(.metadata.ownerReferences[0].kind == "ApplicationSet" and .spec.syncPolicy.automated != null)] | length')
    [ "$n" = 0 ] && { echo "All ApplicationSet-generated apps have auto-sync off."; break; }
    sleep 5
  done
  if [ "$ENV" = production ]; then
    [ "$n" = 0 ] || die "ApplicationSet pause incomplete, inspect and retry"
    loki_policy pause
    [ "$(logging_hold)" = held ] || die "logging hold missing or unreadable after pause"
  fi
  status
}

resume() {
  if [ "$ENV" = production ]; then loki_policy resume; fi
  local names; names=$(appsets | jq -r --arg a "$ANN" '.items[] | select(.metadata.annotations[$a]) | .metadata.name')
  for name in $names; do
    local saved; saved=$(K get applicationset "$name" -o json | jq -r --arg a "$ANN" '.metadata.annotations[$a]')
    local patch; patch=$(jq -nc --arg a "$ANN" --arg r "$ANN_REASON" --arg u "$ANN_UNTIL" --argjson s "$saved" \
      --arg si "$ANN_SINCE" --arg f "$ANN_FIRST" '
      {metadata: {annotations: {($a): null, ($r): null, ($u): null, ($si): null, ($f): null}},
       spec: {template: {spec: {syncPolicy: {automated: $s}}}}}')
    K patch applicationset "$name" --type merge -p "$patch" >/dev/null
    echo "$name: resumed (automated=$saved)"
  done
  [ -n "$names" ] || echo "Nothing frozen in $ENV."
  # First-deploy claims stay: they are the record that an organisation has been used.
  systemctl --user stop "$FIRST_UNIT.timer" 2>/dev/null && echo "Stopped first-deploy checks." || true
  if [ "${FROM_TIMER:-0}" != 1 ]; then
    systemctl --user stop "$UNIT.timer" 2>/dev/null && echo "Cancelled scheduled resume." || true
  fi
  sleep 10
  status
}

sync_app() {
  [ -n "$APP" ] || die "sync needs an application name"
  if [ "$ENV" = production ] && [ "$APP" = production-monitoring ]; then
    K get application "$LOKI" -o json | jq -e --arg a "$ANN" '.metadata.annotations[$a] == null' >/dev/null ||
      die "syncing production-monitoring could re-enable Loki during the freeze"
  fi
  K get application "$APP" >/dev/null || die "application $APP not found"
  K patch application "$APP" --type merge -p \
    '{"operation":{"initiatedBy":{"username":"deploy-freeze"},"sync":{"syncStrategy":{"hook":{}}}}}' >/dev/null
  echo "Sync requested for $APP. Watch: kubectl --kubeconfig $KUBECONFIG --context $CTX -n argocd get application $APP -w"
}

# ---- First deployment of a new organisation during a freeze (LLE-22968) ----
#
# A new organisation's Application is generated while auto-sync is off, so its
# namespace and workflow runtime never get created. first-deploy syncs such an
# app once, pinned to the overlay revision and workflow-service image recorded
# at freeze start, and only when every check below passes. Anything uncertain
# is refused (exit 3) and left for a person; the prod-health watch keeps
# flagging the Missing app. Existing organisations are never touched: the only
# writes to Argo are a dry run and one sync operation on the new app, after a
# claim is created.

REFUSED=0
refuse() { echo "$1: refused, left for manual review: $2" >&2; REFUSED=1; return 1; }

# set_claim NAME STATE [NOTE]: record progress on a claim. Claims are never deleted.
set_claim() {
  local p; p=$(jq -nc --arg s "$2" --arg n "${3:-}" --arg at "$(TZ=UTC date '+%FT%TZ')" \
    '{data: ({state: $s, updatedAt: $at} + (if $n != "" then {note: $n} else {} end))}')
  K patch configmap "$1" --type merge -p "$p" >/dev/null 2>&1 \
    || echo "warning: could not record state $2 on claim $1; treat it as uncertain" >&2
}

# check_candidate APP_JSON APPSET_JSON BASELINE [after-claim]: every
# precondition that can be read without writing; returns non-zero via refuse.
# After the claim exists the claim check would find our own claim, so it is
# skipped then (the claim itself is the proof of single use).
check_candidate() {
  local app=$1 as=$2 base=$3 phase=${4:-} name ns short orgid
  name=$(jq -r '.metadata.name' <<<"$app")
  jq -e --arg uid "$(jq -r '.metadata.uid' <<<"$as")" \
    '[.metadata.ownerReferences[]? | select(.kind == "ApplicationSet")] | length == 1 and .[0].uid == $uid' <<<"$app" >/dev/null \
    || { refuse "$name" "not generated by $ORG_APPSET"; return 1; }
  jq -e --arg s "$(jq -r '.since' <<<"$base")" '.metadata.creationTimestamp >= $s' <<<"$app" >/dev/null \
    || { refuse "$name" "created before the freeze started, so it is not a new organisation"; return 1; }
  jq -e '(.operation == null) and (.status.operationState == null) and ((.status.history // []) | length == 0)' <<<"$app" >/dev/null \
    || { refuse "$name" "it has a sync operation or history, so it has been deployed or attempted before"; return 1; }
  jq -e '.status.sync.status == "OutOfSync" and .status.health.status == "Missing" and .spec.syncPolicy.automated == null' <<<"$app" >/dev/null \
    || { refuse "$name" "not Missing and OutOfSync with auto-sync off"; return 1; }
  short=$(jq -r '.metadata.labels["org-short-name"] // empty' <<<"$app")
  orgid=$(jq -r '.metadata.labels["org-id"] // empty' <<<"$app")
  ns=org-$short
  [[ $short =~ ^[a-z0-9]([a-z0-9-]{0,40}[a-z0-9])?$ ]] && [[ $orgid =~ ^org-[0-9a-f-]{36}$ ]] \
    || { refuse "$name" "missing or malformed org-short-name or org-id label"; return 1; }
  [ "$name" = "$ENV-org-$short" ] \
    && jq -e --arg ns "$ns" '.spec.destination.namespace == $ns and .spec.destination.server == "https://kubernetes.default.svc"
      and .spec.source.targetRevision == "main" and .spec.source.kustomize.namespace == $ns' <<<"$app" >/dev/null \
    || { refuse "$name" "destination or source does not match the organisation template"; return 1; }
  # Create-only scope: every resource is the organisation's own namespace or in it, and none exists yet.
  jq -e --arg ns "$ns" '(.status.resources // []) as $r | ($r | length) > 0 and all($r[];
      ((.kind == "Namespace" and .name == $ns and (.namespace // "") == "") or .namespace == $ns)
      and .status == "OutOfSync" and ((.health.status // "Missing") == "Missing") and (.hook // false) == false)' <<<"$app" >/dev/null \
    || { refuse "$name" "a resource is outside namespace $ns, a hook, or already exists"; return 1; }
  jq -e '[.spec.source.kustomize.images[]? | select(startswith("workflow-service="))] | length == 1' <<<"$app" >/dev/null \
    || { refuse "$name" "no single workflow-service image in the app"; return 1; }
  ns_absent "$name" "$ns" || return 1
  identity_unused "$name" "$short" "$orgid" "$phase" || return 1
}

# ns_absent APP NS: the namespace must be NotFound; any other answer is uncertain.
ns_absent() {
  local out rc=0
  out=$(K get namespace "$2" -o name 2>&1) || rc=$?
  [ "$rc" != 0 ] && grep -q 'NotFound' <<<"$out" && return 0
  [ "$rc" = 0 ] && { refuse "$1" "namespace $2 already exists (a returning or restored organisation)"; return 1; }
  refuse "$1" "could not prove namespace $2 is absent: $(tail -n 1 <<<"$out" | cut -c1-200)"
}

# identity_unused APP SHORT ORGID [after-claim]: no claim, namespace or other app
# has used this organisation.
identity_unused() {
  local out
  if [ "${4:-}" != after-claim ]; then
    out=$(K get configmaps -l "app.kubernetes.io/managed-by=deploy-freeze" -o json) \
      || { refuse "$1" "could not read the first-deploy claims"; return 1; }
    jq -e --arg c "$CLAIM_PREFIX-$2" --arg o "$3" \
      '[.items[] | select(.metadata.name == $c or .metadata.labels["lleverage.ai/org-id"] == $o)] | length == 0' <<<"$out" >/dev/null \
      || { refuse "$1" "organisation $2 ($3) already has a first-deploy claim; never deployed twice"; return 1; }
  fi
  out=$(K get namespaces -l "org-id=$3" -o json) || { refuse "$1" "could not check namespaces for org-id $3"; return 1; }
  jq -e '.items | length == 0' <<<"$out" >/dev/null || { refuse "$1" "a namespace already carries org-id $3"; return 1; }
  out=$(K get applications -l "org-id=$3" -o json) || { refuse "$1" "could not check applications for org-id $3"; return 1; }
  jq -e --arg n "$1" '[.items[] | select(.metadata.name != $n)] | length == 0' <<<"$out" >/dev/null \
    || { refuse "$1" "another application carries org-id $3"; return 1; }
}

# freeze_state: print {as, base}, the organisations ApplicationSet and its
# frozen baseline, or refuse when first deployments aren't allowed right now.
freeze_state() {
  local as base until
  as=$(K get applicationset "$ORG_APPSET" -o json) || { refuse "$ORG_APPSET" "could not read the ApplicationSet"; return 1; }
  jq -e --arg a "$ANN" '.metadata.annotations[$a]' <<<"$as" >/dev/null || { refuse "$ORG_APPSET" "not frozen"; return 1; }
  base=$(jq -r --arg f "$ANN_FIRST" '.metadata.annotations[$f] // empty' <<<"$as")
  [ -n "$base" ] || { refuse "$ORG_APPSET" "no first-deploy baseline was recorded when this freeze started"; return 1; }
  jq -e '.off' <<<"$base" >/dev/null 2>&1 && { refuse "$ORG_APPSET" "first deployments are off for this freeze: $(jq -r '.off' <<<"$base")"; return 1; }
  jq -e '(.revision | test("^[0-9a-f]{40}$")) and (.images | type == "object" and length > 0) and (.template | length == 64) and (.since | length > 0)' \
    <<<"$base" >/dev/null 2>&1 || { refuse "$ORG_APPSET" "the first-deploy baseline is malformed"; return 1; }
  until=$(jq -r --arg u "$ANN_UNTIL" '.metadata.annotations[$u] // empty' <<<"$as")
  if [ -n "$until" ]; then
    [ "$(date -d "$until" +%s 2>/dev/null || echo 0)" -gt "$(date +%s)" ] || { refuse "$ORG_APPSET" "the freeze's end time $until has passed"; return 1; }
  fi
  [ "$(template_hash "$as")" = "$(jq -r '.template' <<<"$base")" ] \
    || { refuse "$ORG_APPSET" "the ApplicationSet template changed since the freeze started"; return 1; }
  jq -nc --argjson as "$as" --argjson base "$base" '{as: $as, base: $base}'
}

# pick_image APP_JSON BASELINE: the app's image if the frozen runtime runs it,
# else the frozen runtime's most common image; a tie is uncertain.
pick_image() {
  jq -r --argjson base "$2" '
    ([.spec.source.kustomize.images[] | select(startswith("workflow-service=")) | sub("^workflow-service="; "")][0]) as $own
    | if $base.images[$own] then $own
      else ($base.images | to_entries | max_by(.value)) as $top
        | if ([$base.images[] | select(. == $top.value)] | length) == 1 then $top.key else empty end end' <<<"$1"
}

first_deploy_one() {
  local name=$1 state as base app uid img rev claim out rc
  state=$(freeze_state) || return 1
  as=$(jq -c '.as' <<<"$state"); base=$(jq -c '.base' <<<"$state")
  app=$(K get application "$name" -o json) || { refuse "$name" "could not read the application"; return 1; }
  check_candidate "$app" "$as" "$base" || return 1
  img=$(pick_image "$app" "$base")
  [ -n "$img" ] || { refuse "$name" "no single most common frozen workflow-service image to pin to"; return 1; }
  rev=$(jq -r '.revision' <<<"$base")
  uid=$(jq -r '.metadata.uid' <<<"$app")
  local short orgid; short=$(jq -r '.metadata.labels["org-short-name"]' <<<"$app"); orgid=$(jq -r '.metadata.labels["org-id"]' <<<"$app")
  claim=$CLAIM_PREFIX-$short

  # Durable single-use claim: create is atomic, so a second run, a concurrent
  # worker or a recreated Application finds it and stops.
  out=$(jq -nc --arg n "$claim" --arg o "$orgid" --arg s "$short" --arg app "$name" --arg uid "$uid" \
    --arg rev "$rev" --arg img "$img" --arg env "$ENV" --arg at "$(TZ=UTC date '+%FT%TZ')" '
    {apiVersion: "v1", kind: "ConfigMap",
     metadata: {name: $n, namespace: "argocd",
       labels: {"app.kubernetes.io/managed-by": "deploy-freeze", "lleverage.ai/org-id": $o, "lleverage.ai/org-short-name": $s}},
     data: {state: "claimed", environment: $env, application: $app, applicationUid: $uid,
       revision: $rev, image: $img, claimedAt: $at, updatedAt: $at}}' \
    | kubectl --context "$CTX" --request-timeout=30s -n argocd create -f - 2>&1) || {
      if grep -q AlreadyExists <<<"$out"; then refuse "$name" "claim $claim already exists; never deployed twice"
      else refuse "$name" "could not create claim $claim (it may exist; check before any retry): $(tail -n 1 <<<"$out" | cut -c1-200)"; fi
      return 1; }

  # Re-check everything now the claim is held, so nothing changed between the
  # first read and submission. A failure here keeps the claim (manual review).
  local state2 app2
  if ! state2=$(freeze_state) || [ "$(jq -c '.base' <<<"$state2")" != "$base" ]; then
    set_claim "$claim" aborted "freeze or baseline changed before submission"; refuse "$name" "freeze or baseline changed before submission"; return 1
  fi
  if ! app2=$(K get application "$name" -o json) || [ "$(jq -r '.metadata.uid' <<<"$app2")" != "$uid" ] \
     || ! check_candidate "$app2" "$(jq -c '.as' <<<"$state2")" "$base" after-claim; then
    set_claim "$claim" aborted "application changed before submission"; refuse "$name" "application changed before submission"; return 1
  fi

  # The app's .status.resources are rendered from main, not the frozen
  # revision, so they can't scope the sync: a resource only in the frozen
  # overlay would be skipped and the sync still report success. A dry run of
  # the pinned source gives the frozen revision's exact resource set, and
  # "created (dry run)" on every one proves nothing exists yet.
  local ops_base ops prev plan result scope
  ops_base=$(jq -c --arg rev "$rev" --arg img "$img" --arg uid "$uid" '
    {metadata: {uid: $uid},
     operation: {initiatedBy: {username: "deploy-freeze-first-deploy"}, retry: {limit: 0},
       sync: {revision: $rev, prune: false, dryRun: false,
         source: (.spec.source | .targetRevision = $rev
           | .kustomize.images |= map(if startswith("workflow-service=") then "workflow-service=" + $img else . end)),
         syncStrategy: {apply: {force: false}},
         syncOptions: ["CreateNamespace=true", "ServerSideApply=true", "SkipDryRunOnMissingResource=true"]}}}' <<<"$app2")
  set_claim "$claim" dry-run
  rc=0; out=$(K patch application "$name" --type merge -p "$(jq -c '.operation.sync.dryRun = true' <<<"$ops_base")" 2>&1) || rc=$?
  if [ "$rc" != 0 ]; then
    set_claim "$claim" aborted "dry run submission failed: $(tail -n 1 <<<"$out" | cut -c1-200)"
    refuse "$name" "dry run submission failed: $(tail -n 1 <<<"$out" | cut -c1-200)"; return 1
  fi
  result=$(wait_op "$name" "$rev" "" true) || {
    set_claim "$claim" aborted "dry run: $result"; refuse "$name" "dry run at the frozen overlay $result"; return 1; }
  prev=$(jq -r '.startedAt' <<<"$result")
  # Cluster scope comes from API discovery: Argo's sync result gives
  # cluster-scoped objects the app's namespace, so it can't be trusted for scope.
  scope=$(K api-resources --no-headers 2>/dev/null | awk '{ g = $(NF-2); sub(/\/?[^\/]*$/, "", g); print g "/" $NF "\t" $(NF-1) }' \
    | jq -Rn '[inputs | split("\t") | {key: .[0], value: (.[1] == "true")}] | from_entries') \
    && [ "$(jq 'length' <<<"$scope")" -gt 0 ] || {
      set_claim "$claim" aborted "could not read API resource scopes"; refuse "$name" "could not read API resource scopes"; return 1; }
  plan=$(jq -c --arg ns "org-$short" --argjson scope "$scope" '
    def ok: ((.hookType // "") == "") and ((.syncPhase // "Sync") == "Sync")
      and .status == "Synced" and ((.message // "") | endswith(" created (dry run)"))
      and ((.key == "/Namespace" and .name == $ns) or ($scope[.key] == true and .namespace == $ns));
    [.syncResult.resources[]? | . + {key: ((.group // "") + "/" + .kind)}] as $r
    | if ($r | length) == 0 then error("the dry run planned no resources")
      elif all($r[]; ok) then [$r[] | {group: (.group // ""), kind, name} + (if .key == "/Namespace" then {} else {namespace} end)]
      else error("a planned resource is a hook, already exists, is cluster-scoped, outside namespace " + $ns
        + " or of an unknown kind: " + ([$r[] | select(ok | not) | .kind + "/" + .name] | join(", "))) end' <<<"$result" 2>&1) || {
      set_claim "$claim" aborted "dry run plan refused: $(tail -n 1 <<<"$plan" | cut -c1-200)"
      refuse "$name" "dry run plan refused: $(tail -n 1 <<<"$plan" | cut -c1-200)"; return 1; }

  # Last look before the only real write: same app, namespace still absent, same freeze.
  if ! app2=$(K get application "$name" -o json) || [ "$(jq -r '.metadata.uid' <<<"$app2")" != "$uid" ] \
     || ! ns_absent "$name" "org-$short" || ! state2=$(freeze_state) || [ "$(jq -c '.base' <<<"$state2")" != "$base" ]; then
    set_claim "$claim" aborted "application, namespace or freeze changed after the dry run"
    refuse "$name" "application, namespace or freeze changed after the dry run"; return 1
  fi

  ops=$(jq -c --argjson plan "$plan" '.operation.sync.resources = $plan' <<<"$ops_base")
  set_claim "$claim" submitting
  rc=0; out=$(K patch application "$name" --type merge -p "$ops" 2>&1) || rc=$?
  if [ "$rc" != 0 ]; then
    set_claim "$claim" uncertain "sync submission failed: $(tail -n 1 <<<"$out" | cut -c1-200)"
    refuse "$name" "sync submission failed and may have been applied: $(tail -n 1 <<<"$out" | cut -c1-200)"; return 1
  fi
  set_claim "$claim" submitted
  echo "$name: first deployment submitted at overlay $rev with workflow-service=$img, $(jq 'length' <<<"$plan") resources (claim $claim)"

  rc=0; result=$(wait_op "$name" "$rev" "$prev" false) || rc=$?
  if [ "$rc" = 2 ]; then
    set_claim "$claim" uncertain "$result"; refuse "$name" "first deployment $result; not retried"; return 1
  elif [ "$rc" != 0 ]; then
    set_claim "$claim" failed "$result"; refuse "$name" "first deployment $result; not retried"; return 1
  fi
  # Complete: every planned resource was applied, and nothing else.
  if ! jq -e --argjson plan "$plan" '
      ([.syncResult.resources[]? | select(.status == "Synced") | [(.group // ""), .kind, .name]] | sort)
      == ([$plan[] | [.group, .kind, .name]] | sort)
      and all(.syncResult.resources[]?; .status == "Synced")' <<<"$result" >/dev/null; then
    set_claim "$claim" failed "incomplete: the sync result does not match the dry run plan"
    refuse "$name" "first deployment incomplete: the sync result does not match the dry run plan; not retried"; return 1
  fi
  set_claim "$claim" succeeded; echo "$name: first deployment succeeded"
}

# wait_op APP REV PREV_STARTED DRY: wait for our operation (dry run or not, not
# the one that started at PREV_STARTED) to finish. Prints its operationState on
# success; otherwise a reason, returning 1 for a failure and 2 for no result.
wait_op() {
  local waited=0 o phase
  while [ "$waited" -lt "$FIRST_DEPLOY_TIMEOUT" ]; do
    o=$(K get application "$1" -o json 2>/dev/null | jq -c '.status.operationState // {}') || o='{}'
    phase=$(jq -r --arg rev "$2" --arg prev "$3" --argjson dry "$4" '
      if .phase == null or (.startedAt // "") == $prev then "Pending"
      elif (.operation.initiatedBy.username // "") != "deploy-freeze-first-deploy" or ((.operation.sync.dryRun // false) != $dry) then "Foreign"
      elif .phase == "Succeeded" and (.syncResult.revision // "") != $rev then "WrongRevision"
      else .phase end' <<<"$o")
    case "$phase" in
      Succeeded) echo "$o"; return 0 ;;
      Failed|Error|WrongRevision|Foreign) echo "ended $phase"; return 1 ;;
    esac
    sleep "$FIRST_DEPLOY_POLL"; waited=$(( waited + FIRST_DEPLOY_POLL ))
  done
  echo "had no result after ${FIRST_DEPLOY_TIMEOUT}s"; return 2
}

first_deploy() {
  if [ -n "$APP" ]; then
    first_deploy_one "$APP" || REFUSED=1
  else
    local state as apps candidates raw
    raw=$(K get applicationset "$ORG_APPSET" -o json) || die "could not read $ORG_APPSET"
    if ! jq -e --arg a "$ANN" '.metadata.annotations[$a]' <<<"$raw" >/dev/null; then
      echo "$ORG_APPSET is not frozen; nothing to do."; return 0
    fi
    state=$(freeze_state) || exit 3
    as=$(jq -c '.as' <<<"$state")
    apps=$(K get applications -o json) || die "could not list applications"
    # Candidates: generated by the organisations ApplicationSet, never operated on, Missing.
    candidates=$(jq -r --arg uid "$(jq -r '.metadata.uid' <<<"$as")" '.items[]
      | select(any(.metadata.ownerReferences[]?; .kind == "ApplicationSet" and .uid == $uid))
      | select(.operation == null and .status.operationState == null and ((.status.history // []) | length == 0))
      | select(.status.health.status == "Missing") | .metadata.name' <<<"$apps")
    [ -n "$candidates" ] || { echo "No new organisations waiting for a first deployment."; return 0; }
    for name in $candidates; do first_deploy_one "$name" || REFUSED=1; done
  fi
  [ "$REFUSED" = 0 ] || exit 3
}

case "$CMD" in
  status) status ;;
  pause) pause ;;
  resume) resume ;;
  sync) sync_app ;;
  first-deploy) first_deploy ;;
  -h|--help|help) usage ;;
  *) usage; exit 1 ;;
esac
