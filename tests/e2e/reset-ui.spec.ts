/**
 * Reset from the hub: an administrator customizes a template field, confirms the
 * Reset templates control in the hub footer and gets the bundled value back; the
 * schema checkbox widens it to the field schemas; an editor sees no control.
 */
import { test, expect, BrowserContext } from '@playwright/test';
import { startHub, enablePlugin, hostSupportsPlugin, listAll, Hub } from '../fixtures/hub';
import { prepare, signedIn, HUB_PATH } from '../fixtures/hub-data';

let hub: Hub;
let supported = false;
let admin: BrowserContext;
let editor: BrowserContext;

test.describe.configure({ mode: 'serial' });

test.beforeAll(async ({ browser }) => {
  hub = await startHub();
  await enablePlugin(hub);
  supported = await hostSupportsPlugin(hub);
  if (supported) await prepare(hub);
  admin = await signedIn(browser, hub, hub.admin);
  editor = await signedIn(browser, hub, hub.editor);
});

test.afterAll(async () => {
  await admin?.close();
  await editor?.close();
  await hub?.stop();
});

test.beforeEach(() => {
  test.skip(!supported, 'this binary lacks the host APIs the hub needs');
});

async function contract(): Promise<any> {
  const rows = await listAll(hub.admin, '/v1/categories');
  return rows.find((c) => c.Name === 'Contract');
}

async function customize(field: 'CustomCSS' | 'MetaSchema', value: string): Promise<void> {
  const edited = { ...(await contract()), [field]: value } as Record<string, unknown>;
  delete edited.sectionConfig; // empty keeps the stored layout
  const saved = await hub.admin.postJSON('/v1/category', edited);
  expect(saved.ok(), await saved.text()).toBe(true);
}

test('an administrator resets a customized template field from the hub', async () => {
  await customize('CustomCSS', '.mine{color:#123456}');
  expect((await contract()).CustomCSS).toBe('.mine{color:#123456}');

  const page = await admin.newPage();
  const messages: string[] = [];
  page.on('dialog', async (dialog) => {
    messages.push(dialog.message());
    await dialog.accept();
  });
  await page.goto(HUB_PATH);
  const footer = page.locator('#fh-admin');
  await expect(footer).toBeVisible();
  await footer.locator('summary').click();
  await page.getByRole('button', { name: 'Reset templates' }).click();
  await expect.poll(async () => (await contract()).CustomCSS, { timeout: 60_000 }).toContain('family-hub:css:v1');
  expect((await contract()).CustomCSS).not.toContain('.mine');
  expect(messages).toHaveLength(1);
  expect(messages[0]).toContain('Reset');
  // The page reloads into the hub.
  await expect(page.locator('#coming-up')).toBeVisible({ timeout: 30_000 });
  await page.close();
});

test('declining the confirm changes nothing', async () => {
  await customize('CustomCSS', '.mine{color:#654321}');
  const page = await admin.newPage();
  page.on('dialog', (dialog) => dialog.dismiss());
  await page.goto(HUB_PATH);
  await page.locator('#fh-admin summary').click();
  await page.getByRole('button', { name: 'Reset templates' }).click();
  await page.waitForTimeout(1500);
  expect((await contract()).CustomCSS).toBe('.mine{color:#654321}');
  await page.close();
});

test('the schemas checkbox also restores an edited meta schema', async () => {
  const bundled = (await contract()).MetaSchema as string;
  await customize('MetaSchema', '{"type":"object","properties":{"mine":{"type":"string"}}}');

  // Without the checkbox the schema stays as the operator left it.
  const plain = await admin.newPage();
  plain.on('dialog', (dialog) => dialog.accept());
  await plain.goto(HUB_PATH);
  await plain.locator('#fh-admin summary').click();
  await plain.getByRole('button', { name: 'Reset templates' }).click();
  await expect.poll(async () => (await contract()).CustomCSS, { timeout: 60_000 }).toContain('family-hub:css:v1');
  expect((await contract()).MetaSchema).toContain('"mine"');
  await plain.close();

  const page = await admin.newPage();
  page.on('dialog', (dialog) => dialog.accept());
  await page.goto(HUB_PATH);
  await page.locator('#fh-admin summary').click();
  await page.getByLabel('also reset field schemas').check();
  await page.getByRole('button', { name: 'Reset templates' }).click();
  await expect.poll(async () => (await contract()).MetaSchema, { timeout: 60_000 }).toBe(bundled);
  await page.close();
});

test('an editor sees no reset control', async () => {
  const page = await editor.newPage();
  await page.goto(HUB_PATH);
  await expect(page.locator('#coming-up')).toBeVisible();
  await expect(page.locator('#fh-admin')).toHaveCount(0);
  await expect(page.getByRole('button', { name: 'Reset templates' })).toHaveCount(0);
  await page.close();
});
