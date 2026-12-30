/**
 * Recipes from a link, a photo, a name and a pasted text, against the real host with a provider in this process.
 */
import { test, expect } from '@playwright/test';
import { startReading, reader, pressSend, review, Reading } from '../fixtures/ai';
import { pageFor } from '../fixtures/pages';

let reading: Reading | undefined;

test.beforeAll(async () => {
  test.setTimeout(180_000);
  reading = await startReading();
});
test.afterAll(async () => { await reading?.stop(); });
test.beforeEach(() => {
  test.skip(!reading, 'this host has no agent for plugins');
  reading!.ai.reset();
});

test('nothing goes out before Send, and the answer comes back checked', async ({ browser }) => {
  const { ai, hub } = reading!;
  ai.answers({ title: 'Lentil soup', lines: ['200 g red lentils', '1 onion'], servings: 4 });
  const { ctx, page } = await pageFor(browser, hub, await reader(hub));
  await page.goto('/plugins/family-hub/recipes');
  await page.evaluate(() => { (window as any).ended = (window as any).mahAgent.run('family-hub:recipe', { params: { name: 'Lentil soup', eat: '4' } }); });
  await expect(review(page).locator('main')).toContainText('A recipe for: Lentil soup');
  expect(ai.requests).toHaveLength(0);
  await pressSend(page);
  const ended = await page.evaluate(() => (window as any).ended);
  expect(ai.requests).toHaveLength(1);
  expect(ended).toMatchObject({ status: 'done', result: { found: true, suggested: true, fields: { ingredients: '200 g red lentils\n1 onion' } } });
  await ctx.close();
});
