# PR Sweep and Council Triage

Use this procedure at Phase 4 of `improvement-swarm`, or standalone when asked
to sweep and score a set of open PRs.

## 1. Scope, snapshot and overlap map

Default scope: **only the PRs named or linked in this thread** (and its
spawned swarm child threads). Do not sweep unrelated PRs in the repository
unless the user explicitly asks.

For every PR in scope, read live state with `pull_request_read` (including
`body`, `checks`, `threads` and `diff`; or `gh pr view` / `gh pr diff` outside
T3 Code):

- PR number, URL, title, branch, exact head SHA, draft/WIP state
- Linked Linear ticket and child thread `link` (if from a swarm)
- Check rollup status, automated review coverage on current head, unresolved
  threads, `mergeable` state and `auto-merge` status (confirm off)
- Changed file list and diff size (`+insertions / -deletions`)
- Evidence present in the PR body (before/after screenshots or video URLs for
  UI/UX changes; before/after metrics table for performance changes)

Build a **cross-PR overlap map** before convening the council:

- Flag any two PRs that touch the same file or component.
- Flag any duplicate or superseded PRs so council members know about them.

## 2. Convene the three-provider council per PR

Follow the `council` skill (**Mode 2: PR impact and risk triage**).

1. Call `orchestrator_capabilities` once in the parent thread to confirm the
   live provider and model IDs.
2. Default panel (unless the user names other members):
   - **GPT 6.3 Astra** — `providerInstanceId: "codex"`, `model: "gpt-6.3-astra"`,
     `options: { reasoningEffort: "high" }`
   - **Gemini Neon** — `providerInstanceId: "antigravity"`,
     `model: "gemini-4-neon"`, `options: { thought_level: "high" }`
   - **Claude Fable 5.2** — `providerInstanceId: "claudeAgent"`,
     `model: "claude-fable-5-2"`, `options: { effort: "high" }`
3. **Self + two delegates:** if this parent orchestrator is already running as
   one of those three models (and did not write the PRs itself), perform your
   own independent pass and delegate only the other two models in parallel via
   `delegate_task` (`role: "review"`, `mode: "async"`).
4. **No silent shrinking:** if any required panel model is unavailable, stop
   and report it — never substitute models or shrink the panel.
5. Score **2–3 PRs at a time** so provider concurrency stays bounded.
6. Give every council delegate the same self-contained brief for its PR:
   - PR URL, title, full description (including screenshot/video links and perf
     metrics), live CI/Cerbie status and full diff against base
   - Any sibling PR overlaps from step 1
   - Explicit read-only rule (no edits, commits, pushes, PR comments or nested
     subagents)
   - Explicit rubric reminders:
     - **Separate Win (Impact) from Shipping Risk** — never mix problem
       severity with patch risk; weight Win by how often users hit the flow.
     - **Strict `low` risk definition:** you would ship this exact current
       diff as is with no fix, extra test or caveat; green CI and bot
       approvals alone never make a PR `low` risk.
     - Explicitly answer whether the change introduces **more complexity than
       it is worth**.
   - The Mode 2 output format from `council`:
     `IMPACT`, `RISK`, `COMPLEXITY`, `PROOF`, `OVERLAP`, `VERDICT`, `CONCERNS`

## 3. Aggregate scores and update each PR description

For each PR:

- **Overall Risk** = highest (most conservative) risk rating from any member.
  Only mark `Low (unanimous)` when every responding member rated it `low`.
- **Overall Impact** = consensus / median rating, showing all votes.
- **Proof check:**
  - Visual/UI/UX PR missing before/after screenshots or video → `Proof: missing`
  - Performance PR missing comparable before/after metrics → `Proof: missing`
  - Missing or `weak` proof blocks `Ship first` even if risk is `low`.
- **Bucket assignment:**
  - **Ship first:** unanimous `low` risk + `high` or `medium` impact +
    `verified` (or `n/a`) proof + green checks + mergeable + no `hold`/`drop`
    vote.
  - **Review / Hold:** any `medium` or `high` risk vote, split council,
    `weak`/`missing` proof, non-trivial overlap, or non-green checks/threads.
  - **Drop / Close:** duplicate, superseded, or `low` impact not worth the
    risk/churn.

Edit each PR description using `pull_request_update` (preserving the entire
existing body, replacing any prior `## Council assessment` block if re-sweeping;
never post a PR comment):

```markdown
## Council assessment

**Impact:** High · **Risk:** Low (unanimous) · **Proof:** Verified · **Recommendation:** Ship first

| Member | Impact | Risk | Proof | Verdict | Note |
| --- | --- | --- | --- | --- | --- |
| GPT 6.3 Astra | High | Low | Verified | Ship | Concise reason |
| Gemini Neon | High | Low | Verified | Ship | Concise reason |
| Claude Fable 5.2 | Medium | Low | Verified | Ship | Concise reason |
```

## 4. Present the Swarm Triage Dashboard

Post one consolidated summary in the parent thread grouped by bucket (**Ship
first**, **Review / Hold**, **Drop / Close**):

```markdown
## Swarm PR Sweep

### Ship first (unanimous low risk, verified proof, all green)
| # | PR | Thread | Linear | Impact (A / N / F) | Risk (A / N / F) | Proof | Merge order / notes |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 1 | #1234 ... | <verbatim thread link> | LLE-123 | High (H/H/M) | Low (L/L/L) | Verified (before/after clip) | Independent |

### Review / Hold
| # | PR | Thread | Linear | Impact (A / N / F) | Risk (A / N / F) | Proof | Why held |
| --- | --- | --- | --- | --- | --- | --- | --- |

### Drop / Close
| # | PR | Thread | Linear | Reason |
| --- | --- | --- | --- | --- |
```

(`A / N / F` = GPT 6.3 Astra / Gemini Neon / Claude Fable 5.2; adjust initials
if the user chose a custom panel.)

Include:
- Exact model IDs and providers used for the council.
- Recommended merge order for any overlapping PRs (smallest/most foundational
  first; flag which PRs will need a rebase after earlier ones merge).
- Clear next-step options for the user (which PRs to merge, which child threads
  to send follow-ups to for missing proof/review fixes, and which PRs/threads to
  close and settle).
- **Never merge or close PRs until the user says so.** If the user later asks
  to ship the unanimous low-risk PRs and close the dropped ones, settle only
  the merged and explicitly dropped threads — never settle threads in
  `Review / Hold`.
