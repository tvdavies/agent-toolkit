---
name: file-upload
description: Upload a local file (screenshot, recording, log, HTML artifact) to files.myslop.app and return a permanent URL, viewable by anyone signed in to myslop by default. Use whenever a shareable link to a local file is needed, including for GitHub pull requests, Slack messages, or sharing HTML documents.
---

# Myslop files

Use only for authorised sharing. Keep Linear evidence and customer or
organisation data off Myslop. Attach those through Linear instead.

- Default `protected` allows anyone signed in to Myslop to open the link.
- `private` allows only the uploader.
- `public` allows anonymous access. GitHub image proxies, embedded media,
  Slack previews and recipients without accounts need this. Check suitability
  before publishing. Use protected links for normal signed-in readers.

From this skill directory run `scripts/upload.sh LOCAL_FILE [visibility] [URL]`.
Use a descriptive basename. The service infers content type from the extension
and serves HTML as a sandboxed page. Return or embed the permanent URL from
the response. Never construct it. To update in place supply the existing URL
and use an empty visibility argument to preserve its settings. Owner-only
updates return 404 for an unknown or unowned file. Never silently create a
replacement. Use the dashboard for listing and changing visibility.

## Token

Resolve the API token in this order:

1. `$MYSLOP_FILES_TOKEN` if set
2. The file `${XDG_CONFIG_HOME:-$HOME/.config}/myslop-files/token` (shell-agnostic
   fallback — works even if the user's shell never exported the variable)

If neither exists, or an upload returns `401 unauthorized` (token revoked), have
the user run this in an interactive terminal, then retry:

```sh
curl -fsS https://files.myslop.app/setup.sh | bash
```

It opens a page that signs them in and mints a token automatically (named after
their machine); they copy-paste it once and the script persists it for future
shells and writes the fallback file.

For explicit content types, direct API calls or deletion, see
`references/api.md`. Delete only when authorised.
