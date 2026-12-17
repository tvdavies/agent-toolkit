---
name: lleverage-browser-access
description: Test or sign into local, staging and production Lleverage in a browser.
---

# Lleverage browser access

Use the browser selected by the user or host. Navigate to the target URL first
and check the signed-in account and project. Reuse a matching session. If the
wrong account is active, use an isolated session without signing the user out.

## Accounts

| Env | URL | Account | Landing |
| --- | --- | --- | --- |
| Production | https://app.lleverage.ai | misty-jellyfish@myslop.app (member of org Lleverage AI) | /lqnc85/projects/1qibvknj/agent |
| Staging | https://app.staging.llev.dev | misty-jellyfish@myslop.app (owner of org "Claude QA") | /awwojdh99/projects/d4078oxv/agent |
| Local | http://localhost:3000 | DEV_AUTO_LOGIN_EMAIL (see below) | - |

Production rules for the shared account live in the `lleverage-prod-access`
skill: stay inside the shared project unless told otherwise.

## Magic-code sign-in (staging and production)

1. If redirected to AuthKit, confirm the expected sign-in page before entering credentials.
2. Note the time: `date -u +%Y-%m-%dT%H:%M:%SZ`.
3. Type the email into the Email box and submit.
4. Get the code: `myslop-otp misty-jellyfish <time-from-step-2>` (waits up to
   120 s; uses the myslop mail token, see `~/.local/share/agent-toolkit/skills/temp-email/SKILL.md`).
5. Type the code one digit at a time into the verification field
   (`[data-test="otp-input"]`, Playwright MCP `slowly: true`). It auto-submits.
   Verify the account and project after the redirect.

## Local

Local uses the STAGING WorkOS client, while the local database is a nightly
copy of production. `DEV_AUTO_LOGIN_EMAIL` in the root `.env` of
`~/dev/lleverage-ai/lleverage` signs a browser in automatically, but only for a
local user row whose `authProviderId` is a staging WorkOS user with the same
email. Otherwise use the magic-code flow above against localhost.
Start the app with `pnpm dev --filter app` (see `local-dev-services`).

## When using the Lleverage browser MCP

The `lleverage-browser` server runs Playwright with headless Chromium via
`~/.local/bin/lleverage-browser-mcp` (`LLEVERAGE_BROWSER_HEADED=1` for a window).
It persists cookies under `~/.local/share/lleverage-browser/profile` and writes
files to `~/.local/share/lleverage-browser/output`. Other browsers have their
own sessions and output locations.
