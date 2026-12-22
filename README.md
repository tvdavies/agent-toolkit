# Agent Toolkit

A portable personal toolkit for Pi: retained custom extensions, reusable Agent Skills, and safe installers for sharing them across machines.

The retired daemon and Brain runtimes are no longer part of this repository. Git history remains the recovery path if either is needed later.

## Install

```bash
git clone git@github.com:tvdavies/agent-toolkit.git ~/agent-toolkit
~/agent-toolkit/scripts/sync.sh
```

`scripts/sync.sh` is the single install and reconciliation command. It:

1. installs production npm dependencies used by retained extensions;
2. creates managed individual skill links;
3. installs this checkout as a local Pi package;
4. removes workflow links left by the retired workflows extension; and
5. reconciles toolkit-managed third-party Pi packages without running a blanket `pi update`.

It does not require Bun, create services, or enable lingering. Pi's package command records the local checkout and managed third-party packages in the normal package configuration. Bun is needed only for development tests.

Install selected skill groups with:

```bash
~/agent-toolkit/scripts/sync.sh --groups general,personal
```

First install selects the core skills. Later runs reuse the recorded groups for this checkout, including explicit rollbacks. Add `--install-git-hooks` to make merge pulls and pull-with-rebase rerun `sync.sh` automatically. Use `--update-pi-packages` only when you explicitly want the final `pi update --extensions` step.

After installation, run `/reload` in active Pi sessions.

Sync also repairs the installed `pi-xai` npm manifest's host-provided dependencies
(`typebox` and Pi packages) to use `peerDependencies: "*"`. This works around the
packaging warning in pi-xai 0.18.0 without changing its code or deleting modules.
The repair is reapplied after sync's package installs/updates and is a no-op when
pi-xai is absent or already fixed upstream. After a standalone Pi package update,
rerun sync or just `node scripts/lib/repair-pi-xai-peers.mjs`. The helper respects
`PI_CODING_AGENT_DIR` (default `~/.pi/agent`).

## Skills

When reviewing the catalogue, sample recent user requests and follow-up corrections across projects. Look for repeated decisions or procedures that agents had to rediscover. Check repository guides and host tools first. Keep product-specific steps in the product repository, conditional detail in references and repeatable commands in tested helpers. Check scheduled callers and installed paths before retiring a skill.

Use `./scripts/lib/install-skills.sh --groups core` to switch an existing machine without reinstalling Pi. Add `--dry-run` to preview. Select the broader optional groups with `./scripts/lib/install-skills.sh --groups general,personal,lleverage`. Start a fresh session after changing skills.

The [core selection](manifests/core-skills.json) includes `ship`, `ready-pr`, `prepare-ticket`, `linear`, `pr`, `babysit-pr`, `council` and `improvement-swarm`. “Ship this” takes one agreed change from discussion through verified merge; `ready-pr` runs the same delivery flow (Linear ticket, before/after proof, PR and `babysit-pr` to green) while stopping strictly before merge. `improvement-swarm` orchestrates parallel UI/UX and frontend performance audits across isolated top-level threads and triages the resulting PRs with `council`. Filing a ticket, opening a PR and babysitting each stop at the requested stage.

Core keeps the full library outside discovery at `~/.local/share/agent-toolkit/skills/<name>/SKILL.md`. To run a specialist workflow once, ask the agent to read that file. Older scheduled prompts pointing directly into `~/.agents/skills` or `~/.claude/skills` for optional skills should use the library path. Without core, the library contains the selected groups and their dependencies. The Lleverage group includes the `linear` skill for ticket workflows. Its command-line executable is `linear-cli`.

Use `take-over LLE-123` or `take-over #456` to pick up stalled work and get the existing PR ready for human merge. To follow a dependency, try “take over the PR blocking LLE-123”. Add “and ship it” to authorise merge under `ship`.

Use `prepare-ticket LLE-123` to investigate and refine an issue without claiming it. Add `--no-edit` for a report only. The Lleverage repository owns `investigate` and its database, PostHog, session and workflow guides.

Pi discovers the selected links through `~/.agents/skills`. The package disables automatic scanning of its source tree. For Sal, add the paths of the repository guides and any scheduled workflows to `skillPaths` in Sal's local configuration. Use the stable library paths for both the cycle sweep command (`~/.local/share/agent-toolkit/skills/sweep/scripts/sweep-gate.sh`, expanded to an absolute path) and its `references/continuous.md` brief. Validate against the deployed Sal release before switching. Existing installations should run `./scripts/lib/install-skills.sh --groups core` after pulling.

T3 Antigravity profiles with an existing `antigravity-acp` directory receive the same skills on sync. Rerun the installer after adding a profile. Standalone Antigravity reads the standard directory.

- `skills/core/` — delivery, Linear and PR writing
- `skills/general/` — portable engineering and communication skills;
- `skills/personal/` — Tom, Myslop, Slack, and local tooling; and
- `skills/lleverage/` — Lleverage repositories, services, teams, and infrastructure.

The internal skill reconciler creates individual links in `~/.agents/skills`. By default `~/.claude/skills` links to that standard directory. If `~/.claude/skills` is a real directory, it is preserved and receives the same managed individual links.

The installer refuses to overwrite unmanaged directories or externally owned symlinks. Managed state is stored under `~/.local/state/agent-toolkit/`. It supports `--groups` and `--dry-run`.

Pi discovers `~/.agents/skills` automatically. If `~/.pi/agent/settings.json` explicitly lists `~/.claude/skills`, the installer prints a migration warning but never edits the settings file.

### Code-writer delegation

The package also exposes a native pi-subagents `code-writer` role (`agents/code-writer.md`)
that edits code on its own selected model while the parent keeps investigation,
tests and review. After `sync.sh` and `/reload`, set that model explicitly, reload,
and optionally prefer delegation for the session:

```text
/code-writer models anthropic-claude-code/claude-fable-5-1:medium
/reload
/code-writer on
```

Nothing is enabled automatically; each command that changes configuration or routing asks
for a UI confirmation. Native pi-subagents 0.68+ supports one model per agent and no
automatic fallback. Provider failures are reported; after partial work the parent preserves
the diff and asks before continuing on another model. See [`extensions/code-writer/README.md`](extensions/code-writer/README.md).

### Report writer

`agents/report-writer.md` is a packaged subagent pinned to Claude Opus 5.5
(`anthropic-claude-code/claude-opus-5-5`, loaded through `extensions/anthropic-claude-code.ts`).
The `reports` skill works with the current model. The Pi writer is optional.
The skill includes vendored fonts, SVG charts, Graphviz diagrams and a headless
Chrome render check. Keep reports local unless publication is authorised.
For approved sharing, the upload helper supports a Slack preview image.

## Extensions and agents

The Pi package exports `extensions/` and, for native pi-subagents, the `agents/` directory. See [`extensions/README.md`](extensions/README.md) for the active inventory.

## Synchronising changes

Run the same command after adding or removing a skill, adding an extension or runtime dependency, or editing `manifests/pi-packages.json`:

```bash
./scripts/sync.sh
```

A no-argument run preserves this checkout's previously managed skill-group selection. Pass `--groups` only when intentionally replacing that complete selection. If the relevant managed state is malformed, sync stops with an error instead of silently choosing another group set.

The portable contracts use the same skills for every model; no Astra-only
profile is needed.

Existing skill contents are live through their managed links, and extension contents are live through the installed local package path. Active Pi sessions still need `/reload` to rebuild their resource inventory. New or removed resources need `sync.sh` first so their links and package state exist.

The package reconciler records toolkit-managed package specs before removing stale entries, so it does not remove unrelated user packages. Its safe default does not run `pi update`; pass `--update-pi-packages` explicitly when wanted.

For automatic reconciliation after merge pulls and pull-with-rebase rewrites, install the managed hooks once:

```bash
./scripts/sync.sh --install-git-hooks
```

The component scripts under `scripts/lib/` are internal implementation helpers. `scripts/install.sh` and `scripts/after-pull.sh` remain only as compatibility shims for older commands and existing hooks; new documentation and automation should call `scripts/sync.sh`.

## Removing the retired runtime

Existing machines may still have old user services. Remove them explicitly with:

```bash
./scripts/remove-legacy-runtime.sh --dry-run
./scripts/remove-legacy-runtime.sh
```

This stops/disables the old toolkit, Brain, and heartbeat units and removes their unit files. It preserves `~/.config/agent-toolkit/serve.env` unless `--purge-config` is passed.

## Development

```bash
npm ci
npm run typecheck
npm test
```

The test suite validates skill frontmatter/layout, portable authority contracts,
and installer safety in isolated temporary home directories. It covers retained
extensions and the
PR posting shell fixtures (with a fake `gh`, never live publication). Run
`git diff --check` before integration. See
[`plans/portable-contract-evals.md`](plans/portable-contract-evals.md) for opt-in
behavioural scenarios; normal tests do not run paid models.

## Repository layout

```text
agents/                     Packaged native pi-subagents agent definitions
extensions/                 Active Pi extensions
skills/general/             Portable skills
skills/personal/            Personal/local skills
skills/lleverage/           Lleverage-specific skills
manifests/pi-packages.json  Third-party Pi package list
scripts/sync.sh             Canonical install and reconciliation command
scripts/lib/                Internal reconciliation and hook helpers
scripts/remove-legacy-runtime.sh  Explicit retired-runtime migration
tests/                      Toolkit-level tests
```

Pi extensions and skills execute trusted local code or instructions. Review additions and third-party packages before installing them.
