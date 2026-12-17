---
name: linear
description: Browse, search, triage, create and update Linear issues, projects and cycles. Turn discussions into concise tickets and attach evidence privately.
---

# Linear

Use a connected Linear tool when available or `linear-cli`. The toolkit's
ticket evidence and follow-up helpers live in `~/.local/share/agent-toolkit/skills/linear/scripts`.
Other CLI helpers remain in `~/.local/share/agent-toolkit/skills/linear-cli/scripts`.
Use the CLI skill for syntax, cycle mutations, media extraction
and troubleshooting. Keep writes within the requested scope.

## Find the work

- Start with an issue ID or URL. Read the current description, links, comments,
  documents and relevant attachments. Use `bash scripts/get-issue-context.sh` from this skill for media.
- Otherwise search by symptom, component and synonyms. Check closed issues
  and linked PRs before filing a duplicate. Compare scope and affected versions.
- For lists, apply team, project, cycle, state and assignee filters as requested.
  Paginate before claiming completeness. Return linked IDs, titles, state and
  owner, with blockers or next actions where useful.
- With the CLI use `linear-cli search issues "query"`, `linear-cli issues get ID`
  or `linear-cli issues list --mine`. Use `--output json --compact --no-pager --quiet`
  for parsing and `--no-cache` to verify writes. Check state after a timeout
  before repeating a mutation.

## Create and edit

Use `quick-create.sh --json -d "$description" "Title"`. Default to LLE, To Do,
assigned to me in the current team cycle, normal priority unless specified.
Use `--triage` for explicit triage or an external bug needing triage, unassigned
and outside the cycle. Verify the returned issue, assignee, state and cycle.
Link the issue to the current session when supported.

Write a short symptom or outcome title (about 60 characters). Put severity in
the priority field. Use plain Markdown and omit empty sections.

- **Status** — Ready, Needs decision or Blocked on X, dated when useful.
- **Problem** — who is affected, what happens and when, in one to three lines.
- **Acceptance** — checkboxes with observable outcomes and how to verify them.
- **Cause or Where** — known cause or relevant files, contracts and related work.
- **Decisions** — agreed choices, open questions, owner and date where relevant.
- **Size** — S, M or L with a proposed split for large work.

Keep the original report verbatim and detailed evidence in a linked Linear
document via `issue-document.sh`. Use `upload-attachment.sh` for files.
Never publish ticket evidence to Myslop or other public hosts. Avoid raw HTML.
Re-read immediately before editing and preserve concurrent changes. Update the
description for progress, decisions and repeat occurrences. Comment only for a
specific question or necessary notification using `writing-for-humans`.
Let Linear link PRs automatically through the issue ID.

For research and readiness without implementation use `prepare-ticket`. For a
read-only bug diagnosis use the repository’s `investigate` skill.

## Start work

Only on request to start implementation, use `start-issue.sh --no-branch ID`
when the host manages the worktree. Verify the exact identifier, authenticated
assignee ID and state name `In Progress` in the issue's own team. Avoid
`linear-cli issues start`, which can select Changes Required. Stop if the
named state is unavailable. Filing alone grants no implementation authority.
