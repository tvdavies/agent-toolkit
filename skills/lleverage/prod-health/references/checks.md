# Checks: sources, coverage and blind spots

Every check prints one JSON result with `--raw` (the orchestrator collects these).
Each result has a `status` (`ok`, `partial`, `unavailable`), absolute `findings`
(problems whatever the baseline says), counted `series` (compared with the baseline
by `lib/assess.py`), `notes`, and `data` (summary, deploys, image tags and so on).

Access for both clusters uses Sal's Dex OIDC kubeconfig, `LLEVERAGE_KUBECONFIG`
(default `~/.kube/sal-oidc.yaml`), with context `LLEVERAGE_KUBE_CONTEXT` (default
`lleverage-bm-<env>-oidc`), signed in as tom@lleverage.ai. There is no fallback to
the static admin kubeconfig (`infrastructure/generated/<env>/kubeconfig`), which is
break-glass only. A non-interactive `kubectl auth whoami` (stdin closed, 20s
timeout) runs first; when it fails, the cluster sources (`k8s`, `alerts`,
`loki-errors`, `http`, `dispatch`, the kubectl half of `deploys` and the org names)
are `unavailable` with the reason, such as "the Dex OIDC session for production
needs re-seeding by Tom" and kubelogin's sign-in URL. Port-forwards use free local
ports and are killed on exit. Every HTTP call has a timeout.

| Check | Source | Sees | Can't see |
|---|---|---|---|
| `k8s` | kubectl (live); kube-state-metrics in VictoriaMetrics (history) | Pods not ready for more than 5 minutes, excluding pods that are terminating (a rolling update drains old pods, which fail readiness on purpose); pods still present more than 5 minutes after their termination grace period ended (`k8s.stuck-terminating`); CrashLoopBackOff, ImagePullBackOff and CreateContainerConfigError in the window; container restarts; Deployments mid-rollout or stuck (ProgressDeadlineExceeded, or no progress for more than 15 minutes; `k8s.rollout-stuck`); Deployments short of replicas for more than 15 minutes after their rollout completed, timed from the Available condition going False, so an HPA scale-up or a readiness flap isn't a stuck rollout (`k8s.replicas-unavailable`, `high` at most); degraded Argo Rollouts; the image tag of every workload | Application-level failure in healthy pods. Past windows (`--end`) get history only, with no live rollout state. |
| `alerts` | Alertmanager v2 (live, excluding silenced and inhibited); `ALERTS` series in VictoriaMetrics for past windows | Every firing alert. Critical alerts are always findings. Other alerts are findings only when the baseline hasn't seen them. `CloudBuildFailed*` gets a `high` hint. A live `KubePodPortForwardToDataNamespace` instance that is prod-health's own forward (the org-names refresh to an app pod) is skipped and noted: its pod and kubectl user agent must match `port-forwards.jsonl` in the state dir and it must start within an hour of that forward. | Alerts nobody wrote. Silenced alerts. |
| `loki-errors` | Loki `loki.source.kubernetes.pod_logs` | Error and warn volume by namespace (level label). The warn count leaves out gotenberg-service's Chromium pinning-proxy `CONNECT blocked … denied list` lines, which every PDF conversion logs a few of; its `cid:` denials and other warns still count. It also leaves out workflow-service's `Recovered structured output with a relaxed JSON extraction after a strict parse failure` in every org, logged when the LLM node's fallback parse succeeds; workflow-service's other warns still count. It also leaves out memory-service's `Permitted unscoped internal token while REQUIRE_SCOPED_INTERNAL_TOKENS is false`, logged once per internal request with an unscoped token until that flag is on in production (then the filter goes); memory-service's other warns still count. Error-like lines without a level label, by namespace. Normalised error signatures (ids, numbers, hashes and emails masked; org namespaces grouped as `org-*`), new or more than 3x the baseline | Errors that are never logged, or logged at info. Loki returns at most 5000 lines per query: when a sample hits the cap, the counts cover only the newest part of the window (noted, and rates scaled). Namespaces with huge raw volume (`litellm`, set by `PH_LOKI_SAMPLE_SKIP`) get counts but no signatures. |
| `http` | Hubble L7 metrics `hubble_http_requests_total` (VictoriaMetrics); Loki structured request logs | 5xx and 401/403/404/429 by destination namespace/workload (ingress traffic through Cilium); other 4xx under `\|4xx`. workflow-service's 421s, its deliberate answer to made-up subdomains and scanner paths on unknown hosts since LLE-15823, go under their own `http.svc:workflow-service\|421` key, recorded for the baseline but never raised (Alertmanager's `WorkflowUnknownOrgSweep` covers the sweeps); its other 4xx and other services' 421s still count under `\|4xx`. Routes from JSON logs with `status`/`statusCode` plus `endpoint`/`url`/`path`/`route` (app, credential-service, gotenberg) and uvicorn access lines (litellm, markitdown), normalised (`/:org/w/:id`, `:id`). JSON lines with a status but no path and no method aren't requests (Kubernetes API retries, outbound-call failures, metric lines) and are skipped, counted in `data.http_skipped_no_path` (by `<service>|<status>` in `data.http_skipped_no_path_by`, as data only, never series or findings); request logs with a method but no path (actions-gateway) stay under `/`. Routes leave out expired Lleverage MCP device sign-ins polling `/api/v1/me/projects`: app lines on that route with status 401, a `lleverage-mcp/… (claude-code-plugin/…)` user agent and `principal`, `userId` and `tokenId` all null; other `/me/projects` 401s, other routes and other clients still count, and Hubble's `http.svc:app\|401` still counts these too. Routes also leave out actions-gateway approval challenges: its lines with `"statusCode":409` and `"errorCode":"APPROVAL_REQUIRED"` (the gateway logs `errorCode` from lleverage-ai/lleverage#12454); its `CONFLICT` and `APPROVAL_REPLAYED` 409s, 409 lines without an `errorCode` and other services still count, and so does Hubble | Paths in Hubble (it has no path label). Routes in services that don't log requests: the Next.js app logs only some routes, such as public workflow-session access denials. Cloudflare edge errors. |
| `workflows` | ClickHouse `default.activity_v1 FINAL` (production only), user `claude_readonly` | Production `workflow_completed` terminals with status error, aborted or timeout: by failure category (`eventError.category`), by category/code (including `platform_interrupted/api_execution_uncertain` and `stale_run_reaper`), and by org. The failure rate against completions. | Staging (no staging ClickHouse). Runs that never reach a terminal event. Rows inserted late. Only the flattened `eventError` is parsed, never `eventData`, to stay within ClickHouse memory. |
| `sentry` | Sentry API (`de.sentry.io`, org `lleverage`), token from `~/.sentryclirc` | Events per project (a "went quiet" drop is a finding). Events per issue, excluding CSP `Blocked '...'` reports. Issues first seen in the window. | Projects whose SDK is broken or unsampled (the app project was silent from 4 October; LLE-14309). Rate-limited events (the app project drops many). |
| `posthog` | PostHog HogQL, project 62494, host filter `app.lleverage.ai` / `app.staging.llev.dev` | Browser `$exception` events by type, masked message and masked path (public apps are `/:org/w/:id` and get a `high` hint). The `posthog.exceptions` total leaves out signatures whose `posthog.exc:` key matches a baseline noise pattern (the seed list when there is no baseline), such as ResizeObserver loop warnings; `data.exceptions` and the finding's evidence carry the excluded count. Pageview volume, so a collapse is visible. | Errors swallowed by error boundaries without capture. Users who block PostHog. Quiet hours make drops unreliable, so the `posthog.pageviews` drop rule applies only in Dutch working hours (Mon–Fri, window end 10:00–17:59 Amsterdam) and needs at least 60 expected pageviews; outside them the series is still recorded for the baseline. A window with 0 pageviews is never `ok`: the source is `partial` (quiet but unconfirmed), and `posthog.silent` is raised at `low` after 2h without a pageview in Dutch working hours and at `high` after 24h. |
| `deploys` | ReplicaSets (kubectl), Argo CD Applications, GitHub REST (`gh api`) | Image changes in the lookback (default `max(window, 3h)`), grouped by from→to tag with workloads, namespaces, commits and PR numbers. Argo syncs grouped by repo and revision, with the infra commit title. Failed Argo syncs. Apps Degraded or Missing for more than 10 minutes. Failed Cloud Build check runs on recent `main` commits (`staging` for staging); `urgent` if the same build failed on the newest two commits. `main-tests` failures. | ReplicaSets already garbage-collected (revision history limit). Rollbacks done outside Argo. GraphQL is avoided because of rate limits; REST can still be rate-limited (reported as unavailable). |
| `dispatch` | Session DB `workflow_dispatches` (read-only, through session-service's cloud-sql-proxy sidecar) | Dispatches failed in the window by `failure_code` and environment (`api_execution_uncertain` gets a `high` hint, LLE-14217). Created volume. Live: dispatches stuck `pending`/`published` for more than 10 minutes, or `accepted` with a lease expired more than 5 minutes ago. | Dispatches that never reach the table. Redelivery shapes that only show in workflow-service logs (see `apps/workflow-service/src/workflow-dispatch/README.md`). |

## Credentials

| Source | Where it comes from |
|---|---|
| ClickHouse | `CLAUDE_CH_USERNAME`, `CLAUDE_CH_PASSWORD` (environment, else `fish -lc`), sent to curl on stdin |
| PostHog | `POSTHOG_PERSONAL_API_KEY` (environment, else fish) |
| Sentry | `SENTRY_AUTH_TOKEN`, else `token=` in `~/.sentryclirc` |
| App DB (org names) | Cloud SQL IAM database auth as the agent service account (gcloud's active account, lleverage-gcloud skill), database `lleverage` (`PH_APP_DB`), through an app pod's `cloud-sql-proxy` sidecar |
| Session DB | The same IAM login, database `session` (`PH_SESSION_DB`), through a session-service pod's sidecar |
| GitHub | `gh` auth |

The DB checks never read a service Secret (`app/service-secrets`,
`session-service/service-secrets`); reading those set off
`KubeSecretReadByUnexpectedIdentity` on every run. They log in as Postgres user
`<sa-name>@<project>.iam` (for example `sal-agent@lleverage.iam`, override with
`PH_PG_IAM_USER`) with a short-lived `gcloud auth print-access-token` as the
password, set in the `psql` child's environment only and never printed or
written to disk. That user has `SELECT` on just the columns the checks read:
`workflow_dispatches` (`status`, `failure_code`, `environment`,
`organisation_id`, `created_at`, `failed_at`, `lease_expires_at`) in the session
DB and `organisations` (`id`, `name`, `"shortName"`) in the app DB. The grants
are set up by `scripts/runbooks/prod-health-db-readonly-grants.sh` in
lleverage-ai/infrastructure (`docs/prod-health-db-access.md`). A query needing
another column fails with "permission denied": add the column there first.
Until the grants exist the checks report the source unavailable and say so.
gcloud is the agent service account: Sal's service, so the prod-watch checks,
and its workers have `CLOUDSDK_CONFIG` and `CLOUDSDK_AUTH_CREDENTIAL_FILE_OVERRIDE`
from `sal.env`. Run with no `CLOUDSDK_CONFIG` set (a shell or office runbook on
Sal's host), the checks use Sal's own setup in `~/.config/sal-gcloud`
(`PH_GCLOUD_DIR`) when it exists, never the owner's own gcloud login.
Production only: staging has no IAM user for the agent account, so staging's
`dispatch` check reports the source unavailable. Sessions set
`default_transaction_read_only=on` and a 30-second statement timeout.

## Finding keys

Keys identify a signal across runs. Use them with `baseline.sh accept` and
noise patterns (shell globs).

| Prefix | Meaning |
|---|---|
| `k8s.waiting:<ns>/<workload>:<reason>`, `k8s.notready:…`, `k8s.stuck-terminating:<ns-class>/<workload>`, `k8s.rollout-stuck:…`, `k8s.replicas-unavailable:…`, `k8s.restarts:<ns-class>/<workload>:<container>` | Kubernetes |
| `alert:<name>\|<ns>`, `alert.critical:<name>\|<ns>` | Alerts |
| `loki.error:<ns>`, `loki.warn:<ns>`, `loki.errlike:<ns>`, `loki.sig:<ns-class>\|<signature>` | Logs |
| `http.svc:<ns>[/<workload>]\|<status>`, `http.route:<ns-class>\|<method> <route>\|<status>` | HTTP |
| `wf.total`, `wf.failed`, `wf.category:<cat>`, `wf.code:<cat>/<code>`, `wf.org:<org id>` | Workflows |
| `sentry.events:<project>`, `sentry.issue:<id>`, `sentry.new:<shortId>` | Sentry |
| `posthog.pageviews`, `posthog.exceptions`, `posthog.silent`, `posthog.exc:<type>\|<message>\|<path>` | PostHog |
| `deploy.build:<name>`, `deploy.argo-failed:<app>`, `deploy.argo-degraded:<app>` | Deploys |
| `dispatch.created`, `dispatch.failed:<code>\|<env>`, `dispatch.stuck:<status>` | Dispatch |

## Running a past window

`--end 2026-10-02T06:21:00Z --window 30m` replays a window for every check except
live state (kubectl pods, Alertmanager silences, stuck dispatches, Argo health).
Use this to confirm when a signal started relative to a deploy. Loki keeps logs
for about 30 days and VictoriaMetrics keeps metrics for 15 days.
