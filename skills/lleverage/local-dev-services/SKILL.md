---
name: local-dev-services
description: Start, inspect, attach to and stop local Lleverage services, including app, workflow engine, integrations and local infrastructure.
---

# Local development

Run `pnpm dev --filter <service>` from the repository root, one named
background session per service unless foreground was requested. Prefer Pi's
`interactive_shell` in dispatch mode with background enabled and
`autoExitOnQuiet: false`, or the host's equivalent persistent session.
Keep each session ID for logs, attaching and stopping. Check existing listeners
before starting another copy. See `references/services.md` for package names,
service combinations, Pi commands and inspection examples.

## Readiness checks

After starting services, wait for quiet output and then inspect each session. Report whether each service appears ready, still starting, or failed. Do not assume readiness from process existence alone; check stdout/stderr for successful startup messages or errors.

Common failure signs: missing environment variables, port already in use, database connection failures, migration failures, package install errors, or Turbo filter errors.

## Local infrastructure

Do not start Docker Compose automatically. If local services fail because dependencies are unavailable, ask the user before starting Docker services.

If the user explicitly confirms Docker should be started, Docker Compose must be run from the canonical Lleverage monorepo checkout, not from a Pi worktree or arbitrary current directory. Resolve it from `LLEVERAGE_REPO`, or use the conventional checkout under the current user's home:

```bash
LLEVERAGE_REPO="${LLEVERAGE_REPO:-$HOME/dev/lleverage-ai/lleverage}"
cd "$LLEVERAGE_REPO" && docker compose up -d
```

When using a shell tool, set its working directory to the resolved `LLEVERAGE_REPO` rather than the current worktree.

Use normal `bash` for this one-shot infrastructure command unless the user asks to keep infra logs attached. If they want logs, use:

```ts
interactive_shell({ command: "docker compose logs -f", cwd: LLEVERAGE_REPO, mode: "dispatch", background: true, handsFree: { autoExitOnQuiet: false }, name: "dev-infra-logs", reason: "Local Docker Compose logs" })
```

## User communication

When starting services, give a compact table with service name, command, and `sessionId`. Mention that the user can ask to attach to or stop any service by name.
