/**
 * The saved MRQL queries and the rule queries behind the hub: they are created
 * by setup, they take no params, they run, and their date predicates behave on
 * a real database (the empty-string, missing-key and datetime traps).
 */
import { test, expect } from '@playwright/test';
import { startHub, enablePlugin, runSetup, pluginStatus, hostSupportsPlugin, api, Client, Hub } from '../fixtures/hub';
import { createGroup, createNote, uploadResource, names } from '../fixtures/seed';
import { pageFor, open } from '../fixtures/pages';

const TODAY = '2026-12-20';

let hub: Hub;
let supported = false;
let tax: any;

test.describe.configure({ mode: 'serial' });

async function mrql(query: string, limit = 100): Promise<string[]> {
  const out = await Client.read(await hub.admin.postJSON('/v1/mrql', { query, limit }));
  expect(out.status, `${query}\n${JSON.stringify(out.body)}`).toBe(200);
  return names(out.body);
}

async function savedByName(name: string): Promise<any> {
  const out = await Client.read(await hub.admin.get('/v1/mrql/saved'));
  const row = (out.body as any[]).find((q) => q.name === name);
  if (!row) throw new Error(`no saved query ${name}`);
  return row;
}

async function runSaved(name: string): Promise<string[]> {
  const row = await savedByName(name);
  const out = await Client.read(await hub.admin.postJSON('/v1/mrql/saved/run', {}, { id: row.id }));
  expect(out.status, JSON.stringify(out.body)).toBe(200);
  return names(out.body);
}

test.beforeAll(async () => {
  hub = await startHub();
  await enablePlugin(hub);
  supported = await hostSupportsPlugin(hub);
  if (!supported) return;
  const setup = await runSetup(hub.admin);
  if (setup.status !== 200 || !setup.body.ok) throw new Error(`setup failed: ${JSON.stringify(setup.body).slice(0, 800)}`);
  tax = (await pluginStatus(hub.admin)).taxonomy;

  // Contracts: every trap the date predicate and the status guard have.
  const contract = tax.groups.contract as number;
  const rows: Array<[string, Record<string, unknown>]> = [
    ['Active dated', { status: 'active', cancel_by: '2027-01-31' }],
    ['No status dated', { cancel_by: '2027-01-15' }],
    ['Empty status dated', { status: '', cancel_by: '2027-03-01' }],
    ['Cancelled dated', { status: 'cancelled', cancel_by: '2027-01-10' }],
    ['Ended dated', { status: 'ended', cancel_by: '2027-01-12' }],
    ['Active no date', { status: 'active' }],
    ['Active empty date', { status: 'active', cancel_by: '' }],
    ['Active datetime', { status: 'active', cancel_by: '2026-12-20T10:00' }],
    ['Active overdue', { status: 'active', cancel_by: '2026-12-01' }],
    ['Active long overdue', { status: 'active', cancel_by: '2026-10-01' }],
    ['Active far', { status: 'active', cancel_by: '2027-02-18' }],
    ['Active near end', { status: 'active', cancel_by: '2027-02-17T23:59' }],
  ];
  for (const [name, meta] of rows) await createGroup(hub.admin, { name, categoryId: contract, meta });

  const vehicle = tax.groups.vehicle as number;
  await createGroup(hub.admin, { name: 'Bike Example', categoryId: vehicle, meta: { next_inspection: '2027-05-01' } });
  await createGroup(hub.admin, { name: 'Car Example', categoryId: vehicle, meta: { next_inspection: '2026-12-30' } });
  await createGroup(hub.admin, { name: 'Scooter No Date', categoryId: vehicle, meta: { kind: 'scooter' } });

  const trip = tax.groups.trip as number;
  await createGroup(hub.admin, { name: 'Trip B', categoryId: trip, meta: { starts_on: '2027-07-01' } });
  await createGroup(hub.admin, { name: 'Trip A', categoryId: trip, meta: { starts_on: '2027-03-01' } });
  await createGroup(hub.admin, { name: 'Trip Idea', categoryId: trip, meta: { status: 'idea' } });

  const idDoc = tax.resources.id_document as number;
  await uploadResource(hub.admin, { name: 'Passport Late', resourceCategoryId: idDoc, meta: { expires_on: '2031-01-01' } });
  await uploadResource(hub.admin, { name: 'Passport Soon', resourceCategoryId: idDoc, meta: { expires_on: '2027-01-01' } });
  await uploadResource(hub.admin, { name: 'Passport Undated', resourceCategoryId: idDoc, meta: { kind: 'passport' } });

  const receipt = tax.resources.receipt as number;
  await uploadResource(hub.admin, { name: 'Receipt Later', resourceCategoryId: receipt, meta: { warranty_until: '2028-02-01' } });
  await uploadResource(hub.admin, { name: 'Receipt Sooner', resourceCategoryId: receipt, meta: { warranty_until: '2027-02-01' } });
  await uploadResource(hub.admin, { name: 'Receipt No Warranty', resourceCategoryId: receipt, meta: { store: 'Shop' } });

  const toFile = tax.tags.to_file as number;
  const taxTag = tax.tags.tax as number;
  await uploadResource(hub.admin, { name: 'Filing Resource', tags: [toFile] });
  await uploadResource(hub.admin, { name: 'Untagged Resource' });
  await uploadResource(hub.admin, { name: 'Tax Resource', tags: [taxTag] });
  await uploadResource(hub.admin, { name: 'Both Resource', tags: [toFile, taxTag] });
  await createNote(hub.admin, { name: 'Filing Note', tags: [toFile] });
  await createNote(hub.admin, { name: 'Untagged Note' });
});

test.afterAll(async () => {
  await hub?.stop();
});

test.beforeEach(() => {
  test.skip(!supported, 'this binary lacks the host APIs; old-host.spec.ts covers it');
});

test('setup created the nine saved queries, and none takes a param', async () => {
  const out = await Client.read(await hub.admin.get('/v1/mrql/saved'));
  const family = (out.body as any[]).filter((q) => String(q.name).startsWith('Family: '));
  expect(family.map((q) => q.name).sort()).toEqual([
    'Family: Contracts by cancel-by date',
    'Family: ID documents by expiry',
    'Family: Open to-dos by due date',
    'Family: Receipts by warranty end',
    'Family: Things to file: notes',
    'Family: Things to file: resources',
    'Family: Tax documents: resources',
    'Family: Trips by start date',
    'Family: Vehicles by next inspection',
  ].sort());
  for (const q of family) {
    expect(q.query, q.name).not.toContain('$');
    expect(q.description, q.name).not.toBe('');
  }
});

test('contracts by cancel-by date: active only, dated only, soonest first', async () => {
  // A missing or empty status counts as active; cancelled and ended do not; an
  // empty or missing date is skipped, never an error.
  expect(await runSaved('Family: Contracts by cancel-by date')).toEqual([
    'Active long overdue',
    'Active overdue',
    'Active datetime',
    'No status dated',
    'Active dated',
    'Active near end',
    'Active far',
    'Empty status dated',
  ]);
});

test('vehicles, trips, ID documents and receipts are ordered by their date and skip undated ones', async () => {
  expect(await runSaved('Family: Vehicles by next inspection')).toEqual(['Car Example', 'Bike Example']);
  expect(await runSaved('Family: Trips by start date')).toEqual(['Trip A', 'Trip B']);
  expect(await runSaved('Family: ID documents by expiry')).toEqual(['Passport Soon', 'Passport Late']);
  expect(await runSaved('Family: Receipts by warranty end')).toEqual(['Receipt Sooner', 'Receipt Later']);
});

test('the tag queries list what carries the tag', async () => {
  expect((await runSaved('Family: Things to file: resources')).sort()).toEqual(['Both Resource', 'Filing Resource']);
  expect(await runSaved('Family: Things to file: notes')).toEqual(['Filing Note']);
  expect((await runSaved('Family: Tax documents: resources')).sort()).toEqual(['Both Resource', 'Tax Resource']);
});

test('every rule query is valid MRQL and returns what its window says', async () => {
  const out = await Client.read(await hub.admin.get(api('api/rules'), { today: TODAY }));
  expect(out.status).toBe(200);
  const rules: any[] = out.body.rules;
  expect(rules.map((r) => r.id)).toEqual([
    'person_birthday', 'event_date', 'todo_due', 'trip_start', 'contract_cancel_by', 'vehicle_inspection',
    'vehicle_service', 'project_due', 'id_expiry', 'warranty_end', 'visit_follow_up', 'itinerary_start',
    'contract_renewal', 'medical_next_due',
  ]);
  // Every generated query parses and runs, on this database.
  for (const rule of rules) {
    for (const key of ['coming_up', 'overdue', 'all', 'fetch_all']) {
      if (rule[key]) await mrql(rule[key]);
    }
  }

  const contracts = rules.find((r) => r.id === 'contract_cancel_by');
  // Window [today, today + 60 days): a datetime on the first day is inside, a
  // datetime on the day before the end is inside, the end day itself is outside.
  expect(await mrql(contracts.coming_up)).toEqual(['Active datetime', 'No status dated', 'Active dated', 'Active near end']);
  // Attention reaches back 30 days; today's own datetime is not yet overdue.
  expect(await mrql(contracts.overdue)).toEqual(['Active overdue']);
  expect(await mrql(contracts.all)).toEqual(await runSaved('Family: Contracts by cancel-by date'));

  const vehicles = rules.find((r) => r.id === 'vehicle_inspection');
  expect(await mrql(vehicles.coming_up)).toEqual(['Car Example']);
  expect(await mrql(vehicles.overdue)).toEqual([]);
});

test('an itinerary lands in the right day bucket at both ends of the day', async () => {
  const itinerary = tax.notes.itinerary as number;
  await createNote(hub.admin, { name: 'Itinerary early', noteTypeId: itinerary, startDate: '2026-12-24T00:00' });
  await createNote(hub.admin, { name: 'Itinerary late', noteTypeId: itinerary, startDate: '2026-12-24T23:59' });
  await createNote(hub.admin, { name: 'Itinerary next day', noteTypeId: itinerary, startDate: '2026-12-25T00:00' });
  await createNote(hub.admin, { name: 'Itinerary undated', noteTypeId: itinerary });

  const out = await Client.read(await hub.admin.get(api('api/rules'), { today: TODAY }));
  const rule = out.body.rules.find((r: any) => r.id === 'itinerary_start');
  expect(await mrql(rule.coming_up)).toEqual(['Itinerary early', 'Itinerary late', 'Itinerary next day']);

  // A one-day window around the 24th takes both ends of that day and nothing else.
  const day = `type = note AND noteType = ${itinerary} AND startDate >= "2026-12-24" AND startDate < "2026-12-25" ORDER BY startDate ASC`;
  expect(await mrql(day)).toEqual(['Itinerary early', 'Itinerary late']);
});

test('the plugin saved queries are found by the Cmd+K search', async ({ browser }) => {
  const { ctx, page } = await pageFor(browser, hub);
  try {
    await open(page, '/groups');
    await page.keyboard.press('Control+k');
    const input = page.getByRole('combobox', { name: 'Search' });
    await expect(input).toBeVisible();
    await input.fill('Contracts by cancel-by');
    const row = page.getByRole('option').filter({ hasText: 'Family: Contracts by cancel-by date' });
    await expect(row).toBeVisible();
    await expect(row).toContainText('Saved Query');
  } finally {
    await ctx.close();
  }
});
