---
name: pr
description: Write, open or update a pull request in Tom's style, including Linear references, verification and relevant UI evidence.
---

# Pull requests

Read the diff against the intended base, repository template and linked issue.
Check for an existing PR on this head. Preserve reviewers' context and any
user-written sections on updates. Use the host's native PR tools when available.

- Use a specific, short title describing the outcome. Include the issue ID
  in the title or branch for Linear. Follow repository conventions.
- Link the issue near the top. Use a closing reference only for work that
  completes it. Include a full link so reviewers can open it.
- Explain the observable problem and why the change fixes it. Mention important
  trade-offs, compatibility, rollout or rollback only where they matter.
- State what you actually verified, including commands and results. Identify
  skipped or failing checks and explain why. Include safe screenshots or clips
  for visible UI changes. Use `file-upload` only for authorised, shareable media.
- Use British English, short paragraphs and useful headings. Omit boilerplate,
  empty sections, file inventories and agent narration.

Example structure, adapted to the repository template and actual evidence

    Fix duplicate workflow executions on retry (LLE-12345)

    Closes [LLE-12345](https://linear.app/lleverage/issue/LLE-12345)

    ## Why
    Retrying while the first execution was still running could start a second run.

    ## What changed
    A retry now reuses the active execution.

    ## Verification
    The regression test now covers two retries arriving together.

For GitHub CLI, use a unique temporary Markdown file and `--body-file` with
real line breaks. Read back the published title, body, base and head. Check
links and media, correct formatting and link the PR to the session. Opening a
PR alone grants no permission to babysit or merge.
