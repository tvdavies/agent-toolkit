## What the service account can do

Granted on project `lleverage` by `scripts/grant-roles.sh`:

| Area                    | Role                         | Typical use                                       |
| ----------------------- | ---------------------------- | ------------------------------------------------- |
| Cloud Logging           | `logging.viewer`             | `scripts/glogs.sh`, `gcloud logging read`         |
| Cloud Build             | `cloudbuild.builds.editor`   | build history, step timings, re-run the PR CI     |
| Cloud Storage           | `storage.bucketViewer`, `storage.objectViewer` | session files in `gs://workflow-<org>-bucket` |
| Cloud SQL               | `cloudsql.viewer`            | instance status                                   |
| Cloud Run               | `run.viewer`                 | logging-service revisions                         |
| Artifact Registry       | `artifactregistry.reader`    | images, repository sizes                          |
| Monitoring              | `monitoring.viewer`          | metrics and dashboards                            |
| Cloud DNS               | `dns.reader`                 | client email domain records                       |

On one service account, never project-wide:

| Service account                                      | Role                     | Typical use                                        |
| ---------------------------------------------------- | ------------------------ | -------------------------------------------------- |
| `815833946946-compute@developer.gserviceaccount.com` | `iam.serviceAccountUser` | run the `ci (lleverage)` trigger, which builds as it |

It cannot read secrets, change IAM or write DNS records. It can also read Cloud
Build on `lleverage-staging`.

## Logs for the retained GCP services

Staging and production Kubernetes run on Talos on Scaleway. App, pod and
workflow-service logs are in Loki (the `loki-logs` skill in the infrastructure
repo), not Cloud Logging. Cloud Logging only covers:

| Source               | Resource type        |
| -------------------- | -------------------- |
| logging-service      | `cloud_run_revision` |
| Cloud SQL (Postgres) | `cloudsql_database`  |
| Cloud Build          | `build`              |

```bash
scripts/glogs.sh logging-service --from "1h ago" --limit 50
scripts/glogs.sh cloudsql --from "2h ago" --limit 50
scripts/glogs.sh cloudbuild --build-id <id> --from "6h ago"
scripts/glogs.sh query 'resource.type="cloud_run_revision" AND severity>=ERROR'
scripts/glogs.sh cloudbuild --staging --from "1d ago"
```

`glogs.sh` uses `$LLEVERAGE_GCP_SERVICE_ACCOUNT` (or the active account if it
is unset); pass `--account` to override it.

## Cloud Build

All builds run on the private pool in `europe-west2`.

```bash
# Recent PR CI builds (check name `ci (lleverage)`)
gcloud builds list --region=europe-west2 --limit=20 \
  --filter='tags="trigger-6a84b8b8-5c85-440a-a9e9-2c1b63432059"'

# Fresh PR CI run on a branch's current head (rerequest/retry in GitHub do not work)
gcloud builds triggers run 6a84b8b8-5c85-440a-a9e9-2c1b63432059 \
  --region=europe-west2 --branch=<branch>
```

The trigger builds as `815833946946-compute@developer.gserviceaccount.com`, so
running it needs `cloudbuild.builds.create` (from `cloudbuild.builds.editor`)
and `iam.serviceAccounts.actAs` on that account. Without the second it fails
with "user does not have impersonation permission on the trigger service
account".

## Session files

Each organisation's uploads, node inputs/outputs and skill resources sit in
`gs://workflow-<orgShortName>-bucket`.

```bash
gcloud storage ls gs://workflow-<org>-bucket/
gcloud storage cat gs://workflow-<org>-bucket/<path>
```

These are customer files: read only what the task needs and do not copy them
off the machine.
