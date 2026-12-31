/**
 * Starts an ephemeral, auth-enabled mahresources server with this repository's
 * plugin copied into its plugin directory, and gives specs logged-in API
 * clients for an administrator and an editor.
 *
 * Environment:
 *   MAHRESOURCES_BIN   path of a built mahresources binary (required)
 *   MAHRESOURCES_CWD   directory the server runs in (it reads templates and public/
 *                      relative to it); defaults to the binary's own directory
 *   FH_TEST_PG_CONTAINER  optional name of a running postgres docker container
 *                      (user postgres, password from FH_TEST_PG_PASSWORD, default
 *                      "pw"; port from FH_TEST_PG_PORT, default 5432 on
 *                      127.0.0.1). Each hub then gets its own fresh database
 *                      there, and runs on Postgres instead of ephemeral SQLite.
 *   FH_TEST_PG_DSN     optional DSN of one empty Postgres database, for a run of
 *                      a single spec file without docker (the database is not
 *                      reset between hubs)
 *   FH_TEST_KEEP_LOGS  set to keep the server log directory after a run
 */
import { spawn, execFileSync, ChildProcess } from 'child_process';
import * as fs from 'fs';
import * as net from 'net';
import * as os from 'os';
import * as path from 'path';
import { request as pwRequest, APIRequestContext, APIResponse } from '@playwright/test';

export const REPO_ROOT = path.resolve(__dirname, '../..');
export const PLUGIN_NAME = 'family-hub';

export const ADMIN = { username: 'admin', password: 'adminpw1' };
export const EDITOR = { username: 'sam_editor', password: 'editorpw1', displayName: 'Sam Example' };

export function binaryPath(): string {
  const bin = process.env.MAHRESOURCES_BIN;
  if (!bin) {
    throw new Error('MAHRESOURCES_BIN must point at a built mahresources binary');
  }
  if (!fs.existsSync(bin)) {
    throw new Error(`MAHRESOURCES_BIN does not exist: ${bin}`);
  }
  return path.resolve(bin);
}

export async function freePort(): Promise<number> {
  return new Promise((resolve, reject) => {
    const server = net.createServer();
    server.listen(0, '127.0.0.1', () => {
      const addr = server.address();
      if (addr && typeof addr !== 'string') {
        const port = addr.port;
        server.close(() => resolve(port));
      } else {
        reject(new Error('could not get a port'));
      }
    });
    server.on('error', reject);
  });
}

async function waitForPort(port: number, timeoutMs = 60_000): Promise<void> {
  const start = Date.now();
  while (Date.now() - start < timeoutMs) {
    const ready = await new Promise<boolean>((resolve) => {
      const socket = net.createConnection({ host: '127.0.0.1', port }, () => {
        socket.end();
        resolve(true);
      });
      socket.once('error', () => {
        socket.destroy();
        resolve(false);
      });
    });
    if (ready) return;
    await new Promise((r) => setTimeout(r, 200));
  }
  throw new Error(`server on port ${port} did not start within ${timeoutMs} ms`);
}

/** A logged-in API client. Cookie sessions need the CSRF header on writes. */
export class Client {
  constructor(
    readonly ctx: APIRequestContext,
    readonly csrf: string,
    readonly username: string,
  ) {}

  get(url: string, params?: Record<string, string | number>): Promise<APIResponse> {
    return this.ctx.get(url, { params, headers: { Accept: 'application/json' } });
  }

  postJSON(url: string, data: unknown, params?: Record<string, string | number>): Promise<APIResponse> {
    return this.ctx.post(url, { data, params, headers: { 'X-CSRF-Token': this.csrf, Accept: 'application/json' } });
  }

  postForm(url: string, form: Record<string, string | number | boolean>, params?: Record<string, string | number>): Promise<APIResponse> {
    return this.ctx.post(url, { form, params, headers: { 'X-CSRF-Token': this.csrf, Accept: 'application/json' } });
  }

  /** Runs a call and returns its status and decoded JSON body (or text). */
  static async read(res: APIResponse): Promise<{ status: number; body: any }> {
    const text = await res.text();
    let body: any = text;
    try {
      body = JSON.parse(text);
    } catch {
      /* keep the text */
    }
    return { status: res.status(), body };
  }
}

export interface Hub {
  baseURL: string;
  shareURL: string;
  port: number;
  sharePort: number;
  admin: Client;
  editor: Client;
  /** Directory handed to -plugin-path. */
  pluginRoot: string;
  logFile: string;
  stop(): Promise<void>;
}

export interface StartOptions {
  /** Install the repository's plugin.lua into the plugin directory. Default true. */
  installPlugin?: boolean;
  /** Lets the installed copy fetch pages from this machine, where the host refuses private addresses (see fixtures/ai.ts). */
  pagesFromHere?: boolean;
  /** Extra server flags. */
  args?: string[];
  /** Extra server environment. */
  env?: Record<string, string>;
}

async function login(baseURL: string, username: string, password: string): Promise<Client> {
  const ctx = await pwRequest.newContext({ baseURL });
  const res = await ctx.post('/v1/auth/login', { data: { username, password } });
  if (!res.ok()) throw new Error(`login as ${username} failed: ${res.status()} ${await res.text()}`);
  const me = await (await ctx.get('/v1/auth/me')).json();
  if (!me.csrfToken) throw new Error('no csrf token from /v1/auth/me');
  return new Client(ctx, me.csrfToken as string, username);
}

/** Copies plugin.lua (and public/, when present) into <root>/family-hub. */
export function installPlugin(pluginRoot: string, pagesFromHere = false): void {
  const dest = path.join(pluginRoot, PLUGIN_NAME);
  fs.mkdirSync(dest, { recursive: true });
  let lua = fs.readFileSync(path.join(REPO_ROOT, 'plugin.lua'), 'utf8');
  if (pagesFromHere) {
    const allowed = lua.replace(/^( +)optional_capabilities = .*$/m, '$&\n$1network = { "127.0.0.1" }, allow_private_hosts = true,');
    if (allowed === lua) throw new Error('the manifest has no line for the optional capabilities');
    lua = allowed;
  }
  fs.writeFileSync(path.join(dest, 'plugin.lua'), lua);
  const pub = path.join(REPO_ROOT, 'public');
  if (fs.existsSync(pub)) fs.cpSync(pub, path.join(dest, 'public'), { recursive: true });
}

/** A fresh Postgres database for one hub, or undefined when running on SQLite. */
function postgresTarget(): { dsn: string; drop: () => void } | undefined {
  const container = process.env.FH_TEST_PG_CONTAINER;
  if (container) {
    const name = `fh_${Date.now()}_${Math.floor(Math.random() * 1e6)}`;
    execFileSync('docker', ['exec', container, 'psql', '-U', 'postgres', '-c', `CREATE DATABASE ${name}`], { stdio: 'pipe' });
    const password = process.env.FH_TEST_PG_PASSWORD ?? 'pw';
    const port = process.env.FH_TEST_PG_PORT ?? '5432';
    return {
      dsn: `postgres://postgres:${password}@127.0.0.1:${port}/${name}?sslmode=disable`,
      drop: () => {
        try {
          execFileSync('docker', ['exec', container, 'psql', '-U', 'postgres', '-c', `DROP DATABASE IF EXISTS ${name} WITH (FORCE)`], { stdio: 'pipe' });
        } catch {
          /* best effort */
        }
      },
    };
  }
  if (process.env.FH_TEST_PG_DSN) return { dsn: process.env.FH_TEST_PG_DSN, drop: () => undefined };
  return undefined;
}

export async function startHub(opts: StartOptions = {}): Promise<Hub> {
  const bin = binaryPath();
  const work = fs.mkdtempSync(path.join(os.tmpdir(), 'fh-hub-'));
  const pluginRoot = path.join(work, 'plugins');
  fs.mkdirSync(pluginRoot, { recursive: true });
  if (opts.installPlugin !== false) installPlugin(pluginRoot, opts.pagesFromHere);

  const port = await freePort();
  const sharePort = await freePort();
  const baseURL = `http://127.0.0.1:${port}`;
  const shareURL = `http://127.0.0.1:${sharePort}`;
  const pg = postgresTarget();
  const pgDsn = pg?.dsn;

  const common = [
    `-bind-address=127.0.0.1:${port}`,
    `-share-port=${sharePort}`,
    '-share-bind-address=127.0.0.1',
    `-share-public-url=${shareURL}`,
    '-hash-worker-disabled',
    '-thumb-worker-disabled',
    '-skip-version-migration',
    `-plugin-path=${pluginRoot}`,
    '-auth',
    `-create-admin-user=${ADMIN.username}`,
    `-create-admin-password=${ADMIN.password}`,
  ];
  // Not fewer connections: with two the host can block itself for good, when an op holds one and
  // asks for a second that a preview holds, which waits for the op. A real server has no limit.
  const storage = pgDsn
    ? ['-db-type=POSTGRES', `-db-dsn=${pgDsn}`, `-db-readonly-dsn=${pgDsn}`, '-memory-fs']
    : ['-ephemeral', '-max-db-connections=6'];
  const args = [...storage, ...common, ...(opts.args ?? [])];

  const logFile = path.join(work, 'server.log');
  const logFd = fs.openSync(logFile, 'w');
  const env: NodeJS.ProcessEnv = {
    ...process.env,
    // The sandbox PATH keeps a developer's stale entries out of plugin commands.
    PATH: '/usr/bin:/bin',
    // The seeded dates and the day-boundary specs are written against UTC.
    TZ: 'UTC',
    FILE_ALT_COUNT: '0',
    JOB_MIGRATION_WRITERS_DRAINED: '1',
    JOB_REPLAY_KEY: 'ZmFtaWx5LWh1Yi1maXh0dXJlLWtleS0zMmJ5dGVzISE=',
    HTTPS_PROXY: 'http://127.0.0.1:9',
    HTTP_PROXY: 'http://127.0.0.1:9',
    NO_PROXY: 'localhost,127.0.0.1,::1',
    ...opts.env,
  };
  const proc: ChildProcess = spawn(bin, ['-job-migration-writers-drained', ...args], {
    // The binary reads its templates relative to its own directory.
    cwd: process.env.MAHRESOURCES_CWD ?? path.dirname(bin),
    env,
    stdio: ['ignore', logFd, logFd],
  });
  let exited = false;
  proc.on('exit', () => {
    exited = true;
  });

  try {
    await waitForPort(port);
    if (exited) throw new Error(`server exited early; see ${logFile}`);
    const admin = await login(baseURL, ADMIN.username, ADMIN.password);
    const created = await admin.postJSON('/v1/users', {
      username: EDITOR.username,
      displayName: EDITOR.displayName,
      password: EDITOR.password,
      role: 'editor',
    });
    if (!created.ok()) throw new Error(`creating the editor failed: ${created.status()} ${await created.text()}`);
    const editor = await login(baseURL, EDITOR.username, EDITOR.password);

    return {
      baseURL,
      shareURL,
      port,
      sharePort,
      admin,
      editor,
      pluginRoot,
      logFile,
      async stop() {
        await admin.ctx.dispose();
        await editor.ctx.dispose();
        if (!exited) {
          proc.kill('SIGTERM');
          await new Promise<void>((resolve) => {
            const t = setTimeout(() => {
              proc.kill('SIGKILL');
              resolve();
            }, 5000);
            proc.once('exit', () => {
              clearTimeout(t);
              resolve();
            });
          });
        }
        fs.closeSync(logFd);
        pg?.drop();
        if (!process.env.FH_TEST_KEEP_LOGS) fs.rmSync(work, { recursive: true, force: true });
      },
    };
  } catch (err) {
    proc.kill('SIGKILL');
    fs.closeSync(logFd);
    pg?.drop();
    throw new Error(`${err}\n--- server log (${logFile}) ---\n${fs.existsSync(logFile) ? fs.readFileSync(logFile, 'utf8').slice(-4000) : ''}`);
  }
}

/** Enables the plugin as the administrator. */
export async function enablePlugin(hub: Hub): Promise<void> {
  const res = await hub.admin.postForm('/v1/plugin/enable', { name: PLUGIN_NAME });
  if (!res.ok()) throw new Error(`enabling ${PLUGIN_NAME} failed: ${res.status()} ${await res.text()}`);
}

export const api = (rest: string) => `/v1/plugins/${PLUGIN_NAME}/${rest}`;

export interface SetupOutcome {
  status: number;
  body: any;
}

export async function runSetup(client: Client): Promise<SetupOutcome> {
  return Client.read(await client.postJSON(api('api/setup'), {}));
}

export async function runReset(client: Client, includeSchemas = false): Promise<SetupOutcome> {
  return Client.read(await client.postJSON(api('api/reset'), { include_schemas: includeSchemas }));
}

export async function pluginStatus(client: Client): Promise<any> {
  const out = await Client.read(await client.get(api('api/status')));
  if (out.status !== 200) throw new Error(`status endpoint answered ${out.status}: ${JSON.stringify(out.body)}`);
  return out.body;
}

/**
 * True when the host binary has the Lua APIs the plugin needs. Specs that need a
 * full setup skip themselves when it is false; the old-host spec runs instead.
 */
export async function hostSupportsPlugin(hub: Hub): Promise<boolean> {
  const status = await pluginStatus(hub.admin);
  return status.host_ok === true;
}

/** Lists a taxonomy through the REST API (first 200 rows). */
export async function listAll(client: Client, route: string): Promise<any[]> {
  const out = await Client.read(await client.get(route, { MaxResults: 200 }));
  if (out.status !== 200 || !Array.isArray(out.body)) {
    throw new Error(`${route} answered ${out.status}: ${JSON.stringify(out.body).slice(0, 300)}`);
  }
  return out.body;
}
