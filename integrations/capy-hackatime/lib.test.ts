import assert from "node:assert/strict";
import { spawn } from "node:child_process";
import { existsSync, mkdirSync, mkdtempSync, readFileSync, rmSync, symlinkSync, unlinkSync, writeFileSync } from "node:fs";
import { createServer } from "node:http";
import { tmpdir } from "node:os";
import { join } from "node:path";
import test from "node:test";
import {
  FAILURE_COOLDOWN_MS,
  HEARTBEAT_DAEMON_SOURCE,
  HEARTBEAT_INTERVAL_MS,
  PLUGIN_VERSION,
  REQUEST_TIMEOUT_MS,
  buildHeartbeat,
  ensurePeriodicHeartbeat,
  parseWakatimeConfig,
  readBranch,
  readLoginShellEnv,
  readWakatimeConfig,
  reportHeartbeat,
  resolveConfig,
  resolveProject,
  stopPeriodicHeartbeat,
} from "./lib.ts";

function tempDir(t: test.TestContext): string {
  const dir = mkdtempSync(join(tmpdir(), "capy-hackatime-"));
  t.after(() => rmSync(dir, { recursive: true, force: true }));
  return dir;
}

function makeRepo(dir: string, projectName?: string): string {
  mkdirSync(join(dir, ".git"), { recursive: true });
  writeFileSync(join(dir, ".git", "HEAD"), "ref: refs/heads/feature/capy\n");
  if (projectName !== undefined) writeFileSync(join(dir, ".wakatime-project"), `${projectName}\n`);
  return dir;
}

test("parseWakatimeConfig reads only the settings section", () => {
  const parsed = parseWakatimeConfig([
    "[settings]",
    'api_key = "abc123"',
    "api_url = https://hackatime.hackclub.com/api/hackatime/v1",
    "include_only_with_project_file = true",
    "[other]",
    "api_key = nope",
  ].join("\n"));

  assert.equal(parsed.apiKey, "abc123");
  assert.equal(parsed.apiUrl, "https://hackatime.hackclub.com/api/hackatime/v1");
  assert.equal(parsed.includeOnlyWithProjectFile, true);
});

test("readWakatimeConfig returns an empty object when the file is missing", (t) => {
  const tmp = tempDir(t);
  assert.deepEqual(readWakatimeConfig(join(tmp, "missing.cfg")), {});
});

test("resolveConfig prefers env, then config, then the login shell", async (t) => {
  const tmp = tempDir(t);
  const cfgPath = join(tmp, "wakatime.cfg");
  writeFileSync(cfgPath, "[settings]\napi_key = file-key\napi_url = https://file.test/api/hackatime/v1\n");

  const env = await resolveConfig({}, {
    env: { HACKATIME_API_KEY: "env-key", HACKATIME_API_URL: "https://env.test/api/hackatime/v1" },
    cfgPath,
    readLoginShellEnv: async () => ({ apiKey: "shell-key" }),
  });
  assert.equal(env?.apiKey, "env-key");
  assert.equal(env?.apiUrl, "https://env.test/api/hackatime/v1");

  const file = await resolveConfig({}, {
    env: {},
    cfgPath,
    readLoginShellEnv: async () => ({ apiKey: "shell-key" }),
  });
  assert.equal(file?.apiKey, "file-key");
  assert.equal(file?.apiUrl, "https://file.test/api/hackatime/v1");

  const shell = await resolveConfig({}, {
    env: {},
    cfgPath: join(tmp, "missing.cfg"),
    readLoginShellEnv: async () => ({ apiKey: "shell-key" }),
  });
  assert.equal(shell?.apiKey, "shell-key");
  assert.equal(shell?.apiUrl, "https://hackatime.hackclub.com/api/hackatime/v1");

  const missing = await resolveConfig({}, {
    env: {},
    cfgPath: join(tmp, "missing.cfg"),
    readLoginShellEnv: async () => ({}),
  });
  assert.equal(missing, null);
});

test("readLoginShellEnv reads HACKATIME variables through a login shell", async () => {
  const result = await readLoginShellEnv({
    exec: async (command, args) => {
      assert.equal(command, "bash");
      assert.equal(args?.[0], "-lc");
      return { exitCode: 0, stdout: "shell-key\nhttps://shell.test/api/hackatime/v1", stderr: "" };
    },
  });
  assert.deepEqual(result, { apiKey: "shell-key", apiUrl: "https://shell.test/api/hackatime/v1" });

  assert.deepEqual(await readLoginShellEnv({ exec: async () => ({ exitCode: 1, stdout: "", stderr: "" }) }), {});
  assert.deepEqual(await readLoginShellEnv({}), {});
});

test("buildHeartbeat records file tools, app tools, project and branch", (t) => {
  const repo = makeRepo(join(tempDir(t), "repo"), "hackatime");
  const ctx = { repoDir: repo, threadId: "thread-1", rootThreadId: "thread-root" };
  const now = 1700000000000;

  const edit = buildHeartbeat({ tool: "edit", input: { filePath: "/workspace/hackatime/app/models/heartbeat.rb" } }, ctx, now);
  assert.equal(edit.editor, "capy");
  assert.equal(edit.category, "ai coding");
  assert.equal(edit.entity, "/workspace/hackatime/app/models/heartbeat.rb");
  assert.equal(edit.type, "file");
  assert.equal(edit.is_write, true);
  assert.equal(edit.project, "hackatime");
  assert.equal(edit.branch, "feature/capy");
  assert.equal(edit.ai_session, "thread-root");
  assert.equal(edit.time, 1700000000);
  assert.match(edit.user_agent, new RegExp(`^wakatime/1\\.0\\.0 \\([^)]+\\) node/[\\d.]+ capy/${PLUGIN_VERSION.replaceAll(".", "\\.")}$`));

  const read = buildHeartbeat({ tool: "read", input: { filePath: "/workspace/hackatime/README.md" } }, ctx, now);
  assert.equal(read.is_write, false);

  const patch = buildHeartbeat({ tool: "apply_patch", input: { filePaths: ["/workspace/hackatime/a.rb", "/workspace/hackatime/b.rb"] } }, ctx, now);
  assert.equal(patch.entity, "/workspace/hackatime/a.rb");
  assert.equal(patch.is_write, true);

  const bash = buildHeartbeat({ tool: "bash", input: { command: "export SECRET=should-not-leak" } }, ctx, now);
  assert.equal(bash.entity, "Capy");
  assert.equal(bash.type, "app");
  assert.equal(bash.is_write, undefined);
  assert.ok(!JSON.stringify(bash).includes("SECRET"));
});

test("resolveProject ignores symlinked project files", (t) => {
  const tmp = tempDir(t);
  const repo = makeRepo(join(tmp, "repo"));
  const secret = join(tmp, "secret.txt");
  writeFileSync(secret, "private-token\n");

  try {
    symlinkSync(secret, join(repo, ".wakatime-project"), "file");
  } catch {
    assert.equal(resolveProject(repo), "repo");
    return;
  }

  assert.equal(resolveProject(repo), "repo");
});

test("readBranch reads the current branch", (t) => {
  const repo = makeRepo(join(tempDir(t), "repo"));
  assert.equal(readBranch(repo), "feature/capy");
  assert.equal(readBranch(join(tempDir(t), "missing")), undefined);
});

test("reportHeartbeat sends a heartbeat and clears failure state", async (t) => {
  const tmp = tempDir(t);
  const repo = makeRepo(join(tmp, "repo"), "hackatime");
  const pluginDataDir = join(tmp, "plugin-data");
  mkdirSync(pluginDataDir);
  const ctx = { repoDir: repo, pluginDataDir, threadId: "thread-1" };
  const requests: { url: string; headers: Record<string, string>; body: any }[] = [];

  const sent = await reportHeartbeat(
    { tool: "write", input: { filePath: "/workspace/hackatime/new.rb" } },
    ctx,
    {
      env: { HACKATIME_API_KEY: "env-key", HACKATIME_API_URL: "https://hackatime.test/api/hackatime/v1/" },
      cfgPath: join(tmp, "missing.cfg"),
      readLoginShellEnv: async () => ({}),
      fetch: async (url, init) => {
        requests.push({ url, headers: init.headers, body: JSON.parse(init.body) });
        return { ok: true, status: 202 };
      },
      now: 1700000000000,
    },
  );

  assert.equal(sent, true);
  assert.equal(requests.length, 1);
  assert.equal(requests[0].url, "https://hackatime.test/api/hackatime/v1/users/current/heartbeats");
  assert.equal(requests[0].headers.Authorization, "Bearer env-key");
  assert.equal(requests[0].headers["Content-Type"], "application/json");
  assert.equal(requests[0].body.editor, "capy");
  assert.equal(requests[0].body.category, "ai coding");
  assert.equal(requests[0].body.entity, "/workspace/hackatime/new.rb");
});

test("reportHeartbeat respects include_only_with_project_file", async (t) => {
  const tmp = tempDir(t);
  const repo = makeRepo(join(tmp, "repo"));
  const cfgPath = join(tmp, "include-only.cfg");
  writeFileSync(cfgPath, "[settings]\napi_key = file-key\ninclude_only_with_project_file = true\n");
  let calls = 0;

  const skipped = await reportHeartbeat(
    { tool: "edit", input: { filePath: "/workspace/repo/a.rb" } },
    { repoDir: repo },
    {
      env: {},
      cfgPath,
      readLoginShellEnv: async () => ({}),
      fetch: async () => {
        calls += 1;
        return { ok: true, status: 202 };
      },
    },
  );

  assert.equal(skipped, false);
  assert.equal(calls, 0);
});

test("reportHeartbeat backs off after a failure and retries after the cooldown", async (t) => {
  const tmp = tempDir(t);
  const repo = makeRepo(join(tmp, "repo"), "hackatime");
  const pluginDataDir = join(tmp, "plugin-data");
  mkdirSync(pluginDataDir);
  const ctx = { repoDir: repo, pluginDataDir };
  let calls = 0;
  const failingFetch = async () => {
    calls += 1;
    return { ok: false, status: 503 };
  };
  const base = 1700000000000;
  const deps = {
    env: { HACKATIME_API_KEY: "env-key", HACKATIME_API_URL: "https://hackatime.test/api/hackatime/v1" },
    cfgPath: join(tmp, "missing.cfg"),
    readLoginShellEnv: async () => ({}),
    fetch: failingFetch,
  };

  assert.equal(await reportHeartbeat({ tool: "edit", input: { filePath: "/workspace/hackatime/a.rb" } }, ctx, { ...deps, now: base }), false);
  assert.equal(calls, 1);
  assert.equal(await reportHeartbeat({ tool: "edit", input: { filePath: "/workspace/hackatime/b.rb" } }, ctx, { ...deps, now: base + 1000 }), false);
  assert.equal(calls, 1);

  assert.equal(await reportHeartbeat({ tool: "edit", input: { filePath: "/workspace/hackatime/c.rb" } }, ctx, { ...deps, now: base + FAILURE_COOLDOWN_MS + 1 }), false);
  assert.equal(calls, 2);

  let recoveredCalls = 0;
  const recoveredDeps = {
    ...deps,
    fetch: async () => {
      recoveredCalls += 1;
      return { ok: true, status: 202 };
    },
  };
  assert.equal(await reportHeartbeat({ tool: "edit", input: { filePath: "/workspace/hackatime/d.rb" } }, ctx, { ...recoveredDeps, now: base + 2 * FAILURE_COOLDOWN_MS + 2 }), true);
  assert.equal(recoveredCalls, 1);
  assert.equal(await reportHeartbeat({ tool: "edit", input: { filePath: "/workspace/hackatime/e.rb" } }, ctx, { ...recoveredDeps, now: base + 2 * FAILURE_COOLDOWN_MS + 3 }), true);
  assert.equal(recoveredCalls, 2);
});

test("reportHeartbeat backs off after a network error", async (t) => {
  const tmp = tempDir(t);
  const repo = makeRepo(join(tmp, "repo"), "hackatime");
  const pluginDataDir = join(tmp, "plugin-data");
  mkdirSync(pluginDataDir);
  const ctx = { repoDir: repo, pluginDataDir };
  let calls = 0;

  const sent = await reportHeartbeat(
    { tool: "bash", input: { command: "pwd" } },
    ctx,
    {
      env: { HACKATIME_API_KEY: "env-key" },
      cfgPath: join(tmp, "missing.cfg"),
      readLoginShellEnv: async () => ({}),
      fetch: async () => {
        calls += 1;
        throw new Error("network down");
      },
      now: 1700000000000,
    },
  );

  assert.equal(sent, false);
  assert.equal(calls, 1);

  assert.equal(await reportHeartbeat(
    { tool: "bash", input: { command: "pwd" } },
    ctx,
    {
      env: { HACKATIME_API_KEY: "env-key" },
      cfgPath: join(tmp, "missing.cfg"),
      readLoginShellEnv: async () => ({}),
      fetch: async () => {
        calls += 1;
        return { ok: true, status: 202 };
      },
      now: 1700000000000 + 1000,
    },
  ), false);
  assert.equal(calls, 1);
});

test("request timeout and failure cooldown stay bounded", () => {
  assert.ok(REQUEST_TIMEOUT_MS <= 2000);
  assert.ok(FAILURE_COOLDOWN_MS >= 30_000);
});

test("ensurePeriodicHeartbeat spawns a detached daemon and stop marks it to exit", async (t) => {
  const tmp = tempDir(t);
  const repo = makeRepo(join(tmp, "repo"), "hackatime");
  const pluginDataDir = join(tmp, "plugin-data");
  mkdirSync(pluginDataDir);
  const ctx = { repoDir: repo, pluginDataDir, threadId: "thread-1", rootThreadId: "thread-root" };
  const base = 1700000000000;
  const spawned: { command: string; args: string[]; options: Record<string, unknown> }[] = [];
  const fakeSpawn = ((command: string, args: string[], options: Record<string, unknown>) => {
    spawned.push({ command, args, options });
    return { pid: 4242, on() {}, unref() {} };
  }) as any;
  const config = { apiKey: "env-key", apiUrl: "https://hackatime.test/api/hackatime/v1", includeOnlyWithProjectFile: false };
  const deps = { spawn: fakeSpawn, config, now: base, isAlive: (pid: number) => pid === 4242, nodePath: process.execPath };

  assert.equal(await ensurePeriodicHeartbeat(ctx, false, deps), true);
  assert.equal(spawned.length, 1);
  assert.equal(spawned[0].command, process.execPath);
  assert.equal(spawned[0].options.detached, true);
  assert.equal(spawned[0].options.stdio, "ignore");
  assert.equal(existsSync(spawned[0].args[0]), true);
  assert.equal(existsSync(spawned[0].args[1]), true);
  const daemonConfig = JSON.parse(readFileSync(spawned[0].args[1], "utf8"));
  assert.equal(daemonConfig.apiKey, "env-key");
  assert.equal(daemonConfig.project, "hackatime");
  assert.equal(daemonConfig.branch, "feature/capy");
  assert.equal(daemonConfig.intervalMs, HEARTBEAT_INTERVAL_MS);

  assert.equal(await ensurePeriodicHeartbeat(ctx, true, { ...deps, now: base + 1000 }), true);
  assert.equal(spawned.length, 1);
  const prefix = "heartbeat-" + (await import("node:crypto")).createHash("sha256").update("thread-1").digest("hex").slice(0, 16);
  const leaseFile = join(pluginDataDir, prefix + ".lease.json");
  const stopFile = join(pluginDataDir, prefix + ".stop");
  assert.deepEqual(JSON.parse(readFileSync(leaseFile, "utf8")), { updatedAt: base + 1000, toolActive: true });

  stopPeriodicHeartbeat(ctx, { ...deps, now: base + 2000 });
  assert.equal(existsSync(stopFile), true);
  assert.equal(existsSync(spawned[0].args[1]), false);
});

test("ensurePeriodicHeartbeat stops a running daemon when the project file is removed", async (t) => {
  const tmp = tempDir(t);
  const repo = makeRepo(join(tmp, "repo"), "hackatime");
  const pluginDataDir = join(tmp, "plugin-data");
  mkdirSync(pluginDataDir);
  const ctx = { repoDir: repo, pluginDataDir, threadId: "thread-1" };
  let spawned = 0;
  const fakeSpawn = (() => {
    spawned += 1;
    return { pid: 4242, on() {}, unref() {} };
  }) as any;
  const deps = { spawn: fakeSpawn, now: 1700000000000, isAlive: (pid: number) => pid === 4242 };
  assert.equal(await ensurePeriodicHeartbeat(ctx, false, {
    ...deps,
    config: { apiKey: "key", apiUrl: "https://hackatime.test/api/hackatime/v1", includeOnlyWithProjectFile: false },
  }), true);
  assert.equal(spawned, 1);

  unlinkSync(join(repo, ".wakatime-project"));
  assert.equal(await ensurePeriodicHeartbeat(ctx, false, {
    ...deps,
    config: { apiKey: "key", apiUrl: "https://hackatime.test/api/hackatime/v1", includeOnlyWithProjectFile: true },
  }), false);
  assert.equal(spawned, 1);
  const stopFile = join(pluginDataDir, "heartbeat-" + (await import("node:crypto")).createHash("sha256").update("thread-1").digest("hex").slice(0, 16) + ".stop");
  assert.equal(existsSync(stopFile), true);
});

test("ensurePeriodicHeartbeat skips spawning without config or project file", async (t) => {
  const tmp = tempDir(t);
  const repo = makeRepo(join(tmp, "repo"));
  const pluginDataDir = join(tmp, "plugin-data");
  mkdirSync(pluginDataDir);
  const ctx = { repoDir: repo, pluginDataDir, threadId: "thread-1" };
  let spawned = 0;
  const fakeSpawn = (() => {
    spawned += 1;
    return { pid: 4242, on() {}, unref() {} };
  }) as any;

  assert.equal(await ensurePeriodicHeartbeat(ctx, false, { spawn: fakeSpawn, config: null }), false);
  assert.equal(await ensurePeriodicHeartbeat(ctx, false, {
    spawn: fakeSpawn,
    config: { apiKey: "key", apiUrl: "https://hackatime.test/api/hackatime/v1", includeOnlyWithProjectFile: true },
  }), false);
  assert.equal(spawned, 0);
});

function waitFor(predicate: () => boolean, timeoutMs: number): Promise<void> {
  const started = Date.now();
  return new Promise((resolve, reject) => {
    const check = () => {
      if (predicate()) return resolve();
      if (Date.now() - started > timeoutMs) return reject(new Error("timed out waiting for condition"));
      setTimeout(check, 10);
    };
    check();
  });
}

function waitForExit(child: ReturnType<typeof spawn>, timeoutMs: number): Promise<number | null> {
  return new Promise((resolve, reject) => {
    if (child.exitCode !== null) return resolve(child.exitCode);
    const timer = setTimeout(() => reject(new Error("daemon did not exit")), timeoutMs);
    child.once("exit", (code) => {
      clearTimeout(timer);
      resolve(code);
    });
  });
}

test("heartbeat daemon sends periodic heartbeats and stops on the stop marker", async (t) => {
  const tmp = tempDir(t);
  const heartbeats: any[] = [];
  const server = createServer((req, res) => {
    let body = "";
    req.on("data", (chunk) => (body += chunk));
    req.on("end", () => {
      heartbeats.push({ url: req.url, headers: req.headers, body: JSON.parse(body) });
      res.writeHead(202, { "Content-Type": "application/json" });
      res.end("{}");
    });
  });
  await new Promise<void>((resolve) => server.listen(0, "127.0.0.1", resolve));
  t.after(() => server.close());
  const port = (server.address() as any).port;
  const daemonFile = join(tmp, "heartbeat-daemon.mjs");
  const configFile = join(tmp, "heartbeat.config.json");
  const leaseFile = join(tmp, "heartbeat.lease.json");
  const aliveFile = join(tmp, "heartbeat.alive.json");
  const stopFile = join(tmp, "heartbeat.stop");
  const pidFile = join(tmp, "heartbeat.pid.json");
  writeFileSync(daemonFile, HEARTBEAT_DAEMON_SOURCE);
  writeFileSync(leaseFile, JSON.stringify({ updatedAt: Date.now(), toolActive: false }));
  writeFileSync(configFile, JSON.stringify({
    apiKey: "test-key",
    apiUrl: `http://127.0.0.1:${port}/api/hackatime/v1`,
    aiSession: "thread-root",
    project: "hackatime",
    branch: "feature/capy",
    machine: "test-machine",
    operatingSystem: "linux",
    userAgent: `wakatime/1.0.0 (linux-x86_64) node/${process.versions.node} capy/${PLUGIN_VERSION}`,
    pluginVersion: PLUGIN_VERSION,
    intervalMs: 40,
    leaseMs: 5000,
    toolLeaseMs: 5000,
    leaseFile,
    pidFile,
    aliveFile,
    stopFile,
    token: "token-1",
  }));
  const child = spawn(process.execPath, [daemonFile, configFile], { stdio: "ignore" });
  t.after(() => {
    try {
      child.kill();
    } catch {
      // Already exited.
    }
  });

  await waitFor(() => heartbeats.length >= 2, 3000);
  assert.equal(existsSync(configFile), false);
  const first = heartbeats[0];
  assert.equal(first.url, "/api/hackatime/v1/users/current/heartbeats");
  assert.equal(first.headers.authorization, "Bearer test-key");
  assert.equal(first.body.editor, "capy");
  assert.equal(first.body.category, "ai coding");
  assert.equal(first.body.entity, "Capy");
  assert.equal(first.body.project, "hackatime");
  assert.equal(first.body.branch, "feature/capy");
  assert.equal(first.body.ai_session, "thread-root");
  assert.equal(first.body.type, "app");

  writeFileSync(stopFile, String(Date.now()));
  assert.equal(await waitForExit(child, 3000), 0);
});

test("heartbeat daemon exits when its run lease expires", async (t) => {
  const tmp = tempDir(t);
  const daemonFile = join(tmp, "heartbeat-daemon.mjs");
  const configFile = join(tmp, "heartbeat.config.json");
  const leaseFile = join(tmp, "heartbeat.lease.json");
  const aliveFile = join(tmp, "heartbeat.alive.json");
  const stopFile = join(tmp, "heartbeat.stop");
  const pidFile = join(tmp, "heartbeat.pid.json");
  writeFileSync(daemonFile, HEARTBEAT_DAEMON_SOURCE);
  writeFileSync(leaseFile, JSON.stringify({ updatedAt: Date.now(), toolActive: false }));
  writeFileSync(configFile, JSON.stringify({
    apiKey: "test-key",
    apiUrl: "http://127.0.0.1:9/api/hackatime/v1",
    aiSession: "thread-root",
    project: "hackatime",
    branch: "feature/capy",
    machine: "test-machine",
    operatingSystem: "linux",
    userAgent: "test-agent",
    pluginVersion: PLUGIN_VERSION,
    intervalMs: 40,
    leaseMs: 100,
    toolLeaseMs: 100,
    leaseFile,
    pidFile,
    aliveFile,
    stopFile,
    token: "token-2",
  }));
  const child = spawn(process.execPath, [daemonFile, configFile], { stdio: "ignore" });
  t.after(() => {
    try {
      child.kill();
    } catch {
      // Already exited.
    }
  });
  assert.equal(await waitForExit(child, 3000), 0);
});

test("ensurePeriodicHeartbeat runs a detached daemon that stops cleanly", async (t) => {
  const tmp = tempDir(t);
  const repo = makeRepo(join(tmp, "repo"), "hackatime");
  const pluginDataDir = join(tmp, "plugin-data");
  mkdirSync(pluginDataDir);
  const ctx = { repoDir: repo, pluginDataDir, threadId: "thread-real", rootThreadId: "thread-root" };
  const heartbeats: any[] = [];
  const server = createServer((req, res) => {
    let body = "";
    req.on("data", (chunk) => (body += chunk));
    req.on("end", () => {
      heartbeats.push(JSON.parse(body));
      res.writeHead(202, { "Content-Type": "application/json" });
      res.end("{}");
    });
  });
  await new Promise<void>((resolve) => server.listen(0, "127.0.0.1", resolve));
  t.after(() => {
    stopPeriodicHeartbeat(ctx);
    server.close();
  });
  const port = (server.address() as any).port;
  const started = await ensurePeriodicHeartbeat(ctx, false, {
    config: { apiKey: "test-key", apiUrl: `http://127.0.0.1:${port}/api/hackatime/v1`, includeOnlyWithProjectFile: false },
    intervalMs: 40,
    leaseMs: 5000,
    toolLeaseMs: 5000,
  });
  assert.equal(started, true);
  await waitFor(() => heartbeats.length >= 2, 3000);
  assert.equal(heartbeats[0].project, "hackatime");
  assert.equal(heartbeats[0].editor, "capy");
  assert.equal(heartbeats[0].entity, "Capy");

  stopPeriodicHeartbeat(ctx);
  await new Promise((resolve) => setTimeout(resolve, 150));
  const countAfterStop = heartbeats.length;
  await new Promise((resolve) => setTimeout(resolve, 150));
  assert.equal(heartbeats.length, countAfterStop);
});
