---
name: review-queue
description: Fetches open GitHub PRs waiting for your review. Use when user says "review queue", "PRs to review", "what needs my review", "pending reviews", "PRs needing attention", "what should I review", "check review requests", "review stats", "who reviewed today", "team reviews", or "review activity". Also supports checking another team member's queue.
metadata:
  author: tvd
  version: 1.1.0
---

# Review Queue

## Review Queue (default)

Shows open PRs waiting for review, with re-review detection.

CodeRabbit's review state and unresolved threads do not delay inclusion. An
explicit initial review request can be picked up before CodeRabbit reviews or
while it requests changes. Other reviewers' blocking requests retain their
existing queue behaviour. Implicit re-review still requires the non-CodeRabbit
threads to be resolved and a newer commit or reply.

A reply counts whether it is a thread reply or a PR comment from a person
(bots excluded); the latest such comment is exposed as `lastActivityAt`. A PR
whose only review from you was non-blocking (COMMENTED, e.g. "changes
suggested") re-enters as `suggestions-answered` once the author pushes or
replies, without its threads having to be resolved first.

### Usage

```bash
# Your own queue
~/.local/share/agent-toolkit/skills/review-queue/scripts/review-queue.sh

# Another team member's queue
~/.local/share/agent-toolkit/skills/review-queue/scripts/review-queue.sh --user USERNAME
```

### Presenting Results

1. The output JSON has `in_repo` (boolean), `user` (login), and `prs` (array)
2. Each PR object includes `needsRereview` (boolean), `myReviewState` (e.g. "COMMENTED", "APPROVED", or null), and `myReviewAt` (ISO timestamp or null)
3. If `user` is not the current user, mention whose queue is being shown in the heading
4. Split PRs into two groups: **Re-review** (`needsRereview` is true) shown first, then **Fresh review** (everything else)
5. If `in_repo` is true, show tables with columns: #, Title (linked), Author, Age, and for re-review PRs add a "Last Review" column showing the state
6. If `in_repo` is false, add a Repo column to the tables
7. If there are no PRs, relay the message

## Review Stats

Shows how many PRs each configured team member has reviewed in a given period. Set `REVIEW_TEAM_MEMBERS` to a comma-separated list; when omitted, the script reports the authenticated GitHub user.

### Usage

```bash
# Today's stats (default)
~/.local/share/agent-toolkit/skills/review-queue/scripts/review-stats.sh

# Stats since a specific date
~/.local/share/agent-toolkit/skills/review-queue/scripts/review-stats.sh --since 2026-03-28

# Specific repo (auto-detected if in a git repo)
REVIEW_TEAM_MEMBERS=alice,bob ~/.local/share/agent-toolkit/skills/review-queue/scripts/review-stats.sh --repo example/widgets
```

### Presenting Results

1. The output JSON has `repo`, `since`, and `reviewers` (array of per-person stats)
2. Each reviewer object has: `user`, `reviewsToday` (total review actions), `prsReviewed` (array of PRs with details), `approved`, `changesRequested`, `commented`
3. Show a summary table with columns: Reviewer, PRs Reviewed, Approvals, Changes Requested, Comments
4. Below the table, optionally list the specific PRs each person reviewed (title linked, with their review action)
