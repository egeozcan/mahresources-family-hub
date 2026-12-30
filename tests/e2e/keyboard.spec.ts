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

  // 1. The capture box is reached before anything that is listed.
  await tabTo(page, 'the capture box', `(el) => el && el.id === 'fh-capture-text'`);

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

  // 4. The folded links to the full forms open with Enter; the Contract form has
  // its category in the URL.
  await tabTo(page, 'the "Add with all details" fold', `(el) => el && el.tagName === 'SUMMARY' && !!el.closest('#quick-add')`);
  await page.keyboard.press('Enter');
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
  await tabTo(page, 'the Alex chip',
    `(el) => el && el.tagName === 'A' && el.textContent.trim() === 'Alex' && !!el.closest('nav[aria-label="Filter by person"]')`);
  await page.keyboard.press('Enter');
  await expect(page).toHaveURL(new RegExp(`person=${ids.alex}`));
  await tabTo(page, 'the Next month link', `(el) => el && el.tagName === 'A' && el.textContent.trim() === 'Next month'`);
  await page.keyboard.press('Enter');
  await expect(page).toHaveURL(/person=\d+&month=\d{4}-\d{2}/);
});

test('Enter on an answer in the message answers it once, and a second Enter removes nothing', async () => {
  test.skip(!seeded, 'this binary lacks the host APIs the hub needs');
  await page.goto(HUB_PATH);
  const box = page.locator('#fh-capture-text');
  await box.fill('Water the plants tomorrow');
  await box.press('Enter');
  const status = page.locator('#fh-status');
  await expect(status).toContainText('Whose job is it?');
  await page.locator('#fh-choices button').first().focus();
  await page.keyboard.press('Enter');
  await expect(status).toContainText('Water the plants: given to');
  // The words are focused: the button that comes first now takes the entry away.
  await expect(page.getByRole('button', { name: 'Remove the entry' })).toBeVisible();
  await expect(status).toBeFocused();
  await page.keyboard.press('Enter');
  await tabTo(page, 'Undo', `(el) => el && el.id === 'fh-undo'`, 3);
  await expect(status).toContainText('Water the plants: given to');
  await expect(page.locator('#fh-live')).toContainText('Water the plants');
});
