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
