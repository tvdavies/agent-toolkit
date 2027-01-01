---
name: prod-health
description: Check production or staging health against baseline, triage regressions and monitor rollout impact during unattended work.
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

Resolve the physical skill directory before following sibling paths. Scripts live in `scripts/` (run any with `--help`):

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

Run `scripts/prod-health.sh --window 30m`. If no baseline exists, capture it
with `scripts/baseline.sh capture` and rerun. Treat severity as a hint.
Follow `references/procedure.md` for verification, severity, deduplication,
ticketing and baseline changes before acting on findings. Use `linear` for
ticket conventions. For scheduled checks, recurring signals and unattended
runs read `references/unattended.md` first, including its urgent escalation
and pause rules.

## Ad-hoc queries

Use only `scripts/query.sh`. Read `references/queries.md` before querying.
Unbounded queries caused [LLE-16077](https://linear.app/lleverage/issue/LLE-16077)
and [LLE-15393](https://linear.app/lleverage/issue/LLE-15393).

## Investigating a finding

Optional toolkit skills live at `~/.local/share/agent-toolkit/skills/<name>/SKILL.md`.

- Use Lleverage’s `investigate` for chronology, impact and existing fixes.
  If unavailable, follow `../_shared/investigation.md` from the physical skill directory.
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
