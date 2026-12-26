import { describe, expect, test } from "bun:test";
import { github, monitoring } from "./freeze-fixtures";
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
${monitoring}
  *" config get-contexts "*) [ "\${FAKE_CTX_MISSING:-}" = 1 ] && exit 1; exit 0 ;;
  *" auth whoami "*)
    case "\${FAKE_WHOAMI:-ok}" in
      ok) exit 0 ;;
      wait) echo 'Please visit the following URL in your browser: http://localhost:8000' >&2; exec sleep 30 ;;
    esac ;;
  *" get applicationsets "*)
    if [ -n "\${FAKE_APPSET:-}" ]; then echo '{"items":[{"metadata":{"name":"platform-production","annotations":{}},"spec":{"template":{"spec":{"syncPolicy":{"automated":{"prune":true}}}}}}]}'
    else echo '{"items":[]}'; fi ;;
  *" get applicationset "*) echo '{"metadata":{"name":"platform-production","annotations":{}},"spec":{"template":{"spec":{"syncPolicy":{"automated":{"prune":true}}}}}}' ;;
  *" patch applicationset "*) exit 0 ;;
  *" get applications "*) echo '{"items":[]}' ;;
  *) exit 1 ;;
esac
`;

// Stub systemd-run and systemctl: log their arguments; the timer "exists" once FAKE_TIMER is set.
const systemdRun = `#!/usr/bin/env bash
echo "systemd-run $*" >>"$FAKE_KLOG"
`;
const systemctl = `#!/usr/bin/env bash
echo "systemctl $*" >>"$FAKE_KLOG"
case " $* " in
  *" list-timers "*) [ -n "\${FAKE_TIMER:-}" ] && echo "Thu 2099-12-03 18:00:00 CET 1d left - - deploy-freeze-resume-production.timer deploy-freeze-resume-production.service" ;;
  *" show "*) echo "\${FAKE_TIMER:-}" ;;
esac
exit 0
`;

async function run(env: Record<string, string>, args: string[] = ["status"]) {
  const dir = mkdtempSync(path.join(os.tmpdir(), "deploy-freeze-"));
  try {
    const bin = path.join(dir, "bin");
    const log = path.join(dir, "kubectl.log");
    const kubeconfig = path.join(dir, "sal-oidc.yaml");
    await exec("mkdir", ["-p", bin]);
    writeFileSync(path.join(bin, "kubectl"), stub);
    chmodSync(path.join(bin, "kubectl"), 0o755);
    for (const [name, body] of [["systemd-run", systemdRun], ["systemctl", systemctl], ["gh", github]] as const) {
      writeFileSync(path.join(bin, name), body);
      chmodSync(path.join(bin, name), 0o755);
    }
    if (args[0] === "resume") writeFileSync(path.join(bin, "sleep"), "#!/bin/sh\nexit 0", { mode: 0o755 });
    writeFileSync(kubeconfig, "");
    const result = await exec("bash", [script, ...args, "--env", env.ENV ?? "production"], {
      env: {
        PATH: `${bin}:${process.env.PATH}`, HOME: dir, FAKE_KLOG: log,
        TZ: "Europe/Berlin", LLEVERAGE_KUBECONFIG: kubeconfig, LLEVERAGE_KUBE_PREFLIGHT_TIMEOUT: "2", ...env,
      },
      timeout: 20_000,
    }).then((r) => ({ code: 0, ...r }), (e) => ({ code: e.code as number, stdout: e.stdout as string, stderr: e.stderr as string }));
    return { ...result, log: existsSync(log) ? readFileSync(log, "utf8") : "", kubeconfig };
  } finally { rmSync(dir, { recursive: true, force: true }); }
}

describe("deploy-freeze", () => {
  test("requires a readable production hold before writes, staging is independent", async () => {
    for (const FAKE_HOLD of ["missing", "error"]) {
      const r = await run({ FAKE_HOLD, FAKE_APPSET: "1" }, ["pause"]);
      expect(r.code).toBe(1);
      expect(r.log).not.toContain(" patch ");
    }
    const r = await run({ ENV: "staging", FAKE_HOLD: "error", FAKE_APPSET: "1" }, ["pause"]);
    expect(r.code).toBe(0);
    expect(r.log).not.toContain("bare-metal-loki-helm");
  });

  test("reports partial pause and preserves the original Loki policy across retries", async () => {
    const patch = "patch application bare-metal-loki-helm";
    const env = { FAKE_APPSET: "1" };
    const failed = await run({ ...env, FAIL_PATCH: "yes" }, ["pause"]);
    expect(failed.code).toBe(1);
    expect(failed.log).toContain("patch applicationset");
    const active = await run({ ...env, FAKE_LOKI: '{"operation":{"sync":{}}}' }, ["pause"]);
    expect(active.stderr).toContain("sync in flight");
    expect(active.log).not.toContain(patch);
    for (const policy of [null, { enabled: false, prune: false }, { selfHeal: true }]) {
      const metadata = { resourceVersion: "42" };
      const app = { metadata, spec: { syncPolicy: { automated: policy } } };
      const paused = await run({ ...env, FAKE_LOKI: JSON.stringify(app) }, ["pause"]);
      expect(paused.code).toBe(0);
      const line = paused.log.split("\n").find(l => l.includes(patch))!;
      const held = JSON.parse(line.split(" -p ")[1]);
      expect(held.metadata.resourceVersion).toBe("42");
      expect(held.metadata.annotations["lleverage.ai/deploy-freeze-automated"]).toBe(JSON.stringify(policy));
      expect(held.spec.syncPolicy.automated).toBeNull();
      const FAKE_LOKI = JSON.stringify(held);
      const retry = await run({ ...env, FAKE_LOKI }, ["pause"]);
      expect(retry.code).toBe(0);
      expect(retry.log).not.toContain(patch);
      const resumed = await run({ FAKE_LOKI }, ["resume"]);
      expect(resumed.code).toBe(0);
      expect(resumed.stdout).toContain(`resume verified (automated=${JSON.stringify(policy)})`);
      held.spec.syncPolicy.automated = { prune: true };
      const drift = await run({ FAKE_LOKI: JSON.stringify(held) }, ["resume"]);
      expect(drift.code).toBe(1);
      expect(drift.log).not.toContain(" patch ");
    }
  }, 20000);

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

  describe("pause --until needs an explicit time zone", () => {
    const pause = (until: string, env: Record<string, string> = {}) =>
      run({ FAKE_APPSET: "1", ...env }, ["pause", "--until", until, "--reason", "test"]);

    for (const bare of ["2099-12-02 17:00", "17:00", "tomorrow 17:00"]) {
      test(`refuses a bare time (${bare}) before touching the cluster`, async () => {
        const r = await pause(bare);
        expect(r.code).toBe(1);
        expect(r.stderr).toContain(`error: --until '${bare}' has no time zone, so it would be read in this host's zone (CET).`);
        expect(r.stderr).toContain('--until "2026-12-02 17:00 Europe/London"');
        expect(r.stderr).toContain("Tom's times are UK time (Europe/London)");
        expect(r.log).toBe("");
      });
    }

    const cases: [string, string, string][] = [
      ["2099-12-02 17:00 UTC", "2099-12-02 17:00:00 UTC", "2099-12-02 17:00 UTC = 2099-12-02 17:00 GMT Europe/London = 2099-12-02 18:00 CET host"],
      ["2099-12-02 17:00 Europe/London", "2099-12-02 17:00:00 UTC", "2099-12-02 17:00 UTC = 2099-12-02 17:00 GMT Europe/London = 2099-12-02 18:00 CET host"],
      ["2099-07-02 17:00 Europe/London", "2099-07-02 16:00:00 UTC", "2099-07-02 16:00 UTC = 2099-07-02 17:00 BST Europe/London = 2099-07-02 18:00 CEST host"],
      ["2099-12-02 17:00 +00:00", "2099-12-02 17:00:00 UTC", "2099-12-02 17:00 UTC = 2099-12-02 17:00 GMT Europe/London = 2099-12-02 18:00 CET host"],
      ['TZ="Europe/London" 2099-12-02 17:00', "2099-12-02 17:00:00 UTC", "2099-12-02 17:00 UTC = 2099-12-02 17:00 GMT Europe/London = 2099-12-02 18:00 CET host"],
    ];
    for (const [until, calendar, shown] of cases) {
      test(`accepts ${until} and schedules the resume in UTC`, async () => {
        const r = await pause(until);
        expect(r.stderr).toBe("");
        expect(r.code).toBe(0);
        expect(r.log).toContain(`systemd-run --user --unit=deploy-freeze-resume-production --on-calendar=${calendar} `);
        expect(r.stdout).toContain(`Resume scheduled for ${shown} (systemd user unit`);
        expect(r.log).toContain(`"lleverage.ai/deploy-freeze-until":"${calendar.replace(" ", "T").replace(":00 UTC", ":00Z")}"`);
      });
    }

    test("a relative day with a zone is accepted", async () => {
      const r = await pause("tomorrow 17:00 UTC");
      expect(r.stderr).toBe("");
      expect(r.code).toBe(0);
      expect(r.log).toMatch(/--on-calendar=\d{4}-\d\d-\d\d 17:00:00 UTC /);
    });

    test("refuses an unknown zone name, a past time and --until on other commands", async () => {
      const unknown = await pause("2099-12-02 17:00 Europe/Nowhere");
      expect(unknown.code).toBe(1);
      expect(unknown.stderr).toContain("error: unknown time zone 'Europe/Nowhere'");
      const past = await pause("2020-01-01 12:00 UTC");
      expect(past.code).toBe(1);
      expect(past.stderr).toContain("error: --until '2020-01-01 12:00 UTC' is in the past (2020-01-01 12:00 UTC = 2020-01-01 12:00 GMT Europe/London = 2020-01-01 13:00 CET host)");
      const other = await run({}, ["status", "--until", "2099-12-02 17:00 UTC"]);
      expect(other.code).toBe(1);
      expect(other.stderr).toContain("error: --until only applies to pause");
      for (const r of [unknown, past, other]) expect(r.log).toBe("");
    });

    test("status shows the scheduled resume in UTC, UK and host time", async () => {
      const r = await run({ FAKE_TIMER: "Thu 2099-12-03 18:00:00 CET" });
      expect(r.code).toBe(0);
      expect(r.stdout).toContain("  resumes at 2099-12-03 17:00 UTC = 2099-12-03 17:00 GMT Europe/London = 2099-12-03 18:00 CET host");
    });
  });
});
