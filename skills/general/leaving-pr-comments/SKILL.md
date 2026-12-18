---
name: leaving-pr-comments
description: Draft, edit or post GitHub PR comments, inline suggestions and replies to reviewers or bots. Use for written feedback before resolving a thread. Use pr for the title and description.
---

# Leaving PR comments

Read the relevant diff and conversation first. Check the current head and
whether someone has already answered. Reply in the existing thread. Anchor a
new inline finding to a changed line on the reviewed revision. Use a top-level
comment for a decision or request that spans the PR.

## Write for the reviewer

Lead with the finding or answer. Give the shortest example, check or commit
that explains it. Separate observed behaviour from a suspected cause. Say
whether a change is needed or optional. End with a specific request if one
remains. Use plain British English, natural contractions and a colleague's
tone. Skip canned thanks, progress logs and generic summaries.

- **Finding** — “Two retries can both pass this check before either inserts the row. Could we make the insert atomic and test concurrent retries?”
- **Fix** — “Fixed in `e47f2ad`. The regression test now sends two retries together and checks that only one run starts.”
- **Disagreement** — “I'd keep the fallback. Saved workflows from before the migration still omit this field. The legacy fixture covers that case.”

Use a GitHub suggestion only for a complete replacement of the selected lines.
Preserve indentation, literal code, links, mentions and material caveats.

## Attribute agent-written comments

When posting on someone's behalf, put this note above the body of each
agent-written comment, including inline feedback and replies to bots.

```md
> [!NOTE]
> 🤖 **<model> responding on behalf of <name or GitHub login>**

<comment>
```

Use the model name reported by the runtime, or the harness name if the model
is unavailable. Verify who you represent. Never guess either identity. Keep
the reply outside the quote and use only one attribution. Preserve required
review templates, severity labels and machine markers. Skip the note for
exact bot commands, verbatim text, PR descriptions and commit messages.

## Before and after posting

For a draft or rewrite, return just the requested text. Post only within the
user's authorisation. Recheck the target, head and thread. Preview the final
Markdown, including blank lines, quotes and suggestion fences. Check the
entire payload, links and attachments for secrets and private information.

Follow the caller's review and publication safeguards. Verify the returned
URL or read back the posted comment in the correct thread. If the result is
uncertain, check for an existing post before retrying. Resolve only when
authorised, after confirming the reply and any promised fix are visible on
the PR. Leave unanswered questions open.
