### 6. Upload and hand over

Check the visibility rules below before uploading. The example is for public reports. It uses the `file-upload` skill, which says where the
token lives and what to do on `401`. Every report is uploaded with a **share card**, so
the link shows a proper preview in Slack. The card image has to be at a public URL before
the page can reference it, so follow this order:

```bash
put() { "$HOME/.local/share/agent-toolkit/skills/file-upload/scripts/upload.sh" "$@"; }
OUT="$WORK/<slug>-<YYYY-MM-DD>.html"

# a. Render the card (1200×630 PNG) and look at it.
node "$SKILL/scripts/card.mjs" "$WORK/report.src.html" -o "$WORK/<slug>-<YYYY-MM-DD>.card.png"
# b. Upload the card. Always public: Slack cannot fetch a signed-in-only image.
CARD_URL=$(put "$WORK/<slug>-<YYYY-MM-DD>.card.png" public)
# c. Rebuild the report so its meta tags point at the card.
node "$SKILL/scripts/build-report.mjs" "$WORK/report.src.html" -o "$OUT" --card-image "$CARD_URL"
# d. Upload the report (see Visibility below for the second argument).
URL=$(put "$OUT" public)
# e. Check what Slack will see: the page loads and the card tags are there.
curl -sI "$URL" | head -1
curl -s -A "Slackbot-LinkExpanding 1.0 (+https://api.slack.com/robots)" "$URL" | grep -o '<meta property="og:image" content="[^"]*"'
curl -sI "$CARD_URL" | head -1
```

- **The card.** It shows the report type, date, eyebrow, title and up to four figures from
  the `.stats` block, or the bottom line if the report has none. It only uses content that
  is already in the report, so an anonymised report gives an anonymised card. `card.mjs`
  fails if the title or labels are cut off; shorten them rather than accept a clipped card.
  Look at the PNG before uploading it.
- **The preview text.** `og:description` is the summary's bottom line, cut to about 240
  characters (front matter `card_description:` overrides it). The card also shows two
  fields, **Date** and **Reading time**, worked out from the word count.
- **Private reports get a plain preview.** Slack's crawler cannot open a private or
  signed-in-only link, so it shows only the URL. Skip steps a–c for a private report (build
  without `--card-image`), and tell the user the link will not unfurl. Never upload the card
  publicly for a private report: the card shows the title and headline figures. The same
  goes for a signed-in-only report.
- **No Chrome:** if `card.mjs` exits with code 3, build without `--card-image`. The link
  still gets a text preview. Say that the card image was skipped.

- **Visibility.** Reports pass `public` so they unfurl in Slack: an unlisted
  link under a random prefix that cannot be guessed or listed. (Files' own default is
  signed-in-only, so never drop the argument by accident.) Use `protected`
  (anyone signed in to myslop) when the user asks for that. Use `private` (only
  the account owner can open it) when the user or the brief asks for private. Keep
  credentials, confidential information and customer or organisation data local.
  When unsure, ask before uploading.
- **Use the returned URL.** The response body is the permanent URL. Never construct it.
  Check it opens (`curl -sI <url>` returns `200`) before handing it over.
- **Updates replace the report in place.** Once a report link has been shared, publish fixes
  and revisions to the *same* URL so every existing link shows the latest version: rebuild
  with the same `--card-image` (read it from the live page's `og:image` if needed), then
  run `put "$OUT" "" "$EXISTING_URL"` to preserve its visibility.
  It returns `200` and the same URL. Re-render and replace the card the same way if its
  figures or title changed. Slack keeps its cached preview per URL, so an in-place update
  does not refresh an unfurl that has already been posted. Delete stray or superseded uploads
  with `curl -X DELETE` on their URL (see the `file-upload` skill).
- **If the upload fails** (no token, `401`, network), give the user the local path and the
  error, and point them to the token setup in the `file-upload` skill. Do not report the
  report as published.

The handover gives the URL and its visibility, whether it has a share card, the local
path, who wrote it (Opus 5.5 inline or `report-writer`), and any gaps or caveats found
while checking.
