import { afterEach, beforeEach, describe, expect, it } from "bun:test";
import { chmodSync, existsSync, mkdtempSync, mkdirSync, readFileSync, rmSync, statSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { delimiter, join, resolve } from "node:path";
import { spawnSync } from "node:child_process";
import YAML from "yaml";

const root = resolve(import.meta.dir, "../..");
const skillDir = join(root, "skills/general/babysit-pr");
const skillFile = join(skillDir, "SKILL.md");
const waiter = join(skillDir, "scripts/wait-for-pr-change.sh");
let temp = "";
let fakeBin = "";
let prState = "";
let threadState = "";
let commentPages = "";
let reviewPages = "";
let prwatchBin = "";
let prwatchLog = "";
let ghLog = "";

// The machine running the tests may have a real prwatch installed. Strip it so the
// gh fallback is what the fallback tests exercise.
const pathWithoutPrwatch = (process.env.PATH ?? "")
  .split(delimiter)
  .filter((dir) => dir && !existsSync(join(dir, "prwatch")))
  .join(delimiter);

function prwatchSnapshot(overrides: Record<string, unknown> = {}) {
  return {
    schemaVersion: 1,
    pr: "acme/widgets#7",
    owner: "acme",
    repo: "widgets",
    number: 7,
    url: "https://github.com/acme/widgets/pull/7",
    title: "Fix widget",
    state: "OPEN",
    isDraft: false,
    merged: false,
    mergedAt: null,
    mergeCommit: null,
    headRefOid: "abc123",
    baseRefName: "main",
    mergeable: "MERGEABLE",
    mergeStateStatus: "BLOCKED",
    autoMerge: { enabled: false, method: null },
    reviewDecision: "REVIEW_REQUIRED",
    reviews: [{ author: "alice", state: "COMMENTED", submittedAt: "2026-01-01T01:00:00Z", commit: "abc123" }],
    reviewCount: 1,
    reviewRequests: ["bob"],
    threads: {
      total: 2,
      unresolved: 1,
      truncated: false,
      items: [{ id: "thread-2", path: "src/b.ts", line: 20, outdated: false, author: "bob", excerpt: "Could this…" }],
    },
    checks: {
      state: "PENDING",
      total: 2,
      contexts: [
        { name: "unit", kind: "check_run", status: "IN_PROGRESS", conclusion: "", required: true },
        { name: "lint", kind: "check_run", status: "COMPLETED", conclusion: "SUCCESS", required: false },
      ],
    },
    comments: { total: 1, recent: [{ author: "carol", createdAt: "2026-01-01T00:30:00Z", excerpt: "LGTM" }] },
    updatedAt: "2026-01-01T02:00:00Z",
    needsAction: true,
    reasons: ["unresolved_threads"],
    token: "1.0123456789abcdef.01234567",
    fetchedAt: "2026-01-01T02:00:05Z",
    incomplete: false,
    ...overrides,
  };
}

function writePrwatchStub() {
  prwatchBin = join(temp, "prwatch-bin");
  mkdirSync(prwatchBin);
  const stub = join(prwatchBin, "prwatch");
  writeFileSync(
    stub,
    `#!/usr/bin/env bash
set -euo pipefail
printf '%s\\n' "$*" >> "$FAKE_PRWATCH_LOG"
case "\${1:-}" in
  status) cat "$FAKE_PRWATCH_STATUS"; exit "\${FAKE_PRWATCH_STATUS_EXIT:-0}" ;;
  wait) cat "$FAKE_PRWATCH_WAIT"; exit "\${FAKE_PRWATCH_WAIT_EXIT:-0}" ;;
  *) echo "unexpected prwatch invocation: $*" >&2; exit 2 ;;
esac
`,
  );
  chmodSync(stub, 0o755);
}

function setPrwatchStatus(snapshots: unknown[], exit = 0) {
  writeFileSync(join(temp, "prwatch-status.json"), `${JSON.stringify(snapshots, null, 2)}\n`);
  process.env.FAKE_PRWATCH_STATUS_EXIT = String(exit);
}

function setPrwatchWait(snapshot: unknown, exit = 0) {
  writeFileSync(join(temp, "prwatch-wait.json"), `${JSON.stringify(snapshot)}\n`);
  process.env.FAKE_PRWATCH_WAIT_EXIT = String(exit);
}

function prwatchCalls() {
  return existsSync(prwatchLog) ? readFileSync(prwatchLog, "utf8").trim().split("\n").filter(Boolean) : [];
}

function ghCalls() {
  return existsSync(ghLog) ? readFileSync(ghLog, "utf8").trim().split("\n").filter(Boolean) : [];
}

function defaultPrState() {
  return {
    number: 7,
    url: "https://github.com/acme/widgets/pull/7",
    state: "OPEN",
    isDraft: false,
    mergedAt: null,
    closedAt: null,
    updatedAt: "2026-01-01T00:00:00Z",
    headRefOid: "abc123",
    headRefName: "fix-widget",
    headRepository: { name: "widgets", nameWithOwner: "acme/widgets" },
    headRepositoryOwner: { login: "acme" },
    isCrossRepository: false,
    baseRefName: "main",
    mergeable: "MERGEABLE",
    mergeStateStatus: "UNSTABLE",
    reviewDecision: "REVIEW_REQUIRED",
    autoMergeRequest: null as null | { enabledAt: string; enabledBy: { login: string }; mergeMethod: string },
    statusCheckRollup: [
      { name: "unit", status: "IN_PROGRESS", conclusion: null, detailsUrl: "https://checks/1", startedAt: null, completedAt: null },
      { name: "lint", status: "COMPLETED", conclusion: "SUCCESS", detailsUrl: "https://checks/2", startedAt: null, completedAt: null },
    ],
    // Deliberately incomplete fields: the watcher must use paginated API endpoints instead.
    reviews: [{ author: { login: "truncated" }, state: "COMMENTED", body: "ignore", submittedAt: "2025-01-01T00:00:00Z" }],
    comments: [{ databaseId: 999, author: { login: "truncated" }, body: "ignore", createdAt: "2025-01-01T00:00:00Z" }],
  };
}

function defaultCommentPages() {
  return [
    [
      { id: 1, node_id: "comment-1", user: { login: "alice", type: "User" }, body: "first", created_at: "2026-01-01T00:00:00Z", updated_at: "2026-01-01T00:00:00Z", html_url: "https://comments/1" },
    ],
    [
      { id: 2, node_id: "comment-2", user: { login: "bob", type: "User" }, body: "second page", created_at: "2026-01-01T01:00:00Z", updated_at: "2026-01-01T01:00:00Z", html_url: "https://comments/2" },
    ],
  ];
}

function defaultReviewPages() {
  return [
    [
      { id: 21, node_id: "review-1", user: { login: "alice", type: "User" }, state: "APPROVED", body: "ok", submitted_at: "2026-01-01T01:00:00Z", commit_id: "abc123", html_url: "https://reviews/1" },
    ],
    [
      { id: 22, node_id: "review-2", user: { login: "bob", type: "User" }, state: "COMMENTED", body: "second page review", submitted_at: "2026-01-01T02:00:00Z", commit_id: "abc123", html_url: "https://reviews/2" },
    ],
  ];
}

function pagesAsJsonStream(pages: unknown[][]) {
  return `${pages.map((page) => JSON.stringify(page)).join("\n")}\n`;
}

function defaultThreadState() {
  return {
    data: {
      repository: {
        pullRequest: {
          reviewThreads: {
            nodes: [
              {
                id: "thread-2",
                isResolved: false,
                isOutdated: false,
                path: "src/b.ts",
                line: 20,
                originalLine: 20,
                comments: {
                  nodes: [{ databaseId: 12, author: { login: "bob", __typename: "User" }, body: "b", url: "https://threads/12", createdAt: "2026-01-01T01:00:00Z", updatedAt: "2026-01-01T01:00:00Z" }],
                  pageInfo: { hasNextPage: false, endCursor: null },
                },
              },
              {
                id: "thread-1",
                isResolved: true,
                isOutdated: true,
                path: "src/a.ts",
                line: null,
                originalLine: 10,
                comments: {
                  nodes: [{ databaseId: 11, author: { login: "alice", __typename: "User" }, body: "a", url: "https://threads/11", createdAt: "2026-01-01T00:00:00Z", updatedAt: "2026-01-01T00:00:00Z" }],
                  pageInfo: { hasNextPage: false, endCursor: null },
                },
              },
            ],
            pageInfo: { hasNextPage: false, endCursor: null },
          },
        },
      },
    },
  };
}

beforeEach(() => {
  temp = mkdtempSync(join(tmpdir(), "babysit-pr-test-"));
  fakeBin = join(temp, "bin");
  prState = join(temp, "pr.json");
  threadState = join(temp, "threads.json");
  commentPages = join(temp, "comment-pages.json-stream");
  reviewPages = join(temp, "review-pages.json-stream");
  mkdirSync(fakeBin);
  prwatchLog = join(temp, "prwatch.log");
  ghLog = join(temp, "gh.log");
  delete process.env.FAKE_PRWATCH_STATUS_EXIT;
  delete process.env.FAKE_PRWATCH_WAIT_EXIT;
  writePrwatchStub();
  writeFileSync(prState, `${JSON.stringify(defaultPrState())}\n`);
  writeFileSync(threadState, `${JSON.stringify(defaultThreadState())}\n`);
  writeFileSync(commentPages, pagesAsJsonStream(defaultCommentPages()));
  writeFileSync(reviewPages, pagesAsJsonStream(defaultReviewPages()));
  const gh = join(fakeBin, "gh");
  writeFileSync(
    gh,
    `#!/usr/bin/env bash
set -euo pipefail
printf '%s\\n' "$*" >> "$FAKE_GH_LOG"
case "\${1:-} \${2:-}" in
  "repo view") printf '%s\\n' 'acme/widgets' ;;
  "pr view") cat "$FAKE_PR_STATE" ;;
  "api graphql") cat "$FAKE_THREAD_STATE" ;;
  "api --paginate")
    case "$*" in
      *"/issues/7/comments"*) cat "$FAKE_COMMENT_PAGES" ;;
      *"/pulls/7/reviews"*) cat "$FAKE_REVIEW_PAGES" ;;
      *) echo "unexpected paginated gh invocation: $*" >&2; exit 2 ;;
    esac ;;
  *) echo "unexpected gh invocation: $*" >&2; exit 2 ;;
esac
`,
  );
  chmodSync(gh, 0o755);
});

afterEach(() => {
  if (temp) rmSync(temp, { recursive: true, force: true });
});

function runWaiter(args: string[], options: { prwatch?: boolean; env?: Record<string, string> } = {}) {
  const path = options.prwatch ? [prwatchBin, fakeBin, pathWithoutPrwatch] : [fakeBin, pathWithoutPrwatch];
  return spawnSync("bash", [waiter, ...args], {
    cwd: temp,
    encoding: "utf8",
    timeout: 10_000,
    maxBuffer: 16 * 1024 * 1024,
    env: {
      ...process.env,
      ...options.env,
      PATH: path.join(delimiter),
      FAKE_GH_LOG: ghLog,
      FAKE_PRWATCH_LOG: prwatchLog,
      FAKE_PRWATCH_STATUS: join(temp, "prwatch-status.json"),
      FAKE_PRWATCH_WAIT: join(temp, "prwatch-wait.json"),
      FAKE_PR_STATE: prState,
      FAKE_THREAD_STATE: threadState,
      FAKE_COMMENT_PAGES: commentPages,
      FAKE_REVIEW_PAGES: reviewPages,
    },
  });
}

function snapshot() {
  const result = runWaiter(["snapshot", "#7", "--repo", "acme/widgets"]);
  expect(result.status, result.stderr).toBe(0);
  return result.stdout.trim();
}

function readPolicy() {
  const skill = readFileSync(skillFile, "utf8");
  expect(skill).toContain("references/github.md");
  return skill + readFileSync(join(skillDir, "references/github.md"), "utf8");
}

describe("babysit-pr skill", () => {
  it("replaces the approval-gated skill with an explicit autonomous identity", () => {
    const source = readPolicy();
    const end = source.indexOf("\n---\n", 4);
    const frontmatter = YAML.parse(source.slice(4, end));

    expect(frontmatter.name).toBe("babysit-pr");
    expect(frontmatter["disable-model-invocation"]).toBe(true);
    expect(frontmatter.description.length).toBeLessThan(1024);
    expect(frontmatter.description).toContain("Use only when the user explicitly asks");
    expect(frontmatter.description).toContain("named PR or the unambiguous current PR");
    for (const trigger of ["babysit PR", "watch this PR", "monitor this PR", "keep this PR moving", "address PR feedback", "handle review comments", "fix PR feedback", "unblock this PR"]) {
      expect(frontmatter.description).toContain(trigger);
    }
    expect(source).toContain("Work autonomously");
    expect(source).toContain("do not present a plan");
    expect(source).not.toContain("Run this plan?");
    expect(source).not.toContain("user approves");
    const retiredSkill = join(root, "skills/general", ["address", "pr", "feedback"].join("-"));
    expect(existsSync(retiredSkill)).toBe(false);
  });

  it("treats slash-command arguments as the PR target before branch inference", () => {
    const source = readPolicy();
    const invocation = source.indexOf("## Invocation target — process first");
    const phaseOne = source.indexOf("## Phase 1: Identify the exact PR");

    expect(invocation).toBeGreaterThan(0);
    expect(invocation).toBeLessThan(phaseOne);
    for (const example of ["User: 6334", "User: #6334", "/babysit-pr 6334", "/skill:babysit-pr 6334"]) {
      expect(source).toContain(example);
    }
    expect(source).toContain("both select PR 6334");
    expect(source).toContain("with no argument means: derive the PR from the current branch");
    expect(source).toContain("Slash-command invocation arguments appended as `User: ARGUMENTS`");
    expect(source).toContain("Never inspect the current branch to choose a different PR, or ask which PR the user meant");
    expect(source).toContain("retain that number and ask only which repository contains it");
    expect(source).toContain("Apply the invocation-target order above before any branch lookup");
  });

  it("requires shared readiness, PR comment guidance, dedicated worktrees, and no merge", () => {
    const source = readPolicy();
    expect(source).toContain("../_shared/pr-readiness/PROTOCOL.md");
    expect(source).toContain("../worktrees/SKILL.md");
    expect(source).toContain("load the installed `leaving-pr-comments` skill by name");
    expect(source).toContain("worktree_list");
    expect(source).toContain("worktree_adopt");
    expect(source).toContain("worktree_new");
    expect(source).toContain("Inspect the current checkout before calling `worktree_list`, `worktree_adopt`, or `worktree_new`");
    expect(source).toContain("Reuse the current checkout immediately as `WT`");
    expect(source).toContain("Do not require local `HEAD` to equal the remote `headRefOid`");
    expect(source).toContain("ahead, behind, or diverged");
    expect(source).toContain("preserve it and continue with the fallback");
    expect(source).toContain("The current adoption helper may return the primary checkout");
    expect(source).toContain("base` set to that exact `headRefOid`");
    expect(source).toContain("git fetch origin pull/PR_NUMBER/head");
    expect(source).toContain("HEAD:PR_HEAD_BRANCH");
    expect(source).toContain("Re-fetch the remote PR head SHA immediately before every push");
    expect(source).toContain("READY TO MERGE");
    expect(source).toContain("MERGED");
    expect(source).toContain("Never merge the pull request");
    expect(source).toContain("### Composition with yolo-ticket");
    expect(source).toContain("READY TO MERGE");
    expect(source).toContain("returns control to that wrapper as an intermediate checkpoint");
    expect(source).toContain("`babysit-pr` still never invokes merge or auto-merge");

    const worktrees = readFileSync(join(root, "skills/general/worktrees/SKILL.md"), "utf8");
    expect(worktrees).toContain("Inspect the current checkout before listing, creating, or adopting");
    expect(worktrees).toContain("Reuse it when it is already the correct dedicated non-primary worktree");
    expect(worktrees).toContain("including when it contains intended ahead or dirty work");
    expect(worktrees).toContain("A request for isolation is not satisfied by returning the primary checkout");
  });

  it("finishes conflict recovery by publishing and verifying the remote state", () => {
    const source = readPolicy();
    expect(source).toContain("### Conflict publication and validation");
    expect(source).toContain("A local merge commit is not a resolved GitHub conflict");
    expect(source).toContain("already contains the current base");
    expect(source).toContain("do not create a redundant merge or empty commit");
    expect(source).toContain("Do not enter the watcher on the old conflicting head");
    expect(source).toContain("verify the actual remote branch ref");
    expect(source).toContain("Do not push again merely because the first API response is stale");
    expect(source).toContain("GitHub reports `MERGEABLE` for the published head");
  });

  it("separates publication safety from remaining merge-readiness validation", () => {
    const source = readPolicy();
    expect(source).toContain("Separate mandatory pre-push checks from merge-readiness checks");
    expect(source).toContain("Do not invent a requirement that every full build run locally before an ordinary push");
    expect(source).toContain("configured current-head CI for checks it actually runs");
    expect(source).toContain("Explicit pre-publication validation and permission gates still apply");
    expect(source).toContain("PR-review usage or billing uncertainty is not a publication gate");
    expect(source).not.toContain("permission and spending gates");
    expect(source).not.toContain("treat a routine babysit invocation as a budget increase");
    expect(source).toContain("Do not take another task's heavy-validation slot");
    expect(source).toContain("A green test/typecheck job does not prove a full application build");
  });

  it("ends every conversation with a reply and a resolve", () => {
    const source = readPolicy();
    const protocol = readFileSync(join(root, "skills/general/_shared/pr-readiness/PROTOCOL.md"), "utf8");

    expect(source).toContain("End every review thread, human or bot, with a reply and a resolve");
    expect(source).toContain("Change code only when the feedback warrants it");
    expect(source).toContain("`apply`, `acknowledge`, `discuss`, or `decline`");
    expect(source).toContain("resolve every `apply`, `acknowledge` and `decline` thread, human or bot");
    expect(source).toContain("re-query all threads and resolve any handled one still open");
    expect(source).not.toContain("leave a human `discuss` or `decline` thread unresolved");

    expect(protocol).toContain("### Every conversation ends with a reply and a resolve");
    expect(protocol).toContain("A reply does not require a code change");
    expect(protocol).toContain("Use `--no-resolve` only for a `discuss` reply");
    expect(protocol).toContain("every review thread is resolved, each with a reply that records the outcome");
    expect(protocol).not.toContain("| decline | reply and resolve | reply with `--no-resolve` |");
  });

  it("requests necessary current-head reviews without billing approval or duplicate requests", () => {
    const source = readPolicy();
    expect(source).toContain("request necessary reviews or re-reviews");
    expect(source).toContain("automated review request policy");
    expect(source).toContain("without a separate billing approval");
    expect(source).toContain("do not duplicate a review already requested or running");
  });

  it("resolves physical helper paths and checks for external merges every cycle", () => {
    const source = readPolicy();
    expect(source).toContain("Resolve symlinks in the loaded `SKILL.md` path");
    expect(source).toContain("physical directory");
    expect(source).toContain("Repeat the terminal-state check at the start of every processing cycle and immediately before a push");
    expect(source).toContain("an external merge takes precedence over pending checks, reviews and local validation caveats");
    expect(source).toContain("do not resume remediation or push to the merged PR");
  });

  it("uses the blocking watcher rather than agent sleep turns", () => {
    const source = readPolicy();
    expect(source).toContain("wait-for-pr-change.sh\" snapshot");
    expect(source).toContain("wait-for-pr-change.sh\" wait");
    expect(source).toContain("Inspect the baseline file itself as the authoritative final state");
    expect(source).toContain('snapshot PR_NUMBER --repo OWNER/REPO > "$TEMP_BASELINE"');
    expect(source).toContain("jq -e");
    expect(source).toContain('mv "$TEMP_BASELINE" "$BASELINE"');
    expect(source).not.toContain('| tee "$TEMP_BASELINE"');
    expect(source).toContain("Do not replace this watcher with repeated agent `sleep` turns");
    expect(statSync(waiter).mode & 0o111).not.toBe(0);
    const help = spawnSync("bash", [waiter, "--help"], { encoding: "utf8" });
    expect(help.status, help.stderr).toBe(0);
    expect(help.stdout).toContain("wait-for-pr-change.sh snapshot PR");
  });
});

describe("wait-for-pr-change.sh", () => {
  it("rejects PR zero as non-positive", () => {
    const result = runWaiter(["snapshot", "0", "--repo", "acme/widgets"]);
    expect(result.status).not.toBe(0);
    expect(result.stderr).toContain("PR must be a positive integer");
  });

  it("creates a canonical snapshot independent of API array ordering", () => {
    const first = snapshot();
    const parsed = JSON.parse(first);
    expect(parsed.repository).toBe("acme/widgets");
    expect(parsed.pr.number).toBe(7);
    expect(parsed.pr.statusCheckRollup.map((check: { name: string }) => check.name)).toEqual(["lint", "unit"]);
    expect(parsed.pr.comments.map((comment: { databaseId: number }) => comment.databaseId)).toEqual([1, 2]);
    expect(parsed.pr.reviews.map((review: { databaseId: number }) => review.databaseId)).toEqual([21, 22]);
    expect(parsed.reviewThreads.map((thread: { id: string }) => thread.id)).toEqual(["thread-1", "thread-2"]);

    const reordered = defaultPrState();
    reordered.statusCheckRollup.reverse();
    writeFileSync(prState, `${JSON.stringify(reordered)}\n`);
    writeFileSync(commentPages, pagesAsJsonStream(defaultCommentPages().reverse()));
    writeFileSync(reviewPages, pagesAsJsonStream(defaultReviewPages().reverse()));
    const reorderedThreads = defaultThreadState();
    reorderedThreads.data.repository.pullRequest.reviewThreads.nodes.reverse();
    writeFileSync(threadState, `${JSON.stringify(reorderedThreads)}\n`);
    expect(snapshot()).toBe(first);
  });

  it("includes later pages of top-level comments and submitted reviews in change detection", () => {
    const first = snapshot();
    const comments = defaultCommentPages();
    comments[1]![0]!.body = "changed on second comment page";
    writeFileSync(commentPages, pagesAsJsonStream(comments));
    const reviews = defaultReviewPages();
    reviews[1]![0]!.body = "changed on second review page";
    writeFileSync(reviewPages, pagesAsJsonStream(reviews));

    const second = snapshot();
    expect(second).not.toBe(first);
    const parsed = JSON.parse(second);
    expect(parsed.pr.comments.find((comment: { databaseId: number }) => comment.databaseId === 2).body).toBe("changed on second comment page");
    expect(parsed.pr.reviews.find((review: { databaseId: number }) => review.databaseId === 22).body).toBe("changed on second review page");
  });

  it("detects auto-merge cancellation when all other PR state is unchanged", () => {
    const enabled = defaultPrState();
    enabled.autoMergeRequest = {
      enabledAt: "2026-01-01T03:00:00Z",
      enabledBy: { login: "alice" },
      mergeMethod: "SQUASH",
    };
    writeFileSync(prState, `${JSON.stringify(enabled)}\n`);
    const baseline = join(temp, "baseline-auto-merge.json");
    writeFileSync(baseline, `${snapshot()}\n`);
    writeFileSync(prState, `${JSON.stringify(defaultPrState())}\n`);

    const changed = runWaiter([
      "wait", "7", "--repo", "acme/widgets", "--baseline", baseline,
      "--interval", "1", "--timeout", "2",
    ]);
    expect(changed.status, changed.stderr).toBe(0);
    const event = JSON.parse(changed.stdout);
    expect(event.event).toBe("changed");
    expect(event.snapshot.pr.autoMergeRequest).toBeNull();
  });

  it("detects an immediate change and atomically updates the baseline", () => {
    const baseline = join(temp, "baseline.json");
    writeFileSync(baseline, `${snapshot()}\n`);
    const changed = defaultPrState();
    changed.headRefOid = "def456";
    changed.updatedAt = "2026-01-01T02:00:00Z";
    writeFileSync(prState, `${JSON.stringify(changed)}\n`);

    const result = runWaiter(["wait", "7", "--repo=acme/widgets", `--baseline=${baseline}`, "--interval=1", "--timeout=3"]);
    expect(result.status, result.stderr).toBe(0);
    const event = JSON.parse(result.stdout);
    expect(event.event).toBe("changed");
    expect(event.oldHash).not.toBe(event.newHash);
    expect(event.snapshot.pr.headRefOid).toBe("def456");
    expect(JSON.parse(readFileSync(baseline, "utf8")).pr.headRefOid).toBe("def456");
  });

  it("reports a change whose snapshot exceeds the argument size limit", () => {
    const baseline = join(temp, "baseline.json");
    writeFileSync(baseline, `${snapshot()}\n`);
    const threads = defaultThreadState();
    // ~2 MB of review text: far above a single execve argument limit.
    threads.data.repository.pullRequest.reviewThreads.nodes[0]!.comments.nodes[0]!.body = "x".repeat(2_000_000);
    writeFileSync(threadState, `${JSON.stringify(threads)}\n`);

    const result = runWaiter(["wait", "7", "--repo=acme/widgets", `--baseline=${baseline}`, "--interval=1", "--timeout=3"]);
    expect(result.status, result.stderr).toBe(0);
    const event = JSON.parse(result.stdout);
    expect(event.event).toBe("changed");
    expect(event.snapshot.reviewThreads.length).toBe(2);
  });

  it("detects settled conflict metadata while new-head checks are still pending", () => {
    const conflicting = { ...defaultPrState(), mergeable: "CONFLICTING", mergeStateStatus: "DIRTY" };
    writeFileSync(prState, `${JSON.stringify(conflicting)}\n`);
    const baseline = join(temp, "baseline-conflict.json");
    writeFileSync(baseline, `${snapshot()}\n`);
    const published = { ...defaultPrState(), mergeable: "MERGEABLE", mergeStateStatus: "BLOCKED" };
    writeFileSync(prState, `${JSON.stringify(published)}\n`);

    const result = runWaiter(["wait", "7", "--repo", "acme/widgets", "--baseline", baseline, "--interval", "1", "--timeout", "2"]);
    expect(result.status, result.stderr).toBe(0);
    const event = JSON.parse(result.stdout);
    expect(event.event).toBe("changed");
    expect(event.snapshot.pr.headRefOid).toBe(conflicting.headRefOid);
    expect(event.snapshot.pr.mergeable).toBe("MERGEABLE");
    expect(event.snapshot.pr.mergeStateStatus).toBe("BLOCKED");
    expect(event.snapshot.pr.statusCheckRollup.find((check: { name: string }) => check.name === "unit").status).toBe("IN_PROGRESS");
  });

  it("detects an external merge even when old checks remain pending", () => {
    const baseline = join(temp, "baseline-external-merge.json");
    writeFileSync(baseline, `${snapshot()}\n`);
    const merged = {
      ...defaultPrState(),
      state: "MERGED",
      mergedAt: "2026-01-01T03:00:00Z",
      mergeable: "UNKNOWN",
      mergeStateStatus: "UNKNOWN",
    };
    writeFileSync(prState, `${JSON.stringify(merged)}\n`);

    const result = runWaiter(["wait", "7", "--repo", "acme/widgets", "--baseline", baseline, "--interval", "1", "--timeout", "2"]);
    expect(result.status, result.stderr).toBe(0);
    const event = JSON.parse(result.stdout);
    expect(event.event).toBe("changed");
    expect(event.snapshot.pr.state).toBe("MERGED");
    expect(event.snapshot.pr.mergedAt).toBe(merged.mergedAt);
    expect(JSON.parse(readFileSync(baseline, "utf8")).pr.state).toBe("MERGED");
  });

  it("returns a structured timeout without changing an equal baseline", () => {
    const baseline = join(temp, "baseline.json");
    const initial = snapshot();
    writeFileSync(baseline, `${initial}\n`);

    const result = runWaiter(["wait", "7", "--repo", "acme/widgets", "--baseline", baseline, "--interval", "1", "--timeout", "1"]);
    expect(result.status, result.stderr).toBe(0);
    const event = JSON.parse(result.stdout);
    expect(event.event).toBe("timeout");
    expect(event.repository).toBe("acme/widgets");
    expect(event.pr).toBe(7);
    expect(JSON.parse(readFileSync(baseline, "utf8"))).toEqual(JSON.parse(initial));
  });

  it("rejects a baseline captured for another PR", () => {
    const baseline = join(temp, "baseline.json");
    const wrong = JSON.parse(snapshot());
    wrong.pr.number = 8;
    writeFileSync(baseline, `${JSON.stringify(wrong)}\n`);

    const result = runWaiter(["wait", "7", "--repo", "acme/widgets", "--baseline", baseline, "--interval", "1", "--timeout", "1"]);
    expect(result.status).not.toBe(0);
    expect(result.stderr).toContain("baseline belongs to a different repository or PR");
  });
});

describe("wait-for-pr-change.sh with prwatch on PATH", () => {
  function prwatchBaseline(name = "baseline-prwatch.json") {
    setPrwatchStatus([prwatchSnapshot()]);
    const result = runWaiter(["snapshot", "7", "--repo", "acme/widgets"], { prwatch: true });
    expect(result.status, result.stderr).toBe(0);
    const baseline = join(temp, name);
    writeFileSync(baseline, result.stdout);
    return baseline;
  }

  it("reads the snapshot from prwatch status without calling GitHub", () => {
    setPrwatchStatus([prwatchSnapshot()]);
    const result = runWaiter(["snapshot", "#7", "--repo", "acme/widgets"], { prwatch: true });
    expect(result.status, result.stderr).toBe(0);
    expect(prwatchCalls()).toEqual(["status --json acme/widgets#7"]);
    expect(ghCalls()).toEqual([]);

    const parsed = JSON.parse(result.stdout);
    // The fields babysit-pr and yolo-ticket validate and read.
    expect(parsed.repository).toBe("acme/widgets");
    expect(parsed.source).toBe("prwatch");
    expect(parsed.prwatch.token).toBe("1.0123456789abcdef.01234567");
    expect(parsed.prwatch.reasons).toEqual(["unresolved_threads"]);
    expect(parsed.pr.number).toBe(7);
    expect(parsed.pr.state).toBe("OPEN");
    expect(parsed.pr.mergedAt).toBeNull();
    expect(parsed.pr.headRefOid).toBe("abc123");
    expect(parsed.pr.mergeable).toBe("MERGEABLE");
    expect(parsed.pr.mergeStateStatus).toBe("BLOCKED");
    expect(parsed.pr.reviewDecision).toBe("REVIEW_REQUIRED");
    expect(parsed.pr.autoMergeRequest).toBeNull();
    expect(parsed.pr.statusCheckRollup.map((check: { name: string }) => check.name)).toEqual(["lint", "unit"]);
    expect(parsed.pr.statusCheckRollup.find((check: { name: string }) => check.name === "unit")).toMatchObject({ status: "IN_PROGRESS", conclusion: null });
    expect(parsed.pr.reviews[0]).toMatchObject({ author: { login: "alice" }, state: "COMMENTED", commitId: "abc123" });
    expect(parsed.threadCounts).toEqual({ total: 2, unresolved: 1, truncated: false });
    expect(parsed.reviewThreads).toEqual([
      { id: "thread-2", isResolved: false, isOutdated: false, path: "src/b.ts", line: 20, comments: [{ author: { login: "bob" }, excerpt: "Could this…" }] },
    ]);

    // The SKILL.md baseline validation accepts it.
    const validated = spawnSync("jq", ["-e", 'type == "object" and has("repository") and has("pr") and has("reviewThreads")'], { input: result.stdout, encoding: "utf8" });
    expect(validated.status).toBe(0);
  });

  it("maps auto-merge and merge state", () => {
    setPrwatchStatus([prwatchSnapshot({ state: "MERGED", merged: true, mergedAt: "2026-01-02T00:00:00Z", mergeCommit: "fff000", autoMerge: { enabled: true, method: "SQUASH" } })]);
    const result = runWaiter(["snapshot", "7", "--repo", "acme/widgets"], { prwatch: true });
    expect(result.status, result.stderr).toBe(0);
    const parsed = JSON.parse(result.stdout);
    expect(parsed.pr.state).toBe("MERGED");
    expect(parsed.pr.mergedAt).toBe("2026-01-02T00:00:00Z");
    expect(parsed.pr.mergeCommit).toBe("fff000");
    expect(parsed.pr.autoMergeRequest).toEqual({ enabledAt: null, enabledBy: null, mergeMethod: "SQUASH" });
  });

  it("refuses an incomplete or failed prwatch snapshot rather than reading partial data", () => {
    setPrwatchStatus([prwatchSnapshot({ incomplete: true, incompleteReason: "checks: timeout" })], 1);
    const failed = runWaiter(["snapshot", "7", "--repo", "acme/widgets"], { prwatch: true });
    expect(failed.status).toBe(2);
    expect(failed.stderr).toContain("prwatch could not read acme/widgets#7");
    expect(ghCalls()).toEqual([]);
  });

  it("waits with prwatch wait --since and atomically replaces the baseline on change", () => {
    const baseline = prwatchBaseline();
    setPrwatchWait(prwatchSnapshot({ headRefOid: "def456", token: "1.fedcba9876543210.01234567" }));

    const result = runWaiter(["wait", "7", "--repo", "acme/widgets", "--baseline", baseline, "--timeout", "120"], { prwatch: true });
    expect(result.status, result.stderr).toBe(0);
    const calls = prwatchCalls();
    expect(calls[calls.length - 1]).toMatch(/^wait acme\/widgets#7 --since 1\.0123456789abcdef\.01234567 --timeout 1[12][0-9]s --json$/);
    expect(ghCalls()).toEqual([]);

    const event = JSON.parse(result.stdout);
    expect(event.event).toBe("changed");
    expect(event.repository).toBe("acme/widgets");
    expect(event.pr).toBe(7);
    expect(event.oldHash).not.toBe(event.newHash);
    expect(event.snapshot.pr.headRefOid).toBe("def456");
    const stored = JSON.parse(readFileSync(baseline, "utf8"));
    expect(stored.pr.headRefOid).toBe("def456");
    expect(stored.prwatch.token).toBe("1.fedcba9876543210.01234567");
  });

  it("maps a prwatch timeout (exit 124) to the structured timeout event with exit 0", () => {
    const baseline = prwatchBaseline();
    const before = readFileSync(baseline, "utf8");
    setPrwatchWait(prwatchSnapshot(), 124);

    const result = runWaiter(["wait", "7", "--repo", "acme/widgets", "--baseline", baseline, "--timeout", "5"], { prwatch: true });
    expect(result.status, result.stderr).toBe(0);
    const event = JSON.parse(result.stdout);
    expect(event.event).toBe("timeout");
    expect(event.repository).toBe("acme/widgets");
    expect(event.pr).toBe(7);
    expect(typeof event.hash).toBe("string");
    expect(typeof event.elapsedSeconds).toBe("number");
    expect(JSON.parse(readFileSync(baseline, "utf8"))).toEqual(JSON.parse(before));
  });

  it("fails on a prwatch not-found or auth error instead of reporting a timeout", () => {
    const baseline = prwatchBaseline();
    setPrwatchWait({}, 3);
    const result = runWaiter(["wait", "7", "--repo", "acme/widgets", "--baseline", baseline, "--timeout", "5"], { prwatch: true });
    expect(result.status).toBe(2);
    expect(result.stderr).toContain("prwatch wait failed for acme/widgets#7 (exit 3)");
  });

  it("retries transient prwatch errors, then gives up after three", () => {
    const baseline = prwatchBaseline();
    setPrwatchWait({}, 1);
    const result = runWaiter(["wait", "7", "--repo", "acme/widgets", "--baseline", baseline, "--interval", "1", "--timeout", "30"], { prwatch: true });
    expect(result.status).toBe(2);
    expect(result.stderr).toContain("transient GitHub read failure; retrying");
    expect(prwatchCalls().filter((call) => call.startsWith("wait ")).length).toBe(3);
  });

  it("keeps a gh-format baseline on the gh path even when prwatch is installed", () => {
    const baseline = join(temp, "baseline-gh.json");
    writeFileSync(baseline, `${snapshot()}\n`);
    const result = runWaiter(["wait", "7", "--repo", "acme/widgets", "--baseline", baseline, "--interval", "1", "--timeout", "1"], { prwatch: true });
    expect(result.status, result.stderr).toBe(0);
    expect(JSON.parse(result.stdout).event).toBe("timeout");
    expect(prwatchCalls()).toEqual([]);
  });

  it("uses the gh path when NO_PRWATCH=1 is set", () => {
    const result = runWaiter(["snapshot", "7", "--repo", "acme/widgets"], { prwatch: true, env: { NO_PRWATCH: "1" } });
    expect(result.status, result.stderr).toBe(0);
    expect(JSON.parse(result.stdout).source).toBeUndefined();
    expect(prwatchCalls()).toEqual([]);
    expect(ghCalls().length).toBeGreaterThan(0);
  });
});
