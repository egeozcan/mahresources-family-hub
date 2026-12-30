/**
 * What the specs of reading with an AI share: a provider that answers from this process and counts what
 * reaches it, the settings that point the host at it, recipe pages on this machine, and a way into the
 * host's review window. No spec ever talks to a real provider.
 *
 *   const reading = await startReading();           // hub, provider and setup; undefined on a host without mah.agent
 *   reading.ai.answers({ title: 'Lentil soup' });   // what the next calls get
 *   const { page } = await pageFor(browser, reading.hub, await reader(reading.hub));
 *   ... press a button with "AI" in it ...
 *   await pressSend(page);
 *   expect(reading.ai.requests).toHaveLength(1);
 *
 * The host lets an account send ten requests a minute, so a file with more than that asks with several (`reader`).
 */
import { createServer, type IncomingMessage, type Server, type ServerResponse } from 'http';
import type { AddressInfo } from 'net';
import { expect, request as pwRequest, type FrameLocator, type Page } from '@playwright/test';
import { Client, Hub, PLUGIN_NAME, StartOptions, hostSupportsPlugin, runSetup, pluginStatus, startHub } from './hub';
import type { Tax } from './hub-data';

export interface ProviderRequest {
  model: string;
  messages: Array<{ role: string; content: string | Array<{ type: string; text?: string; image_url?: { url: string } }> }>;
}
type Reply = (request: ProviderRequest, response: ServerResponse) => unknown;

async function listen(server: Server): Promise<string> {
  await new Promise<void>((resolve) => { server.listen(0, '127.0.0.1', resolve); });
  return `http://127.0.0.1:${(server.address() as AddressInfo).port}`;
}
async function close(server: Server): Promise<void> {
  server.closeAllConnections();
  await new Promise((resolve) => { server.close(resolve); });
}

/** Speaks Chat Completions, as the host's "custom" provider does. */
export class FakeAI {
  readonly requests: ProviderRequest[] = [];
  reply: Reply = () => '{}';
  baseURL = '';
  private server!: Server;

  static async start(): Promise<FakeAI> {
    const ai = new FakeAI();
    ai.server = createServer(async (incoming: IncomingMessage, response) => {
      let body = '';
      for await (const piece of incoming) body += piece;
      const request = JSON.parse(body) as ProviderRequest;
      ai.requests.push(request);
      const content = await ai.reply(request, response);
      if (response.headersSent || response.destroyed) return;
      response.setHeader('Content-Type', 'application/json');
      response.end(JSON.stringify({
        choices: [{ message: { role: 'assistant', content: typeof content === 'string' ? content : JSON.stringify(content) }, finish_reason: 'stop' }],
        usage: { prompt_tokens: 100, completion_tokens: 50 },
      }));
    });
    ai.baseURL = `${await listen(ai.server)}/v1`;
    return ai;
  }

  /** Every call from now on gets this answer; several are given one after the other, the last one again and again. */
  answers(...replies: unknown[]): void {
    let at = 0;
    this.reply = () => replies[Math.min(at++, replies.length - 1)];
  }

  /** Holds each call until the returned function is called with its answer. */
  hold(): (reply: unknown) => void {
    let release!: (reply: unknown) => void;
    const answer = new Promise((resolve) => { release = resolve; });
    this.reply = () => answer;
    return release;
  }

  /** The words of everything in one request, instructions and schema included. */
  text(at = -1): string {
    return this.requests.at(at)!.messages
      .flatMap(({ content }) => (typeof content === 'string' ? [content] : content.map((part) => part.text ?? '')))
      .join('\n');
  }

  /** How many pictures went along with one request. */
  pictures(at = -1): number {
    return this.requests.at(at)!.messages.flatMap(({ content }) => (typeof content === 'string' ? [] : content)).filter((part) => part.type === 'image_url').length;
  }

  reset(): void {
    this.requests.length = 0;
    this.reply = () => '{}';
  }

  stop(): Promise<void> { return close(this.server); }
}

/** Web pages with recipes, on this machine: `site.pages['/soup'] = html`, then `${site.url}/soup`. */
export class RecipeSite {
  readonly pages: Record<string, string> = {};
  readonly fetched: string[] = [];
  url = '';
  private server!: Server;

  static async start(): Promise<RecipeSite> {
    const site = new RecipeSite();
    site.server = createServer((incoming, response) => {
      const html = site.pages[incoming.url ?? ''];
      site.fetched.push(incoming.url ?? '');
      response.statusCode = html === undefined ? 404 : 200;
      response.setHeader('Content-Type', 'text/html; charset=utf-8');
      response.end(html ?? 'Nothing here');
    });
    site.url = await listen(site.server);
    return site;
  }

  stop(): Promise<void> { return close(this.server); }
}

/** A page that describes its recipe for search engines. */
export function recipePage(recipe: Record<string, unknown>, more = ''): string {
  return `<!doctype html><html><head><title>${recipe.name}</title><script type="application/ld+json">${JSON.stringify({ '@context': 'https://schema.org', '@type': 'Recipe', ...recipe })}</script></head><body>${more}</body></html>`;
}

/** Enables the plugin with these of its optional permissions; none of them is a hub that nobody has allowed them for. */
export async function enableWith(hub: Hub, optional: string[] = ['agent', 'http', 'actions']): Promise<void> {
  const form = new URLSearchParams([['name', PLUGIN_NAME], ...(optional.length ? optional : ['']).map((name) => ['optional', name])]);
  const headers = { 'X-CSRF-Token': hub.admin.csrf, Accept: 'application/json', 'Content-Type': 'application/x-www-form-urlencoded' };
  await hub.admin.ctx.post('/v1/plugin/disable', { headers, data: form.toString() });
  const res = await hub.admin.ctx.post('/v1/plugin/enable', { headers, data: form.toString() });
  if (!res.ok()) throw new Error(`enabling ${PLUGIN_NAME} failed: ${res.status()} ${await res.text()}`);
}

/** Points the host's requests from plugins at the provider; `off` turns them off. A model reads "text", "images" or "images_pdf". */
export async function offerAI(hub: Hub, ai: FakeAI | 'off', input: 'text' | 'images' | 'images_pdf' = 'images_pdf'): Promise<void> {
  const values = ai === 'off' ? { ai_plugin_provider: 'off' }
    : { ai_custom_base_url: ai.baseURL, ai_plugin_custom_model: 'fake', ai_plugin_custom_input: input, ai_plugin_provider: 'custom', ai_plugin_also_offer: '' };
  const res = await hub.admin.ctx.put('/v1/admin/settings', { headers: { 'X-CSRF-Token': hub.admin.csrf, Accept: 'application/json' }, data: { values } });
  if (!res.ok()) throw new Error(`the settings of the provider were refused: ${res.status()} ${await res.text()}`);
}

export interface Reading { hub: Hub; ai: FakeAI; tax: Tax; stop(): Promise<void> }

/** A hub that is set up and can ask the provider, or undefined where the host has no agent for plugins. */
export async function startReading(opts: StartOptions = {}): Promise<Reading | undefined> {
  const hub = await startHub({ pagesFromHere: true, ...opts });
  const ai = await FakeAI.start();
  const stop = async () => { await hub.stop(); await ai.stop(); };
  try {
    const known = await hub.admin.get('/v1/admin/settings');
    if (!(await known.text()).includes('ai_plugin_provider')) {
      await stop();
      return undefined;
    }
    await enableWith(hub);
    if (!(await hostSupportsPlugin(hub))) throw new Error('the host lacks the APIs the hub needs');
    const setup = await runSetup(hub.admin);
    if (!setup.body.ok) throw new Error(`setup failed: ${JSON.stringify(setup.body).slice(0, 500)}`);
    await offerAI(hub, ai);
    return { hub, ai, tax: (await pluginStatus(hub.admin)).taxonomy as Tax, stop };
  } catch (err) {
    await stop();
    throw err;
  }
}

let readers = 0;
/** An editor of its own, with its own ten requests a minute. */
export async function reader(hub: Hub, username = `reader_${++readers}`): Promise<Client> {
  const password = 'readerpw1';
  const made = await hub.admin.postJSON('/v1/users', { username, displayName: username, password, role: 'editor' });
  if (!made.ok()) throw new Error(`creating ${username} failed: ${made.status()} ${await made.text()}`);
  const ctx = await pwRequest.newContext({ baseURL: hub.baseURL });
  const res = await ctx.post('/v1/auth/login', { data: { username, password } });
  if (!res.ok()) throw new Error(`login as ${username} failed: ${res.status()}`);
  return new Client(ctx, (await (await ctx.get('/v1/auth/me')).json()).csrfToken as string, username);
}

export const agentWindow = (page: Page) => page.locator('dialog.agent-window');
/** What the window shows: everything that would go out. */
export const review = (page: Page): FrameLocator => page.frameLocator('dialog.agent-window iframe');
export const sendButton = (page: Page) => review(page).getByRole('button', { name: /^(Send to|Stop it and send to)/ });

/** Waits until the window lets one send, and presses Send. The window is gone once the answer is there. */
export async function pressSend(page: Page): Promise<void> {
  await expect(sendButton(page)).toHaveAttribute('aria-disabled', 'false');
  await sendButton(page).click();
}
