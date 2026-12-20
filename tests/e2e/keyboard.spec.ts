/**
 * Criterion 4 as one keyboard-only flow: from the hub reach Coming up, open an
 * item, come back through the sidebar's Family hub link, and quick-add a
 * Contract with its category prefilled. Nothing here clicks or hovers.
 */
import { test, expect, Page, BrowserContext } from '@playwright/test';
import { startHub, Hub } from '../fixtures/hub';
import { prepare, seedHousehold, signedIn, HUB_PATH, Seeded } from '../fixtures/hub-data';

let hub: Hub;
let seeded: Seeded | undefined;
let context: BrowserContext;
let page: Page;

test.beforeAll(async ({ browser }) => {
  hub = await startHub();
  const tax = await prepare(hub);
  if (tax) {
    seeded = await seedHousehold(hub, tax);
    context = await signedIn(browser, hub, hub.admin);
    page = await context.newPage();
  }
});

test.afterAll(async () => {
  await context?.close();
  await hub?.stop();
});

/** Presses Tab until the focused element satisfies the test, at most `max` times. */
async function tabTo(p: Page, describe: string, test: string, max = 120): Promise<void> {
  for (let i = 0; i < max; i++) {
    await p.keyboard.press('Tab');
    const hit = await p.evaluate(new Function('return (' + test + ')(document.activeElement)') as () => boolean);
    if (hit) return;
  }
  throw new Error(`Tab never reached ${describe}`);
}

test('hub to an upcoming item and back, then a quick-add, by keyboard only', async () => {
  test.skip(!seeded, 'this binary lacks the host APIs the hub needs');
  const { ids, tax } = seeded!;
  await page.goto(HUB_PATH);

  // 1. The jump link to Coming up, then the section's first reachable link.
  await tabTo(page, 'the "Coming up" jump link',
    `(el) => el && el.tagName === 'A' && el.textContent.trim() === 'Coming up' && !!el.closest('nav[aria-label="Jump to a section"]')`);
  await page.keyboard.press('Enter');
  await expect(page).toHaveURL(/#coming-up$/);

  // 2. An upcoming item by name; its link opens the detail page.
  await tabTo(page, 'the Garden Party link',
    `(el) => el && el.tagName === 'A' && el.textContent.trim() === 'Garden Party' && !!el.closest('#coming-up .fh-list')`);
  const focusedName = await page.evaluate(() => document.activeElement?.getAttribute('href'));
  expect(focusedName).toBe(`/group?id=${ids.party}`);
  await page.keyboard.press('Enter');
  await expect(page).toHaveURL(new RegExp(`/group\\?id=${ids.party}$`));

  // 3. Back to the hub through the sidebar block, which is the plugin's way home.
  await tabTo(page, 'the sidebar Family hub link',
    `(el) => el && el.tagName === 'A' && el.textContent.trim() === 'Family hub' && !!el.closest('nav[aria-label="Family hub"]')`);
  await page.keyboard.press('Enter');
  await expect(page).toHaveURL(new RegExp(`${HUB_PATH}$`));
  await expect(page.locator('#coming-up')).toBeVisible();

  // 4. Quick add: the Contract form opens with its category in the URL.
  await tabTo(page, 'the "Add contract" quick-add link',
    `(el) => el && el.tagName === 'A' && el.textContent.trim() === 'Add contract'`);
  await page.keyboard.press('Enter');
  await expect(page).toHaveURL(new RegExp(`/group/new\\?CategoryId=${tax.groups.contract}$`));
  await expect(page.locator('main')).toContainText('Contract');
});

test('the person chips and month links are reachable and activate with Enter', async () => {
  test.skip(!seeded, 'this binary lacks the host APIs the hub needs');
  const { ids } = seeded!;
  await page.goto(HUB_PATH);
  await tabTo(page, 'the Alex Example chip',
    `(el) => el && el.tagName === 'A' && el.textContent.trim() === 'Alex Example' && !!el.closest('nav[aria-label="Filter by person"]')`);
  await page.keyboard.press('Enter');
  await expect(page).toHaveURL(new RegExp(`person=${ids.alex}`));
  await tabTo(page, 'the Next month link', `(el) => el && el.tagName === 'A' && el.textContent.trim() === 'Next month'`);
  await page.keyboard.press('Enter');
  await expect(page).toHaveURL(/person=\d+&month=\d{4}-\d{2}/);
});
