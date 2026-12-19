---
name: improvement-swarm
description: Orchestrate a parallel improvement swarm for UI/UX and frontend performance (or run a standalone PR sweep). Audits a target area, spawns one isolated top-level T3 thread per vetted finding running ready-pr (Linear ticket, mandatory before/after visual or perf proof, green PR without merging), then convenes the council (GPT 6.3 Astra, Gemini Neon, Claude Fable 5.2) to score every PR on impact and risk and produce a Ship / Hold / Drop triage dashboard. Use when asked to run a UI/UX or performance swarm, find and fix improvements in parallel, or sweep and score swarm PRs.
metadata:
  author: tvd
  version: 1.0.0
---

# Improvement Swarm

Run a parent-orchestrated swarm for **parallel, independent improvements** (such
as UI/UX polish and frontend performance wins in a target area of the app),
then triage every resulting PR with a three-provider council.

## When to use (and when not to)

- **Good fit:** finding and fixing discrete UI/UX issues, accessibility gaps,
  design-system drift and frontend performance bottlenecks across an area of
  the app where each finding can ship in its own small PR.
- **Bad fit:** one deeply coupled architectural refactor, a single hard bug, or
  tightly dependent work where every thread edits the same files. Use a single
  focused thread instead.

## Entry points

- **Full swarm (default):** Phase 1 → Phase 2 → Phase 3 → Phase 4.
- **PR sweep only** ("PR sweep", "sweep these PRs", "score the swarm PRs"):
  skip directly to Phase 4 using [references/pr-sweep.md](references/pr-sweep.md).

## Hard rules

- **The parent thread is the orchestrator, not an implementer.** Never edit
  application source code in the parent checkout.
- **Workflows, not personas.** Never assign rigid artificial roles (e.g.
  "Design Engineer", "Backend Expert") — encode clear workflows and let models
  surface whatever real problems they spot.
- **Same model family for building; multiple model families for discovery
  passes and PR review.** Child implementation threads inherit the parent's
  model family (do not have one model family command another to write code).
  Use other frontier models for independent **PR sweep review** (`council`)
  and optional **second-opinion discovery passes** to uncover wins the first
  model missed.
- **One top-level thread and one isolated worktree per finding.** Never launch
  multiple writers into a shared checkout (`create_threads` shares a checkout;
  use `t3_thread_launch` with `workspaceStrategy.type: "worktree"`).
- **Never merge or enable auto-merge** in child threads or during a PR sweep
  unless the user explicitly authorises merging specific PRs afterwards. Child
  threads run `ready-pr` and stop at `READY TO MERGE`.
- **Unbound discovery, compute-aware pacing.** Do not artificially cap how
  many real improvements you find, and do not pick a magic fixed worker count
  up front. Instead, pace how many heavy local builds/dev servers run at the
  same time to fit host CPU and RAM (or distribute across linked environments
  when configured).
- **Earn the swarm with real proof.** Every visual/UI/UX PR must include
  before and after sanitised screenshots or a short video; every performance
  PR must include comparable before and after metrics. If the environment
  cannot validate changes directly, fix that pipeline before swarming.

## Phase 1: Scope and recon

1. Confirm the target area (routes, components, feature directory), focus
   (`UI/UX`, `frontend performance`, or both) and whether a local dev server or
   staging URL is available for live inspection.
2. Read repository rules covering the target surface (`AGENTS.md`,
   `design-system/DESIGN.md`, `LAYOUT.md`, `COLOURS.md`, `ANIMATION.md`,
   `.cerbie/`).
3. Check open PRs (`pull_request_list`) and open Linear issues (`list_issues`
   or `linear`) touching this area so the swarm does not duplicate in-flight
   work.

## Phase 2: Discovery, vetting and partitioning

1. Audit the target area without rigid artificial personas. Cover focused
   lenses matching the user's request:
   - **Live UI/UX pass** (when a browser/environment is available): walk the
     primary routes, viewports, loading/empty/error states, keyboard focus,
     visual hierarchy, spacing, contrast and console/network errors.
   - **Code & design-system pass:** custom styling that bypasses design-system
     primitives, broken or inconsistent states, accessibility issues, dead or
     janky interaction paths.
   - **Frontend performance pass:** client/server request waterfalls, redundant
     re-renders, unvirtualised large lists, heavy client bundle imports,
     blocking image/media decoding, layout thrashing and unnecessary effects.
   - For a broad area, dispatch read-only research passes in parallel
     (`delegate_task` with `role: "research"`). To dig deeper after an initial
     pass, run an independent discovery pass on another frontier model (e.g.
     Gemini Neon at high/xhigh) — different model families routinely spot
     different wins.
2. **Vet every finding yourself.** Open each cited `file:line` to confirm the
   problem is real and worth the complexity. Drop vibes-only critiques,
   documented design tradeoffs, rarely-hit micro-optimisations and duplicates
   of open PRs/tickets.
3. **Partition by file ownership.** Ensure concurrent findings touch disjoint
   files wherever possible. Merge findings that tightly touch the same
   component, or put colliding findings into later waves.
4. Post the vetted findings table (slug, type, target files, expected win
   weighted by user frequency, proof method, wave). If the user gave an
   open-ended audit and wants a checkpoint before spawning, pause briefly; if
   the user asked to run the swarm straight through, launch Wave 1 immediately
   and keep hunting as threads progress.

## Phase 3: Launch one top-level thread per finding

Read [references/child-brief.md](references/child-brief.md) before launching
the first thread.

1. In T3 Code, launch one top-level thread per finding with `t3_thread_launch`:
   - `title`: `[Swarm] <concise finding title>`
   - **Omit `modelSelection`** so the child inherits the orchestrator's own
     model family (same-family execution).
   - `workspaceStrategy`:
     `{ "type": "worktree", "baseRef": "origin/main", "startFromOrigin": true }`
     (or the user's requested base ref).
   - `delegatedFrom`: this parent thread's `{ environmentId, threadId, title }`.
   - `message`: a fully self-contained brief built from
     [references/child-brief.md](references/child-brief.md), explicitly
     directing the child to follow `ready-pr`, stay within its file boundary,
     capture before/after proof and use its assigned local dev port (e.g.
     `3101`, `3102`, …) if starting a dev server.
   - If host CPU/RAM gets tight, pace concurrent launches (typically 4–6 heavy
     local-build threads per machine) or check `t3_environment_links` if linked
     machines are available.
   - Do **not** run git worktree commands in shell or instruct children to
     create worktrees manually when `t3_thread_launch` manages isolation.
   - If running on a non-T3 host without `t3_thread_launch`, report that
     top-level thread launching is unavailable rather than spawning concurrent
     writers in one checkout.
2. Record a tracking table in the parent thread with each finding, its child
   thread's verbatim `link` and its assigned port (if applicable). Keep an eye
   on spawned threads so completed PRs are not left sitting un-swept.
3. Wait for child threads cleanly with `t3_thread_wait` (`untilDelegatedWorkSettled: true`)
   — never poll in a shell loop or `sleep`. As threads complete, read their
   final reports with `t3_thread_read` and record each Linear URL, PR URL, head
   SHA and proof status. You can run early PR sweeps as the first batch of PRs
   goes green while remaining waves continue.

## Phase 4: PR sweep and council scoring

Follow [references/pr-sweep.md](references/pr-sweep.md) for the full sweep
procedure:

1. Read live state (`pull_request_read` with `body`, `checks`, `threads`,
   `diff`) for every PR in the batch and map any cross-PR file overlaps or
   duplicates.
2. Convene `council` (Mode 2: PR impact and risk triage) on each PR using the
   default three-provider panel resolved via `orchestrator_capabilities`:
   - **GPT 6.3 Astra** (`codex` / `gpt-6.3-astra`, high reasoning effort)
   - **Gemini Neon** (`antigravity` / `gemini-4-neon`, high thought level)
   - **Claude Fable 5.2** (`claudeAgent` / `claude-fable-5-2`, high effort)
   Score 2–3 PRs at a time so provider concurrency stays bounded.
3. Enforce the evidence gate (missing/weak screenshots, video or perf metrics
   block `Ship first`) and conservative risk aggregation (unanimous `low` risk
   required for `Ship first`).
4. Update each PR description via `pull_request_update` (preserving existing
   content) to include the `## Council assessment` table.
5. Present the **Swarm Triage Dashboard** in the parent thread grouped into
   **Ship first**, **Review / Hold** and **Drop / Close**, with verbatim thread
   links, Linear links, PR links, council votes, proof status and recommended
   merge order. Wait for the user's decision before merging or closing any PR.
