/**
 * Render budget and contention: the hub renders in under 500 ms with 300 seeded
 * entities, says "showing the first 100" past the limit, and a Contract detail
 * page still loads in under 1.5 s while the hub is rendering.
 */
import { test, expect, Page, BrowserContext } from '@playwright/test';
import { startHub, Hub } from '../fixtures/hub';
import { prepare, seedHousehold, signedIn, addDays, HUB_PATH, Seeded } from '../fixtures/hub-data';
import { createGroup, createNote, uploadResource } from '../fixtures/seed';

let hub: Hub;
let seeded: Seeded | undefined;
let context: BrowserContext;
let page: Page;

test.describe.configure({ mode: 'serial' });

test.beforeAll(async ({ browser }) => {
  test.setTimeout(300_000);
  hub = await startHub();
  const tax = await prepare(hub);
  if (!tax) return;
  seeded = await seedHousehold(hub, tax);
  const { today } = seeded;
  // 300 more entities: contracts, notes and (past the 100 limit) unowned files.
  for (let i = 0; i < 100; i++) {
    await createGroup(hub.admin, {
      name: `Bulk Contract ${i}`, categoryId: tax.groups.contract,
      meta: { status: 'active', billing: 'monthly', cost: 10, cancel_by: addDays(today, 10 + (i % 40)) },
    });
  }
  for (let i = 0; i < 100; i++) await createNote(hub.admin, { name: `Bulk Note ${i}`, noteTypeId: tax.notes.memory });
  for (let i = 0; i < 105; i++) await uploadResource(hub.admin, { name: `Bulk File ${i}` });
  context = await signedIn(browser, hub, hub.admin);
  page = await context.newPage();
});

test.afterAll(async () => {
  await context?.close();
  await hub?.stop();
});

test('the hub renders in under 500 ms with about 300 entities', async () => {
  test.skip(!seeded, 'this binary lacks the host APIs the hub needs');
  const timings: number[] = [];
  for (let i = 0; i < 5; i++) {
    const res = await context.request.get(HUB_PATH);
    expect(res.status()).toBe(200);
    const start = Date.now();
    const again = await context.request.get(HUB_PATH);
    await again.text();
    timings.push(Date.now() - start);
  }
  timings.sort((a, b) => a - b);
  const median = timings[Math.floor(timings.length / 2)];
  console.log(`hub render timings (ms): ${timings.join(', ')}; median ${median}`);
  expect(median).toBeLessThan(500);
});

test('sections that hit the limit say so and link to the rest', async () => {
  test.skip(!seeded, 'this binary lacks the host APIs the hub needs');
  await page.goto(HUB_PATH);
  const note = page.locator('#coming-up p', { hasText: 'Showing the first 100 contracts' });
  await expect(note).toHaveCount(1);
  const href = await note.getByRole('link', { name: 'show all' }).getAttribute('href');
  expect(href).toMatch(/^\/mrql\?q=/);
  await page.goto(href!);
  await expect(page.locator('main')).toContainText('Bulk Contract');
  await page.goto(HUB_PATH);
  await expect(page.locator('#inbox')).toContainText('Showing the first 100 files without an owner');
});

test('a Contract detail page loads in under 1.5 s while the hub renders', async () => {
  test.skip(!seeded, 'this binary lacks the host APIs the hub needs');
  const contract = seeded!.ids.internet;
  const started = Date.now();
  const hubLoads = Array.from({ length: 4 }, () => context.request.get(HUB_PATH).then((r) => r.text()));
  const detailPage = await context.newPage();
  const t0 = Date.now();
  await detailPage.goto(`/group?id=${contract}`, { waitUntil: 'load' });
  const elapsed = Date.now() - t0;
  await Promise.all(hubLoads);
  console.log(`contract detail ${elapsed} ms while 4 hub renders ran (${Date.now() - started} ms total)`);
  expect(elapsed).toBeLessThan(1500);
  await detailPage.close();
});
