For the CLI fallback, use the shared scripts for blocker inventory and thread replies:

```bash
bash "$SKILL_DIR/../_shared/pr-readiness/scripts/fetch-pr-blockers.sh" PR_NUMBER
bash "$SKILL_DIR/../_shared/pr-readiness/scripts/reply-and-resolve.sh" PR_NUMBER THREAD_ID COMMENT_DATABASE_ID "REPLY" [--no-resolve]
```

### Waiting on GitHub

Install: `npm i -g @tvdavies/prwatch@^0.1.3`. Upgrade: `npm i -g @tvdavies/prwatch@latest && prwatch daemon restart` (running watchers carry on). Follow "Waiting on GitHub: prwatch" in the shared protocol:

- Wait only through the bundled watcher (Phases 4 and 5), `prwatch wait --since TOKEN`, or the Monitor tool on `prwatch events --json --pr OWNER/REPO#N`. Never write ad hoc `gh pr view`, `gh pr checks` or `gh api graphql` loops.
- One-off reads are fine. When GraphQL is rate-limited (check `prwatch rate`), prefer REST reads such as `gh api repos/OWNER/REPO/pulls/N`.
- Writes still go through `gh` directly: comments, replies, thread resolution and review requests. prwatch only reads.

## Phase 1: Identify the exact PR

Apply the invocation-target order above before any branch lookup. A bare positive integer from `User: ARGUMENTS` is already an explicit PR number; do not discard it because it lacks prose. When no number or URL was supplied, derive the PR only when the current branch unambiguously has one. Record the repository explicitly so later `gh` calls do not depend on the current directory.

Fetch at least:

```bash
gh pr view PR_NUMBER --repo OWNER/REPO \
  --json number,url,state,isDraft,mergedAt,closedAt,headRefOid,headRefName,headRepository,headRepositoryOwner,isCrossRepository,baseRefName,mergeable,mergeStateStatus,reviewDecision
```

Record:

- PR number and `OWNER/REPO`
- current `headRefOid` and `headRefName`
- head repository and owner, including whether it is a fork
- base branch
- open, draft, closed, or merged state

If the PR is merged, report `MERGED` and stop. If it is closed without merging, report `CLOSED UNMERGED` and stop. Do not reopen, retarget, or merge it.

Repeat the terminal-state check at the start of every processing cycle and immediately before a push. If the user reports a merge, verify it with GitHub: an external merge takes precedence over pending checks, reviews and local validation caveats. Record any unverified checks honestly, preserve intended local work, and do not resume remediation or push to the merged PR.

## Phase 2: Establish or reuse a dedicated worktree

Do this before any code-related command, even when the PR branch is already checked out somewhere. Prefer the worktree you are already in when it is the correct isolated PR workspace; do not create redundant worktrees.

1. **Inspect the current checkout before calling `worktree_list`, `worktree_adopt`, or `worktree_new`.** With read-only Git commands, record its absolute repository root, its entry in `git worktree list --porcelain`, whether it is the primary checkout, current branch, upstream, HEAD, and `git status --porcelain`.
2. Reuse the current checkout immediately as `WT` when it is a dedicated non-primary managed worktree and is clearly associated with this PR through the PR head branch, its upstream, its relationship to `headRefOid`, or preserved implementation context from this task. Do not call `worktree_adopt` or `worktree_new` in this case.
3. Do not require local `HEAD` to equal the remote `headRefOid` when the current worktree contains intended local commits or dirty implementation work for this PR. Preserve and inspect that work. Determine whether local state is ahead, behind, or diverged from the fetched PR head before editing or pushing:
   - If it is clean and only behind, update it safely in `WT`.
   - If it is ahead or dirty with intended PR work, continue from it without discarding or duplicating the work.
   - If the remote moved while intended local work exists, reconcile in `WT`, reconsider affected feedback, and revalidate before pushing.
   - If its association or dirty work is unrelated or ambiguous, preserve it and continue with the fallback below rather than repurposing it.
4. When the current checkout cannot be reused, call `worktree_list`. Reuse another existing worktree only when it belongs to this PR, is outside the primary checkout, and is under the configured managed worktree root.
5. Otherwise call `worktree_adopt` with the PR number and repository.
6. Verify the returned absolute path against `git worktree list --porcelain` and the managed worktree root. The current adoption helper may return the primary checkout when the PR branch is already checked out there. Detect that before running any mutating command.
7. If adoption returned the primary checkout, do not use it. Ensure the exact PR head object exists locally without changing primary-checkout files. If necessary, fetch the GitHub PR head ref with the equivalent of `git fetch origin pull/PR_NUMBER/head`, verify `FETCH_HEAD` equals the recorded `headRefOid`, and restart discovery if it moved. Then call `worktree_new` with a unique name such as `babysit-pr-PR_NUMBER` and `base` set to that exact `headRefOid`. This creates a temporary local branch at the PR head. Record that pushes must use an explicit refspec:

   ```bash
   git push HEAD:PR_HEAD_BRANCH
   ```

8. For a fork PR, configure or select a remote for the actual head repository. Verify authenticated push access before editing. If the head repository cannot be pushed, stop with `BLOCKED: no push access to HEAD_REPOSITORY`; do not push the work to the base repository or another branch.
9. Record the selected absolute path as `WT`. Run `git status --porcelain`, `git rev-parse HEAD`, `git branch --show-current`, and the ahead/behind comparison inside `WT`. Preserve any intended implementation state and understand its relationship to the remote PR head before new edits.

Keep `WT` for the entire monitoring session. All installs, edits, conflict resolution, validation, commits, and pushes run with `cwd` set to `WT` or with an explicit `cd "$WT" && ...` in that tool call.

## Phase 3: Process the current state autonomously

1. Fetch the shared blocker inventory and authoritative current-head state. Read every unresolved thread, top-level review comment, latest review, and failed-check log.
2. Handle merge conflicts first, inside `WT`, using the repository's established base-update policy and the conflict publication cycle below. Revalidate the complete result. Stop rather than guess if conflict resolution changes product behaviour or cannot be completed safely.
3. Classify feedback as `apply`, `acknowledge`, `discuss`, or `decline` under the shared protocol:
   - Apply correct, clear feedback by default.
   - Acknowledge valid or informational points that need no change, with the reason (or the follow-up ticket).
   - Ask the reviewer a focused question when a genuine tradeoff or ambiguity remains.
   - Decline only with verified code- or requirement-based reasoning.
4. Diagnose failed checks from their logs. Fix code failures at their root. Rerun a job without code changes only when evidence shows a genuine infrastructure or test flake.
5. Group related code changes, run relevant validation in `WT`, and inspect the full diff.
6. Immediately before pushing, fetch the PR again, confirm it is still open, and compare `headRefOid` with the expected remote head. If another commit landed, update `WT`, reconsider affected feedback, and rerun validation.
7. Commit logical changes and push normally to the actual PR head branch. Temporary local worktree branches use the explicit `HEAD:PR_HEAD_BRANCH` refspec. Never use force.
8. After the pushed commit is visible on GitHub, prepare concise human-facing replies, post them with the shared reply script, and resolve every `apply`, `acknowledge` and `decline` thread, human or bot. Keep only `discuss` threads open, and only while the question awaits the reviewer.
9. Re-fetch blockers and authoritative state for the new head. Follow the shared protocol's automated review request policy: request missing current-head review when needed (where CodeRabbit incremental reviews are manual, post `@coderabbitai review` once the round's fixes are pushed and its threads are answered), without a separate billing approval, and do not duplicate a review already requested or running. Require a clean intended `git status` after each successful push.

Do not ask the user to approve a routine remediation plan. Ask only when a decision is unsafe to make autonomously, such as contradictory product requirements, destructive data behaviour, or permission to perform a prohibited operation. Prohibited operations remain prohibited even if they would be convenient.

### Conflict publication and validation

A local merge commit is not a resolved GitHub conflict. The conflict cycle is **integrate, validate, push, verify remotely, then watch the new head**. Do not enter the watcher on the old conflicting head while a safe, authorised resolution remains unpublished.

1. Fetch the current base and PR head. Preserve intended local commits and inspect overlapping changes. If the retained candidate already contains the current base and its resolution is still valid, reuse it; do not create a redundant merge or empty commit.
2. Separate mandatory pre-push checks from merge-readiness checks. Revalidate the integrated diff with relevant tests and required local checks. Do not invent a requirement that every full build run locally before an ordinary push. After mandatory pre-push checks pass, use configured current-head CI for checks it actually runs. An unavailable local heavy-validation slot alone is not a reason to leave a safe resolution unpublished.
3. Explicit pre-publication validation and permission gates still apply. If one cannot be satisfied, report that exact gate and the unpublished SHA; do not describe the remote conflict as fixed. Do not take another task's heavy-validation slot or bypass a failing check. PR-review usage or billing uncertainty is not a publication gate; review budgets are managed outside the agent under the shared protocol's automated review request policy.
4. Recheck the live PR state/head, then commit and push normally within those gates. Routine publication does not need another generic approval. After an accepted push, verify the actual remote branch ref and read back GitHub's head and mergeability. GitHub may briefly show the previous SHA or conflict state; use bounded readback retries or the watcher to let that projection settle. Do not push again merely because the first API response is stale. If the branch advanced to an unexpected SHA, reconcile it under the normal moved-head rules.
5. Claim the conflict cleared only when GitHub reports `MERGEABLE` for the published head, or stop as `MERGED` if someone has merged it. A conflict-free PR can still have pending checks or reviews; watch those on the new head rather than calling it ready.
6. Keep any remaining validation caveats explicit. A green test/typecheck job does not prove a full application build if CI never ran one. Required readiness checks that CI does not cover still need verification or an explicit owner decision; publication is not permission to merge.

## Phase 4: Establish a race-safe watch baseline

The bundled watcher makes one blocking tool call, conserving agent turns and tokens. When `prwatch` is on PATH it reads and waits through the shared prwatch daemon and never polls GitHub itself; otherwise it polls GitHub internally with `gh`.

After a processing cycle, write a fresh canonical snapshot:

```bash
BASELINE="${TMPDIR:-/tmp}/babysit-pr-OWNER-REPO-PR_NUMBER.json"
TEMP_BASELINE="$(mktemp "${BASELINE}.tmp.XXXXXX")"
bash "$SKILL_DIR/scripts/wait-for-pr-change.sh" snapshot PR_NUMBER --repo OWNER/REPO > "$TEMP_BASELINE" || {
  status=$?
  rm -f "$TEMP_BASELINE"
  exit "$status"
}
jq -e 'type == "object" and has("repository") and has("pr") and has("reviewThreads")' "$TEMP_BASELINE" > /dev/null || {
  rm -f "$TEMP_BASELINE"
  exit 2
}
mv "$TEMP_BASELINE" "$BASELINE"
jq . "$BASELINE"
```

With prwatch the snapshot has `"source": "prwatch"` and a `prwatch` object holding the `token`, `needsAction` and `reasons`. Its thread and comment text are excerpts, resolved threads are only counted in `threadCounts`, and only recent top-level comments are listed. Read full bodies, comment IDs and check links with `fetch-pr-blockers.sh` and `gh pr view` when processing a change. prwatch 0.1.1 or later also wakes on edits to the description, comments, reviews and thread comments, but only within its fetched window (the newest 3 top-level comments, the latest review per reviewer and the newest 5 review threads), so still read current bodies when you process each change rather than relying on earlier ones. The `gh` fallback snapshot has full bodies and also detects edits.

This sequence preserves the watcher exit status, validates the completed temporary file, and only then atomically replaces the baseline. Inspect the baseline file itself as the authoritative final state for the current cycle. If it contains a new failure, comment, review, head commit, or conflict, process that state before waiting. Do not take a separate final reading and then create the baseline, because a change in between could be missed.

Stop successfully when the snapshot proves either:

- `MERGED`: `mergedAt` is set or state is merged; or
- `READY TO MERGE`: every applicable criterion in the shared protocol holds for this exact head.

A PR that is green but still missing a required approval or requested review is not ready, not blocked, and not finished — it is waiting. Required reviews, pending re-reviews, and open `discuss` questions awaiting a reviewer are watched states: continue to Phase 5 so an approval, review, comment, or push wakes the agent, and give up only through the inactivity budget there.

Babysitting never performs the merge.

## Phase 5: Wait without agent polling

When the baseline has no actionable work but the PR is not yet ready — including when the only missing criterion is a required review or approval — run:

```bash
bash "$SKILL_DIR/scripts/wait-for-pr-change.sh" wait PR_NUMBER \
  --repo OWNER/REPO \
  --baseline "$BASELINE" \
  --interval 60 \
  --timeout "$MAX_WAIT_SECONDS"
```

`--timeout` is the inactivity budget: the maximum time to wait for anything at all to happen on the PR. It is not a cap on the whole babysitting session. Default `MAX_WAIT_SECONDS` to 3600 (one hour) unless the user's request sets a different bound. Each processed change starts the next wait fresh, so an active PR is monitored indefinitely while a silent one ends after one budget.

The script immediately compares GitHub with the baseline, so a change after baseline creation is not missed. With prwatch it blocks in `prwatch wait --since TOKEN` (`--interval` is then only the retry delay after a transient error); otherwise it polls internally every `--interval` seconds. A baseline taken without prwatch is waited on with `gh`. Parse its JSON result:

- `event: "changed"`: the baseline file has been atomically replaced with the new snapshot. Return to Phase 3 and process it; the next wait restarts the inactivity budget.
- `event: "timeout"`: nothing happened within the inactivity budget. Do not infer progress or readiness, and do not silently start another full wait. Take one fresh snapshot; if it reveals a change after all, process it and continue monitoring. If the PR state is genuinely unchanged, stop and report `TIMED OUT` as defined in Exit and cleanup.

If interrupted, report the exact current state and preserve `WT`. Do not replace this watcher with repeated agent `sleep` turns.

### Composition with yolo-ticket

When the explicitly invoked `yolo-ticket` skill is the caller, `READY TO MERGE`
returns control to that wrapper as an intermediate checkpoint rather than ending
the overall yolo run. `babysit-pr` still never invokes merge or auto-merge; the
yolo wrapper owns its separately authorised normal GitHub auto-merge request and
continues watching until GitHub reports `MERGED` or a precise terminal blocker.
