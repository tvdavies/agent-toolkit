## Natural Translations

Translate report language into language a colleague would use:

- "Addressed the follow-up review" → "I addressed the follow-up"
- "Root cause was established" → "It turned out to be"
- "Validation passed" → "All tests and checks pass"
- "No recurrence has been observed" → "We haven't seen it happen again"
- "Closing as resolved" → "Closing this because the issue is resolved"

Prefer contractions where they sound natural.

## Examples

### GitHub follow-up

Dense status report:

> Addressed the follow-up review in e47f2ad7d3: restored partial path-version and exact `slug@version` compatibility, preserved active-version semantics, mapped network/JSON failures to retryable results, blocked credential-bearing untrusted HTTP, and added env/security/retry/compatibility coverage. Validation passed: 349 workflow-service tests, 6,857 app tests (9 skipped), both type checks, and `git diff --check`. @jaythegeek ready for re-review.

Send-ready comment:

> I addressed the follow-up in e47f2ad7d3. This restores partial path-version and exact `slug@version` support without changing active-version behaviour. Network and JSON failures are now retryable, and credentials won't be sent over untrusted HTTP.
>
> I added coverage for the compatibility, retry, environment, and security cases. All tests and type checks pass.
>
> @jaythegeek, this is ready for another look.

### Linear resolution

Dense status report:

> Triage 2026-08-05: root cause was established in-thread on Jul 31 — the Outlook token refresh POST to login.microsoftonline.com hit a transport-level 'fetch failed' (network blip), not a revoked credential; the same credential refreshed fine from 08:44 onwards. Noah added continue:retry to the node the same day so this self-heals. No recurrence of 'Token refresh failed' since Jul 31. The still-live the billing workflow problem is different (TEAM-456, Fetch_Invoice AccountView 400, with Alex Jay; retry-branch error-handling follow-up is TEAM-789). Closing as resolved.

Send-ready comment:

> Closing this as resolved. The Outlook refresh failure on 31 July was a temporary network error, not a revoked credential. The credential refreshed successfully afterwards, and Noah added `continue:retry` so the node now recovers automatically. We haven't seen the error recur.
>
> The remaining billing workflow issue is separate and tracked in TEAM-456. TEAM-789 covers the follow-up work on retry-branch error handling.
