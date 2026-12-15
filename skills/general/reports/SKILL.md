---
name: reports
description: Create or restyle self-contained HTML reports and illustrated ELI5 explanations, checked and uploaded to files.myslop.app unless local only.
---

# Reports

Every report uses one unbranded house style: one build script, one stylesheet, the same
components and chart rules. Gathering the data and writing the document are separate jobs.
Any model can gather the data. Claude Opus 5.5 writes the document.

Paths below are relative to this skill's directory. Resolve them to absolute paths before
running commands or handing them to a subagent.

## Important

- **Do not invent or round away facts.** Every number, date, name and claim in the report
  must come from the brief or the cited source. If something is missing, flag it as a gap.
  Do not fill it in.
- **Bottom line first.** Every report opens with the `summary` section: one bottom-line
  sentence or two, then 3–7 numbered findings. A reader who stops there should still know
  what happened and what to do.
- **House style only.** Use the components in `references/components.md`. Do not add
  `<style>`, `<script>`, external fonts or CDN links. The build rejects them. The output must
  be one self-contained HTML file that works offline and in the sandboxed file viewer.
- **No branding.** Reports carry no logo, product mark or company brand, including ours,
  even when the subject is a company's product. The masthead names the document type
  (`series`), nothing else. Consistency comes from the layout, type and palette.
- **Customer or sensitive data stays out of git.** Work under `/tmp/reports/<slug>/` (or a
  directory the user names), never inside a repository unless asked.
- **Every report ends with an upload.** A report is finished when it is built, checked and
  uploaded to files.myslop.app, and the user has the link. Do not upload a report that
  failed its checks. Skip the upload only when the user says not to ("local only", "don't
  upload"), and say in the handover that it was not uploaded.

Only publish content authorised for sharing. Keep sensitive customer and
organisation data local. Use `references/authoring.md` for source syntax,
ELI5 layouts, chart choices and troubleshooting.

## Workflow

### 1. Set up the work directory

```bash
SKILL=<absolute path of this skill directory>
WORK=/tmp/reports/<slug>   # kebab-case, e.g. agent-memory-assessment
mkdir -p "$WORK"
```

### 2. Write the brief

The writer works from a brief, not from the conversation. Write `$WORK/brief.md` using
`references/brief-template.md`. It must hold everything the document needs: purpose,
audience, bottom line, findings with exact numbers, data tables for charts, caveats,
recommendations, evidence references and metadata.

When **restyling an existing report**, save the existing report (HTML or Markdown) as
`$WORK/source.html` or `$WORK/source.md`. Then write a short brief that says what to keep,
cut or change, and which charts or diagrams to add. Facts come from the source unchanged.

### 3. Author the document (Opus 5.5)

- **If you are Claude Opus 5.5**, author it yourself: read `references/components.md`,
  `references/visuals.md` and `references/writing.md`, then continue with step 4.
- **Otherwise**, delegate to the `report-writer` subagent with the `subagent` tool. Pass the
  brief path, work directory, output filename and any user preferences, for example:

  > Write the report described in /tmp/reports/agent-memory-assessment/brief.md. The
  > original report is source.html in the same directory. Work in that directory, write
  > report.src.html, build it to agent-memory-assessment-2026-10-01.html and run the render
  > check. Return the paths, the build output and any gaps you found.

  The writer builds and render-checks its own output, then returns a handoff. It does not
  upload: the parent uploads in step 6, after checking the report.
- If the `subagent` tool or the `report-writer` agent is unavailable, or the run fails, tell
  the user. Then author the report inline with the current model, and say that it was not
  written by Opus 5.5. Never launch an agent CLI through the shell instead.

### 4. Build

```bash
node "$SKILL/scripts/build-report.mjs" "$WORK/report.src.html" -o "$WORK/<slug>-<YYYY-MM-DD>.html"
```

The build inlines the CSS, fonts (about 160 KB), charts and Graphviz diagrams. It also
numbers sections, figures and tables, and generates the table of contents. Fix every
`error:`. Treat every `warning:` as a defect unless there is a stated reason.

### 5. Check before handing over

```bash
node "$SKILL/scripts/render-check.mjs" "$WORK/<slug>-<YYYY-MM-DD>.html" --out-dir "$WORK/render"
```

This saves desktop (1280 px) and mobile (420 px) screenshots in tiles, and flags horizontal
overflow and fonts that failed to load. Then:

1. Look at **every** desktop tile, and at least the first two mobile tiles. Fix overlapping
   labels, empty or squashed charts, very long tables and awkward breaks.
2. Check every number in the summary and in each chart against the brief.
3. Check that each chart's caption states its point and that each figure has a source or
   data window.

When the writer was a subagent, the parent still does items 1 and 2 before accepting the
report.


### 6. Upload and hand over

For approved publication, follow `references/publish.md` and `file-upload`.
Check visibility first, especially for the public share card. Never publish a
private card. Verify the served page and return the actual URL.
