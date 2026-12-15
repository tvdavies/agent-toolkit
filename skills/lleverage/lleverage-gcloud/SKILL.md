---
name: lleverage-gcloud
description: Use the Lleverage agent account for gcloud, gsutil, Cloud Build, GCP logs and workflow storage. Use Loki for pod logs.
compatibility: Requires bash, jq and the gcloud CLI. Expects LLEVERAGE_GCP_SERVICE_ACCOUNT, CLOUDSDK_CONFIG and GOOGLE_APPLICATION_CREDENTIALS in the environment (see Setup).
metadata:
  author: tvd
  version: 1.0.0
---

# Lleverage gcloud

Agents run gcloud as a service account, not as a person. The machine says
which one through environment variables, normally set in the `env` block of
`~/.claude/settings.json` by `scripts/setup.sh --claude-settings`:

| Variable                         | Meaning                                                  |
| -------------------------------- | -------------------------------------------------------- |
| `LLEVERAGE_GCP_SERVICE_ACCOUNT`  | The service account email agents act as                  |
| `CLOUDSDK_CONFIG`                | Its own gcloud config dir, separate from `~/.config/gcloud` |
| `GOOGLE_APPLICATION_CREDENTIALS` | Its key, for client libraries                            |
| `CLOUDSDK_CORE_PROJECT`          | `lleverage`                                              |

The key does not expire, so there is no login to refresh. Tom's personal login
stays in the default `~/.config/gcloud` and is for Tom's own terminal only.

## Rules

- Never activate the service account inside the default `~/.config/gcloud`, and never run
  `gcloud auth login` from an agent session. If gcloud says "Reauthentication
  failed", the session is using Tom's config: check `echo $CLOUDSDK_CONFIG`.
  If it is empty, the session started before setup; ask Tom to restart it.
- Do not hunt for other keys. Other service account keys on the machine
  belong to scheduled jobs, not to agent sessions.
- If the service account lacks a permission, stop and tell Tom which role is missing. Add
  it to `scripts/grant-roles.sh` and ask Tom to run it; agents cannot change IAM.
- `gcloud storage buckets list` takes over a minute. Go
  straight to the bucket you need.

Check the identity with:

```bash
echo "$LLEVERAGE_GCP_SERVICE_ACCOUNT"
gcloud auth list --format='value(account)' --filter=status:ACTIVE   # should match
```

See `references/operations.md` for permissions, retained service logs, Cloud
Build and session storage commands. For new machines or permission changes
read `references/setup.md` first.
