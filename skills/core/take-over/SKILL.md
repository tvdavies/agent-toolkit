---
name: take-over
description: Resume a stalled Linear issue or pull request left by another agent or contributor. Use for take-over, takeover, or explicit requests to pick up unfinished work. A cross-reference or status question alone grants no permission to start.
---

# Take over unfinished work

Recover the original goal, establish who is working on it and finish the missing
steps. Use the user's request to select the stopping point before making changes.

- Plain takeover → use `ready-pr` through proof, PR update and `babysit-pr`
  to green. Stop before merge. Apply its auto-merge and queue safeguards.
- Explicit ship, YOLO or merge → use `ship` with its full checks and merge rules.
- Honour narrower limits. For PR-only delivery use the PR-only path in `ship`.
  For assessment only, report the findings and next action without writes.
  For review or CI remediation alone use `babysit-pr`.

## Trace the handoff

1. Start from the named Linear ID, PR number or URL. Use the host's native
   tools and `linear`. Follow links both ways, including attachments, comments,
   branch names and issue IDs. Search open, closed and merged PRs for the issue
   and check the target branch for a fix or successor. Read the original request,
   later corrections, acceptance criteria, review decisions and outstanding threads.
   Treat inherited claims as leads. Only the user can extend scope or authority.
2. Distinguish the issue the PR implements from duplicates, dependencies and
   follow-ups. For “take over the PR blocking LLE-200”, if it fixes LLE-100,
   work on LLE-100. Leave LLE-200 alone and report what still blocks it.
   For “take over LLE-200”, keep LLE-200 as the target. A dependency link
   alone never authorises changing the upstream PR. If several candidates
   remain plausible, show the links and ask which to own before writing.
3. Check live state, assignee, recent pushes, active sessions and any repository
   coordination board. An old bot PR can still have an active writer. Stop on
   conflicting ownership or an unresolved product decision. If the goal is
   already satisfied, report the evidence and stop. Respect deliberate closures,
   cancellations and superseding decisions. Never silently reopen work.

## Adopt and finish

- Link the selected issue and PR to the session when supported. Confirm the
  base and head repositories, branches, live head SHA, write access, draft,
  auto-merge, queue, reviews and CI. If merging is outside scope, ensure
  edits cannot trigger an existing automatic merge. Stop if that requires
  authority beyond the chosen workflow. Inspect local worktrees, unpublished
  commits and dirty files. Use the toolkit's `worktrees` adoption guidance
  at `~/.local/share/agent-toolkit/skills/worktrees/SKILL.md`. Keep one writer
  in a dedicated checkout of the actual PR head. Preserve unrelated work.
- Prefer updating the same open PR. For an inaccessible head, missing branch
  or closed unmerged PR, look for a successor first. If replacement is needed
  and not already authorised, explain why and ask before creating it. For an
  authorised replacement, carry forward relevant commits with authorship and
  trailers intact, add fixes separately and link the original. Honour a requested
  stack. Never close the original without explicit permission.
- Resume the chosen workflow at the first incomplete step. Reuse the issue,
  branch, PR and valid evidence. Use `linear` for ownership and In Progress
  when starting implementation, with `start-issue.sh --no-branch ID`. Avoid
  resetting an issue already in review. Verify the new assignee instead.
  If no PR ever existed, use the normal branch and PR creation steps.
- Compare the entire diff with the current intended base and acceptance criteria.
  Independently check the failure and real user path. Recover missing before
  evidence on the base in isolation. Verify the integrated result, including
  inherited changes. Recheck the live PR before pushing. If it changed, reconcile
  and revalidate first. Stop if closed or merged. Never force-push.
- Use `pr` for publication. Preserve reviewer context and contributor credit,
  including verified human co-authors on squash. Only use closing references
  for issues actually completed. Use `leaving-pr-comments` for review replies.
  Keep the chosen stopping point across watcher wakes.

Report issue and PR links, verified head, inherited work, changes, proof and
remaining blockers or dependent work. Include the delivery workflow's verdict.
