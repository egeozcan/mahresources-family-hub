/**
 * Global navigation: the sidebar block appears on pages unrelated to the plugin,
 * its links resolve, and it is absent from the hub itself (which hides the
 * sidebar). Before setup it offers only the hub link.
 */
import { test, expect, BrowserContext } from '@playwright/test';
import { startHub, enablePlugin, hostSupportsPlugin, Hub } from '../fixtures/hub';
import { prepare, signedIn, HUB_PATH } from '../fixtures/hub-data';
import { createGroup } from '../fixtures/seed';

let hub: Hub;
let supported = false;
let context: BrowserContext;

test.describe.configure({ mode: 'serial' });

test.beforeAll(async ({ browser }) => {
  hub = await startHub();
  await enablePlugin(hub);
  supported = await hostSupportsPlugin(hub);
  context = await signedIn(browser, hub, hub.admin);
});

test.afterAll(async () => {
  await context?.close();
  await hub?.stop();
});

test.beforeEach(() => {
  test.skip(!supported, 'this binary lacks the host APIs the hub needs');
});

const block = (page: import('@playwright/test').Page) => page.locator('nav[aria-label="Family hub"]');

test('before setup the block offers only the hub', async () => {
  const page = await context.newPage();
  await page.goto('/notes');
  const links = block(page).getByRole('link');
  await expect(links).toHaveCount(1);
  await expect(links.first()).toHaveText('Family hub');
  await expect(links.first()).toHaveAttribute('href', HUB_PATH);
  await page.close();
});

test('after setup the block links the hub, upcoming and the main lists on an unrelated page', async () => {
  const tax = await prepare(hub);
  expect(tax).toBeDefined();
  const page = await context.newPage();
  // A page the plugin knows nothing about: a plain group created by hand.
  const loose = await createGroup(hub.admin, { name: 'Unrelated Group' });
  await page.goto(`/group?id=${loose}`);

  const nav = block(page);
  await expect(nav).toBeVisible();
  await expect(nav.getByRole('heading', { name: 'Family' })).toBeVisible();
  const links = await nav.getByRole('link').evaluateAll((els) => els.map((e) => ({ name: e.textContent!.trim(), href: e.getAttribute('href')! })));
  expect(links.map((l) => l.name)).toEqual(['Family hub', 'Week', 'Shopping', 'Memories', 'Upcoming', 'People', 'Contracts', 'Recipes', 'Documents']);
  expect(links.map((l) => l.href)).toEqual([
    HUB_PATH, `${HUB_PATH}/week`, `${HUB_PATH}/shopping`, `${HUB_PATH}/memories`, `${HUB_PATH}/upcoming`,
    `/groups?Categories=${tax!.groups.person}`, `/groups?Categories=${tax!.groups.contract}`,
    `/notes?NoteTypeId=${tax!.notes.recipe}`, `/resources?ResourceCategoryId=${tax!.resources.id_document}`,
  ]);

  // Every link resolves to a page that renders.
  for (const l of links) {
    const res = await page.request.get(l.href);
    expect(res.status(), l.href).toBe(200);
  }
  // And a click lands where it says.
  await nav.getByRole('link', { name: 'Upcoming' }).click();
  await expect(page).toHaveURL(new RegExp(`${HUB_PATH}/upcoming$`));
  await page.close();
});

test('the block appears on list pages too, and is not visible on the hub, which hides the sidebar', async () => {
  const page = await context.newPage();
  for (const path of ['/notes', '/resources', '/groups', '/tags']) {
    await page.goto(path);
    await expect(block(page), path).toHaveCount(1);
  }
  // The host still renders the aside on a hide_sidebar page but hides it with CSS,
  // so the block is in the DOM and not visible.
  await page.goto(HUB_PATH);
  await expect(block(page)).toBeHidden();
  await page.close();
});

test('the block reads kv only: it is there for an editor too', async ({ browser }) => {
  const editor = await signedIn(browser, hub, hub.editor);
  const page = await editor.newPage();
  await page.goto('/notes');
  await expect(block(page)).toBeVisible();
  await editor.close();
});
