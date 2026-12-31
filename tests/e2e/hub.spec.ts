/**
 * The hub against a real server: sections, day buckets, overdue and attention
 * rows, birthdays, the person filter, month navigation, bin day and escaping.
 * Dates are seeded relative to the UTC date read at start, and bucket
 * membership is asserted with a one-day tolerance.
 */
import * as http from 'http';
import { test, expect, Page, BrowserContext } from '@playwright/test';
import { api, startHub, Hub } from '../fixtures/hub';
import { prepare, seedHousehold, seedTagged, signedIn, addDays, HUB_PATH, Seeded } from '../fixtures/hub-data';
import { createGroup } from '../fixtures/seed';

let hub: Hub;
let seeded: Seeded | undefined;
let context: BrowserContext;
let page: Page;

test.describe.configure({ mode: 'serial' });

test.beforeAll(async ({ browser }) => {
  hub = await startHub();
  const tax = await prepare(hub);
  if (tax) {
    seeded = await seedHousehold(hub, tax);
    await seedTagged(hub, seeded);
    // A name that tries to smuggle in a shortcode and markup.
    await createGroup(hub.admin, {
      name: '[mrql query="type = group"]<b>Injected</b>', categoryId: tax.groups.trip,
      meta: { starts_on: addDays(seeded.today, 4) },
    });
    context = await signedIn(browser, hub, hub.admin);
    page = await context.newPage();
  }
});

test.afterAll(async () => {
  await context?.close();
  await hub?.stop();
});

test.beforeEach(() => {
  test.skip(!seeded, 'this binary lacks the host APIs the hub needs');
});

const item = (key: string) => page.locator(`#coming-up li[data-key="${key}"]`);
const days = async (key: string) => Number(await item(key).first().getAttribute('data-days'));

test('the sections appear in plan order, with h2 headings', async () => {
  // What needs doing comes first; what is looked up now and then waits folded.
  await page.goto(HUB_PATH);
  const ids = await page.locator('.fh-hub section.fh-section').evaluateAll((els) => els.map((e) => e.id));
  expect(ids.filter((id) => id !== 'shopping' && id !== 'on-this-day')).toEqual(['today', 'needs-attention', 'coming-up', 'pinned', 'inbox', 'people', 'recent', 'shared', 'quick-add', 'household', 'browse']);
  expect(await page.locator('.fh-hub h1').count()).toBe(0);
  await expect(page.locator('h1')).toHaveCount(1);
  for (const id of ids) await expect(page.locator(`#${id} h2`)).toHaveCount(1);
});

test('coming up groups items into day buckets', async () => {
  const { ids } = seeded!;
  await page.goto(HUB_PATH);
  const bucketOf = (key: string) => item(key).first().locator('xpath=ancestor::div[@data-bucket]').getAttribute('data-bucket');

  // Day numbers, one day of tolerance on each.
  const expectDays = async (key: string, want: number) => {
    const got = await days(key);
    expect(Math.abs(got - want), `${key} is ${got} days away, wanted ${want}`).toBeLessThanOrEqual(1);
  };
  await expectDays(`person:${ids.alex}`, 3);
  await expectDays(`person:${ids.sam}`, 10);
  await expectDays(`event:${ids.anniversary}`, 7);
  await expectDays(`event:${ids.party}`, 2);
  await expectDays(`contract:${ids.internet}`, 5);
  await expectDays(`trip:${ids.trip}`, 30);
  await expectDays(`vehicle:${ids.car}`, 20);
  await expectDays(`id_document:${ids.passport}`, 20);
  await expectDays(`receipt:${ids.washer}`, 40);
  await expectDays(`itinerary:${ids.itinerary}`, 9);

  expect(['this_week']).toContain(await bucketOf(`person:${ids.alex}`));
  expect(['this_week']).toContain(await bucketOf(`event:${ids.party}`));
  expect(['this_week', 'this_month']).toContain(await bucketOf(`event:${ids.anniversary}`));
  expect(['this_month']).toContain(await bucketOf(`id_document:${ids.passport}`));
  expect(['this_month', 'later']).toContain(await bucketOf(`trip:${ids.trip}`));
  expect(['later']).toContain(await bucketOf(`receipt:${ids.washer}`));

  // A far birthday is outside the 60-day window of the hub.
  await expect(item(`person:${ids.robin}`)).toHaveCount(0);
});

test('a birthday names the age, and an unknown birth year hides it', async () => {
  const { ids } = seeded!;
  await page.goto(HUB_PATH);
  const alex = await item(`person:${ids.alex}`).first().innerText();
  expect(alex).toMatch(/Alex Example turns 3\d/);
  const sam = await item(`person:${ids.sam}`).first().innerText();
  expect(sam).toContain("Sam Example's birthday");
  expect(sam).not.toMatch(/turns/);
  // The People cards follow the same rule.
  const samCard = page.locator(`#people li[data-key="person:${ids.sam}"]`);
  expect(await samCard.innerText()).not.toMatch(/age \d/);
  expect(await page.locator(`#people li[data-key="person:${ids.alex}"]`).innerText()).toMatch(/age 3\d/);
});

test('bin day tomorrow stands under tomorrow, and in the full list', async () => {
  await page.goto(HUB_PATH);
  await expect(page.locator('#today')).toContainText('Bins out: Main Home');
  await page.goto(`${HUB_PATH}/upcoming`);
  await expect(page.locator('#coming-up')).toContainText('Bin day tomorrow: Main Home');
});

test('needs attention lists overdue items, to-file items and stale dates', async () => {
  const { ids } = seeded!;
  await page.goto(HUB_PATH);
  const attention = page.locator('#needs-attention');
  for (const key of [`contract:${ids.insurance}`, `vehicle:${ids.car}`, `id_document:${ids.oldId}`, `visit_log:${ids.visit}`]) {
    const row = attention.locator(`[data-kind="overdue"] li[data-key="${key}"]`);
    await expect(row, key).toHaveCount(1);
    await expect(row).toContainText('overdue');
  }
  // An ended contract is not active, so its passed date is not overdue.
  await expect(attention.locator(`li[data-key="contract:${ids.ended}"]`)).toHaveCount(0);
  // The lapsed contract (cancel-by 90 days ago) is not overdue; the one stale row names it.
  await expect(attention.locator(`[data-kind="overdue"] li[data-key="contract:${ids.gym}"]`)).toHaveCount(0);
  await expect(attention.locator('[data-kind="stale"]')).toContainText('Old Gym');
  await expect(attention.locator('[data-kind="stale"]')).toContainText('Dates need updating');
  // To-file items from both notes and files.
  await expect(attention.locator('[data-kind="to-file"]')).toContainText('Letter To File');
  await expect(attention.locator('[data-kind="to-file"]')).toContainText('Scan To File');
});

test('pinned shows tagged items and keeps gift ideas out', async () => {
  await page.goto(HUB_PATH);
  const pinned = page.locator('#pinned');
  await expect(pinned).toContainText('House Rules');
  await expect(pinned).toContainText('Pinned Scan');
  await expect(page.locator('.fh-hub')).not.toContainText('Secret Gift');
});

test('the inbox holds uncategorized and unowned files', async () => {
  await page.goto(HUB_PATH);
  await expect(page.locator('#inbox')).toContainText('Unsorted Upload');
});

test('household shows the monthly contract total from the grouped query', async () => {
  await page.goto(HUB_PATH);
  // Active: internet 40/month + insurance 120/year + gym 30/quarter = 60.00 per month. Ended is excluded.
  const summary = page.locator('#household [data-kind="contract-summary"]');
  await expect(summary).toContainText('3 active contracts');
  await expect(summary).toContainText('60.00 EUR');
  await expect(page.locator('#household')).toContainText('Main Home');
  await expect(page.locator('#household')).toContainText('Family Car');
});

test('shared publicly lists shared notes and warns', async () => {
  await page.goto(HUB_PATH);
  const shared = page.locator('#shared');
  await expect(shared).toContainText('Shared Recipe');
  await expect(shared).toContainText('Anyone with the link');
  await expect(shared.locator('a[href="/admin/shares"]')).toHaveCount(1);
});

test('recently added lists new notes and files', async () => {
  await page.goto(HUB_PATH);
  await expect(page.locator('#recent')).toContainText('Lake Trip Plan');
  await expect(page.locator('#recent')).toContainText('Unsorted Upload');
  await expect(page.locator('#recent')).not.toContainText('Secret Gift');
});

test('browse has a tile with a count for every carrier, zero included', async () => {
  await page.goto(HUB_PATH);
  const tiles = page.locator('#browse a[data-carrier]');
  await expect(tiles).toHaveCount(25);
  await expect(page.locator('#browse a[data-carrier="person"]')).toContainText('3');
  await expect(page.locator('#browse a[data-carrier="checklist"] strong')).toHaveText('0');
  await expect(page.locator('#browse a[data-carrier="medical_record"] strong')).toHaveText('0');
  const href = await page.locator('#browse a[data-carrier="person"]').getAttribute('href');
  expect(href).toBe(`/groups?Categories=${seeded!.tax.groups.person}`);
});

test('quick add links prefill their carrier', async () => {
  const { tax } = seeded!;
  await page.goto(HUB_PATH);
  const quick = page.locator('#quick-add');
  await expect(quick.locator(`a[href="/group/new?CategoryId=${tax.groups.contract}"]`)).toHaveCount(1);
  await expect(quick.locator(`a[href="/note/new?NoteTypeId=${tax.notes.recipe}"]`)).toHaveCount(1);
  await expect(quick.locator(`a[href="/resource/new?ResourceCategoryId=${tax.resources.id_document}"]`)).toHaveCount(1);
});

test('names that look like shortcodes or markup are shown as text', async () => {
  await page.goto(HUB_PATH);
  const row = page.locator('#coming-up li', { hasText: 'Injected' }).first();
  await expect(row).toContainText('[mrql query="type = group"]<b>Injected</b>');
  await expect(page.locator('#coming-up b')).toHaveCount(0);
});

test('the person filter lives in the URL and narrows coming up and needs attention', async () => {
  const { ids } = seeded!;
  await page.goto(HUB_PATH);
  const alexChip = page.locator('nav[aria-label="Filter by person"] a', { hasText: 'Alex' });
  await expect(page.locator('nav[aria-label="Filter by person"] a[aria-current="true"]')).toHaveText(/Everyone/);
  await alexChip.click();
  await expect(page).toHaveURL(new RegExp(`person=${ids.alex}`));
  await expect(page.locator('nav[aria-label="Filter by person"] a[aria-current="true"]')).toContainText('Alex');
  await expect(item(`person:${ids.alex}`)).toHaveCount(1);
  await expect(item(`id_document:${ids.passport}`)).toHaveCount(1);
  // Nobody's party in particular: it concerns Alex too, and the row says so.
  await expect(item(`event:${ids.party}`)).toContainText('Everyone');
  await expect(item(`person:${ids.sam}`)).toHaveCount(0);
  // Needs attention keeps Alex's follow-up and drops Sam's expired card.
  await expect(page.locator(`#needs-attention li[data-key="visit_log:${ids.visit}"]`)).toHaveCount(1);
  await expect(page.locator(`#needs-attention li[data-key="id_document:${ids.oldId}"]`)).toHaveCount(0);
  // The same URL works as a plain link, with no script.
  const js = await page.context().browser()!.newContext({ javaScriptEnabled: false, storageState: await context.storageState(), baseURL: hub.baseURL });
  const plain = await js.newPage();
  await plain.goto(`${HUB_PATH}?person=${ids.sam}`);
  await expect(plain.locator(`#coming-up li[data-key="person:${ids.sam}"]`)).toHaveCount(1);
  await expect(plain.locator(`#coming-up li[data-key="person:${ids.alex}"]`)).toHaveCount(0);
  await js.close();
});

test('the month grid is a table that shifts with ?month=', async () => {
  const { today, ids } = seeded!;
  await page.goto(HUB_PATH);
  const table = page.locator('table.fh-month');
  await expect(table.locator('caption')).toHaveText(/\d{4}$/);
  await expect(table.locator('thead th')).toHaveCount(7);
  await expect(table.locator('td[aria-current="date"]')).toHaveCount(1);
  const month = today.slice(0, 7);
  await expect(table).toHaveAttribute('data-month', month);

  // Next month, by the link.
  await page.getByRole('link', { name: 'Next month' }).click();
  await expect(page).toHaveURL(/month=\d{4}-\d{2}/);
  const next = await page.locator('table.fh-month').getAttribute('data-month');
  expect(next).not.toBe(month);

  // The month holding the trip lists it in the right day cell, as a link.
  const tripDate = addDays(today, 30);
  await page.goto(`${HUB_PATH}?month=${tripDate.slice(0, 7)}`);
  const cell = page.locator(`td[data-date="${tripDate}"]`);
  await expect(cell.getByRole('link', { name: 'Lake Holiday' })).toHaveCount(1);
  expect(await cell.getByRole('link', { name: 'Lake Holiday' }).getAttribute('href')).toBe(`/group?id=${ids.trip}`);

  // A bad month falls back to the current one.
  await page.goto(`${HUB_PATH}?month=2026-13`);
  await expect(page.locator('table.fh-month')).toHaveAttribute('data-month', month);

  // So does a year outside 1900..9998: the hub renders, it does not error.
  for (const bad of ['0001-01', '1899-12', '9999-12']) {
    await page.goto(`${HUB_PATH}?month=${bad}`);
    await expect(page.locator('table.fh-month')).toHaveAttribute('data-month', month);
    await expect(page.locator('.fh-hub')).not.toContainText('could not render');
  }
});

test('the upcoming page reaches a year ahead', async () => {
  const { ids } = seeded!;
  await page.goto(`${HUB_PATH}/upcoming`);
  await expect(page.locator('#coming-up')).toContainText('12 months');
  await expect(item(`person:${ids.robin}`)).toHaveCount(1);
  await expect(page.locator('#pinned')).toHaveCount(0);
  await expect(item(`person:${ids.alex}`)).toHaveCount(1);
});

test('a request that is cut off leaves nothing behind that is laid over the library later', async () => {
  const { tax, today } = seeded!;
  const client = hub.editor;
  const post = async (op: object): Promise<any> => (await client.postJSON(api('api/do'), op)).json();
  const cookies = (await client.ctx.storageState()).cookies.map((one) => `${one.name}=${one.value}`).join('; ');
  /** Sends an op, and hangs up after a while, as a phone does whose battery is empty. Says whether there was an answer by then. */
  const cutOff = (op: object, ms: number) => new Promise<boolean>((resolve) => {
    const body = JSON.stringify(op);
    const headers = { 'Content-Type': 'application/json', 'X-CSRF-Token': client.csrf, Cookie: cookies, 'Content-Length': Buffer.byteLength(body) };
    const request = http.request(`${hub.baseURL}${api('api/do')}`, { method: 'POST', headers, agent: false }, (answer) => { answer.resume(); answer.on('end', () => resolve(true)); });
    request.on('error', () => resolve(false));
    request.end(body, () => { setTimeout(() => request.destroy(), ms); });
  });
  const event = async (id: number) => (await (await hub.admin.get('/v1/group', { id })).json()) as { Name: string; Meta: Record<string, unknown> };
  const kind = tax.groups.event;
  const id = await createGroup(hub.admin, { name: 'Flute lesson', categoryId: kind, meta: { kind: 'activity', date: addDays(today, 12), time: '17:00' } });
  // Fourteen lines take a second or two, so that it is cut off while it writes.
  const lines = Array.from({ length: 14 }, (_, n) => `quartet rehearsal ${n + 1} on ${addDays(today, 40 + n)} at 9:00`).join('\n');
  const answered: boolean[] = [];
  for (const ms of [100, 250, 450]) answered.push(await cutOff({ op: 'capture', text: lines }, ms));
  expect(answered).toContain(false);
  const left = answered.filter(Boolean).length;
  expect((await (await hub.admin.get('/v1/groups', { Name: 'quartet rehearsal 14' })).json()) as unknown[]).toHaveLength(left);
  expect(await post({ op: 'move', rule: 'event_date', id, date: addDays(today, 13) })).toMatchObject({ ok: true });
  await hub.admin.postForm('/v1/group', { ID: String(id), name: 'Flute concert', categoryId: String(kind), Meta: JSON.stringify({ kind: 'activity', date: addDays(today, 13), time: '19:30', location: 'Town hall' }) });
  expect((await post({ op: 'move', rule: 'event_date', id, date: addDays(today, 14) })).message).toContain('Flute concert');
  expect(await event(id)).toMatchObject({ Name: 'Flute concert', Meta: { date: addDays(today, 14), time: '19:30', location: 'Town hall' } });
});
