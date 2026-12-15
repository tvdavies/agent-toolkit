---
name: slack
description: Read and search Slack, check unreads, resolve people and channels, draft and send messages or replies.
---

# Slack

Interact with Slack using the skill-local script `scripts/slack.sh` (calls Slack API directly via `SLACK_MCP_XOXC_TOKEN` / `SLACK_MCP_XOXD_TOKEN`). When invoking it from outside this skill directory, resolve the skill directory from the loaded `SKILL.md` path and run its `scripts/slack.sh` helper. Do not search the filesystem for the script.

## Important: Agent Conventions

- Always resolve `#channel-name` or `@username` to a channel ID first using `slack.sh resolve <name>` before passing to other commands.
- **Never guess user identities from IDs.** Always resolve user IDs to names using `slack.sh userinfo <user_id>` before attributing messages to anyone. Do not assume a user ID belongs to a particular person — look it up every time.
- When displaying messages to the user, format them readably with timestamps, usernames, and content.
- For sending messages, always confirm with the user before executing `slack.sh send`, unless the user explicitly asks you to send a specific message immediately.
- Before sending, load the installed `writing-for-humans` skill by name and apply its send-ready process. The voice guide in `references/voice.md` is the channel-specific source of truth when the guidance differs.
- For multiline Slack messages, do **not** pass literal `\n` sequences inside a normal quoted shell argument. Slack will receive backslash+n text instead of real line breaks. Use stdin with `send ... -` / `edit ... -` and a quoted heredoc, or use Bash ANSI-C quoting (`$'line 1\nline 2'`). Prefer the stdin heredoc pattern for reliability.
- Channel IDs look like `C...` (channels), `D...` (DMs), `G...` (group DMs/private channels).

Use `references/commands.md` for exact arguments, pagination, threads,
search, unreads, user groups and edits. For messages as Tom, follow
`references/voice.md`. Lead with the point, keep short replies informal,
and give context when a decision needs explaining. Check recipients and
the parent thread before sending.

## Reference Files

Channel-specific conventions are documented in `references/`. Consult these when working with the relevant channel:

- **`references/pull-requests.md`** — PR posting format, review reaction conventions, and tagging rules for `#pull-requests`
