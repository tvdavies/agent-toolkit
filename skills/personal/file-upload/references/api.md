## Upload

```sh
TOKEN="${MYSLOP_FILES_TOKEN:-$(cat "${XDG_CONFIG_HOME:-$HOME/.config}/myslop-files/token")}"
curl -sS --fail-with-body -X PUT -T <local-path> \
  -H "Authorization: Bearer $TOKEN" \
  "https://files.myslop.app/<filename>"
```

- The response body is the permanent URL (files are stored under a random,
  non-enumerable prefix — always use the returned URL, never construct it).
- `<filename>` is the basename you want in the URL; prefer descriptive kebab-case.
- Content-Type is inferred from the extension; pass `-H "Content-Type: ..."` to override.
- Uploaded HTML is served as a browsable page (sandboxed), so sharing HTML
  artifacts/reports works directly.
- Append `?visibility=public` or `?visibility=private` to change who can open
  it (see Visibility above). The older `?private=1` / `?private=0` still work
  and mean private / public.

## Update a file in place

To publish a new version of something already shared, PUT to its existing URL
instead of uploading afresh. The URL stays the same, so every link already
shared shows the new version:

```sh
curl -sS --fail-with-body -X PUT -T <local-path> \
  -H "Authorization: Bearer $TOKEN" \
  "https://files.myslop.app/<prefix>/<filename>"
```

- Returns `200` and the same URL. Owner only: an unknown URL or someone else's
  file returns `404`, and nothing is created.
- Visibility is kept unless you append `?visibility=...`.
- Public and protected files are served `no-cache`, so readers get the new version on reload.
  Files first served before 7 Oct 2026 were cached as immutable; anyone who had
  one open needs a hard refresh.

## Delete a file

```sh
curl -sS --fail-with-body -X DELETE \
  -H "Authorization: Bearer $TOKEN" \
  "https://files.myslop.app/<prefix>/<filename>"
```

Owner only. Returns `200`, or `404` for an unknown URL or someone else's file.
Use it to clean up stray or superseded uploads.

## After uploading

Return the URL to the user or embed it where they asked (PR body, Slack message,
etc.). Files can also be managed — visibility, delete, list — at
https://files.myslop.app/dashboard.
