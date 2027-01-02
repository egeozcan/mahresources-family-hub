/**
 * Recipes to Google Tasks: each a task in the list "Shopping", each of its ingredients a subtask, sent by the browser with
 * the account of whoever presses the button. Google itself is made up here (tests/fixtures/google.ts).
 */
import { test, expect, Browser, Page } from '@playwright/test';
import { startHub, Hub, Client, api } from '../fixtures/hub';
import { prepare, signedIn, addDays, isoDay, weekdayOf, HUB_PATH, Tax } from '../fixtures/hub-data';
import { createNote } from '../fixtures/seed';
import { FakeGoogle, CLIENT_ID } from '../fixtures/google';
import { checkState } from '../fixtures/state';

const PICKER = `${HUB_PATH}/shopping?from=recipes`;
const LATER = addDays(isoDay(new Date()), 3);
const recipes: Record<string, number> = {};
let hub: Hub;
let tax: Tax | undefined;

async function settings(values: Record<string, unknown>) {
  const res = await hub.admin.postJSON('/v1/plugin/settings', values, { name: 'family-hub' });
  if (!res.ok()) throw new Error(`the settings were refused: ${res.status()} ${await res.text()}`);
}

test.beforeAll(async () => {
  hub = await startHub();
  tax = await prepare(hub);
  if (!tax) return;
  await settings({ google_client_id: CLIENT_ID });
  const list = (text: string) => (text ? `## Ingredients\n\n- ${text.split('; ').join('\n- ')}` : '');
  const make = async (name: string, text: string, meta = {}) => { recipes[name] = await createNote(hub.admin, { name, noteTypeId: tax!.notes.recipe, description: list(text), meta }); };
  await make('Vegetable curry', '2 onions; 400 ml coconut milk');
  await make('Lentil soup', '300 g red lentils; 2 onions, chopped; salt', { servings: 4 });
  await make('Risotto', '300 g rice; 1 onion');
  await make('Goulash', '');
  // More than a phone shows at once, so that the buttons stick to its lower edge.
  for (let i = 1; i <= 12; i += 1) await make(`Waffles ${i}`, `${i} eggs`);
  const planned = await Client.read(await hub.admin.postJSON(api('api/do'), { op: 'dinners', week: LATER, [weekdayOf(LATER)]: 'Vegetable curry' }));
  if (!planned.body.ok) throw new Error(JSON.stringify(planned.body));
});
test.afterAll(async () => { await hub?.stop(); });
test.beforeEach(() => { test.skip(!tax, 'this binary lacks the host APIs the hub needs'); });

/** A phone of the editor, with a Google of its own. */
async function phone(browser: Browser, path = PICKER) {
  const google = new FakeGoogle();
  const context = await signedIn(browser, hub, hub.editor);
  await google.visit(context);
  const page = await context.newPage();
  await page.setViewportSize({ width: 390, height: 844 });
  await page.goto(path);
  return { page, google, close: () => context.close() };
}
const box = (page: Page, name: string) => page.locator('#from-recipes').getByRole('checkbox', { name: new RegExp(`^${name}`) });
const button = (page: Page) => page.locator('[data-fh-google]');
const toast = (page: Page) => page.locator('#fh-status');
const SOUP = { 'Lentil soup': ['300 g red lentils', '2 onions', 'salt'] };
const RISOTTO = { Risotto: ['300 g rice', '1 onion'] };

test('what is ticked becomes a task each, with all its ingredients in order, in a new list', async ({ browser }) => {
  const { page, google, close } = await phone(browser);
  await expect(button(page)).toHaveText('Send to Google Tasks');
  await button(page).click();
  await expect(toast(page)).toHaveText('Tick a recipe first.');
  await page.getByRole('button', { name: 'Dismiss message' }).click();
  // Where the keyboard is, is never under the two buttons that stay in view.
  await page.getByLabel('Find a recipe').focus();
  for (let i = 0; i < 12; i += 1) {
    await page.keyboard.press('Tab');
    const over = await page.evaluate(() => document.activeElement!.getBoundingClientRect().bottom - document.querySelector('.fh-stay')!.getBoundingClientRect().top);
    expect(over).toBeLessThanOrEqual(1);
  }
  await box(page, 'Vegetable curry').check();
  await box(page, 'Lentil soup').check();
  await page.getByLabel('for how many, Lentil soup').fill('6');
  await box(page, 'Risotto').check();
  await checkState(page, 'google-tasks', '#from-recipes');
  expect(google.asked, 'nothing is asked of Google before she wants it').toEqual([]);

  await button(page).click();
  await expect(toast(page)).toHaveText('Vegetable curry, Lentil soup and Risotto are in Google Tasks now, in the list “Shopping”.');
  await expect(button(page)).toHaveText('Send to Google Tasks');
  expect(google.shown('Shopping')).toEqual([
    { 'Vegetable curry': ['2 onions', '400 ml coconut milk'] },
    { 'Lentil soup': ['450 g red lentils', '3 onions', 'salt'] },
    RISOTTO,
  ]);
  expect(google.shown('My Tasks')).toEqual([]);
  expect(google.wanted).toEqual([{ client_id: CLIENT_ID, scope: 'https://www.googleapis.com/auth/tasks', prompt: '' }]);

  // The hub's own list is another matter.
  await page.goto(`${HUB_PATH}/shopping`);
  await expect(page.locator('#to-buy')).toContainText('Nothing is on the list yet.');
  await close();
});

test('a list that is there is used, and signed in once is enough for a while', async ({ browser }) => {
  const { page, google, close } = await phone(browser);
  google.lists.push({ id: 'list-2', title: 'shopping' });
  await box(page, 'Lentil soup').check();
  await page.getByLabel('for how many, Lentil soup').fill('4');
  await button(page).click();
  await expect(toast(page)).toHaveText('Lentil soup is in Google Tasks now, in the list “shopping”.');
  await box(page, 'Lentil soup').uncheck();
  await box(page, 'Risotto').check();
  await box(page, 'Goulash').check();
  await button(page).click();
  await expect(toast(page)).toHaveText('Risotto is in Google Tasks now, in the list “shopping”. Goulash has no ingredients yet and was not sent.');
  expect(google.shown('shopping')).toEqual([RISOTTO, SOUP]);
  expect(google.lists).toHaveLength(2);
  expect(google.asked.filter((one) => one === 'sign-in' || one === 'script')).toEqual(['script', 'sign-in']);
  await close();
});

test('one recipe from its panel on the Week page, as it is written', async ({ browser }) => {
  const { page, google, close } = await phone(browser, `${HUB_PATH}/week?recipe=${recipes['Lentil soup']}`);
  await checkState(page, 'google-tasks-one', '#pick');
  await button(page).click();
  await expect(toast(page)).toHaveText('Lentil soup is in Google Tasks now, in the list “Shopping”.');
  expect(google.shown('Shopping')).toEqual([SOUP]);

  await page.goto(`${HUB_PATH}/week?recipe=${recipes.Goulash}`);
  await button(page).click();
  await expect(toast(page)).toHaveText('Nothing was sent. Goulash has no ingredients yet.');
  expect(google.shown('Shopping')).toEqual([SOUP]);
  await close();
});

test('Google asks to slow down: it waits and goes on, and nothing is there twice', async ({ browser }) => {
  const { page, google, close } = await phone(browser);
  google.answers.set(2, { status: 429 }).set(4, { status: 403, reason: 'userRateLimitExceeded' });
  await box(page, 'Risotto').check();
  await button(page).click();
  await expect(button(page)).toHaveText('Waiting for Google, 1 of 3…');
  await expect(button(page)).toHaveAttribute('aria-disabled', 'true');
  await button(page).click(); // While it sends, another tap does nothing.
  await expect(toast(page)).toHaveText('Risotto is in Google Tasks now, in the list “Shopping”.', { timeout: 15_000 });
  expect(google.shown('Shopping')).toEqual([RISOTTO]);
  await close();
});

for (const [how, answer, why] of [
  ['the line is lost', 'lost', 'The connection to Google was lost.'],
  ['Google fails', { status: 500 }, 'Google did not accept the next one.'],
  ['access has ended', 'expired', 'Google wants you to sign in again.'],
] as const) {
  test(`${how} midway: the rest goes on from there`, async ({ browser }) => {
    const { page, google, close } = await phone(browser);
    await box(page, 'Lentil soup').check();
    await page.getByLabel('for how many, Lentil soup').fill('4');
    await box(page, 'Risotto').check();
    if (answer === 'expired') google.answers.set(4, { status: 401, reason: 'authError' });
    else google.answers.set(4, answer);
    await button(page).click();
    await expect(toast(page)).toHaveText(`3 of 7 are in Google Tasks. ${why}`);
    await expect(button(page)).toHaveText('Send the rest');
    if (answer === 'expired') google.expire();
    // Right where she is, the message does not lie over the button it speaks of, nor the two buttons on each other.
    await page.getByLabel('Find a recipe').focus();
    const at = (await button(page).boundingBox())!;
    const other = (await page.locator('#from-recipes-go').boundingBox())!;
    const said = (await page.locator('#fh-toast').boundingBox())!;
    expect(at.y).toBeGreaterThan(0);
    expect(at.y + at.height, 'the message lies over the button it speaks of').toBeLessThanOrEqual(said.y);
    expect(at.x >= other.x + other.width + 4 || at.y >= other.y + other.height + 4, 'the buttons touch').toBe(true);
    // Drawn again, the page still knows.
    await page.evaluate(() => (window as any).FamilyHub.refresh());
    await expect(button(page)).toHaveText('Send the rest');
    await checkState(page, 'google-tasks-rest', '#from-recipes');
    await button(page).click();
    await expect(toast(page)).toHaveText('Lentil soup and Risotto are in Google Tasks now, in the list “Shopping”.');
    await expect(button(page)).toHaveText('Send to Google Tasks');
    expect(google.shown('Shopping')).toEqual([SOUP, RISOTTO]);
    expect(google.asked.filter((one) => one === 'sign-in')).toHaveLength(answer === 'expired' ? 2 : 1);
    await close();
  });
}

test('without access nothing is sent, and the next press tries again', async ({ browser }) => {
  const { page, google, close } = await phone(browser);
  await box(page, 'Risotto').check();
  for (const [how, says] of [
    ['closed', "Nothing was sent. Google's window was closed."],
    ['refused', 'Nothing was sent. Google did not get your permission.'],
    ['unticked', 'Nothing was sent. Google did not get your permission.'],
    ['blocked', "Nothing was sent. Your browser blocked Google's window. Press the button once more."],
  ] as const) {
    google.window = how;
    await button(page).click();
    await expect(toast(page)).toHaveText(says);
    await expect(button(page)).toHaveText('Send to Google Tasks');
  }
  google.window = 'access';
  await button(page).click();
  await expect(toast(page)).toContainText('Risotto is in Google Tasks now');
  expect(google.shown('Shopping')).toEqual([RISOTTO]);
  await close();
});

test('Google cannot be reached, or the API is not switched on', async ({ browser }) => {
  const { page, google, close } = await phone(browser);
  await box(page, 'Risotto').check();
  await page.route('https://accounts.google.com/**', (route) => route.abort());
  await button(page).click();
  await expect(toast(page)).toHaveText('Nothing was sent. The connection to Google was lost.');
  await page.unroute('https://accounts.google.com/**');
  google.answers.set(1, { status: 403, reason: 'accessNotConfigured' });
  await button(page).click();
  await expect(toast(page)).toHaveText('Nothing was sent. The Google Tasks API is not enabled for the client ID of this hub. An administrator can enable it in the Google Cloud console.');
  await button(page).click();
  await expect(toast(page)).toContainText('Risotto is in Google Tasks now');
  await close();
});

test('whoever leaves while it sends is asked first', async ({ browser }) => {
  const { page, google, close } = await phone(browser);
  google.answers.set(2, { status: 429 });
  await box(page, 'Risotto').check();
  await button(page).click();
  await expect(button(page)).toHaveText('Waiting for Google, 1 of 3…');
  const asked = page.waitForEvent('dialog');
  const leaving = page.goto(HUB_PATH).catch(() => null);
  const dialog = await asked;
  expect(dialog.type()).toBe('beforeunload');
  await dialog.dismiss();
  await leaving;
  await expect(toast(page)).toContainText('Risotto is in Google Tasks now', { timeout: 15_000 });
  await page.goto(HUB_PATH); // Not any more, once all of it is there.
  await expect(page.locator('#browse')).toBeVisible();
  await close();
});

test('without a client ID there is no button and nothing of Google', async ({ browser }) => {
  await settings({ google_client_id: '' });
  for (const path of [PICKER, `${HUB_PATH}/week?recipe=${recipes.Risotto}`]) {
    const { page, google, close } = await phone(browser, path);
    await expect(page.locator('#from-recipes, #pick')).toBeVisible();
    await expect(button(page)).toHaveCount(0);
    await expect(page.locator('script[src*="google"]')).toHaveCount(0);
    expect(google.asked).toEqual([]);
    await close();
  }
  await settings({ google_client_id: CLIENT_ID });
});
