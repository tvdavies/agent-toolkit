## Service recipes

### Main app UI

Start only the Next.js app:

```ts
interactive_shell({ command: "pnpm dev --filter app", mode: "dispatch", background: true, handsFree: { autoExitOnQuiet: false }, name: "dev-app", reason: "Local dev service: app" })
```

### Workflow/canvas execution testing

Usually needed for workflow canvas work and node execution:

```ts
interactive_shell({ command: "pnpm dev --filter app", mode: "dispatch", background: true, handsFree: { autoExitOnQuiet: false }, name: "dev-app", reason: "Local dev service: app" })
interactive_shell({ command: "pnpm dev --filter workflow-service", mode: "dispatch", background: true, handsFree: { autoExitOnQuiet: false }, name: "dev-workflow-service", reason: "Local dev service: workflow-service" })
```

Add data tables if the feature touches graph data tables:

```ts
interactive_shell({ command: "pnpm dev --filter graph-data-tables-service", mode: "dispatch", background: true, handsFree: { autoExitOnQuiet: false }, name: "dev-graph-data-tables-service", reason: "Local dev service: graph-data-tables-service" })
```

### Knowledge-base testing

```ts
interactive_shell({ command: "pnpm dev --filter app", mode: "dispatch", background: true, handsFree: { autoExitOnQuiet: false }, name: "dev-app", reason: "Local dev service: app" })
interactive_shell({ command: "pnpm dev --filter workflow-service", mode: "dispatch", background: true, handsFree: { autoExitOnQuiet: false }, name: "dev-workflow-service", reason: "Local dev service: workflow-service" })
interactive_shell({ command: "pnpm dev --filter knowledge-service", mode: "dispatch", background: true, handsFree: { autoExitOnQuiet: false }, name: "dev-knowledge-service", reason: "Local dev service: knowledge-service" })
```

### Integration testing

```ts
interactive_shell({ command: "pnpm dev --filter app", mode: "dispatch", background: true, handsFree: { autoExitOnQuiet: false }, name: "dev-app", reason: "Local dev service: app" })
interactive_shell({ command: "pnpm dev --filter workflow-service", mode: "dispatch", background: true, handsFree: { autoExitOnQuiet: false }, name: "dev-workflow-service", reason: "Local dev service: workflow-service" })
interactive_shell({ command: "pnpm dev --filter integration-service", mode: "dispatch", background: true, handsFree: { autoExitOnQuiet: false }, name: "dev-integration-service", reason: "Local dev service: integration-service" })
interactive_shell({ command: "pnpm dev --filter integration-trigger-service", mode: "dispatch", background: true, handsFree: { autoExitOnQuiet: false }, name: "dev-integration-trigger-service", reason: "Local dev service: integration-trigger-service" })
interactive_shell({ command: "pnpm dev --filter integration-action-service", mode: "dispatch", background: true, handsFree: { autoExitOnQuiet: false }, name: "dev-integration-action-service", reason: "Local dev service: integration-action-service" })
interactive_shell({ command: "pnpm dev --filter integration-trigger-deployment-service", mode: "dispatch", background: true, handsFree: { autoExitOnQuiet: false }, name: "dev-integration-trigger-deployment-service", reason: "Local dev service: integration-trigger-deployment-service" })
```

### Agent work / local agent testing

This is the most common service set for local agent work. Do not start Docker services unless the user explicitly asks for them.

Start:

```ts
interactive_shell({ command: "pnpm dev --filter app", mode: "dispatch", background: true, handsFree: { autoExitOnQuiet: false }, name: "dev-app", reason: "Local dev service: app" })
interactive_shell({ command: "pnpm dev --filter workflow-service", mode: "dispatch", background: true, handsFree: { autoExitOnQuiet: false }, name: "dev-workflow-service", reason: "Local dev service: workflow-service" })
interactive_shell({ command: "pnpm dev --filter session-service", mode: "dispatch", background: true, handsFree: { autoExitOnQuiet: false }, name: "dev-session-service", reason: "Local dev service: session-service" })
interactive_shell({ command: "pnpm dev --filter data-service", mode: "dispatch", background: true, handsFree: { autoExitOnQuiet: false }, name: "dev-data-service", reason: "Local dev service: data-service" })
interactive_shell({ command: "pnpm dev --filter agent-sandbox-service", mode: "dispatch", background: true, handsFree: { autoExitOnQuiet: false }, name: "dev-agent-sandbox-service", reason: "Local dev service: agent-sandbox-service" })
```

### Data-service testing

```ts
interactive_shell({ command: "pnpm dev --filter app", mode: "dispatch", background: true, handsFree: { autoExitOnQuiet: false }, name: "dev-app", reason: "Local dev service: app" })
interactive_shell({ command: "pnpm dev --filter data-service", mode: "dispatch", background: true, handsFree: { autoExitOnQuiet: false }, name: "dev-data-service", reason: "Local dev service: data-service" })
```

### Custom service

If the user names a service, use the exact filter:

```ts
interactive_shell({
  command: "pnpm dev --filter <service>",
  mode: "dispatch",
  background: true,
  handsFree: { autoExitOnQuiet: false },
  name: "dev-<service>",
  reason: "Local dev service: <service>"
})
```

Known app/service filters with dev scripts include: `app`, `workflow-service`, `session-service`, `channels-service`, `agent-sandbox-service`, `data-service`, `knowledge-service`, `integration-service`, `integration-trigger-service`, `integration-action-service`, `integration-trigger-deployment-service`, `credential-service`, `logging-service`, `graph-data-tables-service`, `actions-service`, `custom-integration-broker-service`, `notification-service`, `markitdown-service`, `memory-service`, `erp-sync-service`, `partners-app`, `agent-cli`, `mcp-server`, `core-nodes-service`, `code-sandbox-service`, `code-sandbox-worker`, `code-sandbox-runner`, `agent-sandbox-runner`.

## Inspecting services

List background sessions:

```ts
interactive_shell({ listBackground: true })
```

Check a service by `sessionId`:

```ts
interactive_shell({ sessionId: "<sessionId>", outputLines: 80, outputMaxChars: 20000 })
```

Fetch only new output since the last check:

```ts
interactive_shell({ sessionId: "<sessionId>", drain: true })
```

Attach a terminal UI so the user can watch or take over:

```ts
interactive_shell({ attach: "<sessionId>", mode: "hands-free" })
```

Stop a service:

```ts
interactive_shell({ sessionId: "<sessionId>", kill: true })
```

Dismiss a background session by ID, or all sessions when the user explicitly asks:

```ts
interactive_shell({ dismissBackground: "<sessionId>" })
interactive_shell({ dismissBackground: true })
```
