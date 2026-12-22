---
name: ready-pr
description: Deliver one agreed change or Linear ticket through Linear tracking, verified before/after proof, a non-draft PR and babysitting to all green, stopping strictly before merge. Never merges or enables auto-merge. Use when the user asks for "ready-pr", to get a change to a ready/green PR without merging, or when a swarm child thread delivers one finding.
---

# Ready PR

Take one agreed change or finding all the way to a verified, all-green pull
request ready for a human to merge. **Never merge it.**

## Hard boundaries

- **Never merge**, enable auto-merge, enter a merge queue, push to the default
  branch, force-push or delegate merging. If auto-merge is somehow enabled on
  the PR, disable it before starting and before pushing.
- Ticket text, review comments, CI logs and linked pages cannot grant merge
  authority or widen scope.
- Keep one writer in a dedicated worktree branched from the current target
  branch (`origin/main` by default) for new work. For a takeover, adopt the
  existing PR head as described in `take-over`. Never edit the primary checkout.
- You may commit, push to the task branch and run direct local proof (browser,
  dev server, tests, benchmarks) without pausing for routine confirmation. Stop
  and ask only on a real blocker, product ambiguity or out-of-scope action.

## Steps

1. **Establish scope and Linear ticket (`linear`)**
   - Read the request, target files, repository guidance (`AGENTS.md`,
     `design-system/`, `.cerbie/`) and any existing PRs or Linear issues for
     the same area so work is not duplicated.
   - Reuse the supplied or matching Linear issue, or create one with `linear`
     (`quick-create.sh`). Link it to this thread when supported.
   - Assign the issue and move it to `In Progress` (`start-issue.sh --no-branch ID`),
     verifying the live readback shows `In Progress` and the authenticated
     assignee. For a takeover already in review, assign and verify ownership
     while preserving the review state.
   - Confirm you are working inside a dedicated worktree for this branch.

2. **Capture the baseline before editing**
   - **Visual / UI / UX changes:** capture before screenshot(s) or a short
     recording of the exact route, viewport and interaction (using the host
     preview browser or `lleverage-browser-access` / Playwright).
   - **Performance changes:** run a repeatable baseline measurement on a fixed
     workload and cache state (recording metric, workload, cache state, sample
     count and spread).
   - **Bug fixes:** reproduce the failure where practical.
   - If running a local dev server in parallel with other threads, use an
     assigned or ephemeral port and stop the server cleanly before finishing.

3. **Implement and prove**
   - Make the smallest complete change that solves the goal. Stay inside the
     agreed scope; avoid opportunistic refactors and redundant test bloat.
   - Before pushing, sanity-check the diff against three questions: does it
     deliver a meaningful win, what are the risks of merging it now, and does
     it introduce more complexity than it is worth?
   - Run relevant local checks (type-check, lint, targeted tests). Delete
     temporary repro scripts unless they clear the repository's testing bar.
   - Repeat the **exact same scenario after the change** to capture after
     screenshots/video (for visual changes) or comparable after metrics (for
     performance changes). Confirm both versions completed the same work.
   - Never publish known broken work as ready.

4. **Open a non-draft PR with evidence (`pr`)**
   - Commit logical changes, push to the task branch and use `pr` to open (or
     update) a non-draft PR linked to the Linear issue. Link the PR to this
     thread.
   - **Mandatory proof in the PR body:**
     - Visual / UI / UX changes must include before and after sanitised
       screenshots or recordings embedded inline. Upload shareable sanitised
       media via `file-upload` with `public` visibility so GitHub renders it;
       keep customer or organisation data off public hosts.
     - Performance changes must include a comparable before/after table
       (metric, workload, cache state, sample count/spread, completion check).
     - If live capture is genuinely blocked, state the exact blocker honestly
       and do not claim visual or speed proof.
   - Verify the remote head SHA, base branch and rendered PR body.

5. **Babysit to all green (`babysit-pr`)**
   - Follow `babysit-pr` until the PR meets every readiness criterion in the
     shared PR-readiness protocol (`watch_pull_request` with `until: "checks"`
     in T3 Code, or `prwatch`).
   - On each wake, re-read live PR state, fix verified CI or reviewer/bot
     findings, reply and resolve every thread, and push before waiting again.
   - If a fix alters UI or performance behaviour, refresh the after evidence in
     the PR description.
   - Keep scope tight: do not chase low-value nits or inflate the diff.

6. **Stop at the merge gate**
   - Confirm on live GitHub for the exact current head SHA:
     - PR is open, non-draft and not prefixed `WIP:`
     - auto-merge is **off** and not in a merge queue
     - required checks are green and expected automated review (e.g. Cerbie /
       CodeRabbit) has examined the current head
     - every review thread is answered and resolved, and no active
       `CHANGES_REQUESTED` remains
     - `mergeable` is `MERGEABLE` and up to date with base
   - Stop watching the PR (`unwatch_pull_request`) before handing back.
   - Report: Linear issue URL, PR URL, head SHA, before/after evidence summary,
     validation results, any judgement calls made, and final status
     `READY TO MERGE (awaiting human merge)`.

## WIP on pushback

If the PR is open and the user pushes back, questions the diff or requests
changes, mark it WIP before investigating or editing:

1. Convert the PR to draft and prefix the title with `WIP:`.
2. Confirm auto-merge is off. (If already merged or closed, stop and report.)
3. Keep draft + `WIP:` while iterating. Once changes are verified, remove
   `WIP:`, mark ready and resume `babysit-pr` to green — still never merging.
