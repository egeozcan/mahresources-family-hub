/**
 * Screenshots of the hub and of one page per carrier family, at 1280 and 390
 * pixels wide, for the visual review gate and the README. All data is the
 * fictional household from tests/fixtures/hub-data.ts plus a few richer rows.
 * Writes to $VISUAL_OUT; not part of the default run (see
 * playwright.visual.config.ts).
 */
import { test, expect, Page } from '@playwright/test';
import * as fs from 'fs';
import * as path from 'path';
import { startHub, Hub, api } from '../fixtures/hub';
import { prepare, seedHousehold, seedTagged, signedIn, addDays, HUB_PATH, Seeded } from '../fixtures/hub-data';
import { createGroup, createNote, uploadResource } from '../fixtures/seed';
import { createNoteFull, createTag, shareNote } from '../fixtures/tpl';

const OUT = process.env.VISUAL_OUT;
const WIDTHS = [1280, 390];

let hub: Hub;
let seeded: Seeded | undefined;
let page: Page;
let recipeToken = '';
let shots: Array<{ name: string; url: string; settle?: string }> = [];

test.beforeAll(async ({ browser }) => {
  if (!OUT) throw new Error('VISUAL_OUT must name an output directory');
  fs.mkdirSync(OUT, { recursive: true });
  hub = await startHub();
  const tax = await prepare(hub);
  if (!tax) return;
  seeded = await seedHousehold(hub, tax);
  await seedTagged(hub, seeded);
  const { ids, today } = seeded;
  const c = hub.admin;

  // Richer rows for the detail pages.
  ids.contract = await createGroup(c, {
    name: 'Contents Insurance', categoryId: tax.groups.contract, ownerId: ids.home,
    meta: { kind: 'insurance', status: 'active', provider: 'Example Mutual', cost: 38.5, billing: 'monthly',
      starts_on: '2020-02-01', renews_on: addDays(today, 90), auto_renews: true, cancel_by: addDays(today, 26),
      portal_url: 'https://insurer.example.org/portal' },
  });
  await createGroup(c, {
    name: 'Fibre Internet', categoryId: tax.groups.contract,
    meta: { kind: 'internet_phone', status: 'active', provider: 'Example Telecom', cost: 45, billing: 'monthly', cancel_by: addDays(today, -6) },
  });
  await createGroup(c, {
    name: 'Streaming Plan', categoryId: tax.groups.contract,
    meta: { kind: 'streaming', status: 'active', provider: 'Example Streams', cost: 12.99, billing: 'monthly', cancel_by: addDays(today, 150) },
  });
  await createGroup(c, {
    name: 'Car Insurance', categoryId: tax.groups.contract,
    meta: { kind: 'insurance', status: 'active', provider: 'Example Mutual', cost: 540, billing: 'yearly', cancel_by: addDays(today, 8) },
  });
  await createGroup(c, {
    name: 'Old Gym Membership', categoryId: tax.groups.contract,
    meta: { kind: 'membership', status: 'ended', provider: 'Example Fitness', cost: 29, billing: 'monthly' },
  });
  ids.vehicle = await createGroup(c, {
    name: 'Example Estate', categoryId: tax.groups.vehicle, ownerId: ids.alex,
    meta: { kind: 'car', make_model: 'Example Estate', plate: 'EX-AM 123', next_inspection: addDays(today, 20), next_service: addDays(today, 200) },
  });
  const tag = await createTag(c, 'weeknight');
  ids.recipe = await createNoteFull(c, {
    name: 'Lentil Soup', noteTypeId: tax.notes.recipe, ownerId: ids.alex, tags: [tag],
    meta: { servings: 4, prep_minutes: 10, cook_minutes: 35, course: 'main', rating: 5 },
    description: '## Ingredients\n\n- 250 g red lentils\n- 1 onion, diced\n- 2 carrots, diced\n- 1 l vegetable stock\n- 1 tsp cumin\n\n## Steps\n\n1. Soften the onion and carrots in oil.\n2. Add lentils, cumin and stock.\n3. Simmer for 30 minutes and blend half of it.\n',
  });
  recipeToken = await shareNote(c, ids.recipe);
  await uploadResource(c, {
    name: 'Residence Permit', resourceCategoryId: tax.resources.id_document, ownerId: ids.sam,
    meta: { kind: 'residence_permit', expires_on: addDays(today, 140) },
  });
  await createNote(c, { name: 'Dentist follow-up', noteTypeId: tax.notes.visit_log, ownerId: ids.sam, meta: { kind: 'dentist', follow_up: addDays(today, 12) } });

  // Who belongs to whom, as somebody would type it. An older mahresources keeps none of it.
  for (const text of ['Alex and Sam are a couple', "Alex and Sam are Robin's parents", "Kim is Alex's mother", "Toni is Robin's friend"]) {
    await c.postJSON(api('api/do'), { op: 'capture', text });
  }

  const context = await signedIn(browser, hub, c);
  page = await context.newPage();
  shots = [
    { name: 'hub', url: HUB_PATH },
    { name: 'upcoming', url: `${HUB_PATH}/upcoming` },
    { name: 'people', url: `${HUB_PATH}/people` },
    { name: 'people_panel', url: `${HUB_PATH}/people?person=${ids.robin}#do-person-${ids.robin}` },
    { name: 'detail_person', url: `/group?id=${ids.alex}` },
    { name: 'detail_contract', url: `/group?id=${ids.contract}` },
    { name: 'detail_vehicle', url: `/group?id=${ids.vehicle}` },
    { name: 'detail_recipe', url: `/note?id=${ids.recipe}` },
    { name: 'detail_id_document', url: `/resource?id=${ids.passport}` },
    { name: 'list_contracts', url: `/groups?Categories=${tax.groups.contract}` },
    { name: 'list_people', url: `/groups?Categories=${tax.groups.person}` },
    { name: 'list_documents', url: `/resources?ResourceCategoryId=${tax.resources.id_document}` },
    { name: 'share_recipe', url: `${hub.shareURL}/s/${recipeToken}` },
  ];
});

test.afterAll(async () => {
  await hub?.stop();
});

test('screenshots', async () => {
  test.skip(!seeded, 'this binary lacks the host APIs');
  for (const width of WIDTHS) {
    await page.setViewportSize({ width, height: width === 390 ? 844 : 900 });
    for (const s of shots) {
      await page.goto(s.url, { waitUntil: 'load' });
      await page.waitForTimeout(900);
      // Deferred blocks show a transient "Loading..." line; shoot the settled page.
      const lazy = page.locator('lazy-shortcode:visible');
      if (await lazy.count()) {
        await lazy.last().scrollIntoViewIfNeeded().catch(() => undefined);
        await expect(page.locator('.deferred-loading:visible')).toHaveCount(0, { timeout: 15_000 });
        await page.evaluate(() => window.scrollTo(0, 0));
      }
      await page.screenshot({ path: path.join(OUT!, `${s.name}_${width}.png`), fullPage: true });
    }
  }
});
