/**
 * The shopping list as Mira uses it, on a phone: adding without setup, ticking
 * while the network is slow or gone, two people in one shop, undo of each step,
 * the lists for stores, and the note pages behind them.
 */
import { test, expect, Page, BrowserContext, Browser } from '@playwright/test';
import AxeBuilder from '@axe-core/playwright';
import { startHub, Hub, Client, api } from '../fixtures/hub';
import { prepare, signedIn, HUB_PATH, Tax } from '../fixtures/hub-data';
import { createNote } from '../fixtures/seed';

const PAGE = `${HUB_PATH}/shopping`;
let hub: Hub;
let tax: Tax | undefined;
let context: BrowserContext;
let page: Page;

test.describe.configure({ mode: 'serial' });

const phone = async (browser: Browser, client: Client) => {
  const c = await signedIn(browser, hub, client);
  const p = await c.newPage();
  await p.setViewportSize({ width: 390, height: 844 });
  return { c, p };
};

test.beforeAll(async ({ browser }) => {
  hub = await startHub();
  tax = await prepare(hub);
  if (tax) ({ c: context, p: page } = await phone(browser, hub.editor));
});

test.afterAll(async () => {
  await context?.close();
  await hub?.stop();
});

test.beforeEach(() => {
  test.skip(!tax, 'this binary lacks the host APIs the hub needs');
});

const op = async (body: Record<string, unknown>) => (await Client.read(await hub.editor.postJSON(api('api/do'), body))).body;
// A ticked row stays where it is while the page is in use, so it is its tick that says where a thing is.
const open = (p: Page = page) => p.locator('.fh-shop .fh-buys [aria-checked=false]');
const basket = (p: Page = page) => p.locator('.fh-shop .fh-buys [aria-checked=true]');
const saved = (n: number, p: Page = page) => expect(p.locator('#in-basket h2')).toHaveText(`In the basket (${n})`, { timeout: 10_000 });
const tick = (name: string, p: Page = page) => p.getByRole('checkbox', { name, exact: true });
const listOf = async () => {
  const id = await page.locator('#shop-add [name=list]').inputValue();
  return (await Client.read(await hub.admin.get(`/v1/note?id=${id}`))).body.Meta as { often?: string };
};
const status = () => page.locator('#fh-status');
const undo = () => page.locator('#fh-undo').click();

async function add(text: string) {
  await page.locator('#shop-add-text').fill(text);
  await page.keyboard.press('Enter');
}

async function violations() {
  // From the top, or the host's sticky bar covers half of a link.
  await page.evaluate(() => scrollTo(0, 0));
  const results = await new AxeBuilder({ page }).withTags(['wcag2a', 'wcag2aa', 'wcag21a', 'wcag21aa', 'wcag22aa']).analyze();
  return results.violations.filter((v) => v.impact === 'serious' || v.impact === 'critical')
    .map((v) => `${v.id}: ${v.nodes.map((n) => n.target.join(' ')).join(' | ')}`);
}

test('the first item needs no setup, and the field is ready for the next one', async () => {
  await page.goto(PAGE);
  await expect(page.locator('#to-buy')).toContainText('Nothing to buy');
  await add('milk, eggs');
  // Typed on without waiting for the answer.
  await page.keyboard.type('bread');
  await page.keyboard.press('Enter');
  await expect(open()).toHaveText(['bread', 'milk', 'eggs']);
  await expect(page.locator('#shop-add-text')).toBeFocused();
  await expect(page.locator('#shop-add-text')).toHaveValue('');
  await expect(status()).toHaveText('Added bread to the shopping list.');
  await undo();
  await expect(open()).toHaveText(['milk', 'eggs']);
});

test('rows are full-width tick targets of at least 44 pixels', async () => {
  const box = (await tick('milk').boundingBox())!;
  expect(box.height).toBeGreaterThanOrEqual(44);
  expect(box.width).toBeGreaterThan(250);
});

test('the capture box puts things on the same list', async () => {
  await page.goto(HUB_PATH);
  await page.locator('#fh-capture-text').fill('buy butter, milk and apples');
  await page.keyboard.press('Enter');
  await expect(status()).toContainText('Added butter and apples to the shopping list. Already there: milk.');
  await expect(page.locator('#shopping').getByRole('checkbox')).toHaveText(['apples', 'butter', 'milk', 'eggs']);
});

test('the hub section adds and ticks in place', async () => {
  await page.locator('#hub-shop-text').fill('salt');
  await page.keyboard.press('Enter');
  await expect(page.locator('#shopping h2')).toHaveText('Shopping list (5)');
  await tick('salt').click();
  await expect(page.locator('#shopping h2')).toHaveText('Shopping list (4)');
  // It stays in its place, and nothing that is only further down the list is called gone.
  await expect(tick('salt')).toHaveAttribute('aria-checked', 'true');
  await expect(page.locator('#shopping')).not.toContainText('off the list');
  await undo();
  await expect(tick('salt')).toHaveAttribute('aria-checked', 'false');
  expect(await violations()).toEqual([]);
});

test('ticks show at once, a double tap counts once, and quick ticks are all kept', async () => {
  await page.goto(PAGE);
  await page.route('**/api/do', async (route) => {
    await new Promise((r) => setTimeout(r, 400));
    await route.continue();
  });
  await tick('salt').dblclick();
  await tick('eggs').click();
  await tick('milk').click();
  for (const name of ['salt', 'eggs', 'milk']) await expect(tick(name)).toHaveAttribute('aria-checked', 'true', { timeout: 200 });
  await saved(3);
  await expect(open()).toHaveText(['apples', 'butter']);
  await page.unroute('**/api/do');
  await undo();
  await expect(basket()).toHaveText(['eggs', 'salt']);
});

test('without reception a tick is kept and sent later', async () => {
  await page.route('**/api/do', (route) => route.abort());
  await tick('apples').click();
  await expect(status()).toContainText('No connection');
  await expect(tick('apples')).toHaveAttribute('aria-checked', 'true');
  await page.unroute('**/api/do');
  await saved(3);
});

// The heights of the open rows in the window, by name.
const heights = () => open().evaluateAll((rows) => Object.fromEntries(rows.map((el) => [el.querySelector('.fh-buy__label')!.textContent, Math.round(el.getBoundingClientRect().top)])));

test('rows stay under the thumb while the list is used, whoever ticks, and move when it is put down', async () => {
  test.setTimeout(90_000);
  await page.reload();
  await add('leek, toast, yoghurt, tuna, beer, sponge');
  await expect(open()).toHaveText(['leek', 'toast', 'yoghurt', 'tuna', 'butter', 'milk', 'beer', 'sponge']);
  await page.reload();
  await page.evaluate(() => scrollTo(0, 200));
  const before = await heights();
  await tick('toast').click();
  await saved(4);
  await expect(tick('toast')).toHaveAttribute('aria-checked', 'true');
  let after = await heights();
  for (const name of Object.keys(after)) expect(after[name], name).toBe(before[name]);
  await expect(page.locator('#in-basket')).toContainText('1 ticked just now is still in the list above.');
  // From the other phone: a tick, a thing taken away and a new one.
  const ids = await page.evaluate(() => Object.fromEntries([...document.querySelectorAll<HTMLElement>('[data-fh-set]')]
    .map((el) => [el.querySelector('.fh-buy__label')!.textContent, JSON.parse(el.dataset.fhSet!)])));
  await op({ ...ids.leek, checked: true });
  await op({ op: 'shop_remove', list: ids.yoghurt.list, item: ids.yoghurt.item });
  await op({ op: 'shop_add', items: ['radishes'] });
  await expect(tick('radishes')).toBeVisible({ timeout: 20_000 });
  after = await heights();
  for (const name of ['butter', 'tuna', 'beer', 'sponge']) expect(after[name], name).toBe(before[name]);
  await expect(tick('leek')).toHaveAttribute('aria-checked', 'true');
  await expect(page.locator('.fh-buy', { hasText: 'yoghurt' })).toContainText('off the list');
  await expect(page.locator('.fh-buy', { hasText: 'yoghurt' }).getByRole('checkbox')).toBeDisabled();
  await expect(page.locator('#to-buy .fh-buy').last()).toContainText('radishes');
  expect(await violations()).toEqual([]);
  // Half a minute without a touch.
  await page.evaluate(() => { const now = Date.now; Date.now = () => now() + 31_000; });
  await expect(page.locator('#to-buy [aria-checked=true]')).toHaveCount(0, { timeout: 15_000 });
  await expect(open()).toHaveText(['radishes', 'tuna', 'butter', 'milk', 'beer', 'sponge']);
  await saved(5);
  // Put away in between.
  await tick('butter').click();
  await saved(6);
  await expect(page.locator('#to-buy [aria-checked=true]')).toHaveText(['butter']);
  await page.evaluate(() => {
    Object.defineProperty(document, 'hidden', { value: true, configurable: true });
    document.dispatchEvent(new Event('visibilitychange'));
  });
  await expect(page.locator('#to-buy [aria-checked=true]')).toHaveCount(0);
  await page.evaluate(() => { Reflect.deleteProperty(document, 'hidden'); document.dispatchEvent(new Event('visibilitychange')); });
  // The last one unticked in the basket stays there, too.
  await tick('butter').click();
  await saved(5);
  await expect(page.locator('#in-basket [aria-checked=false]')).toHaveText(['butter']);
  // As the next tests want it.
  for (const name of ['leek', 'toast', 'radishes', 'tuna', 'beer', 'sponge']) {
    await page.getByLabel(`Change: ${name}`).click();
    await page.getByRole('button', { name: `Remove from the list: ${name}` }).click();
    await expect(tick(name)).toHaveCount(0);
  }
  await page.reload();
});

test('a thing added without reception stands in the list at once', async () => {
  await expect(page.locator('#to-buy h2')).toHaveText('To buy (2)');
  await page.route('**/api/do', (route) => route.abort());
  await add('1,5 l cider, rusks');
  const waits = page.locator('.fh-buy--waits');
  await expect(waits).toHaveText(['1,5 l cidernot sent yet', 'rusksnot sent yet']);
  await expect(page.locator('#to-buy h2')).toHaveText('To buy (4)');
  await expect(waits.getByRole('checkbox')).toHaveCount(0);
  expect(await violations()).toEqual([]);
  await page.unroute('**/api/do');
  await expect(waits).toHaveCount(0, { timeout: 10_000 });
  await expect(open()).toHaveText(['butter', 'milk', 'rusks', '1,5 l cider']);
  await undo();
  await expect(open()).toHaveText(['butter', 'milk']);
});

test('two people: the other one\'s ticks appear, and ticking the same thing is no conflict', async ({ browser }) => {
  const other = await phone(browser, hub.admin);
  await other.p.goto(PAGE);
  await tick('milk').click();
  await saved(4);
  await tick('milk', other.p).click();
  await saved(4, other.p);
  await tick('butter', other.p).click();
  await saved(5, other.p);
  await expect(basket(page)).toHaveCount(5, { timeout: 20_000 });
  await saved(5);
  await other.c.close();
});

test('somebody else\'s item appears by itself, and what she is typing is left alone', async () => {
  test.setTimeout(120_000);
  // Half a word that she left: it is no reason to look away for ever.
  await page.locator('#shop-add-text').fill('sun');
  await page.locator('h1').first().click();
  await op({ op: 'shop_add', items: ['yeast'] });
  await expect(tick('yeast')).toBeVisible({ timeout: 40_000 });
  await expect(page.locator('#shop-add-text')).toHaveValue('sun');
  // The line she types goes on under it, and an open panel stays.
  await page.locator('#shop-add-text').press('End');
  await page.keyboard.type('flow');
  await op({ op: 'shop_add', items: ['candles'] });
  await expect(tick('candles')).toBeVisible({ timeout: 20_000 });
  await expect(page.locator('#shop-add-text')).toBeFocused();
  await page.keyboard.type('er seeds');
  await page.getByLabel('Change: yeast').click();
  await page.locator('.fh-pop[open]').getByLabel('Name', { exact: true }).fill('dry yeast');
  await op({ op: 'shop_remove', ...(await page.evaluate(() => {
    const { list, item } = JSON.parse([...document.querySelectorAll<HTMLElement>('[data-fh-set]')].find((el) => el.textContent?.includes('candles'))!.dataset.fhSet!);
    return { list, item };
  })) });
  await page.waitForTimeout(17_000);
  await expect(page.locator('.fh-pop[open]').getByLabel('Name', { exact: true })).toHaveValue('dry yeast');
  await expect(tick('candles')).toHaveCount(1);
  await page.keyboard.press('Escape');
  await page.locator('h1').first().click();
  await expect(tick('candles')).toHaveCount(0, { timeout: 25_000 });
  await expect(page.locator('#shop-add-text')).toHaveValue('sunflower seeds');
  await page.locator('#shop-add-text').press('Enter');
  await expect(tick('sunflower seeds')).toBeVisible();
  for (const label of ['yeast', 'sunflower seeds']) {
    await page.getByLabel(`Change: ${label}`).click();
    await page.getByRole('button', { name: `Remove from the list: ${label}` }).click();
    await expect(tick(label)).toHaveCount(0);
  }
});

test('what could not be sent is kept on the phone and sent when the hub is opened again', async () => {
  await context.route('**/api/do', (route) => route.abort());
  await tick('salt').click();
  await expect(status()).toHaveText('No connection. This is kept on this device, and sent as soon as it is back.');
  await add('lamp oil');
  await page.close();
  // The page is opened again, still without a line for changes, and then with one.
  page = await context.newPage();
  await page.setViewportSize({ width: 390, height: 844 });
  await page.goto(HUB_PATH);
  await expect(status()).toContainText('No connection');
  await context.unroute('**/api/do');
  await page.goto(PAGE);
  await expect(status()).toHaveText('2 changes from earlier were sent.');
  await expect(tick('lamp oil')).toBeVisible();
  await expect(open()).toContainText(['salt']);
  await page.reload();
  await expect(page.locator('#fh-toast')).toBeHidden();
  expect(await page.evaluate(() => Object.keys(localStorage).filter((key) => key.startsWith('family-hub-op')))).toEqual([]);

  // Arrived, but the answer was lost: it counts once. One that is refused is told once.
  await context.route('**/api/do', async (route) => {
    await route.fetch();
    await route.abort();
  });
  await add('lamp shade');
  await expect(status()).toContainText('No connection');
  const { list, item } = await page.evaluate(() => JSON.parse([...document.querySelectorAll<HTMLElement>('[data-fh-set]')]
    .find((el) => el.getAttribute('aria-labelledby') || el.textContent?.includes('lamp oil'))!.dataset.fhSet!));
  await page.evaluate(({ list, item }) => {
    const [key] = Object.keys(localStorage).filter((k) => k.startsWith('family-hub-op'));
    const op = { op: 'shop_rename', list, item, label: '', once: 'zzz-1' };
    localStorage.setItem(key.replace(/[^:]*$/, 'zzz-1'), JSON.stringify({ op, at: Date.now() - 864e5, lost: true }));
  }, { list, item });
  await page.close();
  await context.unroute('**/api/do');
  page = await context.newPage();
  await page.setViewportSize({ width: 390, height: 844 });
  await page.goto(PAGE);
  await expect(status()).toContainText('1 change from earlier was sent. Not saved from earlier: ');
  await expect(tick('lamp shade')).toHaveCount(1);
  await page.reload();
  await expect(page.locator('#fh-toast')).toBeHidden();
  // Signed out meanwhile: the answer is not the hub's, so the line waits.
  await page.route('**/api/do', (route) => route.fulfill({ status: 401, contentType: 'application/json', body: '{"error":"sign in"}' }));
  await add('lamp wick');
  await expect(status()).toContainText('You are signed out. This is kept on this device');
  await page.unroute('**/api/do');
  await page.reload();
  await expect(status()).toHaveText('1 change from earlier was sent. Added lamp wick to the shopping list.');
  await undo();
  await expect(tick('lamp wick')).toHaveCount(0);
  // Not for the next person at this tablet.
  expect(await page.locator('script[data-user]').getAttribute('data-user')).toMatch(/^\d+$/);
  for (const label of ['lamp oil', 'lamp shade']) {
    await page.getByLabel(`Change: ${label}`).click();
    await page.getByRole('button', { name: `Remove from the list: ${label}` }).click();
    await expect(tick(label)).toHaveCount(0);
  }
  await tick('salt').click();
  await expect(basket()).toContainText(['salt']);
});

test('a panel she opens after a tick stays open', async () => {
  await tick('milk').click();
  await expect(tick('milk')).toHaveAttribute('aria-checked', 'false');
  await page.getByLabel('Change: eggs').click();
  await page.waitForTimeout(2500);
  await expect(page.locator('.fh-pop[open]')).toHaveCount(1);
  await page.keyboard.press('Escape');
  await tick('milk').click();
  await expect(basket()).toHaveCount(5);
});

test('clearing finishes the shop, offers the things again, and can be undone', async () => {
  await saved(5);
  await expect(page.locator('#to-buy')).toContainText('Everything is in the basket');
  await page.getByRole('button', { name: 'Clear ticked' }).click();
  await expect(page.locator('#in-basket')).toHaveCount(0);
  await undo();
  await expect(basket()).toHaveCount(5);
  await expect(page.locator('#bought-before')).toHaveCount(0);
  await page.getByRole('button', { name: 'Clear ticked' }).click();
  await page.getByRole('button', { name: 'Add milk', exact: true }).click();
  await expect(open()).toHaveText(['milk']);
  await expect(page.getByRole('button', { name: 'Add milk', exact: true })).toHaveCount(0);
});

test('an item can be renamed and removed, both with undo', async () => {
  await page.getByLabel('Change: milk').click();
  await page.locator('#to-buy').getByLabel('Name', { exact: true }).fill('oat <b>milk</b> [mrql query="type = note"]');
  await page.locator('#to-buy').getByRole('button', { name: 'Save' }).click();
  await expect(open()).toHaveText(['oat <b>milk</b> [mrql query="type = note"]']);
  await expect(page.locator('#to-buy b')).toHaveCount(0);
  await undo();
  await expect(open()).toHaveText(['milk']);
  await page.getByLabel('Change: milk').click();
  await page.getByRole('button', { name: 'Remove from the list: milk' }).click();
  await expect(page.locator('#to-buy')).toContainText('Nothing to buy');
  await undo();
  await expect(open()).toHaveText(['milk']);
});

test('the same thing in another amount changes the line, and undo gives it back', async () => {
  await add('2 l milk and salt and pepper');
  await expect(open()).toHaveText(['2 l milk', 'salt and pepper']);
  await expect(status()).toHaveText('Added salt and pepper to the shopping list. Now 2 l milk instead of milk.');
  await undo();
  await expect(open()).toHaveText(['milk']);
});

test('an item renamed to one that is there becomes one line with it', async () => {
  await add('spuds 1 kg, 2 kg potatoes');
  await page.getByLabel('Change: spuds 1 kg').click();
  await page.locator('.fh-pop[open]').getByLabel('Name', { exact: true }).fill('Potatoes 1 kg');
  await page.keyboard.press('Enter');
  await expect(status()).toHaveText('That is one line with 2 kg potatoes now: 3 kg potatoes.');
  await expect(tick('3 kg potatoes')).toBeVisible();
  await undo();
  await expect(tick('2 kg potatoes')).toBeVisible();
  for (const label of ['spuds 1 kg', '2 kg potatoes']) {
    await page.getByLabel(`Change: ${label}`).click();
    await page.getByRole('button', { name: `Remove from the list: ${label}` }).click();
    await expect(tick(label)).toHaveCount(0);
  }
});

test('an amount typed beside another is asked about, and tins are not fresh ones', async () => {
  await add('5 carrots, 2 tins of tomatoes');
  await expect(open()).toHaveText(['5 carrots', 'milk', '2 tins of tomatoes']);
  await add('3 carrots');
  await expect(status()).toHaveText('Already on the shopping list: 5 carrots.');
  await page.locator('#fh-toast').getByRole('button', { name: 'Make it 8' }).click();
  await expect(tick('8 carrots')).toBeVisible();
  await undo();
  await expect(tick('5 carrots')).toBeVisible();
  await add('2 more carrots');
  await expect(tick('7 carrots')).toBeVisible();
  await undo();
  await expect(tick('5 carrots')).toBeVisible();
  await add('tomatoes');
  await expect(status()).toHaveText('Added tomatoes to the shopping list.');
  await expect(open()).toHaveText(['tomatoes', '5 carrots', 'milk', '2 tins of tomatoes']);
  for (const label of ['tomatoes', '5 carrots', '2 tins of tomatoes']) {
    await page.getByLabel(`Change: ${label}`).click();
    await page.getByRole('button', { name: `Remove from the list: ${label}` }).click();
    await expect(tick(label)).toHaveCount(0);
  }
});

test('a proper trip teaches the order, an odd one does not, and she can have the usual one back', async () => {
  const headings = page.locator('#to-buy h3');
  await add('bananas, cheese, bread rolls, candles, rice, juice, leek');
  const usual = ['bananas', 'leek', 'bread rolls', 'cheese', 'milk', 'rice', 'juice', 'candles'];
  await expect(open()).toHaveText(usual);
  for (const name of ['candles', 'juice', 'rice']) await tick(name).click();
  await saved(3);
  await page.getByRole('button', { name: 'Clear ticked' }).click();
  await add('candles, juice, rice');
  await expect(open()).toHaveText(usual);
  await expect(headings).toHaveCount(0);

  const trip = ['candles', 'juice', 'rice', 'cheese', 'bread rolls', 'leek', 'bananas'];
  for (const name of trip) await tick(name).click();
  await saved(7);
  await page.getByRole('button', { name: 'Clear ticked' }).click();
  await add('bananas, cheese, 6 bread rolls, candles');
  // What was never bought here stands on its shelf, among the things that were.
  await expect(open()).toHaveText(['candles', 'cheese', 'milk', '6 bread rolls', 'bananas']);
  await expect(headings).toHaveText(['In the order you go through the shop']);
  expect(await violations()).toEqual([]);
  await page.getByRole('button', { name: 'Usual order' }).click();
  await expect(status()).toHaveText('Now in the usual order of a shop.');
  await expect(open()).toHaveText(['bananas', '6 bread rolls', 'cheese', 'milk', 'candles']);
  await undo();
  await expect(open()).toHaveText(['candles', 'cheese', 'milk', '6 bread rolls', 'bananas']);
  await page.getByRole('button', { name: 'Usual order' }).click();
  await expect(headings).toHaveCount(0);
});

test('a long list has a heading for each part of the shop, and works as before', async ({ browser }) => {
  await add('leek, butter, rice, pasta, flour, juice, soap, peas');
  const headings = page.locator('#to-buy h3');
  await expect(headings).toHaveText(['Fruit and vegetables', 'Bread', 'Fridge', 'Dry goods, tins and the rest', 'Drinks', 'Household']);
  await expect(page.getByRole('list', { name: 'Fridge' }).getByRole('listitem')).toHaveCount(3);
  expect(await violations()).toEqual([]);
  // The keyboard goes from row to row, whatever stands between.
  await tick('6 bread rolls').focus();
  await page.keyboard.press('Space');
  await saved(1);
  await expect(tick('6 bread rolls')).toBeFocused();
  await expect(headings).toHaveCount(6);
  await page.keyboard.press('Tab');
  await page.keyboard.press('Tab');
  await expect(page.locator('ul[aria-labelledby="aisle-3"] [role=checkbox]').first()).toBeFocused();
  // From another phone: at the end, while the page is in use.
  const { c, p } = await phone(browser, hub.admin);
  await p.goto(PAGE);
  await p.locator('#shop-add-text').fill('plums');
  await p.keyboard.press('Enter');
  await expect(tick('plums', p)).toBeVisible();
  await c.close();
  await tick('soap').click();
  await saved(2);
  await expect(headings.last()).toHaveText('Just added');
  await expect(page.locator('#to-buy .fh-buys').last()).toContainText('plums');
  // Without reception.
  await page.route('**/api/do', (route) => route.abort());
  await add('sage');
  await expect(page.locator('#to-buy .fh-buys').first()).toContainText('sage');
  await tick('butter').click();
  await expect(tick('butter')).toBeChecked();
  await expect(headings).toHaveCount(7);
  await page.unroute('**/api/do');
  await page.evaluate(() => dispatchEvent(new Event('online')));
  await saved(3);
  await page.reload();
  await expect(headings).toHaveText(['Fruit and vegetables', 'Fridge', 'Dry goods, tins and the rest', 'Drinks', 'Household']);
  await expect(page.getByRole('list', { name: 'Fruit and vegetables' })).toContainText('plums');
  await page.emulateMedia({ media: 'print' });
  await expect(headings.first()).toBeVisible();
  await page.emulateMedia({ media: null });
  for (const name of await open().allTextContents()) if (name.trim() !== 'milk') await tick(name.trim()).click();
  await page.getByRole('button', { name: 'Clear ticked' }).click();
  await expect(open()).toHaveText(['milk']);
  await expect(headings).toHaveCount(0);
});

test('a store gets its own list, which can be put away and brought back', async () => {
  await page.locator('#shop-lists summary').click();
  await page.getByLabel('A separate list for a store').fill('Drugstore');
  await page.getByRole('button', { name: 'Make list' }).click();
  await page.waitForURL(/shopping\?list=\d+$/, { waitUntil: 'load' });
  await add('shampoo');
  await expect(status()).toHaveText('Added shampoo to the list Drugstore.');
  await expect(open()).toHaveText(['shampoo']);
  expect(await violations()).toEqual([]);
  // A line that names the store goes there.
  for (const text of ['drugstore: plasters', 'buy plasters at the drugstore']) {
    const r = await op({ op: 'capture', text });
    expect(r.message).toContain('the list Drugstore');
    if (r.undo) await op(r.undo);
  }
  // What is captured still goes to the everyday list.
  await op({ op: 'capture', text: 'buy rice' });
  await page.getByRole('link', { name: 'Shopping', exact: true }).last().click();
  await expect(open()).toHaveText(['milk', 'rice']);
  await page.goBack();
  await page.locator('#shop-lists summary').click();
  await page.getByRole('button', { name: 'Put this list away: Drugstore' }).click();
  await expect(page.locator('.fh-notice')).toContainText('Drugstore is put away');
  await expect(open()).toHaveText(['milk', 'rice']);
  await page.getByRole('button', { name: 'Bring it back: Drugstore' }).click();
  await expect(open()).toHaveText(['shampoo']);
});

test('an item moves to another list from its menu, with undo', async () => {
  await page.goto(PAGE);
  await expect(open()).toHaveText(['milk', 'rice']);
  await page.getByLabel('Change: rice').click();
  await page.getByRole('button', { name: 'Move to Drugstore: rice' }).click();
  await expect(status()).toHaveText('rice moved to Drugstore.');
  await expect(open()).toHaveText(['milk']);
  await page.getByRole('navigation', { name: 'Shopping lists' }).getByRole('link', { name: 'Drugstore' }).click();
  await expect(open()).toHaveText(['rice', 'shampoo']);
  await page.goBack();
  await page.getByLabel('Change: milk').click();
  await page.getByRole('button', { name: 'Move to Drugstore: milk' }).click();
  await expect(page.locator('#to-buy')).toContainText('Nothing to buy');
  await undo();
  await expect(open()).toHaveText(['milk']);
});

test('"buy bread" is bread, and pasted lines are separate things', async () => {
  await add('buy bread');
  await expect(open()).toHaveText(['bread', 'milk']);
  await page.locator('#shop-add-text').focus();
  await page.evaluate(() => {
    const data = new DataTransfer();
    data.setData('text/plain', '- 2 leeks\n[ ] honey\r\n3. olives\n');
    document.activeElement!.dispatchEvent(new ClipboardEvent('paste', { clipboardData: data, bubbles: true, cancelable: true }));
  });
  await expect(page.locator('#shop-add-text')).toHaveValue('2 leeks, honey, olives');
  await page.keyboard.press('Enter');
  await expect(open()).toHaveText(['2 leeks', 'bread', 'milk', 'honey', 'olives']);
});

test('the message after a tick is one low line, and the last row can be seen beside it', async () => {
  await add('a, b, c, d, e, f, g, h');
  await expect(open()).toHaveCount(13);
  await tick('a').click();
  await expect(status()).toHaveText('In the basket: a.');
  await saved(1);
  await page.evaluate(() => scrollTo(0, document.body.scrollHeight));
  const toast = (await page.locator('#fh-toast').boundingBox())!;
  expect(toast.height).toBeLessThanOrEqual(48);
  const last = (await page.locator('#in-basket .fh-shop__clear').boundingBox())!;
  expect(last.y + last.height).toBeLessThanOrEqual(toast.y);
  await expect(page.locator('#fh-toast')).toBeHidden({ timeout: 8000 });
  await tick('a').click();
  await expect(open()).toHaveCount(13);
});

test('the list is an ordinary note with a to-do block, and search finds it by an item', async () => {
  const { undo: back } = await op({ op: 'shop_add', items: ['cardamom'] });
  const found = (await (await hub.editor.get('/v1/search', { q: 'cardamom' })).json()).results;
  expect(found.map((r: { name: string }) => r.name)).toEqual(['Shopping']);
  await page.goto(`/note?id=${back.list}`);
  await expect(page.getByRole('checkbox', { name: 'cardamom' })).toBeVisible();
  await expect(page.getByText('Add a Todos block')).toHaveCount(0);
  // Ticked there, ticked here.
  await page.getByRole('checkbox', { name: 'cardamom' }).check();
  await page.waitForTimeout(500);
  await page.getByRole('link', { name: 'Open in the shopping list' }).click();
  await expect(basket()).toHaveText(['cardamom']);
});

test('a checklist without a list offers to make one on its page', async () => {
  const id = await createNote(hub.editor, { name: 'Packing list', noteTypeId: tax!.notes.checklist });
  await page.goto(`/note?id=${id}`);
  await page.getByLabel('What is on the list?').fill('Tent\n\nTorch');
  await page.getByRole('button', { name: 'Make the list' }).click();
  await expect(page.getByRole('checkbox', { name: 'Torch' })).toBeVisible();
  await expect(page.getByLabel('What is on the list?')).toHaveCount(0);
  await expect(page.getByRole('checkbox', { name: 'Tent' })).toBeVisible();
});

test('the message after a tick goes soon, but not from under her hand', async () => {
  await page.goto(PAGE);
  await page.locator('#shop-add-text').fill('corn, fennel, chard');
  await page.keyboard.press('Enter');
  await expect(status()).toContainText('Added');
  const toast = page.locator('#fh-toast');
  await page.getByRole('checkbox', { name: /^corn/ }).click();
  await expect(status()).toHaveText('In the basket: corn.');
  await expect(toast).toBeHidden({ timeout: 4500 });
  await page.getByRole('checkbox', { name: /^fennel/ }).click();
  await expect(status()).toHaveText('In the basket: fennel.');
  await page.locator('#fh-undo').focus();
  await page.waitForTimeout(7000);
  await expect(toast).toBeVisible();
  await page.keyboard.press('Enter');
  await expect(page.locator('#to-buy').getByRole('checkbox', { name: /^fennel/ })).not.toBeChecked();
});

test('the same thing on two lists is said, and one tap leaves it on one', async () => {
  await page.goto(PAGE);
  await page.locator('#shop-lists summary').first().click();
  await page.locator('#shop-new-name').fill('Farm shop');
  await page.getByRole('button', { name: 'Make list' }).click();
  await page.waitForURL(/list=\d+/);
  await page.locator('#shop-add-text').fill('2 packs quark');
  await page.keyboard.press('Enter');
  await expect(status()).toContainText('Farm shop');
  await page.goto(PAGE);
  await page.locator('#shop-add-text').fill('quark');
  await page.keyboard.press('Enter');
  await expect(status()).toContainText('On Farm shop as well: 2 packs quark.');
  await page.locator('#fh-offer').click();
  await expect(status()).toContainText('now: 2 packs quark.');
  await expect(page.locator('.fh-buy', { hasText: 'quark' })).toHaveCount(1);
  await expect(page.locator('.fh-buy', { hasText: 'quark' })).toContainText('2 packs quark');
});

test('clearing puts what is unticked back to buy, and counts anew', async () => {
  await page.goto(PAGE);
  while (await open().count()) await open().first().click();
  await expect(open()).toHaveCount(0);
  await expect(page.locator('#to-buy h2')).toHaveText('To buy');
  await page.waitForTimeout(1500);
  await page.reload();
  await page.getByRole('button', { name: 'Clear ticked' }).click();
  await add('plums, quinces');
  await expect(open()).toHaveCount(2);
  await tick('plums').click();
  await saved(1);
  await page.reload();
  await tick('quinces').click();
  await tick('plums').click();
  await expect(page.locator('#to-buy h2')).toHaveText('To buy (1)');
  await saved(1);
  await page.getByRole('button', { name: 'Clear ticked' }).click();
  await expect(status()).toContainText('Cleared quinces.');
  await expect(page.locator('#to-buy .fh-buy')).toHaveText([/^plums/]);
  await expect(page.locator('#to-buy h2')).toHaveText('To buy (1)');
  await expect(page.locator('#in-basket')).toHaveCount(0);
  await expect(page.locator('#fh-live')).not.toContainText('ticked just now');
});

test('without reception the number counts what is still to buy, and a bracket stays together', async () => {
  await add('sage, thyme, dill');
  await expect(page.locator('#to-buy h2')).toHaveText('To buy (4)');
  await page.waitForTimeout(1500);
  await page.route('**/api/do', (route) => route.abort());
  await tick('sage').click();
  await tick('dill').click();
  await add('gift for Lena (climbing chalk, size M)');
  await expect(page.locator('.fh-buy--waits')).toHaveText(['gift for Lena (climbing chalk, size M)not sent yet']);
  await expect(page.locator('#to-buy h2')).toHaveText('To buy (3)');
  await page.unroute('**/api/do');
  await expect(page.locator('.fh-buy--waits')).toHaveCount(0, { timeout: 10_000 });
  await expect(tick('gift for Lena (climbing chalk, size M)')).toBeVisible();
  await expect(page.locator('#to-buy h2')).toHaveText('To buy (3)');
});

test('bought before names things without amounts, and no message leads to the page she is on', async () => {
  await page.waitForTimeout(1500);
  await page.reload();
  await page.getByRole('button', { name: 'Clear ticked' }).click();
  await add('1 cauliflower, pizza for dinner');
  await tick('1 cauliflower').click();
  await tick('pizza for dinner').click();
  await saved(2);
  await page.getByRole('button', { name: 'Clear ticked' }).click();
  await expect(status()).toContainText('Cleared');
  const chips = page.locator('#bought-before');
  // It was bought once, and what was bought twice fills the row first.
  const often = (await listOf())?.often ?? '';
  expect(often).toMatch(/(^|; )cauliflower(;|$)/);
  expect(often).not.toContain('for dinner');
  await expect(chips).not.toContainText('for dinner');
  await expect(chips).not.toContainText('1 ');
  const day = ['monday', 'tuesday', 'wednesday', 'thursday', 'friday', 'saturday', 'sunday'][(new Date().getDay() + 6) % 7];
  await createNote(hub.admin, { name: 'Radish toast', noteTypeId: tax!.notes.recipe, description: '## Ingredients\n\n- 3 radishes\n- 1 loaf' });
  await op({ op: 'dinners', week: new Date().toLocaleDateString('sv'), [day]: 'Radish toast' });
  await page.goto(PAGE);
  await expect(page.locator('.fh-need')).toContainText('Tonight, not on the list: 3 radishes and 1 loaf.');
  await page.locator('.fh-need').getByRole('button', { name: /^Add/ }).click();
  await expect(status()).toContainText('Added 3 radishes and 1 loaf to the shopping list.');
  await expect(status().getByRole('link')).toHaveCount(0);
});
