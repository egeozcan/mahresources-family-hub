/**
 * Browser helpers for the template specs: a logged-in page that reuses the API
 * client's session cookies, and a settle wait that does not depend on
 * networkidle (the host keeps a server-sent-events stream open).
 */
import type { Browser, BrowserContext, Page } from '@playwright/test';
import type { Client, Hub } from './hub';

export async function pageFor(browser: Browser, hub: Hub, client: Client = hub.admin): Promise<{ ctx: BrowserContext; page: Page }> {
  const state = await client.ctx.storageState();
  const ctx = await browser.newContext({ baseURL: hub.baseURL, storageState: state });
  return { ctx, page: await ctx.newPage() };
}

/** Opens a path and waits until the page and its custom elements have rendered. */
export async function open(page: Page, path: string): Promise<void> {
  await page.goto(path, { waitUntil: 'load' });
  await page.waitForTimeout(700);
}
