---
name: council
description: Convene a read-only panel of strong models from different providers (default GPT 6.3 Astra, Gemini Neon and Claude Fable 5.2) to score or review work, or to rate PRs on impact (low/medium/high), risk (low/medium/high) and proof quality. Use when the user says "council", asks for multi-model review or scores, runs PR impact/risk triage, or when hill-climb or improvement-swarm needs judged scores.
metadata:
  author: tvd
  version: 2.2.0
---

# Council

A read-only panel of strong models from different providers that scores or
reviews work, or triages PRs on impact and risk. One call is one round. The
council never edits anything.

To iterate until the council is satisfied, use the `hill-climb` skill with
the council as its judge.

## Before a code review

Check open PR feedback, known issues and relevant check results. If the
caller is already implementing changes, handle confirmed in-scope issues
and run relevant checks before asking for review. Skip fixes to code being
replaced. For review-only requests, assess the work as it stands and include
outstanding issues and any unrun checks in the brief.

## Panel

Use the members the user names. Otherwise convene the default three-provider
panel, resolving exact provider and model IDs at run time and reporting the
exact model and provider used for each member:

| Provider role | Preferred model | T3 Code `providerInstanceId` / `model` | Effort option |
| --- | --- | --- | --- |
| OpenAI / Codex | **GPT 6.3 Astra** | `codex` / `gpt-6.3-astra` | `reasoningEffort: "high"` |
| Google / Antigravity | **Gemini Neon** | `antigravity` / `gemini-4-neon` | `thought_level: "high"` |
| Anthropic / Claude | **Claude Fable 5.2** | `claudeAgent` / `claude-fable-5-2` | `effort: "high"` |

- **T3 Code**, including Claude Code or Codex running inside T3 Code (the
  `t3-code` tools are present): call `orchestrator_capabilities` once, confirm
  the live model IDs and option names, then run the panel in parallel
  (`role: "review"`, `mode: "async"`). If you are already one of the panel
  models (and running a read-only review/sweep, not judging your own edits),
  do your own pass and delegate the other two in parallel via `delegate_task`.
  Every round gets fresh delegates so no member remembers earlier rounds.
- **Elsewhere** (plain Claude Code, Codex, Pi, headless hosts such as sal):
  use the harness's native subagents pinned to each member's model. Verify the
  model each agent actually runs.

For numeric review / hill-climb, if a member is unreachable, say so and
continue with the rest (minimum two providers; never silently swap in another
model). For **PR impact and risk triage**, if any required panel model is
unavailable, **stop and report it** — do not substitute models or shrink the
panel, because unanimity requires all three providers.

## Mode 1: Numeric review / hill-climb (default)

Give every member the same self-contained brief. Delegates have no history.

- **What to judge:** the request, repo path, base and diff, screenshot paths
  or a URL, and any check results.
- **Categories:** each with a one-line meaning. Score each from 0 to 10 in
  0.5 steps, then give an overall score.
- **Anchors**, when available: the baseline and reference examples (other
  products, the previous best). Score them with the same rubric. Scores mean
  more side by side than in isolation. Judge against what is shown: don't
  name unseen products as the bar, which pins the scale.
- **What the scale means:** a 9 is work a demanding senior practitioner
  would ship with nits only; a 10 has nothing left worth changing. For every
  category under 9, ask what would make it a 10.
- **The ledger**, from round 2: earlier findings with fixed, declined (and
  why) or disputed (and the evidence), without scores. Ask members to mark
  each id resolved or still open, so declined items aren't raised blind.
- **Neutral labels:** in comparisons, call candidates A, B, C rather than
  "new" and "old".
- **Leave out the target score and earlier rounds' scores.**
- **Code reviews:** flag redundant or low-value tests. For narrow fixes or
  UI polish with convincing verification, do not deduct points solely for
  missing permanent tests. Tie any request for coverage to a specific risk.
- **Read-only:** no edits, commits, pushes, PR comments or subagents.

Ask for this reply:

```
SCORES
<candidate> <category>: <score> - <one-line reason>
<candidate> overall: <score>
FIXES (biggest impact first, up to 3 per category under 9)
F1 [category] <file or screen>: <problem>. Fix: <suggestion>
LEDGER
<id>: resolved | still open: <why>
```

## Mode 2: PR impact and risk triage

Use this mode when scoring PRs for a swarm, PR sweep or merge triage. Give
every member the same self-contained brief containing: the PR URL/number,
title, description (including embedded screenshot/video links or performance
metrics), full diff against base, CI and automated-review status, and (when
triaging a batch) a short list of sibling PRs and their touched files.

Ask each member to inspect the diff and evidence independently (read-only: no
edits, commits, pushes, PR comments or subagents) and answer three core
questions — (1) does this have a meaningful win, (2) what are the risks of
merging it now, and (3) does it introduce more complexity than it is worth —
using this reply format:

```
IMPACT: low | medium | high - <one-line win reason, weighted by user frequency>
RISK: low | medium | high - <one-line shipping-risk reason for this exact diff>
COMPLEXITY: worth it | borderline | too complex - <one-line complexity vs win>
PROOF: verified | weak | missing | n/a - <whether before/after visual or perf proof backs the claim>
OVERLAP: none | <sibling PR numbers and shared surface>
VERDICT: ship | review | hold | drop - <one-line recommendation>
CONCERNS (up to 3, biggest first; write "none" if clean)
C1 <file:line or scope>: <specific concern>
```

Rubric for PR impact and risk:

- **Score Win (Impact) and Shipping Risk strictly separately.** Never mix
  problem severity with patch risk: a fix for severe data loss can still be
  `low` shipping risk, and a huge speedup can still be `high` shipping risk.
- **Impact (Win):** weight by how often real users hit the path, not just a
  big delta on a rare flow. `high` = meaningful user-visible UX improvement or
  clear measured perf gain on a frequent path; `medium` = solid polish or
  modest/less-frequent measured gain; `low` = marginal, cosmetic, rarely hit
  or speculative win.
- **Risk (strict definition):** `low` means **you would ship this exact
  current diff as is, with no fix, extra test or caveat**. Green CI and bot
  approvals alone never make a PR `low` risk. `medium` = touches shared
  components/state, has subtle edge cases or needs closer human review;
  `high` = broad blast radius, contract/schema/auth/data risk, weak proof or
  likely regression.
- **Proof:** Visual/UI changes require before and after screenshots or video;
  performance changes require comparable before and after metrics (workload,
  cache state, sample count/spread). Missing or unconvincing proof is never
  `verified`.

### Aggregating impact and risk

- **Never average away a risk flag.** Overall Risk is the **highest (most
  conservative)** risk rating across all responding members. Mark risk
  `Low (unanimous)` only when every responding member rated it `low`.
- Overall Impact is the median/consensus rating (always show each member's
  individual vote).
- Overall recommendation:
  - **Ship first:** unanimous `low` risk, `high` or `medium` impact,
    `verified` (or `n/a`) proof, green checks and no `hold`/`drop` vote.
  - **Review / Hold:** any `medium` or `high` risk vote, split council,
    `weak`/`missing` proof, or non-trivial overlap.
  - **Drop / Close:** duplicate, superseded, or `low` impact outweighed by
    risk/churn.

## Collect and report

Verify findings as they arrive. Keep the candidate unchanged until all
members have finished or reported a failure. Only the caller applies fixes.

- Never invent a score or rating. Write `no score` / `missing` when a member
  omits one.
- Summarise as a table in the thread, followed by agreed findings,
  disagreements and recommended next steps. Treat a finding from two or more
  members as strong.
- **PR description update (never post a comment):** edit the PR description,
  preserving existing content, to add or update the appropriate section before
  any attribution line:

For numeric rounds:

```markdown
## Council review

| Member | Round 1 | Round 2 |
| --- | --- | --- |
| GPT 6.3 Astra | 8/10 | 9.5/10 |
| Gemini Neon | 7/10 | 9/10 |
| Claude Fable 5.2 | 7/10 | 9/10 |
```

When categories were scored, add the final round's members × categories
table under it.

For PR impact and risk triage:

```markdown
## Council assessment

**Impact:** High · **Risk:** Low (unanimous) · **Proof:** Verified · **Recommendation:** Ship first

| Member | Impact | Risk | Proof | Verdict | Note |
| --- | --- | --- | --- | --- | --- |
| GPT 6.3 Astra | High | Low | Verified | Ship | ... |
| Gemini Neon | High | Low | Verified | Ship | ... |
| Claude Fable 5.2 | Medium | Low | Verified | Ship | ... |
```
