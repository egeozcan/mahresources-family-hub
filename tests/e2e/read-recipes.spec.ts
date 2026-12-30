/**
 * Recipes from a link, a photo, a name and a pasted text, against the real host with a provider in this process.
 */
import { test, expect, Browser, Page } from '@playwright/test';
import { startReading, reader, pressSend, review, offerAI, enableWith, agentWindow, sendButton, RecipeSite, recipePage, Reading } from '../fixtures/ai';
import { pageFor } from '../fixtures/pages';
import { createGroup, createNote, uploadResource } from '../fixtures/seed';
import { checkState, photoOf, pdfOf } from '../fixtures/state';

const WEEK = '/plugins/family-hub/week';
const RECIPES = `${WEEK}?recipes=1`;
const GOULASH = { title: 'Goulash', lines: ['500 g beef', '3 onions', '1 tbsp paprika'], steps: 'Fry the onions.\nAdd the beef and leave it for two hours.', servings: 4, cook_minutes: 120, course: 'main' };

let reading: Reading | undefined;
let site: RecipeSite;

test.beforeAll(async () => {
  test.setTimeout(180_000);
  reading = await startReading();
  site = await RecipeSite.start();
  if (!reading) return;
  const { hub, tax } = reading;
  await createGroup(hub.admin, { name: 'Mira Example', categoryId: tax.groups.person, meta: { role: 'parent' } });
  await createGroup(hub.admin, { name: 'Theo Example', categoryId: tax.groups.person, meta: { role: 'child', health: { allergies: 'peanuts' } } });
});
test.afterAll(async () => {
  await reading?.stop();
  await site?.stop();
});
test.beforeEach(() => {
  test.skip(!reading, 'this host has no agent for plugins');
  reading!.ai.reset();
});

/** The recipes page, with the form open, as somebody of its own. */
async function form(browser: Browser, path = RECIPES): Promise<{ page: Page; close: () => Promise<void> }> {
  const { ctx, page } = await pageFor(browser, reading!.hub, await reader(reading!.hub));
  await page.setViewportSize({ width: 390, height: 844 });
  await page.goto(path);
  if (path === RECIPES) await page.getByText('Write down a recipe').click();
  return { page, close: () => ctx.close() };
}
const line = (page: Page) => page.locator('#recipe-read');
const toast = (page: Page) => page.locator('#fh-status');
const saved = async (name: string) => {
  const found = await (await reading!.hub.admin.get(`/v1/notes?Name=${encodeURIComponent(name)}`)).json();
  const { ID } = found.find((one: { Name: string }) => one.Name === name) ?? {};
  return ID ? (await reading!.hub.admin.get(`/v1/note?id=${ID}`)).json() : undefined;
};
/** The files of an entry: its number and what it is. */
const filesOf = async (id: number): Promise<{ ID: number; ContentType: string }[]> => (await reading!.hub.admin.get(`/v1/resources?Notes=${id}`)).json();

test('a photo fills in the form, stands beside it and is kept with the recipe', async ({ browser }) => {
  const { ai } = reading!;
  ai.answers({ ...GOULASH, also: ['Potato salad'] }, { ...GOULASH, title: 'Potato salad', lines: ['1 kg potatoes', '100 g peanuts'], also: ['Goulash'] });
  const { page, close } = await form(browser);
  await checkState(page, 'recipe-form', '#week-recipe');
  const [chooser] = await Promise.all([page.waitForEvent('filechooser'), page.getByRole('button', { name: 'From a photo or PDF, with AI' }).click()]);
  await chooser.setFiles(await photoOf(page, ['Goulash', '500 g beef', '3 onions', '1 tbsp paprika', 'Potato salad on the back']));
  await expect(review(page).locator('main')).toContainText('IMG_1');
  expect(ai.requests).toHaveLength(0);
  await pressSend(page);

  await expect(line(page)).toBeFocused();
  await expect(line(page)).toContainText('Read by AI from your photo. Compare the amounts, then save.');
  await expect(line(page)).toContainText('Also on it: Potato salad.');
  expect(ai.requests).toHaveLength(1);
  expect(ai.pictures()).toBe(1);
  await expect(page.getByLabel('Name of the dish')).toHaveValue('Goulash');
  await expect(page.getByLabel(/Ingredients, one per line/)).toHaveValue('500 g beef\n3 onions\n1 tbsp paprika');
  await expect(page.getByLabel(/^For how many/)).toHaveValue('4');
  await expect(page.locator('#recipe-more')).toHaveAttribute('open', '');
  await expect(page.getByLabel(/^How to make it/)).toHaveValue(/leave it for two hours/);
  await expect(page.getByLabel(/^Minutes to cook it/)).toHaveValue('120');
  await expect(page.locator('[data-fh-seen] img')).toBeVisible();
  await expect(page.locator('#recipe-photos-chosen li')).toHaveCount(1);
  await checkState(page, 'recipe-from-photo', '#week-recipe');

  // The mark goes from a field once she has changed it, and stays on the others, also after a reload.
  await expect(page.locator('#week-recipe .fh-field.fh-ai')).toHaveCount(5);
  await expect(page.locator('.fh-field:has(#recipe-meal)')).not.toHaveClass(/fh-ai/);
  await page.getByLabel(/^For how many/).fill('6');
  await expect(page.locator('#week-recipe .fh-field.fh-ai')).toHaveCount(4);
  await expect(page.getByLabel(/^For how many/)).toHaveAccessibleName('For how many (optional)');
  await page.reload();
  await expect(line(page)).toContainText('Compare the amounts');
  await expect(page.getByLabel(/^For how many/)).toHaveValue('6');
  await expect(page.locator('#week-recipe .fh-field.fh-ai')).toHaveCount(4);
  await expect(page.locator('[data-fh-seen] img')).toBeVisible();
  await expect(page.locator('#recipe-photos-chosen li')).toHaveCount(1);
  await expect(page.locator('#recipe-draft')).not.toContainText('Add the photo again');

  await page.getByRole('button', { name: 'Save the recipe' }).click();
  await expect(toast(page)).toContainText('Recipe saved: Goulash, with its photo. 3 ingredients');
  const note = await saved('Goulash');
  expect(note.Description).toContain('- 500 g beef');
  expect(await filesOf(note.ID)).toHaveLength(1);
  await expect(line(page)).toHaveCount(0);
  await expect(page.locator('#recipe-form [name=name]')).toHaveValue('');

  // What else was on the card, from the photo that is still on this device.
  await checkState(page, 'recipe-next', '#recipe-next');
  await page.getByRole('button', { name: 'Read Potato salad with AI' }).click();
  await pressSend(page);
  await expect(line(page)).toBeFocused();
  expect(ai.text()).toContain('Read only this one: Potato salad');
  expect(ai.pictures()).toBe(1);
  await expect(page.getByLabel('Name of the dish')).toHaveValue('Potato salad');
  await expect(line(page)).toContainText('Peanuts');
  await expect(line(page)).toContainText('no mark is no guarantee');
  await expect(line(page)).not.toContainText('Also on it');
  await checkState(page, 'recipe-allergy', '#week-recipe');

  // Undone, what was read is there again to be put right.
  await page.getByRole('button', { name: 'Save the recipe' }).click();
  await expect(toast(page)).toContainText('Recipe saved: Potato salad, with its photo.');
  await page.getByRole('button', { name: 'Undo' }).click();
  await expect(toast(page)).toContainText('Undone');
  await expect(page.getByLabel('Name of the dish')).toHaveValue('Potato salad');
  await expect(page.locator('[data-fh-seen] img')).toBeVisible();
  expect(await saved('Potato salad')).toBeUndefined();
  await close();
});

test('a PDF stands beside the form by its name and becomes a file of the recipe', async ({ browser }) => {
  const { ai } = reading!;
  ai.answers({ ...GOULASH, title: 'Card goulash', servings: undefined });
  const { page, close } = await form(browser);
  await page.locator('#week-recipe [data-fh-read-files] + input').setInputFiles(pdfOf('Card goulash: 500 g beef', 'card.pdf'));
  await pressSend(page);
  await expect(line(page)).toContainText('Read by AI from your PDF. Compare the amounts, then save. It does not say for how many it is.');
  await expect(page.getByRole('link', { name: 'card.pdf' })).toBeVisible();
  await checkState(page, 'recipe-from-pdf', '#week-recipe');
  await page.getByRole('button', { name: 'Remove card.pdf' }).click();
  await expect(page.getByRole('link', { name: 'card.pdf' })).toHaveCount(0);
  await expect(line(page)).toBeFocused();
  // It stays away, also after a reload.
  await page.reload();
  await expect(line(page)).toBeVisible();
  await expect(page.getByRole('link', { name: 'card.pdf' })).toHaveCount(0);

  await page.locator('#week-recipe [data-fh-read-files] + input').setInputFiles(pdfOf('Card goulash: 500 g beef', 'card.pdf'));
  await pressSend(page);
  await expect(page.getByRole('link', { name: 'card.pdf' })).toBeVisible();
  await page.getByRole('button', { name: 'Save the recipe' }).click();
  await expect(toast(page)).toContainText('Recipe saved: Card goulash, with its PDF.');
  const note = await saved('Card goulash');
  const files = await filesOf(note.ID);
  expect(files.map((one) => one.ContentType)).toEqual(['application/pdf']);
  await page.getByRole('button', { name: 'Undo' }).click();
  await expect(toast(page)).toContainText('Undone');
  expect((await reading!.hub.admin.get(`/v1/resource?id=${files[0].ID}`)).ok()).toBe(false);
  await close();
});

test('nothing goes out before Send, and a closed window leaves the photo in the form', async ({ browser }) => {
  const { ai } = reading!;
  ai.answers(GOULASH);
  const { page, close } = await form(browser);
  await page.locator('#week-recipe [data-fh-read-files] + input').setInputFiles([await photoOf(page, ['Goulash'], 'one.png'), pdfOf('page two', 'two.pdf')]);
  await expect(sendButton(page)).toBeVisible();
  await page.keyboard.press('Escape');
  await expect(agentWindow(page)).toHaveCount(0);
  expect(ai.requests).toHaveLength(0);
  await expect(page.locator('.fh-from__says')).toContainText('Not read yet.');
  await expect(page.locator('[data-fh-seen] img')).toBeVisible();
  await expect(page.getByRole('link', { name: 'two.pdf' })).toBeVisible();
  await checkState(page, 'recipe-not-read', '#week-recipe');
  await page.locator('.fh-from__says').getByRole('button', { name: 'Read it with AI' }).click();
  await pressSend(page);
  await expect(line(page)).toContainText('from your 2 files');
  await expect(page.locator('[data-fh-seen] img')).toHaveCount(1);
  await close();
});

test('what she had typed comes back, and a newer draft is not written over', async ({ browser }) => {
  const { ai } = reading!;
  ai.answers(GOULASH);
  const { page, close } = await form(browser);
  await page.getByLabel('Name of the dish').fill('Grandma’s goulash');
  await page.getByLabel(/Ingredients, one per line/).fill('beef');
  await page.locator('#week-recipe [data-fh-read-files] + input').setInputFiles(await photoOf(page, ['Goulash']));
  await pressSend(page);
  await expect(line(page)).toBeFocused();
  await expect(page.getByLabel('Name of the dish')).toHaveValue('Grandma’s goulash');
  await expect(page.getByLabel(/Ingredients, one per line/)).toHaveValue('500 g beef\n3 onions\n1 tbsp paprika');
  await page.getByRole('button', { name: 'Put back what I had' }).click();
  await expect(page.getByLabel(/Ingredients, one per line/)).toHaveValue('beef');
  await expect(page.locator('#week-recipe .fh-field.fh-ai')).toHaveCount(0);
  await page.getByRole('button', { name: 'Put it in again' }).click();
  await expect(page.getByLabel(/Ingredients, one per line/)).toHaveValue('500 g beef\n3 onions\n1 tbsp paprika');
  const read = page.url();

  // She comes back by another way: the words are a draft, and the line comes with them.
  await page.goto(RECIPES);
  await expect(page.getByText('Unfinished recipe: Grandma’s goulash')).toBeVisible();
  await expect(line(page)).toHaveCount(1);

  // Discarded, nothing of it is left. With another draft in the form, an old address does not write over it.
  await page.getByText('Unfinished recipe: Grandma’s goulash').click();
  await page.getByRole('button', { name: 'Discard it' }).click();
  await expect(line(page)).toHaveCount(0);
  await expect(page.locator('.fh-ai, .fh-ai__says')).toHaveCount(0);
  await expect(page.locator('[data-fh-seen] img')).toHaveCount(0);
  expect(new URL(page.url()).searchParams.has('read')).toBe(false);
  await page.getByLabel('Name of the dish').fill('Pea soup');
  await page.goto(read);
  await expect(line(page)).toContainText('You had begun something else here, so what was read is not filled in yet.');
  await expect(page.locator('#recipe-photos-chosen li')).toHaveCount(0);
  await expect(page.getByLabel('Name of the dish')).toHaveValue('Pea soup');
  await checkState(page, 'recipe-other-draft', '#week-recipe');
  await page.getByRole('button', { name: 'Put in what was read' }).click();
  await expect(page.getByLabel(/Ingredients, one per line/)).toHaveValue('500 g beef\n3 onions\n1 tbsp paprika');
  await expect(page.getByRole('button', { name: 'Put back what I had' })).toBeFocused();
  await expect(page.locator('[data-fh-seen] img')).toBeVisible();
  await close();
});

test('a link is read by the hub itself where the page says its ingredients', async ({ browser }) => {
  const { ai } = reading!;
  site.pages['/curry'] = recipePage({ name: 'Vegetable curry', recipeIngredient: ['400 ml coconut milk', '2 carrots'], recipeInstructions: ['Cut.', 'Cook.'], recipeYield: '4 servings', prepTime: 'PT15M' });
  const { page, close } = await form(browser);
  await page.locator('#recipe-from-link summary').press('Enter');
  await expect(page.getByLabel('Address of the page')).toBeFocused();
  await checkState(page, 'recipe-link', '#week-recipe');
  await page.keyboard.type(`${site.url}/curry`);
  await page.keyboard.press('Enter');
  await expect(line(page)).toBeFocused();
  await expect(line(page)).toContainText('Filled in from the page. Look it over, then save.');
  await expect(page.locator('#week-recipe')).not.toContainText('read by AI');
  await expect(page.getByLabel('Name of the dish')).toHaveValue('Vegetable curry');
  await expect(page.getByLabel(/^Link/)).toHaveValue(`${site.url}/curry`);
  await expect(page.getByLabel(/^Minutes to prepare it/)).toHaveValue('15');
  await expect(page.getByLabel('Address of the page')).toBeHidden();
  await checkState(page, 'recipe-from-link', '#week-recipe');
  await page.getByRole('button', { name: 'Take it out again' }).click();
  await expect(page.getByLabel('Name of the dish')).toHaveValue('');
  await page.getByRole('button', { name: 'Put it in again' }).click();
  await page.getByRole('button', { name: 'Save the recipe' }).click();
  await expect(toast(page)).toContainText('Recipe saved: Vegetable curry. 2 ingredients');
  expect((await saved('Vegetable curry')).Description).toContain(`](${site.url}/curry)`);
  expect(ai.requests).toHaveLength(0);
  await close();
});

test('a page in plain words is offered to the AI, or copied by hand', async ({ browser }) => {
  const { ai } = reading!;
  site.pages['/words'] = '<html><head><title>My stew</title></head><body><p>Take 500 g beef and three onions, then let it cook.</p></body></html>';
  ai.answers({ ...GOULASH, title: 'My stew' });
  const { page, close } = await form(browser);
  await page.getByText('From a link').click();
  await page.getByLabel('Address of the page').fill(`${site.url}/words`);
  await page.getByRole('button', { name: 'Read the page' }).click();
  const says = page.locator('#week-recipe .fh-from__says');
  await expect(says).toContainText('This page does not say its ingredients in a way the hub can read.');
  await expect(says.getByRole('link', { name: 'Open the page' })).toHaveAttribute('href', `${site.url}/words`);
  await expect(page.locator('#recipe-link')).toHaveValue(`${site.url}/words`);
  await checkState(page, 'recipe-link-words', '#week-recipe');
  await says.getByRole('button', { name: 'Read it with AI' }).click();
  await expect(review(page).locator('main')).toContainText('three onions');
  await pressSend(page);
  await expect(line(page)).toContainText('Read by AI from the page.');
  await expect(page.getByLabel('Name of the dish')).toHaveValue('My stew');

  // A page that is not there: the cursor is where the ingredients go.
  await page.getByText('From a link').click();
  await page.getByLabel('Address of the page').fill(`${site.url}/none`);
  await page.getByLabel('Address of the page').press('Enter');
  await expect(says).toContainText('There is no page at that address. Copy the ingredients from there and paste them here.');
  await expect(page.getByLabel(/Ingredients, one per line/)).toBeFocused();
  await page.getByLabel('Address of the page').fill('not an address');
  await page.getByLabel('Address of the page').press('Enter');
  await expect(says).toContainText('That is no web address: those begin with https://.');
  await close();
});

test('a name alone gets a suggestion, and a story the hub cannot use can be read', async ({ browser }) => {
  const { ai } = reading!;
  ai.answers({ title: 'Something else', lines: ['1 pumpkin', '300 g rice'], steps: 'Cut the pumpkin.' }, { ...GOULASH, title: 'Told goulash' });
  const { page, close } = await form(browser);
  await expect(page.getByRole('button', { name: 'Suggest a recipe with AI' })).toBeHidden();
  await page.getByLabel('Name of the dish').fill('Pumpkin risotto');
  await expect(page.getByRole('button', { name: 'Suggest a recipe with AI' })).toBeVisible();
  await checkState(page, 'recipe-name', '#week-recipe');
  await page.getByLabel(/Ingredients, one per line/).fill('1 pumpkin');
  await expect(page.getByRole('button', { name: 'Suggest a recipe with AI' })).toBeHidden();
  await page.getByLabel(/Ingredients, one per line/).fill('');
  await page.getByLabel(/^For how many/).fill('3');
  await page.getByRole('button', { name: 'Suggest a recipe with AI' }).click();
  await expect(review(page).locator('main')).toContainText('A recipe for: Pumpkin risotto');
  await expect(review(page).locator('main')).toContainText('For 3 people.');
  await expect(review(page).locator('main')).toContainText('not eaten here: peanuts');
  await expect(review(page).locator('main')).not.toContainText('Theo');
  await pressSend(page);
  await expect(line(page)).toContainText('Suggested by an AI, not tried yet. Look it over, then save.');
  await expect(page.getByLabel('Name of the dish')).toHaveValue('Pumpkin risotto');
  await expect(page.getByLabel(/^How to make it/)).toHaveValue('Suggested by an AI, not tried yet\n\nCut the pumpkin.');
  await expect(page.locator('.fh-ai__says').first()).toHaveText('suggested by AI');
  await checkState(page, 'recipe-suggested', '#week-recipe');
  await page.getByRole('button', { name: 'Save the recipe' }).click();
  await expect(toast(page)).toContainText('Recipe saved: Pumpkin risotto.');
  expect((await saved('Pumpkin risotto')).Description).toContain('Suggested by an AI, not tried yet');

  await page.getByText('Write down a recipe').click();
  await page.getByLabel(/Ingredients, one per line/).fill('Hi Mira, for the goulash you fry the onions slowly. Then the beef goes in, about a pound, and paprika. Leave it for two hours.');
  await expect(page.getByRole('button', { name: 'Read it with AI' })).toBeVisible();
  await checkState(page, 'recipe-story', '#week-recipe');
  await page.getByRole('button', { name: 'Read it with AI' }).click();
  await pressSend(page);
  await expect(line(page)).toContainText('Read by AI from the text you pasted.');
  await expect(page.getByLabel(/Ingredients, one per line/)).toHaveValue('500 g beef\n3 onions\n1 tbsp paprika');
  await close();
});

test('a recipe that is only a photo, or only a link, is read into its own form', async ({ browser }) => {
  const { ai, hub, tax } = reading!;
  const stew = await createNote(hub.admin, { name: 'Helga’s stew', noteTypeId: tax.notes.recipe, description: 'From Helga.' });
  const photo = await uploadResource(hub.admin, { name: 'stew.txt' }).catch(() => 0);
  expect(photo).toBeTruthy();
  ai.answers({ ...GOULASH, title: 'Stew' });
  const { page, close } = await form(browser, `${WEEK}?change=${stew}`);
  await expect(page.getByRole('button', { name: /^Read it from/ })).toHaveCount(0);
  await page.locator(`#recipe-${stew}-photos`).setInputFiles(await photoOf(page, ['Stew', '500 g beef']));
  await page.getByRole('button', { name: 'Save the recipe' }).click();
  await expect(toast(page)).toContainText('saved');
  await page.goto(`${WEEK}?change=${stew}`);
  await checkState(page, 'recipe-only-photo', '#change');
  await page.getByRole('button', { name: 'Read it from its photo with AI' }).click();
  await pressSend(page);
  await expect(line(page)).toBeFocused();
  await expect(line(page)).toContainText('Read by AI from its photo.');
  expect(ai.pictures()).toBe(1);
  await expect(page.getByLabel('Name of the dish')).toHaveValue('Helga’s stew');
  await expect(page.getByLabel(/^How to make it/)).toHaveValue('From Helga.\n\nFry the onions.\nAdd the beef and leave it for two hours.');
  await checkState(page, 'recipe-photo-read', '#change');
  await page.getByRole('button', { name: 'Save the recipe' }).click();
  await expect(toast(page)).toContainText('Helga’s stew saved. It is for 4. 3 ingredients');
  await page.getByRole('button', { name: 'Undo' }).click();
  await expect(line(page)).toBeVisible();

  site.pages['/soup'] = recipePage({ name: 'Soup', recipeIngredient: ['3 leeks'] });
  const soup = await createNote(hub.admin, { name: 'Leek soup', noteTypeId: tax.notes.recipe, description: `From [127.0.0.1](${site.url}/soup)` });
  await page.goto(`${WEEK}?change=${soup}`);
  await page.getByRole('button', { name: 'Read it from its link' }).click();
  await expect(line(page)).toContainText('Filled in from the page.');
  await expect(page.getByLabel(/Ingredients, one per line/)).toHaveValue('3 leeks');
  await expect(page.getByLabel('Name of the dish')).toHaveValue('Leek soup');
  await close();
});

test('a link that is saved as a recipe on Today is read with one tap, and an address alone is sent to where it can be', async ({ browser }) => {
  site.pages['/pea-soup'] = recipePage({ name: 'Pea soup', recipeIngredient: ['400 g peas'] });
  const { page, close } = await form(browser, '/plugins/family-hub/');
  await page.fill('#fh-capture-text', `recipe Pea soup ${site.url}/pea-soup`);
  await page.locator('#fh-capture-text').press('Enter');
  await expect(toast(page)).toContainText('Recipe saved: Pea soup');
  await page.getByRole('button', { name: 'Read it from its link' }).click();
  await page.waitForURL(/\/week\?change=/);
  await expect(line(page)).toContainText('Filled in from the page.');
  await expect(page.getByLabel(/Ingredients, one per line/)).toHaveValue('400 g peas');
  // Once: a reload does not fetch the page again.
  expect(page.url()).not.toContain('from=link');

  await page.goto('/plugins/family-hub/read');
  await page.fill('#read-text', `${site.url}/pea-soup`);
  await page.locator('#read-form').getByRole('button', { name: /^Read/ }).first().click();
  await expect(page.locator('#read-form-says')).toContainText('That is only an address, and the AI cannot open it.');
  expect(reading!.ai.requests).toHaveLength(0);
  await page.getByRole('link', { name: 'Is it a recipe? Read it from its link' }).click();
  await expect(page.getByLabel('Address of the page')).toHaveValue(`${site.url}/pea-soup`);
  await page.getByRole('button', { name: 'Read the page' }).click();
  await expect(line(page)).toContainText('Filled in from the page.');
  await close();
});

test('with the AI off only the link is there, over plain HTTP too, and without both nothing', async ({ browser }) => {
  const { ai, hub } = reading!;
  site.pages['/curry2'] = recipePage({ name: 'Second curry', recipeIngredient: ['2 carrots'] });
  await offerAI(hub, 'off');
  try {
    const { page, close } = await form(browser);
    await expect(page.locator('#week-recipe')).not.toContainText('AI');
    await page.getByLabel('Name of the dish').fill('Something');
    await expect(page.getByRole('button', { name: 'Suggest a recipe with AI' })).toHaveCount(0);
    await page.getByLabel('Name of the dish').fill('');
    await page.getByText('From a link').click();
    await page.getByLabel('Address of the page').fill(`${site.url}/curry2`);
    await page.getByLabel('Address of the page').press('Enter');
    await expect(page.getByLabel('Name of the dish')).toHaveValue('Second curry');
    await checkState(page, 'recipe-no-ai', '#week-recipe');
    // A page in plain words is copied by hand.
    site.pages['/words2'] = '<html><body><p>Take three onions.</p></body></html>';
    await page.getByText('From a link').click();
    await page.getByLabel('Address of the page').fill(`${site.url}/words2`);
    await page.getByLabel('Address of the page').press('Enter');
    await expect(page.locator('.fh-from__says')).toContainText('Copy the ingredients from there and paste them here.');
    await expect(page.locator('.fh-from__says')).not.toContainText('AI');
    await expect(page.getByLabel(/Ingredients, one per line/)).toBeFocused();
    await close();
    await enableWith(hub, []);
    const bare = await form(browser);
    await expect(bare.page.getByText('From a link')).toHaveCount(0);
    await expect(bare.page.locator('script[src*="family-hub-read"]')).toHaveCount(0);
    await bare.close();
  } finally {
    await enableWith(hub);
    await offerAI(hub, ai);
  }
  expect(ai.requests).toHaveLength(0);
});
