import { lstatSync, readFileSync, statSync, unlinkSync, writeFileSync } from "node:fs";
import { homedir, hostname } from "node:os";
import { basename, join, resolve } from "node:path";

export const DEFAULT_API_URL = "https://hackatime.hackclub.com/api/hackatime/v1";
export const PLUGIN_VERSION = "1.0.1";
export const REQUEST_TIMEOUT_MS = 2000;
export const LOGIN_SHELL_TIMEOUT_MS = 1500;
export const FAILURE_COOLDOWN_MS = 60_000;
const FAILURE_STATE_FILE = "heartbeat-failure.json";
const PROJECT_FILE_MAX_BYTES = 4096;
const PROJECT_NAME_MAX_LENGTH = 255;

export interface HookContext {
  pluginDataDir?: string;
  repoDir?: string;
  threadId?: string;
  rootThreadId?: string;
  exec?: (
    command: string,
    args?: string[],
    options?: { cwd?: string; env?: Record<string, string>; timeoutMs?: number; input?: string },
  ) => Promise<{ exitCode: number; stdout: string; stderr: string; timedOut?: boolean }>;
}

export interface HookEvent {
  tool?: string;
  input?: unknown;
}

export interface WakatimeSettings {
  apiKey?: string;
  apiUrl?: string;
  includeOnlyWithProjectFile?: boolean;
}

export interface HackatimeConfig {
  apiKey: string;
  apiUrl: string;
  includeOnlyWithProjectFile: boolean;
}

export interface Heartbeat {
  ai_session?: string;
  branch?: string;
  category: string;
  editor: string;
  entity: string;
  is_write?: boolean;
  machine: string;
  operating_system: string;
  project?: string;
  time: number;
  type: string;
  user_agent: string;
}

type FetchLike = (
  url: string,
  init: {
    method: string;
    headers: Record<string, string>;
    body: string;
    signal?: AbortSignal;
  },
) => Promise<{ ok: boolean; status: number }>;

export interface ReportDeps {
  cfgPath?: string;
  env?: Record<string, string | undefined>;
  fetch?: FetchLike;
  now?: number;
  readLoginShellEnv?: (ctx: HookContext) => Promise<WakatimeSettings>;
}

function isRecord(value: unknown): value is Record<string, unknown> {
  return typeof value === "object" && value !== null && !Array.isArray(value);
}

function unquote(value: string): string {
  if (value.length >= 2 && ((value.startsWith('"') && value.endsWith('"')) || (value.startsWith("'") && value.endsWith("'")))) {
    return value.slice(1, -1);
  }
  return value;
}

export function parseWakatimeConfig(text: string): WakatimeSettings {
  const settings: Record<string, string> = {};
  let section = "";

  for (const rawLine of text.split(/\r?\n/)) {
    const line = rawLine.trim();
    if (!line || line.startsWith("#") || line.startsWith(";")) continue;

    const sectionMatch = line.match(/^\[([^\]]+)\]$/);
    if (sectionMatch) {
      section = sectionMatch[1].trim().toLowerCase();
      continue;
    }
    if (section !== "settings") continue;

    const separator = line.indexOf("=");
    if (separator < 0) continue;

    const key = line.slice(0, separator).trim().toLowerCase();
    const value = unquote(line.slice(separator + 1).trim());
    settings[key] = value;
  }

  return {
    apiKey: settings.api_key || undefined,
    apiUrl: settings.api_url || undefined,
    includeOnlyWithProjectFile: settings.include_only_with_project_file?.toLowerCase() === "true",
  };
}

export function readWakatimeConfig(path = join(homedir(), ".wakatime.cfg")): WakatimeSettings {
  try {
    return parseWakatimeConfig(readFileSync(path, "utf8"));
  } catch {
    return {};
  }
}

export async function readLoginShellEnv(ctx: HookContext): Promise<WakatimeSettings> {
  if (!ctx.exec) return {};

  try {
    const result = await ctx.exec(
      "bash",
      ["-lc", 'printf "%s\\n%s" "${HACKATIME_API_KEY:-}" "${HACKATIME_API_URL:-}"'],
      { timeoutMs: LOGIN_SHELL_TIMEOUT_MS },
    );
    if (result.exitCode !== 0) return {};

    const [apiKey, apiUrl] = result.stdout.split("\n");
    return {
      apiKey: apiKey?.trim() || undefined,
      apiUrl: apiUrl?.trim() || undefined,
    };
  } catch {
    return {};
  }
}

export async function resolveConfig(ctx: HookContext, deps: ReportDeps = {}): Promise<HackatimeConfig | null> {
  const env = deps.env ?? process.env;
  const file = readWakatimeConfig(deps.cfgPath);

  let apiKey = env.HACKATIME_API_KEY || file.apiKey;
  let apiUrl = env.HACKATIME_API_URL || file.apiUrl;

  if (!apiKey) {
    const shellEnv = await (deps.readLoginShellEnv ?? readLoginShellEnv)(ctx);
    apiKey = shellEnv.apiKey || apiKey;
    apiUrl = shellEnv.apiUrl || apiUrl;
  }

  if (!apiKey) return null;

  return {
    apiKey,
    apiUrl: (apiUrl || DEFAULT_API_URL).replace(/\/+$/, ""),
    includeOnlyWithProjectFile: file.includeOnlyWithProjectFile ?? false,
  };
}

export function projectFile(repoDir?: string): string | undefined {
  if (!repoDir) return undefined;
  return join(repoDir, ".wakatime-project");
}

function regularFile(file: string): boolean {
  try {
    return lstatSync(file).isFile();
  } catch {
    return false;
  }
}

export function hasProjectFile(repoDir?: string): boolean {
  const file = projectFile(repoDir);
  return file ? regularFile(file) : false;
}

export function resolveProject(repoDir?: string): string | undefined {
  if (!repoDir) return undefined;

  const file = projectFile(repoDir);
  if (file) {
    try {
      const stat = lstatSync(file);
      if (stat.isFile() && stat.size <= PROJECT_FILE_MAX_BYTES) {
        const name = readFileSync(file, "utf8").split(/\r?\n/)[0]?.trim();
        if (name) return name.slice(0, PROJECT_NAME_MAX_LENGTH);
      }
    } catch {
      // Fall through to the repository folder name.
    }
  }

  const name = basename(repoDir.replace(/[\\/]+$/, ""));
  return name || undefined;
}

export function readBranch(repoDir?: string): string | undefined {
  if (!repoDir) return undefined;

  try {
    let gitDir = join(repoDir, ".git");
    if (statSync(gitDir).isFile()) {
      const pointer = readFileSync(gitDir, "utf8").trim();
      if (!pointer.startsWith("gitdir:")) return undefined;
      gitDir = resolve(repoDir, pointer.slice("gitdir:".length).trim());
    }

    const head = readFileSync(join(gitDir, "HEAD"), "utf8").trim();
    return head.startsWith("ref: refs/heads/") ? head.slice("ref: refs/heads/".length) : undefined;
  } catch {
    return undefined;
  }
}

function filePathForTool(tool: string | undefined, input: Record<string, unknown>): string | undefined {
  if (!tool) return undefined;

  if (tool === "edit" || tool === "write" || tool === "read") {
    return typeof input.filePath === "string" && input.filePath ? input.filePath : undefined;
  }

  if (tool === "apply_patch" && Array.isArray(input.filePaths)) {
    return input.filePaths.find((path): path is string => typeof path === "string" && path.length > 0);
  }

  return undefined;
}

function operatingSystem(): string {
  if (process.platform === "darwin") return "macos";
  if (process.platform === "win32") return "windows";
  return process.platform;
}

function platformToken(): string {
  const os = process.platform === "win32" ? "windows-11" : process.platform;
  const arch = process.arch === "x64" ? "x86_64" : process.arch;
  return `${os}-${arch}`;
}

export function buildHeartbeat(event: HookEvent, ctx: HookContext, now = Date.now()): Heartbeat {
  const input = isRecord(event.input) ? event.input : {};
  const filePath = filePathForTool(event.tool, input);
  const isFile = Boolean(filePath);

  return {
    ai_session: ctx.rootThreadId || ctx.threadId || undefined,
    branch: readBranch(ctx.repoDir),
    category: "ai coding",
    editor: "capy",
    entity: filePath ?? "Capy",
    is_write: isFile ? event.tool !== "read" : undefined,
    machine: hostname(),
    operating_system: operatingSystem(),
    project: resolveProject(ctx.repoDir),
    time: Math.floor(now / 1000),
    type: isFile ? "file" : "app",
    user_agent: `wakatime/1.0.0 (${platformToken()}) node/${process.versions.node} capy/${PLUGIN_VERSION}`,
  };
}

function failureStatePath(ctx: HookContext): string | undefined {
  return ctx.pluginDataDir ? join(ctx.pluginDataDir, FAILURE_STATE_FILE) : undefined;
}

function coolingDown(ctx: HookContext, now: number): boolean {
  const path = failureStatePath(ctx);
  if (!path) return false;

  try {
    const state = JSON.parse(readFileSync(path, "utf8"));
    return typeof state?.until === "number" && state.until > now;
  } catch {
    return false;
  }
}

function recordFailure(ctx: HookContext, now: number): void {
  const path = failureStatePath(ctx);
  if (!path) return;

  try {
    writeFileSync(path, JSON.stringify({ until: now + FAILURE_COOLDOWN_MS }));
  } catch {
    // Tracking must not fail if the state file cannot be written.
  }
}

function clearFailure(ctx: HookContext): void {
  const path = failureStatePath(ctx);
  if (!path) return;

  try {
    unlinkSync(path);
  } catch {
    // Missing state file is fine.
  }
}

export async function reportHeartbeat(event: HookEvent, ctx: HookContext, deps: ReportDeps = {}): Promise<boolean> {
  const now = deps.now ?? Date.now();
  if (coolingDown(ctx, now)) return false;

  const config = await resolveConfig(ctx, deps);
  if (!config) return false;
  if (config.includeOnlyWithProjectFile && !hasProjectFile(ctx.repoDir)) return false;

  const heartbeat = buildHeartbeat(event, ctx, now);
  const fetchImpl = deps.fetch ?? (fetch as unknown as FetchLike);

  try {
    const response = await fetchImpl(`${config.apiUrl}/users/current/heartbeats`, {
      method: "POST",
      headers: {
        Authorization: `Bearer ${config.apiKey}`,
        "Content-Type": "application/json",
        "User-Agent": `capy-hackatime/${PLUGIN_VERSION}`,
      },
      body: JSON.stringify(heartbeat),
      signal: AbortSignal.timeout(REQUEST_TIMEOUT_MS),
    });

    if (!response.ok) {
      recordFailure(ctx, now);
      console.warn(`hackatime: heartbeat failed with status ${response.status}`);
      return false;
    }

    clearFailure(ctx);
    return true;
  } catch (error) {
    recordFailure(ctx, now);
    const message = error instanceof Error ? error.message : String(error);
    console.warn(`hackatime: heartbeat failed: ${message}`);
    return false;
  }
}
