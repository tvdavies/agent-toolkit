# shellcheck shell=bash
# Read-only Postgres access through a pod's cloud-sql-proxy sidecar, logged in
# with Cloud SQL IAM database authentication as the agent's GCP service account.
# Source after common.sh. Usage:
#   ph_pg_query NAMESPACE POD_PREFIX DATABASE "SQL"   -> prints psql -At output
#
# No service Secret is read. The login is the active gcloud account (the agent
# service account, lleverage-gcloud skill) as Postgres user
# "<name>@<project>.iam", and the password is a short-lived OAuth access token
# from `gcloud auth print-access-token`. The token goes into PGPASSWORD for the
# psql child only and is never printed or written to disk. That user has SELECT
# on just the columns the checks read (lleverage-ai/infrastructure
# docs/prod-health-db-access.md). Every session runs with
# default_transaction_read_only=on.
#
# Environment:
#   PH_PG_IAM_USER   Postgres user to log in as (default: from gcloud's active
#                    service account, "x@p.iam.gserviceaccount.com" -> "x@p.iam")
#   PH_SESSION_DB    session database name (default session)
#   PH_APP_DB        app database name (default lleverage)

PH_SESSION_DB="${PH_SESSION_DB:-session}"
PH_APP_DB="${PH_APP_DB:-lleverage}"

# ph_pg_iam_user: the Postgres IAM user for gcloud's active account. Fails with a
# message saying what to fix when gcloud isn't set up as a service account.
ph_pg_iam_user() {
  local acct
  if [ -n "${PH_PG_IAM_USER:-}" ]; then echo "$PH_PG_IAM_USER"; return 0; fi
  command -v gcloud >/dev/null || { echo "gcloud not installed; the DB checks log in with the agent service account (lleverage-gcloud skill)" >&2; return 1; }
  acct="$(timeout 20 gcloud config get-value account 2>/dev/null </dev/null)"
  case "$acct" in
    *.iam.gserviceaccount.com) echo "${acct%.gserviceaccount.com}" ;;
    "") echo "gcloud has no active account; set up the agent service account (lleverage-gcloud skill, CLOUDSDK_CONFIG)" >&2; return 1 ;;
    *) echo "gcloud's active account $acct is not a service account; the DB checks need the agent service account (lleverage-gcloud skill, CLOUDSDK_CONFIG) or PH_PG_IAM_USER" >&2; return 1 ;;
  esac
}

ph_pg_query() {
  local ns="$1" prefix="$2" db="$3" sql="$4" pod port user
  command -v psql >/dev/null || { echo "psql not installed" >&2; return 1; }
  user="$(ph_pg_iam_user)" || return 1
  pod="$(ph_kubectl -n "$ns" get pods -o json 2>/dev/null | jq -r --arg p "$prefix" '
    [.items[] | select(.metadata.name | startswith($p)) | select(.status.phase == "Running")
     | select(any(.status.containerStatuses[]?, .status.initContainerStatuses[]?; .name == "cloud-sql-proxy" and .ready))] | .[0].metadata.name // empty')"
  [ -n "$pod" ] || { echo "no running $prefix pod with a ready cloud-sql-proxy in $ns" >&2; return 1; }
  port="$(ph_port_forward "$ns" "pod/$pod" 5432)" || { echo "port-forward to $ns/$pod failed" >&2; return 1; }
  (
    PGPASSWORD="$(timeout 30 gcloud auth print-access-token 2>/dev/null </dev/null)"
    [ -n "$PGPASSWORD" ] || { echo "gcloud auth print-access-token failed for $user" >&2; exit 1; }
    export PGPASSWORD PGHOST=127.0.0.1 PGPORT="$port" PGUSER="$user" PGDATABASE="$db"
    export PGOPTIONS='-c default_transaction_read_only=on -c statement_timeout=30000' PGCONNECT_TIMEOUT=10 PGAPPNAME=prod-health
    out="$(timeout 45 psql -X -q -At -F $'\t' -v ON_ERROR_STOP=1 -c "$sql" 2>&1)" && { printf '%s\n' "$out"; exit 0; }
    case "$out" in
      *"permission denied"*)
        echo "$user can't read this in $ns's database ($db): the read-only grants aren't in place yet (infrastructure docs/prod-health-db-access.md, scripts/grant-prod-health-db-readonly.sh). psql: $out" >&2 ;;
      *"authentication failed"*|*"does not exist"*"role"*|*"role"*"does not exist"*)
        echo "$user could not log in to $ns's database ($db): it needs a Cloud SQL IAM user on the instance and cloudsql.instances.login (infrastructure docs/prod-health-db-access.md). psql: $out" >&2 ;;
      *) printf '%s\n' "$out" >&2 ;;
    esac
    exit 1
  )
}

# Organisation names, cached for a short TTL (default 6h) in the env state dir.
# Prints the cache path ({"<id>": {"name":..,"short":..}}) on success.
ph_org_names() {
  local cache="$PH_STATE_DIR/org-names.json" ttl="${PH_ORG_TTL_S:-21600}" rows
  mkdir -p "$PH_STATE_DIR"
  if [ -s "$cache" ] && [ $(( $(date +%s) - $(stat -c %Y "$cache") )) -lt "$ttl" ]; then echo "$cache"; return 0; fi
  rows="$(ph_pg_query app app-deployment "$PH_APP_DB" \
    'SELECT id, name, "shortName" FROM public.organisations' 2>"$(ph_tmp)/orgnames.err")" || {
    [ -s "$cache" ] && { echo "$cache"; return 0; }   # stale beats nothing
    return 1
  }
  printf '%s\n' "$rows" | jq -R -s 'split("\n") | map(select(length > 0) | split("\t"))
    | map({key: .[0], value: {name: .[1], short: .[2]}}) | from_entries' >"$cache.tmp" && mv "$cache.tmp" "$cache"
  echo "$cache"
}
