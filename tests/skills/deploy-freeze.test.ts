import { describe, expect, test } from "bun:test";
import { execFile } from "node:child_process";
import { chmodSync, existsSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import os from "node:os";
import path from "node:path";
import { promisify } from "node:util";

const root = path.resolve(import.meta.dir, "../..");
const skill = path.join(root, "skills/lleverage/deploy-freeze");
const script = path.join(skill, "scripts/deploy-freeze.sh");
const exec = promisify(execFile);

// A stub kubectl: logs its arguments and answers the preflight as FAKE_WHOAMI says.
const stub = `#!/usr/bin/env bash
echo "$*" >>"$FAKE_KLOG"
case " $* " in
  *" config get-contexts "*) [ "\${FAKE_CTX_MISSING:-}" = 1 ] && exit 1; exit 0 ;;
  *" auth whoami "*)
    case "\${FAKE_WHOAMI:-ok}" in
      ok) exit 0 ;;
      wait) echo 'Please visit the following URL in your browser: http://localhost:8000' >&2; exec sleep 30 ;;
    esac ;;
  *" get applicationsets "*|*" get applications "*) echo '{"items":[]}' ;;
  *) exit 1 ;;
esac
`;

async function run(env: Record<string, string>) {
  const dir = mkdtempSync(path.join(os.tmpdir(), "deploy-freeze-"));
  try {
    const bin = path.join(dir, "bin");
    const log = path.join(dir, "kubectl.log");
    const kubeconfig = path.join(dir, "sal-oidc.yaml");
    await exec("mkdir", ["-p", bin]);
    writeFileSync(path.join(bin, "kubectl"), stub);
    chmodSync(path.join(bin, "kubectl"), 0o755);
    writeFileSync(kubeconfig, "");
    const result = await exec("bash", [script, "status", "--env", env.ENV ?? "production"], {
      env: {
        PATH: `${bin}:${process.env.PATH}`, HOME: dir, FAKE_KLOG: log,
        LLEVERAGE_KUBECONFIG: kubeconfig, LLEVERAGE_KUBE_PREFLIGHT_TIMEOUT: "2", ...env,
      },
      timeout: 20_000,
    }).then((r) => ({ code: 0, ...r }), (e) => ({ code: e.code as number, stdout: e.stdout as string, stderr: e.stderr as string }));
    return { ...result, log: existsSync(log) ? readFileSync(log, "utf8") : "", kubeconfig };
  } finally { rmSync(dir, { recursive: true, force: true }); }
}

describe("deploy-freeze", () => {
  test("uses Sal's OIDC kubeconfig and context, never the static admin kubeconfig", async () => {
    const r = await run({ ENV: "staging" });
    expect(r.code).toBe(0);
    expect(r.log).toContain("--context lleverage-bm-staging-oidc --request-timeout=30s -n argocd get applicationsets");
    expect(r.log).not.toContain("generated/");
    const src = readFileSync(script, "utf8");
    expect(src).not.toMatch(/generated\/\$|INFRA_DIR|KUBECONFIG_OVERRIDE/);
  });

  test("LLEVERAGE_KUBE_CONTEXT overrides the context, with <env> filled in", async () => {
    const r = await run({ LLEVERAGE_KUBE_CONTEXT: "mine-<env>" });
    expect(r.code).toBe(0);
    expect(r.log).toContain("--context mine-production ");
  });

  test("a missing kubeconfig or context fails with what to set up", async () => {
    const missing = await run({ LLEVERAGE_KUBECONFIG: "/nonexistent/sal-oidc.yaml" });
    expect(missing.code).toBe(1);
    expect(missing.stderr).toContain("error: no OIDC kubeconfig at /nonexistent/sal-oidc.yaml. Set up Sal's Dex OIDC kubeconfig there");
    expect(missing.stderr).toContain("not used as a fallback");
    expect(missing.log).toBe("");
    const noctx = await run({ FAKE_CTX_MISSING: "1" });
    expect(noctx.code).toBe(1);
    expect(noctx.stderr).toContain("error: context lleverage-bm-production-oidc is not in");
  });

  test("an OIDC session that needs re-seeding stops at once with the sign-in URL", async () => {
    const started = Date.now();
    const r = await run({ FAKE_WHOAMI: "wait" });
    expect(Date.now() - started).toBeLessThan(15_000);
    expect(r.code).toBe(1);
    expect(r.stderr.trim()).toBe(
      `error: the Dex OIDC session for production needs re-seeding by Tom: kubelogin wants an interactive sign-in for context lleverage-bm-production-oidc in ${r.kubeconfig} (sign-in URL: http://localhost:8000). Don't sign in or fall back to the static admin kubeconfig; ask Tom to re-seed it.`,
    );
    expect(r.log).not.toContain("applicationset");
  });
});
