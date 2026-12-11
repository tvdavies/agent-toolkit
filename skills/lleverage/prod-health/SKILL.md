---
name: prod-health
description: Read-only health sweep of Lleverage production or staging across Kubernetes, Alertmanager, Loki errors, HTTP 4xx/5xx, workflow failures (ClickHouse), Sentry, PostHog browser exceptions, recent deploys and workflow dispatches, compared against a stored baseline, with each anomaly tied to the deploys and PRs in the window. Then grades severity and responds - stop merging and alert Tom, file a deduplicated Linear bug, or update the baseline. Use periodically during yolo, sweep or workstream runs, after a merge burst or deploy, or when asked "is prod healthy", "check prod", "health check", "anything broken", "did we break anything" or "prod-health".
compatibility: Requires bash, jq, python3, curl, gcloud as the agent service account (lleverage-gcloud skill; the DB checks log in with Cloud SQL IAM auth), kubectl with kubelogin and Sal's Dex OIDC kubeconfig (LLEVERAGE_KUBECONFIG, default ~/.kube/sal-oidc.yaml; context LLEVERAGE_KUBE_CONTEXT, default lleverage-bm-<env>-oidc; never the static admin kubeconfig), psql, and gh. Optional credentials - CLAUDE_CH_USERNAME/CLAUDE_CH_PASSWORD (ClickHouse), POSTHOG_PERSONAL_API_KEY, a Sentry token in ~/.sentryclirc. Uses the workstream skill's followup.sh for Linear tickets.
metadata:
  author: tvd
  version: 1.0.0
---

# Prod health

Find out quickly whether production is hurting, how badly, and which change
probably caused it, so the time to recover stays short. Everything this skill
runs is read-only. Acting on production (rollback, flags, restarts, config)
needs Tom's approval.

Scripts live in `scripts/` (run any with `--help`):

- `prod-health.sh` runs every check in parallel and prints a compact report.
  It takes `--env production|staging` (default production), `--window 30m`,
  `--end <ISO time>` for a past window, `--only`/`--skip`, and `--json` for
  other skills. Exit status 0 means healthy, 3 means there are findings and 4
  means nothing was found but a source wasn't fully checked.
  `--watch` is the contract for unattended watchers: JSON `findings` (`key`,
  `severity` (`urgent`, `high`, `medium` or `low`), `summary`, `status`,
  `first_seen`, `last_raised`, evidence) plus
  each source's status; exit 0 with no findings, 3 with findings, anything else
  is a failed run. `status` is `new`, `escalated`, `reraise` or `unchanged`
  against a state file (`references/watching.md`).
- `checks/<name>.sh` runs one check on its own, with the same flags. The checks are
  `k8s`, `alerts`, `loki-errors`, `http`, `workflows`, `sentry`, `posthog`,
  `deploys` and `dispatch`.
- `baseline.sh` captures the baseline, shows it, accepts confirmed noise,
  manages noise patterns and learns recurring slots (experimental, below).
- `query.sh vm|loki '<query>'` is the only way to run an ad-hoc VictoriaMetrics
  or Loki query. It opens its own port-forward and refuses query shapes that can
  OOM-kill production. See **Ad-hoc queries** below.

## Cluster access

kubectl, and with it every port-forward to Loki, VictoriaMetrics, Alertmanager
and the app database, signs in through Dex OIDC as tom@lleverage.ai on Sal's own
Dex client `kubernetes-tom-sal` (refresh-token mode):

- `LLEVERAGE_KUBECONFIG`: the kubeconfig, default `~/.kube/sal-oidc.yaml`.
- `LLEVERAGE_KUBE_CONTEXT`: the context, default `lleverage-bm-<env>-oidc`. A
  literal `<env>` in it becomes `production` or `staging`.

The static admin kubeconfigs (`infrastructure/generated/<env>/kubeconfig`, and
the ones in 1Password) are break-glass only: using one pages people
([LLE-20676](https://linear.app/lleverage/issue/LLE-20676)). The scripts never
fall back to them, and neither should you.

Before touching the cluster the scripts run `kubectl auth whoami` with stdin
closed and a 20-second timeout. A missing kubeconfig or context, or an OIDC
session that kubelogin can't refresh, makes the cluster sources `unavailable`
(and `query.sh` exit 1) with a message saying what to set up. When the message
says **the Dex OIDC session for <env> needs re-seeding by Tom**, stop using the
cluster and report it with the sign-in URL it gives. Don't run the sign-in
yourself and don't switch kubeconfig.

## When to run

- At the start of a yolo, sweep or workstream run (`--window 30m`), and again
  after each deploy of our change.
- After a burst of merges, about 15 minutes after the last rollout settles.
- Every two hours during long unattended runs. Use the `loop` skill or a cron
  job, but session crons don't fire while the session is busy, so tick from the
  main loop too.
- Whenever someone asks whether prod is healthy.

## Procedure

1. **Run it.** `scripts/prod-health.sh --window 30m`. Use a longer window, such as
   `2h`, after a quiet period or when you're chasing something intermittent. If
   the report says `baseline=none`, run `scripts/baseline.sh capture` first
   (about two minutes), then run the check again.
2. **Read the report.** The verdict line gives the worst severity hint, named
   after Linear's priorities (`VERDICT: Urgent?`, `High?`, `Medium?`, `Low?`). Each
   finding shows the evidence, a query to re-run, and the deploys in or before the
   window that could explain it. The `-- check:` lines summarise each source.
   A source marked `unavailable` or `partial` has **not** been checked. Say so;
   don't treat it as healthy. See `references/checks.md` for what each check can
   and can't see. A `-- recurring slot, not raised:` line (`recurring` in JSON
   and `--watch`) is a known daily burst at its usual local time and size; it
   needs no action. A finding titled `above recurring slot …` is bigger than that
   burst has been, so grade it like any other finding (see **Recurring slots**).
3. **Confirm before acting.** A hint is a suggestion, not a verdict. Look at the
   signal directly (re-run the finding's `query` with
   `scripts/query.sh loki '<query>' --range 30m`, other metrics and logs through
   `scripts/query.sh` (see **Ad-hoc queries**), the workflow-debugger skill) and
   check that it is real, current and new. Dedupe against open
   tickets and the known issues in `MEMORY.md`.
4. **Grade it** using `references/triage.md`. Severity uses Linear's priority
   names, so a grade is also the ticket's priority. Never write SEV1/SEV2/SEV3.
   - **Urgent** (priority 1): a customer-facing outage or data loss, errors
     across many orgs, a crashlooping core service, or a failing deploy pipeline
     that blocks fixes.
   - **High** (priority 2): a real regression that affects some customers, or a
     degraded feature.
   - **Medium** (priority 3): a confirmed real defect with limited impact, such
     as a feature broken for a few users with a workaround, not a regression
     across customers.
   - **Low** (priority 4): a low-impact error or noise.
5. **Respond.** If you can't message Tom yourself (you are a worker, or a
   scheduled or unattended run), follow **Unattended runs** below instead of this
   step's messaging.
   - **Urgent**: stop merging, and pause auto-merge on your open PRs. Tell Tom
     immediately with the PushNotification tool, or Slack if that isn't
     available. Give the symptom, the impact, the suspected deploy and PR, and a
     recommendation: **roll back** the suspected release (use the `rollback`
     skill when it exists; until then, propose a revert PR or the previous image
     tag from the `deploys` line and wait for Tom's approval), or **fix forward**
     if the cause is clear and the fix is small. Then file the Linear bug as for
     High, at priority 1.
   - **High**: file a Linear bug with the evidence at priority 2. If it is ready
     (cause known, fix scoped, acceptance clear), start it now with
     `yolo-ticket`. Otherwise it goes to Triage.
   - **Medium** and **Low**: file a Triage ticket at priority 3 (Medium) or 4
     (Low) if it is a real defect. No message to Tom. If a human confirms it is
     normal, update the baseline (step 7).
6. **File tickets through `followup.sh`.** It is in the workstream skill
   (`../workstream/scripts/followup.sh`) and checks for duplicates before it
   creates anything:
   - use `--triage` for an unrelated bug;
   - use `--parent <ticket>` when a change from the current run caused it;
   - use the grade's Linear priority: `-p 1` Urgent, `-p 2` High, `-p 3` Medium,
     `-p 4` Low;
   - in an unattended run for Sal (the production watch), add `-l Sal` to every
     ticket you create, sub-issues and follow-ups included. Don't add the label to
     an existing ticket you dedupe onto or comment on.

   On exit code 3 (a possible duplicate), don't create a ticket: update the
   running tally on the existing one, in its description or in its evidence
   document if it has one, with the count, a count for each mode if there are
   several, and the latest example. Never comment on an occurrence that healed
   itself or needs no action (13 such comments on
   [LLE-14442](https://linear.app/lleverage/issue/LLE-14442) drew a complaint
   from its assignee). Comment only when a person must act, such as a service
   left behind that needs a re-run, and say what they need to do. Tickets follow
   "Writing tickets" in `../workstream/references/issues.md`, with the body in
   `references/triage.md`:
   a short symptom title with no priority word in front (the `Urgent:` and
   `High:` lines below start your result, not the ticket title) and a few lines
   on the ticket (symptom, impact, start, suspected deploy, next step), with
   the window, counts against the baseline, exact queries and organisations by
   name in the attached evidence document.
7. **Teach the baseline.** When Tom or the ticket owner confirms that a finding
   is normal, run `scripts/baseline.sh accept <finding-key> --note "<why>"`,
   which raises that key's baseline rate. Use `baseline.sh noise add '<glob>'
   --note "<why>"` only for something that should never alert. Re-capture the
   baseline (`baseline.sh capture --merge`) after a deliberate traffic change.
   For a burst that comes at the same local time on most days, learn a recurring
   slot instead of accepting it (**Recurring slots**). See
   `references/baselines.md`.

## Recurring slots (experimental)

The baseline keeps one flat per-hour rate per key, with no time of day, so a
short burst at the same time every day (customers' scheduled workflows at 10:00
Europe/Amsterdam failing in their own nodes) raises a spike every day, and
raising the rate to cover it would blunt the key at every hour. A recurring slot
lets one key exceed its normal threshold by an allowance, only in windows that
overlap a local time slot on matching days. Everything else is judged as before,
and with no `slots.json` nothing changes (`PH_SLOTS=off` turns it off).

- **Learn** (needs Tom's agreement, like `accept`; look with `--dry-run` first):
  `scripts/baseline.sh slot learn --key '<finding key>' [--key …] --at 10:00
  --minutes 10 --tz Europe/Amsterdam --days weekdays --note "<who agreed, why>"`.
  It runs the owning checks (read-only) over that slot on each of the last 10
  matching days and stores the slot only if the key would have raised there on
  at least 6 of them, with the largest count as the allowance. The timezone makes
  it follow the clock change.
- **Grade**: a `recurring` entry is the usual burst; no ticket. A raised
  finding `above recurring slot …` is larger than any day it was learned from:
  compare its count with the slot's `seen` counts in the evidence and check
  whether the failing orgs, nodes and messages are the usual ones. If not, it's
  a real incident. Weekends, other hours and other keys aren't covered.
- **Maintain**: `baseline.sh slot list` (also in `show`), re-learn when the burst
  grows, `slot rm --key …` when the schedule stops.

Details, the file format and the rules: `references/baselines.md`.
8. **Report** in one short message: the verdict, each confirmed finding with its
   severity and the ticket or action taken, sources that were unavailable, and
   anything waiting on Tom.

## Unattended runs

A worker or scheduled run has no PushNotification or Slack, and must not use
either. Its caller (Sal) tells Tom. A message to Tom is a notification, not the
response, so the work doesn't stop there: return the finding with a fix-forward
plan, and the caller starts the fix without waiting for Tom.

Every VictoriaMetrics or Loki query an unattended run sends, grading included,
goes through `scripts/query.sh` (**Ad-hoc queries**): no curl, no port-forward of
its own, no logcli. A refusal means reshape the query into the safe shape it
names, not find another way to send it.

- **Urgent.** Stop merging and pause auto-merge on your own open PRs. File the
  Linear bug in Triage at priority 1 through `followup.sh --triage -p 1 -l Sal`
  (it dedupes; on a duplicate, update the existing ticket's tally as in step 6, comment only if a
  person must act, and don't label it). Then end your run
  at once and return to the caller, at the top of your result:
  `Urgent: <symptom>`, the impact (orgs by name, users, counts), when it started,
  the evidence and queries, the suspected deploy and PR, a **rollback
  recommendation** Tom can approve (the previous image tag from the `deploys`
  line, or the PR to revert), a **fix-forward plan** (the ticket, the cause as far
  as known, the scoped fix, and that `prepare-ticket` then `yolo-ticket` should run
  on it at top priority), and the instruction **"stop other automated merges
  until this is fixed; the Urgent fix PR is exempt"**. Don't start the fix in the
  same run, and never roll back, revert or change config.
- **High** (a real regression affecting some customers, or a degraded feature).
  File the bug in Triage at priority 2 through `followup.sh --triage -p 2 -l Sal`
  and return the same shape, starting `High: <symptom>`, without the alarm: the
  ticket, the evidence, who is affected, the suspected deploy and PR, a rollback
  recommendation for Tom to approve, and the fix-forward plan (`prepare-ticket`,
  then `yolo-ticket` if Ready). No pause on other merges. A High that worsens is
  Urgent.
- **Medium** and **Low.** As in step 5: a Triage ticket at `-p 3` or `-p 4`
  (with `-l Sal`) when it is a real defect, and no alarm. Start the returned
  result with the priority word, e.g. `Medium: <symptom>`.

Fix forward means: the Triage ticket filed through `followup.sh`, then
`prepare-ticket` on it, then `yolo-ticket` if it is Ready. The caller runs those;
the run that found the problem only files and returns.

If `prepare-ticket` later says Needs decision or Blocked, park the ticket with
what is needed in its description (Status and Decisions) and return the decision
to the caller.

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

## Investigating a finding

- `root-cause`: chronology, regression attribution, existing fixes.
- `loki-logs` (in the infrastructure repo, `.agents/skills/loki-logs`): labels and
  where each service logs. Send the queries themselves through `scripts/query.sh`,
  not logcli; re-run the finding's `query` with `scripts/query.sh loki`.
- `workflow-debugger` (in the lleverage repo): sessions, failure categories, node
  inputs and outputs.
- `posthog-debugger`: browser exceptions, replays, 401s seen by users.
- `agent-session-debugger`: agent sessions and runs.
- The `deploys` lines map image tags to commits and PRs. Run
  `gh api repos/lleverage-ai/lleverage/compare/<from>...<to>` for the full list.

## Rules

- Read-only, always: no `kubectl` writes, no rollouts or restarts, no database
  writes, no flag changes. Database access goes through the cloud-sql-proxy
  sidecar with `default_transaction_read_only=on`. Never print or save database
  URLs or tokens.
- Ad-hoc VictoriaMetrics and Loki queries go only through `scripts/query.sh`
  (**Ad-hoc queries**). A read-only query can still take production down.
- Rollback, revert merges to production and config changes need Tom's explicit
  approval.
- Don't create tickets for unconfirmed signals, and don't create duplicates.
- Name organisations by name, not only by id. The report resolves them from the
  app database, cached for six hours.
