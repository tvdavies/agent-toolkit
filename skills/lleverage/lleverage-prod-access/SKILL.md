---
name: lleverage-prod-access
description: Log into the production Lleverage app (https://app.lleverage.ai) as the shared "Claude" account to capture screenshots and video clips of the shared change-log project. Use when asked to produce change-log docs, screenshots, or demo clips from the production app.
---

# Lleverage production access (change-log account)

A shared production account exists for building change-log material from shared
sample data. The account is keyed to a permanently claimed temp-email inbox, so
the same account works across sessions.

## Account

- **Email:** `misty-jellyfish@myslop.app` (claimed permanently via the
  `temp-email` skill — do not release this claim)
- **Name in app:** Claude (member of org **Lleverage AI**)
- **Org URL slug:** `lqnc85`
- **Shared project:** "Grandson of Anton" — `https://app.lleverage.ai/lqnc85/projects/1qibvknj/agent`

There is no password. Authentication is a magic one-time code emailed on every
sign-in.

## Login flow (Playwright)

1. Read the mail token as in the `temp-email` skill:
   `TOKEN="${MYSLOP_MAIL_TOKEN:-$(cat "${XDG_CONFIG_HOME:-$HOME/.config}/myslop-mail/token")}"`
2. Navigate to `https://app.lleverage.ai` (redirects to `signin.lleverage.ai`
   if not already authenticated — an existing browser profile session may still
   be valid, so check first).
3. Fill the **Email** field with `misty-jellyfish@myslop.app` and click
   **Continue with email**.
4. The page moves to a 6-digit magic-code form. Fetch the code:

   ```sh
   curl -sS --fail-with-body -H "Authorization: Bearer $TOKEN" \
     "https://mail.myslop.app/inbox/misty-jellyfish?wait=50"
   # then read the newest message (subject "Sign in to Lleverage" or
   # "Sign up for Lleverage") and grep the 6-digit code from its text field
   ```

   Prefer opening the SSE stream *before* clicking "Continue with email" so the
   code is pushed instantly.
5. Type the 6 digits into the first OTP input with `slowly: true` (the inputs
   auto-advance and auto-submit).
6. On success you land in the app. Codes expire in 10 minutes.

For screenshots, clips, sample data or publishing, read `references/captures.md`
first. Stay within the shared project unless explicitly directed otherwise.
For mailbox setup see `~/.local/share/agent-toolkit/skills/temp-email/SKILL.md`.

## Notes

- Invites/notification mail from the app arrives at the same inbox; the
  `temp-email` skill documents reading and streaming it.
- The account is a plain **member** — org administration is done by Tom.
