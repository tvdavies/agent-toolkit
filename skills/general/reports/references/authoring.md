## Source format at a glance

`report.src.html` is a front-matter block followed by an HTML body fragment:

```html
---
title: Platform agent memory: effectiveness and performance
standfirst: One or two sentences that tell the reader what this report found.
eyebrow: Platform agent · Assessment
date: 2026-10-01
author: Tom Davies (analysis assisted by Claude)
audience: Engineering and product
data: 17 Sep – 1 Oct 2026, production telemetry
status: Final
classification: Internal
ref: TR-2026-10-01
---

<section class="summary">
  <h2 class="unnumbered">Summary</h2>
  <p class="bottom-line">…</p>
  <ol><li><strong>Finding.</strong> Evidence.</li></ol>
</section>

<section>
  <h2>Scope and method</h2>
  …
</section>
```

The build handles section and figure numbering, the table of contents, anchors and table
wrapping. Do not number anything by hand. The full component catalogue is in
`references/components.md`, and a complete worked example is `assets/example.src.html`.

## ELI5 explainers

For "eli5", "explain like I'm five", "explain this simply" or a picture explainer, set
`layout: eli5` in the front matter and follow `references/eli5.md`. An explainer is a short
run of big drawn panels with very few words, each with a closed "Detailed" note, in the same
house style. It simplifies the explanation, not the vocabulary: it keeps the source's own
terms and teaches them. It builds, render-checks, gets a card and uploads exactly like a report. When the
user asks for both, write the full report first and draw the explainer from it, so the two agree.

## Charts and diagrams

Use a visual when it shows a comparison, trend, distribution, composition, flow or
architecture faster than prose or a table. Do not add visuals for decoration. A long
technical report usually needs 3–6.

- **Charts**: `<script type="application/json" data-chart>{…}</script>` inside a
  `<figure class="figure">`. Types: `bar`, `column`, `stacked`, `line` and `range`. The
  build turns them into static SVG in the house palette. See `references/visuals.md`.
- **Diagrams**: use the HTML components (`.flow`, `.steps`, `.timeline`, `.compare`,
  `.cards`) for simple flows. Use Graphviz `data-diagram` blocks for real graphs, such as
  architecture or dependencies.
- **Inline magnitude bars** in table cells: `<span class="cell-bar" style="--v:64%"></span>`.

## Common issues

- `error: Front matter needs a title`: the file must start with `---`. Nothing may come
  before it, not even a blank line.
- `error: Chart N (...)`: the JSON spec is invalid. Charts are numbered in source order.
- `Graphviz dot is not installed`: use the `.flow` / `.steps` components instead, or
  install graphviz.
- Slack shows an old or empty preview: Slack caches previews per URL. Check the tags with
  the `curl -A Slackbot…` command in step 6, then share a fresh upload.
- `401 unauthorized` on upload: the token is missing or revoked. Ask the user to run
  `curl -fsS https://files.myslop.app/setup.sh | bash` in a terminal, then retry.
- The render check can't find Chrome: set `$CHROME` to a Chrome/Chromium binary. Without
  one, open the HTML in a browser and review it manually. Say that the automated check was
  skipped.
- Mobile chart text is small: the chart is too dense. Reduce the number of categories,
  shorten labels, or split it into two charts.
