# Linear CLI

Resolve paths from the physical `linear` skill directory. Use the defaults and
write permissions in [the main guide](../SKILL.md). Run helpers with Bash as `bash scripts/NAME.sh`.

## Helpers

| Script | Purpose |
|--------|---------|
| `my-issues` | Dashboard of assigned issues (current cycle by default, `--all` for everything) |
| `sprint-status` | Sprint progress and remaining work |
| `start-issue` | Set In Progress + assign + checkout branch |
| `finish-issue` | Mark current branch's issue as Done |
| `triage` | Show unassigned/untriaged issues |
| `quick-create` | Create issue with common defaults |
| `get-issue-context` | Extract all media from an issue: screenshots, Loom video frames, transcripts |
| `upload-attachment` | Upload a LOCAL file and attach it to an issue (handles Linear's `fileUpload` flow) |
| `issue-document` | Create a Linear document on an issue from a Markdown file (ticket evidence, original report) and print its URL |
| `followup` | Create an authorised follow-up or sub-issue |

## Start an issue

Do **not** use `linear-cli issues start`. In version 0.3.15, it chooses the first
workflow state with type `started`, not the state named `In Progress`. LLE has
several started states; the first can be `Changes Required`.

Use the updated `scripts/start-issue.sh` wrapper, or explicitly run:

```bash
linear-cli issues update LIN-123 --state "In Progress" --assignee me \
  --output json --compact --no-pager --quiet --no-cache --retry 3
linear-cli issues get LIN-123 \
  --output json --compact --no-pager --quiet --no-cache --retry 3
```

The named state is resolved within the issue's own team. Verify the exact issue
identifier, `state.name == "In Progress"` and the authenticated user's
`assignee.id` from fresh data, not just a successful command or `type: started`.
The wrapper performs these checks and stops before checkout on a mismatch.
If the team has no state named `In Progress`, stop and ask; never substitute
another started state. With an existing dedicated worktree, use `--no-branch`
or the explicit update above; do not check out another branch.

## Private evidence

```bash
bash scripts/get-issue-context.sh LLE-123 --comments
bash scripts/issue-document.sh LLE-123 evidence.md -T "LLE-123 evidence"
bash scripts/upload-attachment.sh LLE-123 ./plan.md -T "Implementation plan"
```

Inspect the returned local files. For Loom, check the transcript and both
the higher-resolution opening frames and lower-resolution full playback.
Keep private media local. Use the document helper for new documents only.

## Set a cycle on an existing issue

Use the issue's own team and identifier in place of the examples below.
Check the current assignment first. If no active cycle resolves, stop.

**There is no `--cycle` flag, and `--data '{"cycleId": …}'` is silently dropped on both
`issues create` and `issues update`** — the CLI accepts it, reports success, and the cycle
stays unset. Setting a cycle is the one common field that only works through the raw
`api mutate` escape hatch. Everything else (state, assignee, priority, description) applies
fine via `-s`/`-a`/`-p`/`-d` on create/update.

Three steps: resolve the cycle ID, run the mutation, verify it stuck.

```bash
# 1. Find the current cycle's ID (the cycle whose date range contains now).
NOW="$(date -u +%Y-%m-%dT%H:%M:%S.000Z)"
CYCLE_ID="$(linear-cli cycles list -t LLE --output json --compact --no-pager --quiet \
  | jq -r --arg now "$NOW" '[.cycles[] | select(.startsAt <= $now and .endsAt >= $now)][0].id // empty')"

test -n "$CYCLE_ID" || exit 1

# 2. Set it via raw GraphQL (id accepts the human identifier like LLE-11602).
#    Use -v KEY=VALUE (repeatable). NOT --variables, NOT a JSON blob.
linear-cli api mutate \
  'mutation($id: String!, $cycleId: String!) {
     issueUpdate(id: $id, input: { cycleId: $cycleId }) {
       success issue { identifier cycle { number startsAt endsAt } }
     }
   }' \
  -v id=LLE-11602 -v cycleId="$CYCLE_ID" \
  --output json --compact --quiet

# 3. Confirm — the mutation echoes the cycle back, but verify independently too.
linear-cli issues get LLE-11602 --output json --compact --no-pager --quiet --no-cache \
  | jq -c '{identifier, cycle: (.cycle.number // "NO CYCLE")}'
```

## Troubleshooting

Run `linear-cli doctor` for authentication failures. On a missing issue,
verify the team key and search by title. Check the live issue before retrying
any write. Avoid piping CLI output to `head` because an early exit can
break the CLI's stdout. Use `--limit`, `--fields` or parse the full JSON.
