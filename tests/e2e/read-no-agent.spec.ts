/**
 * A mahresources without the agent for plugins: nothing on the pages leads to an AI, and what needs none works.
 * This spec runs only against such a binary; the others about reading skip themselves there.
 */
import { test, expect } from '@playwright/test';
import { startHub, enablePlugin, hostSupportsPlugin, runSetup, pluginStatus, Hub } from '../fixtures/hub';
import { pageFor } from '../fixtures/pages';
import { createNote } from '../fixtures/seed';

let hub: Hub;
let ready = false;

test.beforeAll(async () => {
  test.setTimeout(180_000);
  hub = await startHub({ pagesFromHere: true });
  if ((await (await hub.admin.get('/v1/admin/settings')).text()).includes('ai_plugin_provider')) return;
  await enablePlugin(hub);
  if (!(await hostSupportsPlugin(hub))) return;
  expect((await runSetup(hub.admin)).body.ok).toBe(true);
  ready = true;
});
test.afterAll(async () => { await hub?.stop(); });
test.beforeEach(() => { test.skip(!ready, 'this binary has the agent, or is too old for the hub'); });

test('no page offers an AI, and several recipes go on the shopping list', async ({ browser }) => {
  const { taxonomy: tax } = await pluginStatus(hub.admin);
  const recipe = (name: string, items: string) => createNote(hub.admin, { name, noteTypeId: tax.notes.recipe, description: items && `## Ingredients\n\n${items}` });
  const bare = await recipe('Old quiche', '');
  await recipe('Lentil soup', '- 300 g red lentils\n- 2 onions');
  await recipe('Risotto', '- 300 g rice\n- 1 onion');
  const { ctx, page } = await pageFor(browser, hub);
  const errors: string[] = [];
  page.on('pageerror', (error) => errors.push(error.message));

  for (const path of ['week', 'week?recipes=1', `week?change=${bare}`, 'week?ideas=abc', 'shopping', 'shopping?from=recipes', `shopping?needs=${bare}`]) {
    await page.goto(`/plugins/family-hub/${path}`);
    await expect(page.locator('#fh-live'), path).toBeVisible();
    expect(await page.locator('#fh-live').innerHTML(), path).not.toMatch(/\bAI\b/);
  }

  await page.goto('/plugins/family-hub/shopping');
  await page.getByText('From recipes', { exact: true }).click();
  await page.getByRole('checkbox', { name: /^Lentil soup/ }).check();
  await page.getByRole('checkbox', { name: /^Risotto/ }).check();
  await page.getByRole('button', { name: 'Show what the 2 need' }).click();
  await expect(page.locator('#recipe-needs')).toContainText('3 onions');
  await page.getByRole('button', { name: 'Put 3 things on the list' }).click();
  await expect(page.locator('#recipe-needs')).toHaveCount(0);
  await expect(page.locator('#fh-live')).toContainText('300 g red lentils');
  expect(errors).toEqual([]);
  await ctx.close();
});
