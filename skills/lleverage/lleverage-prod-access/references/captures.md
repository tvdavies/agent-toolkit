## Capture conventions (screenshots / clips)

- Resize the browser to a consistent viewport before capturing:
  1440×900 for screenshots.
- Use `browser_take_screenshot` with descriptive filenames, e.g.
  `changelog-<feature-slug>-<step>.png`.
- For short clips, drive the UI step-by-step and capture screenshots per step;
  assemble with ffmpeg if a video is required
  (`ffmpeg -framerate 1 -i step-%d.png ...`), or record with Playwright video
  if available.
- Work only inside the shared project unless told otherwise; it exists so that
  sample data in captures is safe to publish internally.

## Sample data in the shared project

Built 2026-08-07 for the linked-subworkflows + retry change-log; reuse rather
than recreate:

- **Format Order Summary** (`wrk-5da1ef16-6841-46d5-8192-27c2b3a2f42d`) —
  simple API-triggered LLM workflow (order details → friendly confirmation).
  Published v1.0 and v1.1. Used as a *linked subworkflow*.
- **Process New Order** (`wrk-d3185cde-bfef-4ec9-bf8e-e796595227ab`) — parent
  workflow embedding Format Order Summary as a linked subworkflow node.
  Published v1.0.
- **Sync Order to ERP** (`wrk-0e1f504c-d215-4e77-994d-7d8f34c3e936`) — retry
  demo. The "Sync To ERP" code node **fails on even minutes** (throws "ERP
  connection timed out") and succeeds on odd minutes — time runs/retries
  accordingly. Endpoint: `https://lqnc85.lleverage.ai/mahgmaz1` (POST JSON
  `{"Order_id": "1042"}`; GET/query params do not reach `.body`).
- **Dispatch Delivery** (`wrk-9cfa2603-392a-405c-805c-ab8db88a35bb`) —
  operator/app-trigger retry demo. Published v1.0 with an **App trigger** and a
  Delivery ID form; the "Notify Carrier" code node fails on even minutes
  ("Carrier API unavailable"). Operator flow: project home → the
  "App: Dispatch Delivery" card (or `/apps/wrk-9cfa…`) → submit the form →
  session lives at `/app-sessions/<sessionId>`, where a failed run shows
  **Retry from the failed step**.
- **Approve Invoice Payment** (`wrk-42d68a7a-17f8-47d2-964f-3030fb83d9f1`) —
  stranded-request/retry-recovery demo, published v1.1. App trigger + invoice
  id form → "Register Invoice" code node → PARALLEL branches: "Manager
  Approval" request node (assigned to Claude, Approve/Reject options) and
  "File Confirmation" code node (fails even minutes). Both join into the
  return. Fail run (even minute) ⇒ pending approval gets stranded ("This
  workflow run failed, so this request can't be submitted"); retry (odd
  minute) re-issues the approval live in the same session. Approval request
  nodes require assignees or they show "Missing Details".
- Run panel forms and the Copilot can drive everything; subworkflow node input
  mapping is manual (type `{{` in the input field for variable autocomplete —
  references look like `{{Process_New_Order.body.Order_items}}`). Copilot
  cannot map subworkflow inputs or add edges reliably — drag edges between
  node handles with mouse down/move/up on `.react-flow__handle` elements.
- Time-based flaky nodes: fail window = even minutes, success = odd minutes.
  Sleep until the right window before submitting or retrying.

## Publishing captures and docs

Share screenshots and docs via the `file-upload` skill (files.myslop.app).
Write change-log docs as self-contained HTML pages that embed the uploaded
screenshot URLs (upload images first, then reference the returned URLs in
`<img>` tags), and upload the HTML too — it is served as a browsable page.
Prefix filenames with `lleverage-changelog-` for the dashboard.
