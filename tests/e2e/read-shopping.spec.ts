/**
 * "From recipes" on the Shopping page: ticking recipes, one list of what they need, and that on the shopping list in one go,
 * with an AI for the recipes without ingredients and without one.
 */
import { test, expect, Browser, Page } from '@playwright/test';
import { api, Client } from '../fixtures/hub';
import { startReading, reader, pressSend, review, offerAI, RecipeSite, recipePage, Reading } from '../fixtures/ai';
import { addDays, isoDay } from '../fixtures/hub-data';
import { pageFor } from '../fixtures/pages';
import { createGroup, createNote } from '../fixtures/seed';
import { checkState, photoOf, uploadFile } from '../fixtures/state';

const SHOPPING = '/plugins/family-hub/shopping';
const TODAY = isoDay(new Date());
const LATER = addDays(TODAY, 3);
const DAYS = ['sunday', 'monday', 'tuesday', 'wednesday', 'thursday', 'friday', 'saturday'];

let reading: Reading | undefined;
let site: RecipeSite;
const recipes: Record<string, number> = {};

async function op(client: Client, body: Record<string, unknown>) {
  const answer = await (await client.postJSON(api('api/do'), body)).json();
  if (!answer.ok) throw new Error(`${body.op}: ${answer.error}`);
  return answer;
}
const plan = (day: string, dish: string) => op(reading!.hub.admin, { op: 'dinners', week: day, [DAYS[new Date(`${day}T12:00:00Z`).getUTCDay()]]: dish });

test.beforeAll(async ({ browser }) => {
  test.setTimeout(180_000);
  reading = await startReading();
  site = await RecipeSite.start();
  if (!reading) return;
  const { hub, tax } = reading;
  await createGroup(hub.admin, { name: 'Mira Example', categoryId: tax.groups.person, meta: { role: 'parent' } });
  await createGroup(hub.admin, { name: 'Jonas Example', categoryId: tax.groups.person, meta: { role: 'partner' } });
  await createGroup(hub.admin, { name: 'Theo Example', categoryId: tax.groups.person, meta: { role: 'child', health: { allergies: 'peanuts' } } });
  site.pages['/soup'] = recipePage({ name: 'Leek soup', recipeYield: '4', recipeIngredient: ['3 leeks', '1 l vegetable stock'] });
  site.pages['/words'] = '<html><body><p>Leeks, and patience.</p></body></html>';
  const list = (text: string) => `## Ingredients\n\n- ${text.split(', ').join('\n- ')}`;
  const make = async (name: string, description: string, meta = {}) => { recipes[name] = await createNote(hub.admin, { name, noteTypeId: tax.notes.recipe, description, meta }); };
  await make('Vegetable curry', list('2 onions, 400 ml coconut milk, 100 g peanuts'), { servings: 3 });
  await make('Lentil soup', list('3 onions, 300 g red lentils, salt'), { servings: 3 });
  await make('Risotto', list('300 g rice, 1 onion'));
  await make('Leek soup', `From [127.0.0.1](${site.url}/soup)`);
  await make('Old quiche', `From [127.0.0.1](${site.url}/words)`);
  await make('Goulash', '');
  await make('Bean stew', '');
  for (let i = 1; i <= 9; i += 1) await make(`Pancakes ${i}`, list(`${i} eggs`), { servings: 4 });
  const page = await browser.newPage();
  const id = await uploadFile(hub.admin, await photoOf(page, ['Goulash', '500 g beef', '4 onions']));
  await page.close();
  await op(hub.admin, { op: 'recipe_change', id: recipes.Goulash, resource_ids: [id] });
  await plan(LATER, 'Vegetable curry');
});
test.afterAll(async () => {
  await reading?.stop();
  await site?.stop();
});
test.beforeEach(async () => {
  test.skip(!reading, 'this host has no agent for plugins');
  reading!.ai.reset();
});

/** The Shopping page as somebody of its own, with nothing on the list. */
async function shopping(browser: Browser, path = SHOPPING): Promise<{ page: Page; close: () => Promise<void> }> {
  const { ctx, page } = await pageFor(browser, reading!.hub, await reader(reading!.hub));
  await page.setViewportSize({ width: 390, height: 844 });
  await page.goto(path);
  return { page, close: () => ctx.close() };
}
const picker = (page: Page) => page.locator('#from-recipes');
const needs = (page: Page) => page.locator('#recipe-needs');
const box = (page: Page, name: string | RegExp) => needs(page).getByRole('checkbox', { name });
const toast = (page: Page) => page.locator('#fh-status');
const listed = (page: Page) => page.locator('#to-buy .fh-buy__label');
/** Ticks these and goes on to what they need. */
async function choose(page: Page, ...names: string[]) {
  await page.getByRole('link', { name: 'From recipes' }).click();
  for (const name of names) await picker(page).getByRole('checkbox', { name: new RegExp(`^${name}`) }).check();
  await picker(page).getByRole('button', { name: /^Show what/ }).click();
  await expect(needs(page)).toBeVisible();
}

test('a list on paper is read from its photo, looked over and put on the list', async ({ browser }) => {
  const { page, close } = await shopping(browser);
  reading!.ai.answers({ entries: [{ n: 1, kind: 'shopping', lines: ['2 l milk', 'dishwasher salt', 'bread'], quote: 'milk 2 l', files: [1] }] });
  const [chooser] = await Promise.all([page.waitForEvent('filechooser'), page.getByRole('button', { name: 'From a photo, with AI' }).click()]);
  await chooser.setFiles(await photoOf(page, ['milk 2 l', 'dishwasher salt', 'bread']));
  await expect(review(page).locator('main')).toContainText('This is a shopping list.');
  expect(reading!.ai.requests).toHaveLength(0);
  await pressSend(page);
  await page.waitForURL(/\/read\?id=/);
  await expect(page.locator('#read-1')).toContainText('dishwasher salt');
  const checked = page.url();
  await page.locator('#read-save').click();
  await expect(page.locator('#read-title')).toHaveText('3 things are on the list');
  await page.locator('#read').getByRole('link', { name: 'Back to Shopping' }).click();
  await page.waitForURL(/\/shopping$/);
  for (const thing of ['2 l milk', 'dishwasher salt', 'bread']) await expect(page.locator('#to-buy')).toContainText(thing);
  await page.goto(checked);
  await page.getByRole('button', { name: 'Undo it' }).click();
  await expect(page.locator('#read-save')).toBeVisible();
  await page.goto(SHOPPING);
  await expect(listed(page)).toHaveCount(0);
  await close();
});

test('several recipes become one list, and one undo takes it back', async ({ browser }) => {
  const { page, close } = await shopping(browser);
  await checkState(page, 'shopping', '.fh-shop__add');
  await page.getByRole('link', { name: 'From recipes' }).click();
  await expect(picker(page).getByRole('heading', { name: 'Planned' })).toBeVisible();
  await expect(picker(page).locator('#picks-planned li')).toHaveCount(1);
  await expect(picker(page).locator('#picks-planned')).toContainText('Vegetable curry');
  await checkState(page, 'recipes-to-tick', '#from-recipes');

  // Found by its name, and ticked with the keyboard.
  await picker(page).getByLabel('Find a recipe').fill('lentil');
  await expect(page.locator('#picks-find-says')).toHaveText('1 found');
  await expect(picker(page).getByRole('checkbox')).toHaveCount(1);
  await page.keyboard.press('Tab');
  await expect(picker(page).getByRole('checkbox', { name: /^Lentil soup/ })).toBeFocused();
  await page.keyboard.press('Space');
  const many = picker(page).getByLabel('for how many, Lentil soup');
  await expect(many).toHaveValue('3');
  await page.keyboard.press('Tab');
  await expect(many).toBeFocused();
  await many.fill('6');
  await expect(picker(page).getByRole('button', { name: 'Show what it needs' })).toBeVisible();
  await picker(page).getByLabel('Find a recipe').fill('');
  await picker(page).getByRole('checkbox', { name: /^Vegetable curry/ }).check();
  await picker(page).getByRole('checkbox', { name: /^Risotto/ }).check();
  await expect(picker(page).locator('li', { hasText: 'Risotto' })).toContainText('as it is written');
  await checkState(page, 'recipes-ticked', '#from-recipes');
  // Where the keyboard is, is never under the button that stays in view.
  await picker(page).getByLabel('Find a recipe').focus();
  for (let i = 0; i < 16; i += 1) {
    await page.keyboard.press('Tab');
    const over = await page.evaluate(() => document.activeElement!.getBoundingClientRect().bottom - document.querySelector('#from-recipes .fh-stay')!.getBoundingClientRect().top);
    expect(over).toBeLessThanOrEqual(1);
    if (await page.evaluate(() => document.activeElement?.matches('li:last-child input'))) break;
  }
  await picker(page).getByRole('button', { name: 'Show what the 3 need' }).click();

  await expect(needs(page)).toContainText('Risotto as it is written');
  await expect(box(page, /^9 onions/)).toBeChecked();
  await expect(box(page, /^600 g red lentils/)).toBeChecked();
  await expect(needs(page).locator('li', { hasText: '100 g peanuts' })).toContainText('Allergy');
  await expect(box(page, /^salt/)).toHaveCount(0);
  await needs(page).getByText('1 already on the list or at home').click();
  await expect(box(page, /^salt/)).not.toBeChecked();
  await checkState(page, 'recipes-needs', '#recipe-needs');
  await box(page, /^300 g rice/).uncheck();
  await expect(needs(page).getByRole('button', { name: 'Put 4 things on the list' })).toBeVisible();

  // Back to the ticks, which are there, and on again: so is what she unticked.
  await needs(page).getByRole('link', { name: 'Choose others' }).click();
  await expect(picker(page).getByRole('checkbox', { checked: true })).toHaveCount(3);
  await expect(picker(page).getByLabel('for how many, Lentil soup')).toHaveValue('6');
  await picker(page).getByRole('button', { name: 'Show what the 3 need' }).click();
  await expect(box(page, /^300 g rice/)).not.toBeChecked();
  await needs(page).getByRole('button', { name: 'Put 4 things on the list' }).click();

  await expect(toast(page)).toContainText('Left out this time: rice.');
  await expect(needs(page)).toHaveCount(0);
  await expect(page).toHaveURL(new RegExp(`${SHOPPING}$`));
  await expect(page.locator('#to-buy-h')).toBeFocused();
  await expect(listed(page)).toHaveText([/^9 onions$/, /^400.ml coconut milk$/, /^100.g peanuts$/, /^600.g red lentils$/]);
  await checkState(page, 'recipes-on-the-list', '#to-buy');
  await page.getByRole('button', { name: 'Undo' }).click();
  await expect(listed(page)).toHaveCount(0);
  await close();
});

test('recipes without ingredients: from the link, from the photo and suggested, in one list', async ({ browser }) => {
  const { ai, hub } = reading!;
  ai.answers({ recipes: [{ n: 1, lines: ['400 g beans', '50 g peanuts'] }, { n: 2, lines: ['500 g beef', '4 onions'], servings: 4 }] });
  const { page, close } = await shopping(browser);
  await choose(page, 'Lentil soup', 'Leek soup', 'Goulash', 'Bean stew', 'Old quiche');
  await expect(needs(page)).toContainText('4 have no ingredients yet:');
  await expect(needs(page).locator('.fh-need__bare', { hasText: 'Goulash' })).toContainText('(a photo)');
  await checkState(page, 'recipes-bare', '#recipe-needs');

  // The page says its ingredients itself: nothing goes to an AI for that.
  await box(page, /^300 g red lentils/).uncheck();
  await needs(page).getByRole('button', { name: /^Read it from its link ?, Leek soup$/ }).click();
  await expect(page.locator('#recipe-needs-found')).toBeFocused();
  await expect(page.locator('#recipe-needs-found')).toHaveText('Ingredients found for Leek soup.');
  await expect(box(page, /^2 leeks|^3 leeks|^2¼ leeks/)).toBeChecked();
  await expect(needs(page).locator('li', { hasText: 'leeks' })).toContainText('from its page');
  await expect(box(page, /^300 g red lentils/)).not.toBeChecked();
  expect(ai.requests).toHaveLength(0);
  await needs(page).getByRole('button', { name: /^Read it from its link ?, Old quiche$/ }).click();
  await expect(needs(page).locator('.fh-from__says')).toContainText('Copy them from there: “Add them” leads to where they go.');
  await checkState(page, 'recipes-page-in-words', '#recipe-needs');

  // Without the page of the quiche, which would be read again.
  await needs(page).getByRole('link', { name: 'Choose others' }).click();
  await picker(page).getByRole('checkbox', { name: /^Old quiche/ }).uncheck();
  await picker(page).getByRole('button', { name: 'Show what the 4 need' }).click();
  await needs(page).getByRole('button', { name: 'Read or suggest their ingredients with AI' }).click();
  await expect(review(page).locator('main')).toContainText('Goulash');
  await expect(review(page).locator('main')).toContainText('Leave out, because it is not eaten here: peanuts.');
  expect(ai.requests).toHaveLength(0);
  await pressSend(page);
  await expect(page.locator('#recipe-needs-found')).toContainText('An AI can be wrong: compare the amounts.');
  expect(ai.requests).toHaveLength(1);
  expect(ai.pictures()).toBe(1);
  await expect(needs(page).locator('li.fh-ai', { hasText: '400 g beans' })).toContainText('suggested by AI');
  await expect(needs(page).locator('li.fh-ai', { hasText: '50 g peanuts' })).toContainText('Allergy');
  await expect(needs(page).locator('li.fh-ai', { hasText: 'beef' })).toContainText('read from its photo by AI');
  await expect(needs(page).getByRole('checkbox', { name: /^Goulash/ })).toBeChecked();
  await expect(needs(page).getByRole('checkbox', { name: /^Bean stew/ })).not.toBeChecked();
  await needs(page).getByText('Compare with its photo').click();
  await expect(needs(page).getByAltText('Photo of Goulash')).toBeVisible();
  await checkState(page, 'recipes-found', '#recipe-needs');
  await page.reload();
  await expect(needs(page).locator('li.fh-ai', { hasText: '400 g beans' })).toBeVisible();
  // She looks at Today, and comes back by the menu.
  await page.goto('/plugins/family-hub/index');
  await page.goto(SHOPPING);
  await expect(needs(page)).toHaveCount(0);
  await page.getByRole('link', { name: 'Go on with the recipes from before' }).click();
  await expect(needs(page).locator('li.fh-ai', { hasText: '400 g beans' })).toBeVisible();

  await needs(page).getByRole('button', { name: /^Put \d+ things on the list$/ }).click();
  await expect(toast(page)).toContainText('Written into the recipes: Goulash and Leek soup.');
  await expect(listed(page).filter({ hasText: /400.g beans/ })).toHaveCount(1);
  const text = async (id: number) => (await (await hub.admin.get(`/v1/note?id=${id}`)).json()).Description;
  expect(await text(recipes.Goulash)).toContain('- 500 g beef');
  expect(await text(recipes['Bean stew'])).toBe('');
  await page.getByRole('button', { name: 'Undo' }).click();
  await expect(listed(page)).toHaveCount(0);
  expect(await text(recipes.Goulash)).toBe('');
  await page.goto(SHOPPING);
  await expect(page.locator('[data-fh-go-on]')).toBeHidden();
  await close();
});

test('she adds the ingredients of one herself and comes back to her ticks', async ({ browser }) => {
  const { page, close } = await shopping(browser);
  await choose(page, 'Lentil soup', 'Bean stew');
  await box(page, /^3 onions/).uncheck();
  await needs(page).getByRole('link', { name: /^Add them ?, Bean stew$/ }).click();
  await expect(page.getByLabel(/Ingredients, one per line/)).toBeVisible();
  await expect(page.getByRole('link', { name: 'Back to the shopping list' })).toBeVisible();
  await page.getByLabel(/Ingredients, one per line/).fill('400 g beans\n2 carrots');
  await page.getByRole('button', { name: 'Save the recipe' }).click();
  await page.locator('#fh-toast').getByRole('button', { name: 'Back to the shopping list' }).click();
  await expect(box(page, /^400 g beans/)).toBeChecked();
  await expect(box(page, /^3 onions/)).not.toBeChecked();
  await close();
  await op(reading!.hub.admin, { op: 'recipe_change', id: recipes['Bean stew'], ingredients: '400 g beans' });
});

test('a planned dinner is counted once, and what was found is noted for it', async ({ browser }) => {
  await plan(TODAY, 'Goulash');
  const { ai } = reading!;
  ai.answers({ recipes: [{ n: 1, lines: ['500 g beef', '4 onions'], servings: 3 }] });
  const { page, close } = await shopping(browser);
  await choose(page, 'Goulash', 'Vegetable curry', 'Lentil soup');
  await needs(page).getByRole('button', { name: 'Read its ingredients with AI' }).click();
  await pressSend(page);
  await expect(box(page, /^9 onions/)).toBeChecked();
  // Left out of the recipe, it is on the list and not in the plan; the list says so at once.
  await needs(page).getByRole('checkbox', { name: /^Goulash/ }).uncheck();
  await expect(page).toHaveURL(/flip=/);
  await expect(needs(page).getByRole('checkbox', { name: /^Goulash/ })).not.toBeChecked();
  await needs(page).getByRole('checkbox', { name: /^Goulash/ }).check();
  await expect(page).not.toHaveURL(/flip=/);
  await needs(page).getByRole('button', { name: /^Put \d+ things on the list$/ }).click();
  await expect(toast(page)).toContainText('Written into the recipe: Goulash.');
  await expect(listed(page).filter({ hasText: '9 onions' })).toHaveCount(1);

  await choose(page, 'Goulash', 'Vegetable curry');
  await expect(needs(page)).toContainText('Nothing is missing. Tick what you need once more.');
  await checkState(page, 'recipes-nothing-missing', '#recipe-needs');
  await needs(page).getByRole('link', { name: 'Never mind' }).click();
  await expect(needs(page)).toHaveCount(0);
  await close();
});

test('without an AI everything else works, and the word is not there', async ({ browser }) => {
  const { hub, ai } = reading!;
  await offerAI(hub, 'off');
  try {
    const { page, close } = await shopping(browser);
    await choose(page, 'Risotto', 'Leek soup');
    await expect(needs(page).getByRole('button', { name: /with AI/ })).toHaveCount(0);
    expect(await needs(page).innerText()).not.toMatch(/\bAI\b/);
    await checkState(page, 'recipes-no-ai', '#recipe-needs');
    await needs(page).getByRole('button', { name: /^Read it from its link ?, Leek soup$/ }).click();
    await expect(needs(page).locator('li', { hasText: 'leeks' })).toBeVisible();
    await needs(page).getByRole('button', { name: /^Put \d+ things on the list$/ }).click();
    await expect(toast(page)).toContainText('Written into the recipe: Leek soup.');
    expect(ai.requests).toHaveLength(0);
    await close();
  } finally {
    await offerAI(hub, ai);
  }
});
