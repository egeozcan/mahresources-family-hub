/**
 * "Ask an AI for ideas" on the Week page: a dinner for each empty day, to tick and to put on the plan, beside a plan that
 * saves itself.
 */
import { test, expect, Browser, Page } from '@playwright/test';
import { api } from '../fixtures/hub';
import { startReading, reader, pressSend, review, offerAI, agentWindow, Reading } from '../fixtures/ai';
import { addDays, isoDay } from '../fixtures/hub-data';
import { pageFor } from '../fixtures/pages';
import { createGroup, createNote } from '../fixtures/seed';
import { checkState } from '../fixtures/state';

const TODAY = isoDay(new Date());
const weekday = (iso: string) => (new Date(`${iso}T12:00:00Z`).getUTCDay() + 6) % 7;
/** A week that lies ahead as a whole, whichever day it is today. */
const MONDAY = addDays(TODAY, 7 - weekday(TODAY));
const day = (n: number) => addDays(MONDAY, n);
const WEEK = `/plugins/family-hub/week?week=${MONDAY}`;

let reading: Reading | undefined;

test.beforeAll(async () => {
  test.setTimeout(180_000);
  reading = await startReading();
  if (!reading) return;
  const { hub, tax } = reading;
  await createGroup(hub.admin, { name: 'Mira Example', categoryId: tax.groups.person, meta: { role: 'parent' } });
  await createGroup(hub.admin, { name: 'Theo Example', categoryId: tax.groups.person, meta: { role: 'child', health: { allergies: 'peanuts' } } });
  for (const [name, items] of [['Lentil soup', '- 300 g red lentils\n- 2 onions'], ['Peanut stew', '- 200 g peanuts'], ['Risotto', '- 300 g rice']]) {
    await createNote(hub.admin, { name, noteTypeId: tax.notes.recipe, description: `## Ingredients\n\n${items}`, meta: { servings: 2 } });
  }
  const had = await hub.admin.postJSON(api('api/do'), { op: 'dinners', week: addDays(MONDAY, -42), thursday: 'Lentil soup' });
  expect(had.ok()).toBe(true);
});
test.afterAll(async () => { await reading?.stop(); });
test.beforeEach(async () => {
  test.skip(!reading, 'this host has no agent for plugins');
  reading!.ai.reset();
  const { hub } = reading!;
  const empty = Object.fromEntries(['monday', 'tuesday', 'wednesday', 'thursday', 'friday', 'saturday', 'sunday'].map((name) => [name, '']));
  await hub.admin.postJSON(api('api/do'), { op: 'dinners', week: MONDAY, ...empty, wednesday: 'Risotto' });
});

async function week(browser: Browser, path = WEEK): Promise<{ page: Page; close: () => Promise<void> }> {
  const { ctx, page } = await pageFor(browser, reading!.hub, await reader(reading!.hub));
  await page.setViewportSize({ width: 390, height: 844 });
  await page.goto(path);
  return { page, close: () => ctx.close() };
}
const toast = (page: Page) => page.locator('#fh-status');
const list = (page: Page) => page.locator('#plan-ideas-form');
const idea = (page: Page, n: number) => page.locator(`#idea-${day(n)}`);
const row = (page: Page, n: number) => list(page).locator('li').filter({ has: idea(page, n) });
/** Opens the panel, leaves these days ticked and asks. */
async function ask(page: Page, days: number[], wish = '') {
  await page.getByText('Ask an AI for ideas').click();
  await page.getByLabel('A wish (optional)').fill(wish);
  for (const n of [0, 1, 3, 4, 5, 6]) await page.locator(`#ask-${day(n)}`).setChecked(days.includes(n));
  await page.getByRole('button', { name: 'Ask the AI' }).click();
}

test('ideas for the empty days are ticked and go on the plan, beside a dinner typed meanwhile', async ({ browser }) => {
  const { ai } = reading!;
  ai.answers(
    { ideas: [{ day: day(1), dish: 'Lentil soup', minutes: 20 }, { day: day(3), dish: 'Pumpkin risotto', reason: 'uses up the pumpkin' }, { day: day(4), dish: 'Peanut stew' }] },
    { ideas: [{ day: day(4), dish: 'Omelette', minutes: 15 }] },
  );
  const { page, close } = await week(browser);
  await checkState(page, 'ideas-offered', '.fh-ask-ideas');
  await page.getByText('Ask an AI for ideas').click();
  await expect(page.locator(`#ask-${day(2)}`)).toHaveCount(0);
  await checkState(page, 'ideas-ask', '.fh-ask-ideas');
  await page.getByText('Ask an AI for ideas').click();

  await ask(page, [1, 3, 4], 'quick on Tuesday, use up the pumpkin');
  const window = review(page).locator('main');
  await expect(window).toContainText('quick on Tuesday, use up the pumpkin');
  await expect(window).toContainText('peanuts');
  await expect(window).not.toContainText('Theo');
  expect(ai.requests).toHaveLength(0);
  await pressSend(page);
  await expect(page.locator('#plan-ideas-found')).toBeFocused();
  expect(ai.requests).toHaveLength(1);
  await expect(row(page, 1)).toContainText(/Lentil soup 20 minutes · not had since/);
  await expect(row(page, 3)).toContainText('Pumpkin risotto uses up the pumpkin · no recipe yet');
  await expect(row(page, 4)).toContainText('Allergy, Peanuts: Theo');
  // What Theo may not eat waits for a tick of her own.
  await expect(idea(page, 4)).not.toBeChecked();
  await expect(list(page).getByRole('button', { name: 'Put 2 on the plan' })).toBeVisible();
  await checkState(page, 'ideas', '.fh-ask-ideas');

  // Another one for one day; the others stay as they are, with her ticks.
  const kept = page.waitForResponse((r) => r.url().endsWith('/api/reading'));
  await idea(page, 3).uncheck();
  await kept;
  await row(page, 4).getByRole('button', { name: /^Another one with AI/ }).click();
  await pressSend(page);
  await expect(idea(page, 4)).toBeFocused();
  await expect(row(page, 4)).toContainText('Omelette 15 minutes · no recipe yet');
  await expect(idea(page, 3)).not.toBeChecked();
  expect(ai.requests).toHaveLength(2);

  // The plan saves the day she types; the ideas are there still, also after a reload.
  await page.locator('#plan-saturday').fill('Pizza');
  await page.locator('#plan-saturday').blur();
  await expect(toast(page)).toContainText('Pizza');
  await expect(row(page, 1)).toBeVisible();
  await page.locator('#plan-tuesday').fill('Pancakes');
  await page.locator('#plan-tuesday').blur();
  await expect(list(page)).toContainText('Pancakes is planned by now, and not Lentil soup.');
  await expect(idea(page, 1)).toHaveCount(0);
  await page.goto(WEEK);
  await expect(list(page)).toHaveCount(0);
  await page.getByRole('link', { name: 'Back to the ideas from before' }).click();
  await expect(idea(page, 3)).not.toBeChecked();
  await expect(list(page).getByRole('button', { name: 'Put 1 on the plan' })).toBeVisible();
  await checkState(page, 'ideas-and-a-dinner', '.fh-ask-ideas');

  await idea(page, 3).check();
  await list(page).getByRole('button', { name: 'Put 2 on the plan' }).click();
  await expect(toast(page)).toContainText('On the plan: Pumpkin risotto on');
  await expect(list(page)).toHaveCount(0);
  await expect(page.locator('#dinners h2').first()).toBeFocused();
  await expect(page.locator('#plan-thursday')).toHaveValue('Pumpkin risotto');
  await expect(page.locator('#plan-friday')).toHaveValue('Omelette');
  await checkState(page, 'ideas-planned', '.fh-ask-ideas');
  await page.getByRole('button', { name: 'Undo' }).click();
  await expect(page.locator('#plan-thursday')).toHaveValue('');
  await expect(page.locator('#plan-tuesday')).toHaveValue('Pancakes');
  await expect(idea(page, 3)).toBeVisible();
  await list(page).getByRole('link', { name: 'Never mind' }).click();
  await expect(list(page)).toHaveCount(0);
  await expect(page.locator('[data-fh-go-on]')).toBeHidden();
  await close();
});

test('another idea for a day, and somebody else plans one while she looks at them', async ({ browser }) => {
  const { ai, hub } = reading!;
  ai.answers({ ideas: [{ day: day(0), dish: 'Fish pie' }, { day: day(1), dish: 'Omelette' }] }, { ideas: [{ day: day(0), dish: 'Lentil soup' }] });
  const { page, close } = await week(browser);
  await ask(page, [0, 1]);
  await pressSend(page);
  // Her "no" was for the fish pie, and not for what comes in its place.
  const kept = page.waitForResponse((r) => r.url().endsWith('/api/reading'));
  await idea(page, 0).uncheck();
  await kept;
  await row(page, 0).getByRole('button', { name: /^Another one with AI/ }).click();
  await pressSend(page);
  await expect(row(page, 0)).toContainText('Lentil soup');
  await expect(idea(page, 0)).toBeChecked();
  await hub.admin.postJSON(api('api/do'), { op: 'dinners', week: MONDAY, tuesday: 'Fondue' });
  await list(page).getByRole('button', { name: /^Put . on the plan$/ }).click();
  await expect(toast(page)).toContainText('keeps Fondue.');
  await expect(page.locator('#plan-tuesday')).toHaveValue('Fondue');
  await expect(page.locator('#plan-monday')).toHaveValue('Lentil soup');
  // As after every dinner, what it needs can go on the list.
  await expect(toast(page)).toContainText('Not on the list this week: 300 g red lentils, 2 onions and 300 g rice.');
  await page.locator('#fh-toast').getByRole('button', { name: 'Add all 3' }).click();
  await expect(toast(page)).toContainText(/list/);
  await page.goto('/plugins/family-hub/shopping');
  await expect(page.locator('#fh-live')).toContainText('red lentils');
  await close();
});

test('by keyboard, and nothing goes out before Send', async ({ browser }) => {
  const { ai } = reading!;
  ai.answers({ ideas: [{ day: day(0), dish: 'Omelette' }] });
  const { page, close } = await week(browser);
  await page.locator('#plan-ask-open').focus();
  await page.keyboard.press('Enter');
  for (const n of [0, 1, 3, 4, 5, 6]) await page.locator(`#ask-${day(n)}`).uncheck();
  await page.getByRole('button', { name: 'Ask the AI' }).press('Enter');
  await expect(page.locator('.fh-ask-ideas [role=status]')).toHaveText('Tick a day first.');
  await expect(agentWindow(page)).toHaveCount(0);
  await page.locator(`#ask-${day(0)}`).press('Space');
  await page.getByLabel('A wish (optional)').press('Enter');
  await expect(review(page).locator('main')).toContainText('dinner');
  await page.keyboard.press('Escape');
  await expect(agentWindow(page)).toHaveCount(0);
  expect(ai.requests).toHaveLength(0);
  await expect(page.locator('.fh-ask-ideas [role=status]')).toHaveText('');
  await close();
});

test('without an AI there is nothing of it', async ({ browser }) => {
  const { hub, ai } = reading!;
  await offerAI(hub, 'off');
  try {
    const { page, close } = await week(browser);
    await expect(page.locator('#plan-form')).toBeVisible();
    await expect(page.getByText('Ask an AI for ideas')).toHaveCount(0);
    expect(await page.locator('#dinners').innerText()).not.toMatch(/\bAI\b/);
    await close();
  } finally {
    await offerAI(hub, ai);
  }
});
