/**
 * Empty and pre-setup states: before setup an administrator is offered setup and
 * everyone else is told to ask; after setup with no data every section shows a
 * hint and Browse shows zeroes; an editor sees a working hub when the taxonomy is
 * partial, and an administrator is offered a repair.
 */
import { test, expect, BrowserContext } from '@playwright/test';
import { startHub, enablePlugin, runSetup, pluginStatus, hostSupportsPlugin, Hub } from '../fixtures/hub';
import { signedIn, HUB_PATH } from '../fixtures/hub-data';

let hub: Hub;
let supported = false;
const contexts: BrowserContext[] = [];

test.describe.configure({ mode: 'serial' });

test.beforeAll(async () => {
  hub = await startHub();
  await enablePlugin(hub);
  supported = await hostSupportsPlugin(hub);
});

test.afterAll(async () => {
  for (const c of contexts) await c.close();
  await hub?.stop();
});

test.beforeEach(({}, info) => {
  const oldHostTest = info.title.startsWith('on an old host');
  if (oldHostTest) test.skip(supported, 'this binary has the host APIs; the other tests cover it');
  else test.skip(!supported, 'this binary lacks the host APIs the hub needs');
});

async function open(browser: import('@playwright/test').Browser, as: 'admin' | 'editor') {
  const ctx = await signedIn(browser, hub, as === 'admin' ? hub.admin : hub.editor);
  contexts.push(ctx);
  return ctx.newPage();
}

test('before setup an editor is told to ask an administrator', async ({ browser }) => {
  const page = await open(browser, 'editor');
  await page.goto(HUB_PATH);
  await expect(page.locator('.fh-hub')).toContainText('has not been set up yet');
  await expect(page.locator('.fh-hub')).toContainText('Ask an administrator');
  await expect(page.locator('#fh-setup')).toHaveCount(0);
  await expect(page.locator('#coming-up')).toHaveCount(0);
});

test('before setup an administrator can run setup from the page', async ({ browser }) => {
  const page = await open(browser, 'admin');
  await page.goto(HUB_PATH);
  const button = page.getByRole('button', { name: 'Set up Family hub' });
  await expect(button).toBeVisible();
  await button.click();
  // Setup runs, then the page reloads into the hub.
  await expect(page.locator('#coming-up')).toBeVisible({ timeout: 60_000 });
  expect((await pluginStatus(hub.admin)).configured).toBe(true);
});

test('with no data every section shows a hint and Browse shows zeroes', async ({ browser }) => {
  const page = await open(browser, 'editor');
  await page.goto(HUB_PATH);
  await expect(page.locator('#pinned')).toContainText('Nothing is pinned');
  await expect(page.locator('#coming-up')).toContainText('Nothing is coming up');
  await expect(page.locator('#coming-up a', { hasText: 'Add person' })).toHaveCount(1);
  await expect(page.locator('#needs-attention')).toContainText('Nothing needs attention');
  await expect(page.locator('#inbox')).toContainText('The inbox is empty');
  await expect(page.locator('#people')).toContainText('No people yet');
  await expect(page.locator('#shared')).toContainText('No note is shared');
  await expect(page.locator('#recent')).toContainText('Nothing was added');
  const counts = await page.locator('#browse a.fh-tile strong').allTextContents();
  expect(counts).toHaveLength(23);
  expect(new Set(counts)).toEqual(new Set(['0']));
  // The month grid still renders, with no item links.
  await expect(page.locator('table.fh-month tbody a')).toHaveCount(0);
  await expect(page.locator('.fh-notice--warn')).toHaveCount(0);
});

test('an editor sees a working hub when the taxonomy is partial', async ({ browser }) => {
  const status = await pluginStatus(hub.admin);
  const vehicle = status.taxonomy.groups.vehicle;
  const del = await hub.admin.postForm('/v1/category/delete', {}, { Id: vehicle });
  expect(del.ok()).toBe(true);

  const editor = await open(browser, 'editor');
  await editor.goto(HUB_PATH);
  await expect(editor.locator('#coming-up')).toBeVisible();
  await expect(editor.locator('#browse a.fh-tile')).toHaveCount(23);
  await expect(editor.locator('.fh-hub')).toContainText('The taxonomy is out of date');
  await expect(editor.locator('.fh-hub')).toContainText('Ask an administrator to re-run setup');
  await expect(editor.locator('#fh-setup')).toHaveCount(0);

  const admin = await open(browser, 'admin');
  await admin.goto(HUB_PATH);
  await expect(admin.getByRole('button', { name: 'Re-run setup' })).toBeVisible();
  await expect(admin.locator('.fh-hub')).toContainText('Vehicle');
  await admin.getByRole('button', { name: 'Re-run setup' }).click();
  await expect(admin.locator('.fh-hub')).not.toContainText('The taxonomy is out of date', { timeout: 60_000 });
  expect((await pluginStatus(hub.admin)).taxonomy_ok).toBe(true);
});

test('on an old host an administrator sees the update notice and an editor is told to ask', async ({ browser }) => {
  const admin = await open(browser, 'admin');
  await admin.goto(HUB_PATH);
  await expect(admin.locator('.fh-hub')).toContainText('too old for Family hub');
  await expect(admin.locator('.fh-hub')).toContainText('mah.db.list_saved_mrql_queries');
  await expect(admin.getByText('Plugin Error')).toHaveCount(0);
  const editor = await open(browser, 'editor');
  await editor.goto(HUB_PATH);
  await expect(editor.locator('.fh-hub')).toContainText('needs a newer mahresources');
  await expect(editor.locator('.fh-hub')).not.toContainText('list_saved_mrql_queries');
  await expect(editor.locator('#fh-setup')).toHaveCount(0);
});
