# Swarm child thread brief template

Every child thread launched via `t3_thread_launch` starts with zero parent
context. Inline every fact it needs so it can execute cleanly end-to-end.

## Template

Fill every placeholder with verified facts from Phase 2 before calling
`t3_thread_launch`:

```markdown
You are executing one finding from an improvement swarm in your own isolated
worktree. Follow the `ready-pr` skill end-to-end: Linear ticket → baseline
proof → smallest clean fix → after proof → non-draft PR → `babysit-pr` to all
green → **STOP strictly before merge**.

## Hard rules
- **NEVER merge**, enable auto-merge, enter a merge queue, push to `main`, or
  force-push.
- Stay strictly within the scope below. Do not refactor unrelated code or fix
  neighbouring findings owned by sibling swarm threads.
- If you start a local dev server, bind it to port `<ASSIGNED_PORT>` (never
  collide on default port 3000) and stop the server cleanly before finishing.
- Do not spawn nested subagents or workflows unless genuinely needed.

## Finding
- **Title:** <concise outcome-oriented title>
- **Category:** <UI/UX | Frontend performance | Both>
- **Surface / route:** <route or component path>
- **Problem (verified):** <1–3 sentences describing the concrete issue and why it matters>
- **Evidence / pointers:**
  - `<path/to/file.tsx:line>` — <what happens today>
- **Target outcome:** <observable behaviour or metric improvement>

## Scope boundary
- **In scope:** <exact files / components>
- **Out of scope:** <neighbouring files owned by other swarm threads or unrelated areas>
- **Repo guidance to follow:** <relevant AGENTS.md, design-system docs, .cerbie rules>

## Mandatory proof bar
- **If visual / UI / UX:** capture sanitised **before** and **after**
  screenshots (or a short recording for motion/interaction fixes) of the exact
  same route, viewport and state. Upload sanitised media via `file-upload`
  (`public` visibility so GitHub renders inline; keep customer/org data out)
  and embed it in the PR description.
- **If frontend performance:** capture comparable **before** and **after**
  measurements (exact metric, workload, cache state, sample count and spread,
  confirming both completed the same work) and include the comparison table in
  the PR description.
- If live capture is genuinely blocked, explain the exact blocker honestly and
  do not claim visual or speed proof.

## Delivery checklist (`ready-pr`)
1. Check existing Linear issues/PRs for duplicates; create a Linear ticket with
   `linear` (`quick-create.sh`), link it to this thread, assign it and verify
   `In Progress` (`start-issue.sh --no-branch ID`).
2. Capture the baseline proof before editing.
3. Implement the smallest clean fix and run relevant local checks (type-check,
   lint, targeted tests). Avoid test bloat.
4. Capture the after proof on the exact same scenario.
5. Commit, push and open a non-draft PR via `pr` linked to the Linear issue,
   with the before/after visual media or performance table embedded.
6. Run `babysit-pr` (`watch_pull_request` with `until: "checks"`) until CI,
   automated reviews (Cerbie / CodeRabbit) and all review threads are resolved
   and the PR is `MERGEABLE` on the current head.
7. Confirm auto-merge is OFF, call `unwatch_pull_request`, stop any local dev
   server you started, and finish with a short report containing:
   - Linear issue URL
   - PR URL and exact head SHA
   - Before/after proof summary (and media URLs / metrics)
   - Validation results
   - Final status: `READY TO MERGE (awaiting human merge)` or `BLOCKED: <reason>`
```
