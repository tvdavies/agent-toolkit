## Handling secrets

The goal is that secret values reach the tool that needs them without ever appearing in chat, tool output or files that outlive the task.

**Find items** (metadata only, safe to show):

```bash
( . ~/.config/op/agent.env && op item list --vault "Imported CSV" --format json | jq -r '.[] | "\(.id)\t\(.category)\t\(.title)"' )
( . ~/.config/op/agent.env && op item get "<title or id>" --vault "<vault>" --format json | jq '[.fields[] | {label, type, ref: .reference}]' )
```

**`op item get --format json` includes concealed values (passwords, credentials) in plain text, even without `--reveal`.** Always pipe it through a `jq` filter that drops `.value`, as above. Never print raw item JSON, and never pass `--reveal`.

**Pass a secret to a command** with `op read` inside a substitution or pipe, never into the transcript:

```bash
( . ~/.config/op/agent.env && SOME_API_KEY="$(op read 'op://Imported CSV/<item>/credential')" some-command )
```

Or use `op run` with secret references in an env file or environment:

```bash
( . ~/.config/op/agent.env && API_KEY='op://Imported CSV/<item>/credential' op run -- some-command )
```

`op run` masks secret values in the command's output by default; leave that on.

**Documents** (kubeconfigs, talosconfigs): write to a private temp file, use it, then delete it.

```bash
d=$(mktemp -d) && chmod 700 "$d"
( . ~/.config/op/agent.env && op document get "<document name>" --vault "<vault>" --out-file "$d/file" )
some-command --config "$d/file"
rm -rf "$d"
```

**The Kubernetes admin kubeconfigs are break-glass only.** "Kubernetes admin
kubeconfig (staging)" and "(production)" in the "Infra operators" vault, like
`infrastructure/generated/<env>/kubeconfig`, are the shared static `admin`
credential: using one pages people
([LLE-20676](https://linear.app/lleverage/issue/LLE-20676)). Don't fetch them for
routine kubectl, Loki or checks. Sal's cluster access is its Dex OIDC kubeconfig,
`~/.kube/sal-oidc.yaml` (context `lleverage-bm-<env>-oidc`, signed in as
tom@lleverage.ai), which the prod-health and deploy-freeze skills use. If that
session needs re-seeding, tell Tom rather than reaching for an admin kubeconfig.
Use one only when Tom explicitly asks for break-glass access.

Do not save these files into repositories or long-lived paths. If one must persist for the session, tell the user where it is and remove it at the end.
