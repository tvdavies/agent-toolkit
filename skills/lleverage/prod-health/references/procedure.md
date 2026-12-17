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
   "Writing tickets" in `../prepare-ticket/references/issues.md`, with the body in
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
