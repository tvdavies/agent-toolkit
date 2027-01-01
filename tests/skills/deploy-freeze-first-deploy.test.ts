import { describe, expect, test } from "bun:test";
import { execFile } from "node:child_process";
import { chmodSync, existsSync, mkdirSync, mkdtempSync, readFileSync, readdirSync, rmSync, writeFileSync } from "node:fs";
import os from "node:os";
import path from "node:path";
import { promisify } from "node:util";
import { github, monitoring } from "./freeze-fixtures";

// First deployments of new organisations during a freeze (LLE-22968).

const root = path.resolve(import.meta.dir, "../..");
const script = path.join(root, "skills/lleverage/deploy-freeze/scripts/deploy-freeze.sh");
const exec = promisify(execFile);

// A stateful fake kubectl. Cluster state lives in $S as JSON files:
// appset.json, apps/<name>.json, cm/<name>.json, ns/<name> (exists), nslabel/<org-id>.
// FAKE_OP controls what a submitted sync does: succeed (default), fail, none, error.
const stub = String.raw`#!/usr/bin/env bash
echo "$*" >>"$FAKE_KLOG"
S=$FAKE_STATE
for last; do :; done
label=""; for a in "$@"; do case "$a" in org-id=*|app.kubernetes.io/*) label=$a ;; esac; done
case " $* " in
${monitoring}
  *" config get-contexts "*|*" auth whoami "*) exit 0 ;;
  *" get applicationsets "*) jq '{items: [.]}' "$S/appset.json" ;;
  *" get applicationset "*) cat "$S/appset.json" ;;
  *" patch applicationset "*) jq --argjson p "$last" '. * $p' "$S/appset.json" >"$S/t" && mv "$S/t" "$S/appset.json" ;;
  *" get applications "*)
    if [ -n "$label" ]; then v=$(sed "s/^org-id=//" <<<"$label")
      cat "$S"/apps/*.json | jq -s --arg v "$v" '{items: [.[] | select(.metadata.labels["org-id"] == $v)]}'
    else cat "$S"/apps/*.json | jq -s '{items: .}'; fi ;;
  *" get application "*)
    name=""; prev=""; for a in "$@"; do [ "$prev" = application ] && name=$a; prev=$a; done
    [ -f "$S/apps/$name.json" ] || { echo "NotFound" >&2; exit 1; }; cat "$S/apps/$name.json" ;;
  *" patch application "*)
    name=""; prev=""; for a in "$@"; do [ "$prev" = application ] && name=$a; prev=$a; done
    echo "$last" >>"$S/submitted"
    if [ "$(jq -r '.operation.sync.dryRun' <<<"$last")" = true ]; then
      # A dry run plans the frozen revision's resources: FAKE_PLAN, else the app's listed ones.
      op=$FAKE_DRY; [ -n "$op" ] || op=succeed
      plan=$FAKE_PLAN; [ -n "$plan" ] || plan=null
      case "$op" in
        error) echo "Error from server: timeout" >&2; exit 1 ;;
        succeed) jq --argjson p "$last" --argjson plan "$plan" '(.spec.destination.namespace) as $ns
          | .status.operationState = {phase: "Succeeded", startedAt: "t-dry", operation: $p.operation,
              syncResult: {revision: $p.operation.sync.revision, resources: (($plan // [.status.resources[] | {group: (.group // ""), kind, name}])
                | map({namespace: $ns, status: "Synced", syncPhase: "Sync", message: ((.kind | ascii_downcase) + "/" + .name + " created (dry run)")} + .))}}' \
            "$S/apps/$name.json" >"$S/t" ;;
        fail) jq --argjson p "$last" '.status.operationState = {phase: "Failed", startedAt: "t-dry", operation: $p.operation}' "$S/apps/$name.json" >"$S/t" ;;
      esac
      mv "$S/t" "$S/apps/$name.json"; exit 0
    fi
    op=$FAKE_OP; [ -n "$op" ] || op=succeed
    case "$op" in
      error) echo "Error from server: timeout" >&2; exit 1 ;;
      succeed|partial) jq --argjson p "$last" --arg op "$op" '.status.operationState = {phase: "Succeeded", startedAt: "t-sync", operation: $p.operation,
          syncResult: {revision: $p.operation.sync.revision, resources: ([$p.operation.sync.resources[] | . + {status: "Synced"}]
            | if $op == "partial" then .[1:] else . end)}}' "$S/apps/$name.json" >"$S/t" ;;
      fail) jq --argjson p "$last" '.status.operationState = {phase: "Failed", startedAt: "t-sync", operation: $p.operation}' "$S/apps/$name.json" >"$S/t" ;;
      none) jq --argjson p "$last" '.operation = $p.operation' "$S/apps/$name.json" >"$S/t" ;;
    esac
    mv "$S/t" "$S/apps/$name.json" ;;
  *" api-resources "*)
    printf '%s\n' "namespaces ns v1 false Namespace" "configmaps cm v1 true ConfigMap" "deployments deploy apps/v1 true Deployment" \
      "externalsecrets es external-secrets.io/v1 true ExternalSecret" "clusterroles rbac.authorization.k8s.io/v1 false ClusterRole" ;;
  *" get namespaces "*)
    v=$(sed "s/^org-id=//" <<<"$label"); if [ -f "$S/nslabel/$v" ]; then echo '{"items":[{"metadata":{"name":"x"}}]}'; else echo '{"items":[]}'; fi ;;
  *" get namespace "*)
    name=""; prev=""; for a in "$@"; do [ "$prev" = namespace ] && name=$a; prev=$a; done
    [ -n "$FAKE_NS_ERROR" ] && { echo "Unable to connect to the server: dial tcp: i/o timeout" >&2; exit 1; }
    [ -f "$S/ns/$name" ] && { echo "namespace/$name"; exit 0; }
    echo "Error from server (NotFound): namespaces \"$name\" not found" >&2; exit 1 ;;
  *" get configmaps "*) if ls "$S"/cm/*.json >/dev/null 2>&1; then cat "$S"/cm/*.json | jq -s '{items: .}'; else echo '{"items":[]}'; fi ;;
  *" create -f - "*)
    body=$(cat); name=$(jq -r .metadata.name <<<"$body")
    if [ -n "$FAKE_RACE" ] || [ -f "$S/cm/$name.json" ]; then
      echo "Error from server (AlreadyExists): configmaps \"$name\" already exists" >&2; exit 1; fi
    echo "$body" >"$S/cm/$name.json"; echo "configmap/$name created" ;;
  *" patch configmap "*)
    name=""; prev=""; for a in "$@"; do [ "$prev" = configmap ] && name=$a; prev=$a; done
    jq --argjson p "$last" '. * $p' "$S/cm/$name.json" >"$S/t" && mv "$S/t" "$S/cm/$name.json" ;;
  *) echo "unexpected kubectl $*" >&2; exit 1 ;;
esac
`;
const systemd = `#!/usr/bin/env bash
echo "$(basename "$0") $*" >>"$FAKE_KLOG"
exit 0
`;

const REV = "a".repeat(40);
const NEWREV = "b".repeat(40);
const IMG0 = "registry/workflow-service:old";
const IMG1 = "registry/workflow-service:frozen";
const IMG2 = "registry/workflow-service:newer-than-freeze";
const APPSET_UID = "as-uid-1";
const SINCE = "2026-12-23T08:00:00Z";
const NEW_ORG = "org-88005310-6327-470e-8a53-4b9e46b40878";

const template = {
  metadata: { name: "production-org-{{.orgShortName}}" },
  spec: {
    project: "organisations",
    source: { repoURL: "https://github.com/lleverage-ai/infrastructure", targetRevision: "main", path: "manifests/organisation-stack/overlays/production" },
    syncPolicy: { automated: { prune: true, selfHeal: true }, syncOptions: ["CreateNamespace=true"] },
  },
};

function appset(annotations: Record<string, string> = {}, tmpl: unknown = template) {
  return { metadata: { name: "organisations-production", uid: APPSET_UID, annotations }, spec: { template: tmpl } };
}

function orgApp(short: string, orgId: string, opts: {
  created?: string; image?: string; synced?: boolean; revision?: string; history?: unknown[];
  resources?: unknown[]; owner?: string; operationState?: unknown;
} = {}) {
  const ns = `org-${short}`;
  const synced = opts.synced ?? false;
  return {
    metadata: {
      name: `production-org-${short}`, uid: `uid-${short}`, creationTimestamp: opts.created ?? "2026-12-24T08:14:44Z",
      labels: { "org-id": orgId, "org-short-name": short },
      ownerReferences: [{ kind: "ApplicationSet", name: "organisations-production", uid: opts.owner ?? APPSET_UID }],
    },
    spec: {
      destination: { server: "https://kubernetes.default.svc", namespace: ns },
      source: {
        repoURL: "https://github.com/lleverage-ai/infrastructure", targetRevision: "main",
        path: "manifests/organisation-stack/overlays/production",
        kustomize: { namespace: ns, images: [`workflow-service=${opts.image ?? IMG2}`], patches: [{ patch: "tenant" }] },
      },
      syncPolicy: { syncOptions: ["CreateNamespace=true"] },
    },
    status: synced
      ? { sync: { status: "Synced", revision: opts.revision ?? REV }, health: { status: "Healthy" }, history: [{ id: 1 }] }
      : {
          sync: { status: "OutOfSync", revision: NEWREV }, health: { status: "Missing" },
          ...(opts.history ? { history: opts.history } : {}),
          ...(opts.operationState ? { operationState: opts.operationState } : {}),
          resources: opts.resources ?? [
            { version: "v1", kind: "Namespace", name: ns, status: "OutOfSync", health: { status: "Missing" } },
            { group: "apps", version: "v1", kind: "Deployment", namespace: ns, name: "workflow-deployment", status: "OutOfSync", health: { status: "Missing" } },
            { group: "external-secrets.io", version: "v1", kind: "ExternalSecret", namespace: ns, name: "workflow-secrets", status: "OutOfSync" },
          ],
        },
  };
}

const existing = [
  orgApp("acme", "org-00000000-0000-0000-0000-000000000001", { synced: true, image: IMG1, created: "2026-01-01T00:00:00Z" }),
  orgApp("beta", "org-00000000-0000-0000-0000-000000000002", { synced: true, image: IMG1, created: "2026-01-01T00:00:00Z" }),
  orgApp("gamma", "org-00000000-0000-0000-0000-000000000003", { synced: true, image: IMG0, created: "2026-01-01T00:00:00Z" }),
];

async function hash(tmpl: unknown) {
  const t = structuredClone(tmpl) as typeof template;
  delete (t.spec.syncPolicy as { automated?: unknown }).automated;
  const dir = mkdtempSync(path.join(os.tmpdir(), "df-hash-"));
  try {
    writeFileSync(path.join(dir, "t.json"), JSON.stringify(t));
    const r = await exec("bash", ["-c", `jq -cS . "${dir}/t.json" | sha256sum | cut -d' ' -f1`]);
    return r.stdout.trim();
  } finally { rmSync(dir, { recursive: true, force: true }); }
}

async function frozenAppset(baseline: Record<string, unknown> | null, extra: Record<string, string> = {}, tmpl: unknown = template) {
  const frozenTemplate = structuredClone(tmpl) as typeof template;
  (frozenTemplate.spec.syncPolicy as { automated?: unknown }).automated = null;
  const base = baseline && !("off" in baseline)
    ? { revision: REV, images: { [IMG1]: 2, [IMG0]: 1 }, template: await hash(template), since: SINCE, ...baseline }
    : baseline;
  return appset({
    "lleverage.ai/deploy-freeze-automated": '{"prune":true,"selfHeal":true}',
    "lleverage.ai/deploy-freeze-since": SINCE,
    ...(base ? { "lleverage.ai/deploy-freeze-first-deploy": JSON.stringify(base) } : {}),
    ...extra,
  }, frozenTemplate);
}

type Cluster = { appset: unknown; apps: unknown[]; ns?: string[]; nslabels?: string[]; cms?: unknown[] };

async function run(cluster: Cluster, args: string[], env: Record<string, string> = {}) {
  const dir = mkdtempSync(path.join(os.tmpdir(), "deploy-freeze-fd-"));
  try {
    const bin = path.join(dir, "bin"); const S = path.join(dir, "state"); const log = path.join(dir, "kubectl.log");
    for (const d of [bin, S, `${S}/apps`, `${S}/cm`, `${S}/ns`, `${S}/nslabel`]) mkdirSync(d, { recursive: true });
    writeFileSync(path.join(bin, "kubectl"), stub); chmodSync(path.join(bin, "kubectl"), 0o755);
    writeFileSync(path.join(bin, "gh"), github, { mode: 0o755 });
    for (const n of ["systemd-run", "systemctl"]) { writeFileSync(path.join(bin, n), systemd); chmodSync(path.join(bin, n), 0o755); }
    writeFileSync(`${S}/appset.json`, JSON.stringify(cluster.appset));
    for (const a of cluster.apps as { metadata: { name: string } }[]) writeFileSync(`${S}/apps/${a.metadata.name}.json`, JSON.stringify(a));
    for (const n of cluster.ns ?? []) writeFileSync(`${S}/ns/${n}`, "");
    for (const n of cluster.nslabels ?? []) writeFileSync(`${S}/nslabel/${n}`, "");
    for (const c of (cluster.cms ?? []) as { metadata: { name: string } }[]) writeFileSync(`${S}/cm/${c.metadata.name}.json`, JSON.stringify(c));
    const kubeconfig = path.join(dir, "sal-oidc.yaml"); writeFileSync(kubeconfig, "");
    const result = await exec("bash", [script, ...args, "--env", "production"], {
      env: {
        PATH: `${bin}:${process.env.PATH}`, HOME: dir, FAKE_KLOG: log, FAKE_STATE: S, TZ: "UTC",
        LLEVERAGE_KUBECONFIG: kubeconfig, LLEVERAGE_KUBE_PREFLIGHT_TIMEOUT: "5",
        DEPLOY_FREEZE_FIRST_DEPLOY_TIMEOUT: "2", DEPLOY_FREEZE_FIRST_DEPLOY_POLL: "1", ...env,
      },
      timeout: 30_000,
    }).then((r) => ({ code: 0, ...r }), (e) => ({ code: e.code as number, stdout: e.stdout as string, stderr: e.stderr as string }));
    const read = (f: string) => (existsSync(f) ? readFileSync(f, "utf8") : "");
    const claims = Object.fromEntries(readdirSync(`${S}/cm`).map((f) => [f.replace(/\.json$/, ""), JSON.parse(read(`${S}/cm/${f}`))]));
    const submitted = read(`${S}/submitted`).trim().split("\n").filter(Boolean).map((l) => JSON.parse(l));
    return { ...result, log: read(log), appset: JSON.parse(read(`${S}/appset.json`)), claims, submitted };
  } finally { rmSync(dir, { recursive: true, force: true }); }
}

const newApp = (opts: Parameters<typeof orgApp>[2] = {}) => orgApp("rumbswro", NEW_ORG, opts);
const writes = (log: string) => log.split("\n").filter((l) => / (patch|create|delete|apply|replace) /.test(l));

describe("deploy-freeze pause records the frozen organisation baseline", () => {
  test("one revision: records revision, images, template hash and start, and schedules first-deploy", async () => {
    const r = await run({ appset: appset(), apps: existing }, ["pause", "--reason", "Christmas"]);
    expect(r.stderr).toBe("");
    expect(r.code).toBe(0);
    const base = JSON.parse(r.appset.metadata.annotations["lleverage.ai/deploy-freeze-first-deploy"]);
    expect(base).toEqual({ revision: REV, images: { [IMG1]: 2, [IMG0]: 1 }, template: await hash(template), since: expect.stringMatching(/^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\dZ$/) });
    expect(r.appset.metadata.annotations["lleverage.ai/deploy-freeze-since"]).toBe(base.since);
    expect(r.log).toContain("systemd-run --user --unit=deploy-freeze-first-deploy-production --on-calendar=*:0/2 ");
    expect(r.log).toMatch(/first-deploy --env production --from-timer/);
    expect(r.stdout).toContain(`pinned to overlay ${REV}, images ${IMG1}, ${IMG0}`);
  });

  test("mixed overlay revisions turn first deployments off, with no timer", async () => {
    const apps = [...existing, orgApp("delta", "org-00000000-0000-0000-0000-000000000004", { synced: true, image: IMG1, revision: NEWREV, created: "2026-01-01T00:00:00Z" })];
    const r = await run({ appset: appset(), apps }, ["pause"]);
    expect(r.code).toBe(0);
    expect(JSON.parse(r.appset.metadata.annotations["lleverage.ai/deploy-freeze-first-deploy"])).toEqual({ off: "organisation apps were on mixed overlay revisions at freeze start" });
    expect(r.stdout).toContain("first deployments of new organisations are off for this freeze: organisation apps were on mixed overlay revisions");
    expect(r.log).not.toContain("deploy-freeze-first-deploy-production --on-calendar");
  });

  test("--no-first-deploy opts out", async () => {
    const r = await run({ appset: appset(), apps: existing }, ["pause", "--no-first-deploy"]);
    expect(r.code).toBe(0);
    expect(JSON.parse(r.appset.metadata.annotations["lleverage.ai/deploy-freeze-first-deploy"])).toEqual({ off: "pause --no-first-deploy" });
    expect(r.log).not.toContain("--on-calendar=*:0/2");
  });

  test("resume clears the baseline and stops first-deploy checks, keeping claims", async () => {
    const claim = { metadata: { name: "deploy-freeze-first-deploy-rumbswro", labels: { "app.kubernetes.io/managed-by": "deploy-freeze", "lleverage.ai/org-id": NEW_ORG } }, data: { state: "succeeded" } };
    const r = await run({ appset: await frozenAppset({}), apps: existing, cms: [claim] }, ["resume"]);
    expect(r.code).toBe(0);
    expect(r.appset.metadata.annotations["lleverage.ai/deploy-freeze-first-deploy"] ?? null).toBeNull();
    expect(r.log).toContain("systemctl --user stop deploy-freeze-first-deploy-production.timer");
    expect(r.log).not.toContain("delete");
    expect(Object.keys(r.claims)).toEqual(["deploy-freeze-first-deploy-rumbswro"]);
  }, 30_000);
});

describe("deploy-freeze first-deploy", () => {
  test("deploys a new organisation once, pinned to the frozen overlay and image, touching nothing else", async () => {
    const r = await run({ appset: await frozenAppset({}), apps: [...existing, newApp()] }, ["first-deploy"]);
    expect(r.stderr).toBe("");
    expect(r.code).toBe(0);
    expect(r.stdout).toContain(`production-org-rumbswro: first deployment submitted at overlay ${REV} with workflow-service=${IMG1}`);
    expect(r.stdout).toContain("production-org-rumbswro: first deployment succeeded");
    expect(r.submitted).toHaveLength(2);
    const [dry, op] = r.submitted;
    // First a dry run of the same pinned source, unscoped, to learn the frozen revision's resources.
    expect(dry.operation.sync.dryRun).toBe(true);
    expect(dry.operation.sync.resources).toBeUndefined();
    expect(dry.operation.sync.source).toEqual(op.operation.sync.source);
    expect(op.operation.sync.dryRun).toBe(false);
    expect(op.metadata).toEqual({ uid: "uid-rumbswro" });
    expect(op.operation.retry).toEqual({ limit: 0 });
    expect(op.operation.sync.revision).toBe(REV);
    expect(op.operation.sync.prune).toBe(false);
    expect(op.operation.sync.syncStrategy).toEqual({ apply: { force: false } });
    expect(op.operation.sync.source.targetRevision).toBe(REV);
    expect(op.operation.sync.source.kustomize.images).toEqual([`workflow-service=${IMG1}`]);
    expect(op.operation.sync.source.kustomize.patches).toEqual([{ patch: "tenant" }]);
    expect(op.operation.sync.resources).toEqual([
      { group: "", kind: "Namespace", name: "org-rumbswro" },
      { group: "apps", kind: "Deployment", name: "workflow-deployment", namespace: "org-rumbswro" },
      { group: "external-secrets.io", kind: "ExternalSecret", name: "workflow-secrets", namespace: "org-rumbswro" },
    ]);
    // The only writes: the claim, its state updates, the dry run and one sync on the new app.
    const w = writes(r.log);
    expect(w.filter((l) => l.includes("patch application"))).toEqual([
      expect.stringContaining("patch application production-org-rumbswro "), expect.stringContaining("patch application production-org-rumbswro ")]);
    expect(w.some((l) => l.includes("applicationset"))).toBe(false);
    expect(w.every((l) => /patch application production-org-rumbswro|create -f -|patch configmap deploy-freeze-first-deploy-rumbswro/.test(l))).toBe(true);
    expect(r.claims["deploy-freeze-first-deploy-rumbswro"].data).toMatchObject({ state: "succeeded", revision: REV, image: IMG1, applicationUid: "uid-rumbswro" });
    expect(r.claims["deploy-freeze-first-deploy-rumbswro"].metadata.labels["lleverage.ai/org-id"]).toBe(NEW_ORG);
  });

  test("keeps the organisation's own image when the frozen runtime already runs it", async () => {
    const r = await run({ appset: await frozenAppset({}), apps: [newApp({ image: IMG0 })] }, ["first-deploy", "production-org-rumbswro"]);
    expect(r.code).toBe(0);
    expect(r.submitted[0].operation.sync.source.kustomize.images).toEqual([`workflow-service=${IMG0}`]);
  });

  test("a second run, a replay or a recreated Application is refused by the claim", async () => {
    const claim = { metadata: { name: "deploy-freeze-first-deploy-rumbswro", labels: { "app.kubernetes.io/managed-by": "deploy-freeze", "lleverage.ai/org-id": NEW_ORG } }, data: { state: "failed" } };
    const r = await run({ appset: await frozenAppset({}), apps: [newApp()], cms: [claim] }, ["first-deploy"]);
    expect(r.code).toBe(3);
    expect(r.stderr).toContain("already has a first-deploy claim; never deployed twice");
    expect(r.submitted).toHaveLength(0);
    expect(r.log).not.toContain("create -f -");
  });

  test("a concurrent worker that claims first wins; this one submits nothing", async () => {
    const r = await run({ appset: await frozenAppset({}), apps: [newApp()] }, ["first-deploy"], { FAKE_RACE: "1" });
    expect(r.code).toBe(3);
    expect(r.stderr).toContain("claim deploy-freeze-first-deploy-rumbswro already exists; never deployed twice");
    expect(r.submitted).toHaveLength(0);
  });

  const refusals: [string, () => Promise<Cluster>, string, Record<string, string>?][] = [
    ["created before the freeze", async () => ({ appset: await frozenAppset({}), apps: [newApp({ created: "2026-12-22T00:00:00Z" })] }), "created before the freeze started"],
    ["sync history (restored or retried)", async () => ({ appset: await frozenAppset({}), apps: [newApp({ history: [{ id: 1 }] })] }), "sync operation or history"],
    ["a previous operation", async () => ({ appset: await frozenAppset({}), apps: [newApp({ operationState: { phase: "Failed" } })] }), "sync operation or history"],
    ["namespace already exists (returning tenant)", async () => ({ appset: await frozenAppset({}), apps: [newApp()], ns: ["org-rumbswro"] }), "namespace org-rumbswro already exists"],
    ["namespace lookup is ambiguous", async () => ({ appset: await frozenAppset({}), apps: [newApp()] }), "could not prove namespace org-rumbswro is absent", { FAKE_NS_ERROR: "1" }],
    ["a namespace already carries the org id", async () => ({ appset: await frozenAppset({}), apps: [newApp()], nslabels: [NEW_ORG] }), "a namespace already carries org-id"],
    ["another app carries the org id", async () => ({ appset: await frozenAppset({}), apps: [newApp(), { ...orgApp("other", NEW_ORG, { synced: true }) }] }), "another application carries org-id"],
    ["a resource outside the namespace", async () => ({ appset: await frozenAppset({}), apps: [newApp({ resources: [{ group: "rbac.authorization.k8s.io", kind: "ClusterRole", name: "x", status: "OutOfSync", health: { status: "Missing" } }] })] }), "outside namespace org-rumbswro"],
    ["a resource that already exists", async () => ({ appset: await frozenAppset({}), apps: [newApp({ resources: [{ kind: "ConfigMap", namespace: "org-rumbswro", name: "x", status: "OutOfSync", health: { status: "Healthy" } }] })] }), "already exists"],
    ["not generated by the organisations ApplicationSet", async () => ({ appset: await frozenAppset({}), apps: [newApp({ owner: "someone-else" })] }), "not generated by organisations-production"],
    ["template drift since the freeze", async () => ({ appset: await frozenAppset({}, {}, { ...template, spec: { ...template.spec, project: "changed" } }), apps: [newApp()] }), "template changed since the freeze started"],
    ["the freeze end has passed", async () => ({ appset: await frozenAppset({}, { "lleverage.ai/deploy-freeze-until": "2020-01-01T00:00:00Z" }), apps: [newApp()] }), "end time 2020-01-01T00:00:00Z has passed"],
    ["first deployments off for this freeze", async () => ({ appset: await frozenAppset({ off: "pause --no-first-deploy" }), apps: [newApp()] }), "first deployments are off for this freeze: pause --no-first-deploy"],
    ["no baseline (a freeze started before this feature)", async () => ({ appset: await frozenAppset(null), apps: [newApp()] }), "no first-deploy baseline was recorded"],
    ["a malformed baseline", async () => ({ appset: await frozenAppset({ revision: "main" }), apps: [newApp()] }), "baseline is malformed"],
    ["a tie between frozen images", async () => ({ appset: await frozenAppset({ images: { [IMG0]: 1, [IMG1]: 1 } }), apps: [newApp()] }), "no single most common frozen workflow-service image"],
  ];
  for (const [label, cluster, message, env] of refusals) {
    test(`refuses, submits nothing and claims nothing: ${label}`, async () => {
      const r = await run(await cluster(), ["first-deploy", "production-org-rumbswro"], env);
      expect(r.code).toBe(3);
      expect(r.stderr).toContain("refused, left for manual review");
      expect(r.stderr).toContain(message);
      expect(r.submitted).toHaveLength(0);
      expect(writes(r.log)).toEqual([]);
    });
  }

  test("a failed submission keeps the claim as uncertain and is never retried", async () => {
    const first = await run({ appset: await frozenAppset({}), apps: [newApp()] }, ["first-deploy"], { FAKE_OP: "error" });
    expect(first.code).toBe(3);
    expect(first.stderr).toContain("sync submission failed and may have been applied");
    expect(first.claims["deploy-freeze-first-deploy-rumbswro"].data.state).toBe("uncertain");
    const again = await run({ appset: await frozenAppset({}), apps: [newApp()], cms: Object.values(first.claims) }, ["first-deploy"]);
    expect(again.code).toBe(3);
    expect(again.submitted).toHaveLength(0);
  });

  test("a failed sync is recorded and not retried", async () => {
    const r = await run({ appset: await frozenAppset({}), apps: [newApp()] }, ["first-deploy"], { FAKE_OP: "fail" });
    expect(r.code).toBe(3);
    expect(r.stderr).toContain("first deployment ended Failed; not retried");
    expect(r.claims["deploy-freeze-first-deploy-rumbswro"].data.state).toBe("failed");
    expect(r.submitted).toHaveLength(2);
  });

  // Found on a disposable Argo CD (k3s): .status.resources is rendered from main,
  // so a resource only in the frozen overlay was skipped and the sync still succeeded.
  test("syncs the frozen revision's resources from the dry run, not main's", async () => {
    const plan = [
      { kind: "Namespace", name: "org-rumbswro" },
      { kind: "ConfigMap", name: "legacy-config" },
      { group: "apps", kind: "Deployment", name: "workflow-deployment" },
    ];
    const r = await run({ appset: await frozenAppset({}), apps: [newApp()] }, ["first-deploy"], { FAKE_PLAN: JSON.stringify(plan) });
    expect(r.stderr).toBe("");
    expect(r.code).toBe(0);
    expect(r.submitted[1].operation.sync.resources).toEqual([
      { group: "", kind: "Namespace", name: "org-rumbswro" },
      { group: "", kind: "ConfigMap", name: "legacy-config", namespace: "org-rumbswro" },
      { group: "apps", kind: "Deployment", name: "workflow-deployment", namespace: "org-rumbswro" },
    ]);
    expect(r.claims["deploy-freeze-first-deploy-rumbswro"].data.state).toBe("succeeded");
  });

  const planRefusals: [string, unknown[], string][] = [
    ["a cluster-scoped resource in the frozen revision", [{ kind: "Namespace", name: "org-rumbswro" }, { group: "rbac.authorization.k8s.io", kind: "ClusterRole", name: "org-rumbswro-reader" }], "ClusterRole/org-rumbswro-reader"],
    ["a resource of a kind the API doesn't know", [{ group: "example.com", kind: "Widget", name: "w" }], "Widget/w"],
    ["a resource that already exists", [{ kind: "ConfigMap", name: "workflow-config", message: "configmap/workflow-config configured (dry run)" }], "ConfigMap/workflow-config"],
    ["a hook", [{ kind: "ConfigMap", name: "hook", hookType: "PreSync", syncPhase: "PreSync" }], "ConfigMap/hook"],
    ["an empty plan", [], "the dry run planned no resources"],
  ];
  for (const [label, plan, message] of planRefusals) {
    test(`a dry run plan with ${label} is refused before any real sync`, async () => {
      const r = await run({ appset: await frozenAppset({}), apps: [newApp()] }, ["first-deploy"], { FAKE_PLAN: JSON.stringify(plan) });
      expect(r.code).toBe(3);
      expect(r.stderr).toContain("dry run plan refused");
      expect(r.stderr).toContain(message);
      expect(r.submitted).toHaveLength(1);
      expect(r.submitted[0].operation.sync.dryRun).toBe(true);
      expect(r.claims["deploy-freeze-first-deploy-rumbswro"].data.state).toBe("aborted");
    });
  }

  test("a failed dry run aborts with the claim kept and no real sync", async () => {
    const r = await run({ appset: await frozenAppset({}), apps: [newApp()] }, ["first-deploy"], { FAKE_DRY: "fail" });
    expect(r.code).toBe(3);
    expect(r.stderr).toContain("dry run at the frozen overlay ended Failed");
    expect(r.submitted).toHaveLength(1);
    expect(r.claims["deploy-freeze-first-deploy-rumbswro"].data.state).toBe("aborted");
  });

  test("a sync that applies less than the dry run planned is recorded as failed", async () => {
    const r = await run({ appset: await frozenAppset({}), apps: [newApp()] }, ["first-deploy"], { FAKE_OP: "partial" });
    expect(r.code).toBe(3);
    expect(r.stderr).toContain("first deployment incomplete: the sync result does not match the dry run plan");
    expect(r.claims["deploy-freeze-first-deploy-rumbswro"].data.state).toBe("failed");
  });

  test("no result before the timeout is uncertain", async () => {
    const r = await run({ appset: await frozenAppset({}), apps: [newApp()] }, ["first-deploy"], { FAKE_OP: "none" });
    expect(r.code).toBe(3);
    expect(r.stderr).toContain("no result after 2s; not retried");
    expect(r.claims["deploy-freeze-first-deploy-rumbswro"].data.state).toBe("uncertain");
  });

  test("the scan ignores existing organisations and does nothing when not frozen", async () => {
    const none = await run({ appset: await frozenAppset({}), apps: existing }, ["first-deploy", "--from-timer"]);
    expect(none.code).toBe(0);
    expect(none.stdout).toContain("No new organisations waiting for a first deployment.");
    expect(writes(none.log)).toEqual([]);
    const live = await run({ appset: appset(), apps: [...existing, newApp()] }, ["first-deploy", "--from-timer"]);
    expect(live.code).toBe(0);
    expect(live.stdout).toContain("organisations-production is not frozen; nothing to do.");
    expect(writes(live.log)).toEqual([]);
  });

  test("status reports first-deploy state and claims", async () => {
    const claim = { metadata: { name: "deploy-freeze-first-deploy-rumbswro", labels: { "app.kubernetes.io/managed-by": "deploy-freeze" } }, data: { state: "succeeded", application: "production-org-rumbswro", updatedAt: "2026-12-24T09:00:00Z" } };
    const r = await run({ appset: await frozenAppset({}), apps: existing, cms: [claim] }, ["status"]);
    expect(r.code).toBe(0);
    expect(r.stdout).toContain(`First deployments of new organisations: on, pinned to overlay ${REV}`);
    expect(r.stdout).toContain("claim deploy-freeze-first-deploy-rumbswro: succeeded (production-org-rumbswro, 2026-12-24T09:00:00Z)");
  });
});
