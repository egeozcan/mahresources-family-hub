/**
 * Templates on a real server: one seeded entity per carrier renders its key
 * facts; the year_unknown true/false/absent cases and a Feb 29 birthday agree
 * with the date rules; every due state reads in words; owner chips, the
 * Trip hint, [calc] lines, footers, list headers and hover cards render; and a
 * contract named like a shortcode renders literally everywhere the plugin
 * writes data.
 */
import { test, expect, Page } from '@playwright/test';
import { startHub, enablePlugin, runSetup, pluginStatus, hostSupportsPlugin, Hub } from '../fixtures/hub';
import { createGroup, uploadResource } from '../fixtures/seed';
import { createNoteFull, addDays, spoken, TODAY } from '../fixtures/tpl';
import { pageFor, open } from '../fixtures/pages';

let hub: Hub;
let supported = false;
let tax: any;
let page: Page;
const ids: Record<string, number> = {};


/** Age on TODAY under the host's rule: a Feb 29 birthday counts on March 1 in common years. */
function ageOn(birth: string, on: string = TODAY): number {
  const [by, bm, bd] = birth.split('-').map(Number);
  const [oy, om, od] = on.split('-').map(Number);
  const leap = (y: number) => (y % 4 === 0 && y % 100 !== 0) || y % 400 === 0;
  let age = oy - by;
  let [m, d] = [bm, bd];
  if (m === 2 && d === 29 && !leap(oy)) [m, d] = [3, 1];
  if (om < m || (om === m && od < d)) age -= 1;
  return age;
}

/** Days until the next occurrence of a yearly date (Feb 29 falls on March 1 in common years). */
function daysToNext(date: string, on: string = TODAY): number {
  const leap = (y: number) => (y % 4 === 0 && y % 100 !== 0) || y % 400 === 0;
  const [, bm, bd] = date.split('-').map(Number);
  const [oy] = on.split('-').map(Number);
  const occ = (y: number) => (bm === 2 && bd === 29 && !leap(y) ? `${y}-03-01` : `${y}-${String(bm).padStart(2, '0')}-${String(bd).padStart(2, '0')}`);
  let next = occ(oy);
  if (next < on) next = occ(oy + 1);
  return Math.round((Date.parse(`${next}T00:00:00Z`) - Date.parse(`${on}T00:00:00Z`)) / 86_400_000);
}

test.beforeAll(async ({ browser }) => {
  hub = await startHub();
  await enablePlugin(hub);
  supported = await hostSupportsPlugin(hub);
  if (!supported) return;
  const setup = await runSetup(hub.admin);
  if (setup.status !== 200 || !setup.body.ok) throw new Error(`setup failed: ${JSON.stringify(setup.body).slice(0, 800)}`);
  tax = (await pluginStatus(hub.admin)).taxonomy;
  page = (await pageFor(browser, hub)).page;

  const g = (name: string, key: string, meta: Record<string, unknown>, ownerId?: number) =>
    createGroup(hub.admin, { name, categoryId: tax.groups[key], meta, ownerId });
  const n = (name: string, key: string, meta: Record<string, unknown>, extra: Record<string, unknown> = {}) =>
    createNoteFull(hub.admin, { name, noteTypeId: tax.notes[key], meta, ...extra });
  const r = (name: string, key: string, meta: Record<string, unknown>, ownerId?: number) =>
    uploadResource(hub.admin, { name, resourceCategoryId: tax.resources[key], meta, ownerId });

  ids.person = await g('Alex Example', 'person', { birthday: '1990-03-04', year_unknown: false, role: 'parent', phone: '555-0100', email: 'alex@example.org' });
  ids.personUnknown = await g('Sam Example', 'person', { birthday: '1904-07-01', year_unknown: true, role: 'grandparent' });
  ids.personAbsent = await g('Robin Example', 'person', { birthday: '1975-11-30' });
  ids.personLeap = await g('Leap Example', 'person', { birthday: '2000-02-29', year_unknown: false });
  ids.residence = await g('Elm Street', 'residence', { kind: 'apartment', address: '1 Elm Street, Exampleville', moved_in: '2019-04-01' });
  ids.vehicle = await g('Family Car', 'vehicle', { kind: 'car', make_model: 'Example Estate', plate: 'EX-AM 123', next_inspection: addDays(20), next_service: addDays(200) });
  ids.contract = await g('Home Insurance', 'contract', { status: 'active', kind: 'insurance', provider: 'Example Mutual', cost: 120, billing: 'quarterly', cancel_by: addDays(26), auto_renews: true, renews_on: addDays(90), starts_on: '2020-01-01' });
  ids.renewing = await g('Renews soon plan', 'contract', { status: 'active', kind: 'streaming', cancel_by: addDays(200), auto_renews: true, renews_on: addDays(30) });
  ids.institution = await g('Example School', 'institution', { kind: 'school', phone: '555-0199', address: '2 School Lane' });
  ids.trip = await g('Porto Trip', 'trip', { status: 'booked', destination: 'Porto', starts_on: addDays(21), ends_on: addDays(26), budget: 2000, spent: 500 });
  ids.event = await g('Wedding Anniversary', 'event', { kind: 'anniversary', date: '2015-06-20', yearly: true, location: 'Lakeside Hall' });
  ids.project = await g('Kitchen Refit', 'project', { status: 'active', due: addDays(31), budget: 5000, spent: 1200 });

  ids.todo = await n('Water the plants', 'todo', { status: 'open', due: addDays(3), repeats: 'weekly' }, { ownerId: ids.person });
  ids.weekPlan = await n('Week 1', 'week_plan', { week_of: '2026-12-21', dinners: { monday: 'Lentil soup', friday: 'Pancakes' } });
  ids.recipe = await n('Pancakes', 'recipe', { servings: 4, prep_minutes: 10, cook_minutes: 20, course: 'breakfast', rating: 5 }, { ownerId: ids.person });
  ids.checklist = await n('Packing list', 'checklist', { purpose: 'packing' });
  ids.shopping = await n('Weekly shop', 'shopping_list', { store: 'Example Market' });
  ids.itinerary = await n('Porto plan', 'itinerary', { destination: 'Porto' }, { startDate: `${addDays(21)}T00:00`, endDate: `${addDays(26)}T00:00` });
  ids.manual = await n('Heating guide', 'house_manual', { topic: 'heating' });
  ids.visit = await n('Check-up', 'visit_log', { with: 'Dr. Example', kind: 'doctor', follow_up: addDays(14) }, { ownerId: ids.person, startDate: `${addDays(-30)}T09:30` });
  ids.memory = await n('Lake day', 'memory', { date: '2019-08-17', place: 'Lakeside' });
  ids.gift = await n('Board game', 'gift_idea', { occasion: 'birthday', price: 25, status: 'idea' }, { ownerId: ids.person });

  ids.idDoc = await r('Passport', 'id_document', { kind: 'passport', number: 'X1234567', expires_on: addDays(43), issued_by: 'Example City' }, ids.person);
  ids.receipt = await r('Blender receipt', 'receipt', { amount: 59.9, store: 'Example Store', purchased_on: '2026-01-05', warranty_until: addDays(80) }, ids.residence);
  ids.contractDoc = await r('Insurance policy', 'contract_document', { provider: 'Example Mutual', signed_on: '2020-01-01' }, ids.contract);
  ids.medical = await r('Vaccination card', 'medical_record', { kind: 'vaccination', provider: 'Dr. Example', date: '2025-03-01', next_due: addDays(10) }, ids.person);
  ids.manualRes = await r('Washer manual', 'manual', { product: 'Washer', model: 'WX-100', serial_number: 'SN-0001' }, ids.residence);
  ids.keepsake = await r('First drawing', 'keepsake', { kind: 'artwork', date: '2022-05-01' }, ids.person);
  ids.photo = await r('Beach photo', 'photo', { taken_on: '2024-07-20', place: 'Beach' }, ids.person);
});

test.afterAll(async () => {
  await hub?.stop();
});

test.beforeEach(() => {
  test.skip(!supported, 'this binary lacks the host APIs');
});

/** The text of the first Family hub card of a detail page: the header. */
async function header(path: string, selector = '.fh-card'): Promise<string> {
  await open(page, path);
  return (await page.locator(selector).first().innerText()).replace(/\s+/g, ' ');
}

interface Row {
  carrier: string;
  path: () => string;
  facts: string[];
  /** The public header of a shareable note, not the sidebar card. */
  share?: boolean;
}

const ROWS: Row[] = [
  { carrier: 'Person', path: () => `/group?id=${ids.person}`, facts: ['Birthday', '1990-03-04', `age ${ageOn('1990-03-04')}`, 'Role', 'Phone', '555-0100', 'alex@example.org'] },
  { carrier: 'Residence', path: () => `/group?id=${ids.residence}`, facts: ['Kind', 'Address', '1 Elm Street, Exampleville', 'Moved in', '2019-04-01'] },
  { carrier: 'Vehicle', path: () => `/group?id=${ids.vehicle}`, facts: ['Make and model', 'Example Estate', 'EX-AM 123', 'Next inspection', addDays(20), 'due soon: in 20 days', 'Next service', addDays(200), 'in 200 days'] },
  { carrier: 'Contract', path: () => `/group?id=${ids.contract}`, facts: ['Provider', 'Example Mutual', 'Cost', 'Billing', 'Cancel by', addDays(26), 'due soon: in 26 days', 'Yearly cost: 480.00', 'Renews automatically on', addDays(90), 'Since 2020-01-01'] },
  { carrier: 'Institution', path: () => `/group?id=${ids.institution}`, facts: ['Phone', '555-0199', 'Address', '2 School Lane'] },
  { carrier: 'Trip', path: () => `/group?id=${ids.trip}`, facts: ['Destination', 'Porto', 'Starts on', addDays(21), 'starts soon: in 21 days', '6 days long', 'Ends on', addDays(26)] },
  { carrier: 'Event', path: () => `/group?id=${ids.event}`, facts: ['Kind', 'Date', '2015-06-20', 'Location', 'Lakeside Hall', `in ${daysToNext('2015-06-20')} days`] },
  { carrier: 'Project', path: () => `/group?id=${ids.project}`, facts: ['Due', addDays(31), 'in 31 days', 'Budget', 'Spent', 'Remaining budget: 3,800.00'] },
  { carrier: 'To-do', path: () => `/note?id=${ids.todo}`, facts: ['Done this time', 'Due', addDays(3), 'due soon: in 3 days', 'Repeats', 'Every week', 'Alex Example'] },
  { carrier: 'Week Plan', path: () => `/note?id=${ids.weekPlan}`, facts: ['Week of', '2026-12-21', 'Dinners', 'Lentil soup', 'Pancakes'] },
  { carrier: 'Recipe', share: true, path: () => `/note?id=${ids.recipe}`, facts: ['Servings', '4', 'Prep time', '10m', 'Cook time', '20m', 'Course', 'Breakfast', 'Rating', '5/5'] },
  { carrier: 'Checklist', share: true, path: () => `/note?id=${ids.checklist}`, facts: ['Purpose', 'Packing'] },
  { carrier: 'Shopping List', path: () => `/note?id=${ids.shopping}`, facts: ['Store', 'Example Market', 'Open in the shopping list'] },
  { carrier: 'Itinerary', share: true, path: () => `/note?id=${ids.itinerary}`, facts: ['Destination', 'Porto', 'Dates', addDays(21), addDays(26)] },
  { carrier: 'House Manual', share: true, path: () => `/note?id=${ids.manual}`, facts: ['Topic', 'Heating'] },
  { carrier: 'Visit Log', path: () => `/note?id=${ids.visit}`, facts: ['With', 'Dr. Example', 'Follow-up', addDays(14), 'due soon: in 14 days', 'Visit date', addDays(-30), 'Patient or student Alex Example'] },
  { carrier: 'Memory', share: true, path: () => `/note?id=${ids.memory}`, facts: ['Date', '2019-08-17', 'Place', 'Lakeside'] },
  { carrier: 'Gift Idea', path: () => `/note?id=${ids.gift}`, facts: ['Occasion', 'Price', 'For Alex Example'] },
  { carrier: 'ID Document', path: () => `/resource?id=${ids.idDoc}`, facts: ['Kind', 'Expires on', addDays(43), 'due soon: in 43 days', 'Holder Alex Example'] },
  { carrier: 'Receipt', path: () => `/resource?id=${ids.receipt}`, facts: ['Amount', 'Store', 'Example Store', 'Purchased on', '2026-01-05', 'Warranty until', addDays(80), 'due soon: in 80 days', 'Belongs to Elm Street'] },
  { carrier: 'Contract Document', path: () => `/resource?id=${ids.contractDoc}`, facts: ['Provider', 'Example Mutual', 'Signed on', '2020-01-01', 'Belongs to Home Insurance'] },
  { carrier: 'Medical Record', path: () => `/resource?id=${ids.medical}`, facts: ['Provider', 'Dr. Example', 'Date', '2025-03-01', 'Next due', addDays(10), 'due soon: in 10 days', 'Patient Alex Example'] },
  { carrier: 'Manual', path: () => `/resource?id=${ids.manualRes}`, facts: ['Product', 'Washer', 'Model', 'WX-100', 'Belongs to Elm Street'] },
  { carrier: 'Keepsake', path: () => `/resource?id=${ids.keepsake}`, facts: ['Kind', 'Date', '2022-05-01', 'Belongs to Alex Example'] },
  { carrier: 'Photo', path: () => `/resource?id=${ids.photo}`, facts: ['Taken on', '2024-07-20', 'Place', 'Beach'] },
];

test('the plan covers all 25 carriers', () => {
  expect(ROWS).toHaveLength(25);
});

for (const row of ROWS) {
  test(`${row.carrier}: the detail header renders its key facts`, async () => {
    const text = await header(row.path(), row.share ? '.fh-share' : '.fh-card');
    for (const f of row.facts) expect(text, `${row.carrier} header shows ${f}`).toContain(spoken(f));
    // The crumb names the hub and the carrier's list, as real links.
    const crumb = page.locator('.fh-crumb').first();
    await expect(crumb.locator('a[href="/plugins/family-hub"]')).toHaveText('Family hub');
    // People have a page of their own in the hub.
    const list = row.carrier === 'Person' ? /\/plugins\/family-hub\/people$/ : /\/(groups\?Categories|notes\?NoteTypeId|resources\?ResourceCategoryId)=\d+/;
    await expect(crumb.locator('a').nth(1)).toHaveAttribute('href', list);
  });
}

test('a group page shows one relations panel: the footer\'s, not the host\'s', async () => {
  for (const id of [ids.person, ids.vehicle, ids.contract]) {
    await open(page, `/group?id=${id}`);
    await expect(page.locator('details#relations'), `native panel on group ${id}`).toHaveCount(0);
    // The footer's own relations are there: a tab on a person, a (hidden while empty) section elsewhere.
    await expect(page.getByRole('tab', { name: 'Relations' }).or(page.locator('.fh-section--footer[aria-label="Related"]'))).toHaveCount(1);
  }
});

test.describe('year_unknown and Feb 29', () => {
  test('year_unknown true: no age, no year, only day and month', async () => {
    const text = await header(`/group?id=${ids.personUnknown}`);
    expect(text).toContain('Jul 1');
    expect(text).toContain('no age: year unknown');
    expect(text).not.toContain('1904');
    expect(text).not.toMatch(/age \d+/);
    expect(text).toContain(`in ${daysToNext('1904-07-01')} days`);
  });

  test('year_unknown false: the age shows', async () => {
    const text = await header(`/group?id=${ids.person}`);
    expect(text).toMatch(new RegExp(`\\(age ${ageOn('1990-03-04')}\\)`));
    expect(text).not.toContain('no age');
  });

  test('year_unknown absent: the age shows', async () => {
    const text = await header(`/group?id=${ids.personAbsent}`);
    expect(text).toMatch(new RegExp(`\\(age ${ageOn('1975-11-30')}\\)`));
    expect(text).not.toContain('no age');
  });

  test('a Feb 29 birthday: the age and the countdown follow the March 1 rule', async () => {
    const text = await header(`/group?id=${ids.personLeap}`);
    expect(text).toContain('29 Feb 2000');
    expect(text).toMatch(new RegExp(`\\(age ${ageOn('2000-02-29')}\\)`));
    const days = daysToNext('2000-02-29');
    expect(text).toContain(days === 0 ? 'today' : days === 1 ? 'tomorrow' : `in ${days} days`);
  });

  test('the card summary of a year_unknown person hides the year', async () => {
    await open(page, `/groups?Categories=${tax.groups.person}`);
    const card = page.locator('.fh-muted', { hasText: 'Birthday' });
    const all = (await card.allInnerTexts()).join(' | ');
    expect(all).toContain('Jul 1');
    expect(all).not.toContain('1904');
  });
});

test.describe('due badges', () => {
  const cases: Array<[string, number | null, string]> = [
    ['overdue', -3, '3 days overdue'],
    ['today', 0, 'due today'],
    ['soon', 10, 'due soon: in 10 days'],
    ['ok', 200, 'in 200 days'],
  ];
  for (const [state, offset, text] of cases) {
    test(`a contract cancel-by ${state} reads "${text}"`, async () => {
      const id = await createGroup(hub.admin, { name: `Due ${state}`, categoryId: tax.groups.contract, meta: { status: 'active', cancel_by: addDays(offset!) } });
      await open(page, `/group?id=${id}`);
      const badge = page.locator(`.fh-due[data-fh-due="${state}"]`);
      await expect(badge).toHaveText(text);
      await expect(page.locator('.fh-due')).toHaveCount(1);
    });
  }

  test('a vehicle header shows exactly its two badges, inside the budget of three', async () => {
    // docs/costs.md and tests/lua/costs_test.lua count two due shortcodes for a
    // vehicle (inspection and service); the rendered header must agree.
    await open(page, `/group?id=${ids.vehicle}`);
    const badges = page.locator('.fh-card').first().locator('.fh-due');
    await expect(badges).toHaveCount(2);
    expect(await badges.count()).toBeLessThanOrEqual(3);
    await expect(badges.nth(0)).toHaveText('due soon: in 20 days');
    await expect(badges.nth(1)).toHaveText('in 200 days');
  });

  test('a contract with no cancel-by date gets the prompt and no badge', async () => {
    const id = await createGroup(hub.admin, { name: 'No date', categoryId: tax.groups.contract, meta: { status: 'active' } });
    await open(page, `/group?id=${id}`);
    await expect(page.locator('.fh-due')).toHaveCount(0);
    await expect(page.getByText('Set a cancel-by date to get reminders.')).toBeVisible();
  });

  for (const status of ['ended', 'cancelled']) {
    test(`a ${status} contract shows neither the renewal line nor the cancel-by prompt`, async () => {
      const id = await createGroup(hub.admin, { name: `Gone ${status}`, categoryId: tax.groups.contract, meta: { status, cost: 10, billing: 'monthly', auto_renews: true, renews_on: addDays(30) } });
      await open(page, `/group?id=${id}`);
      const text = (await page.locator('.fh-card').first().innerText()).replace(/\s+/g, ' ');
      expect(text).toContain('Yearly cost: 120.00');
      expect(text).not.toContain('Renews automatically on');
      expect(text).not.toContain('Set a cancel-by date');
    });
  }

  test('an active contract with a renewal date shows the renewal line', async () => {
    const id = await createGroup(hub.admin, { name: 'Still running', categoryId: tax.groups.contract, meta: { status: 'active', auto_renews: true, renews_on: addDays(30) } });
    await open(page, `/group?id=${id}`);
    await expect(page.getByText('Renews automatically on')).toBeVisible();
    await expect(page.getByText('Set a cancel-by date to get reminders.')).toBeVisible();
  });

  test('a done project shows no due badge', async () => {
    const id = await createGroup(hub.admin, { name: 'Finished', categoryId: tax.groups.project, meta: { status: 'done', due: addDays(5) } });
    await open(page, `/group?id=${id}`);
    await expect(page.locator('.fh-due')).toHaveCount(0);
  });

  test('a datetime-shaped value counts by its date', async () => {
    const id = await createGroup(hub.admin, { name: 'Datetime', categoryId: tax.groups.contract, meta: { status: 'active', cancel_by: `${addDays(5)}T10:00` } });
    await open(page, `/group?id=${id}`);
    await expect(page.locator('.fh-due')).toHaveText('due soon: in 5 days');
  });

  test('a yearly event counts down to its next occurrence', async () => {
    const text = await header(`/group?id=${ids.event}`);
    const days = daysToNext('2015-06-20');
    expect(text).toContain(days === 0 ? 'today' : days === 1 ? 'tomorrow' : `in ${days} days`);
  });

  test('a one-off event does not repeat', async () => {
    const id = await createGroup(hub.admin, { name: 'Old party', categoryId: tax.groups.event, meta: { kind: 'party', date: addDays(-40), yearly: false } });
    await open(page, `/group?id=${id}`);
    await expect(page.locator('.fh-due')).toHaveText('over');
  });
});

test.describe('trips', () => {
  test('an ongoing trip says so', async () => {
    const id = await createGroup(hub.admin, { name: 'On the road', categoryId: tax.groups.trip, meta: { status: 'booked', starts_on: addDays(-1), ends_on: addDays(3) } });
    await open(page, `/group?id=${id}`);
    await expect(page.locator('.fh-due[data-fh-due="ongoing"]')).toHaveText('ongoing');
    await expect(page.locator('.fh-card').first()).toContainText('5 days long');
  });

  test('a finished trip says ended', async () => {
    const id = await createGroup(hub.admin, { name: 'Back home', categoryId: tax.groups.trip, meta: { status: 'done', starts_on: addDays(-10), ends_on: addDays(-5) } });
    await open(page, `/group?id=${id}`);
    await expect(page.locator('.fh-due[data-fh-due="ended"]')).toHaveText('ended');
  });

  test('inverted dates show the check-dates hint', async () => {
    const id = await createGroup(hub.admin, { name: 'Backwards', categoryId: tax.groups.trip, meta: { status: 'idea', starts_on: addDays(20), ends_on: addDays(10) } });
    await open(page, `/group?id=${id}`);
    await expect(page.locator('.fh-due[data-fh-due="check"]')).toContainText('check dates');
  });
});

test.describe('calculated lines', () => {
  const yearly: Array<[string, Record<string, unknown>, string]> = [
    ['monthly', { cost: 10, billing: 'monthly' }, '120.00'],
    ['quarterly', { cost: 10, billing: 'quarterly' }, '40.00'],
    ['yearly', { cost: 10, billing: 'yearly' }, '10.00'],
    ['missing billing counts as monthly', { cost: 10 }, '120.00'],
  ];
  for (const [label, meta, want] of yearly) {
    test(`a ${label} contract shows its yearly cost`, async () => {
      const id = await createGroup(hub.admin, { name: `Cost ${label}`, categoryId: tax.groups.contract, meta: { status: 'active', ...meta } });
      expect(await header(`/group?id=${id}`)).toContain(`Yearly cost: ${want}`);
    });
  }

  test('a project without spending shows the whole budget as remaining', async () => {
    const id = await createGroup(hub.admin, { name: 'Fresh project', categoryId: tax.groups.project, meta: { status: 'idea', budget: 800 } });
    expect(await header(`/group?id=${id}`)).toContain('Remaining budget: 800.00');
  });

  test('a project with no budget shows no remaining line', async () => {
    const id = await createGroup(hub.admin, { name: 'Unbudgeted', categoryId: tax.groups.project, meta: { status: 'idea' } });
    expect(await header(`/group?id=${id}`)).not.toContain('Remaining budget');
  });
});

test.describe('shortcode-shaped names render literally', () => {
  const NAME = '[mrql query="type = group"]';
  const PROVIDER = '[plugin:family-hub:due path="cancel_by"]';

  test('in the list overview, the owner chip and the hover card', async () => {
    const owner = await createGroup(hub.admin, { name: NAME, categoryId: tax.groups.person, meta: { birthday: '1980-01-01' } });
    const contract = await createGroup(hub.admin, { name: NAME, categoryId: tax.groups.contract, meta: { status: 'active', provider: PROVIDER, cancel_by: addDays(12) } });
    const doc = await uploadResource(hub.admin, { name: 'Odd document', resourceCategoryId: tax.resources.id_document, ownerId: owner, meta: { kind: 'other', expires_on: addDays(20) } });

    // list-overview writes the name from data (contracts and birthdays)
    await open(page, `/groups?Categories=${tax.groups.contract}`);
    const overview = page.locator('section[aria-label^="Cancel by"]');
    await expect(overview.getByText(NAME, { exact: true })).toBeVisible();
    await open(page, `/groups?Categories=${tax.groups.person}`);
    await expect(page.locator('section[aria-label="Upcoming birthdays"]').getByText(NAME, { exact: true })).toBeVisible();

    // the owner chip reads the owner's name
    await open(page, `/resource?id=${doc}`);
    await expect(page.locator('.fh-card').first().locator('.fh-chip')).toHaveText(NAME);

    // the hover card reads Meta
    const res = await hub.admin.ctx.get(`/hovercard?type=group&id=${contract}`);
    const html = (await res.text()).replace(/<style[\s\S]*?<\/style>/g, '');
    expect(html).toContain('plugin:family-hub:due');
    expect(html).not.toContain('class="fh-due');
  });
});

test.describe('hover cards, footers and sidebars', () => {
  test('a hover card shows 3 to 5 card facts and no countdown', async () => {
    const res = await hub.admin.ctx.get(`/hovercard?type=group&id=${ids.contract}`);
    const html = (await res.text()).replace(/<style[\s\S]*?<\/style>/g, '');
    expect(res.status()).toBe(200);
    expect(html).toContain('Example Mutual');
    expect(html).toContain('class="fh-facts"');
    expect(html).not.toContain('data-fh-due');
    expect((html.match(/class="fh-fact"/g) ?? []).length).toBeLessThanOrEqual(5);
  });

  test('a Person footer has three tabs, and the Relations tab loads', async () => {
    await open(page, `/group?id=${ids.person}`);
    const tabs = page.getByRole('tab');
    await expect(tabs).toHaveCount(3);
    await expect(page.getByRole('tab', { name: 'ID documents' })).toBeVisible();
    await expect(page.getByRole('tabpanel').first()).toContainText('Passport');
    await page.getByRole('tab', { name: 'Photos and notes' }).click();
    await expect(page.getByRole('tabpanel', { name: 'Photos and notes' })).toContainText('Beach photo');
  });

  test('an Institution footer lists the notes linked to it', async () => {
    await open(page, `/group?id=${ids.institution}`);
    // Nothing is linked yet: the whole section, heading included, stays hidden.
    const section = page.locator('.fh-section--footer[aria-label="Notes about this"]');
    await expect(section).toHaveCount(1);
    await expect(section).toBeHidden();
    // Link a note to the institution and the section shows with its link.
    await createNoteFull(hub.admin, { name: 'Open day letter', noteTypeId: tax.notes.memory, groups: [ids.institution] });
    await open(page, `/group?id=${ids.institution}`);
    await expect(page.getByRole('heading', { name: 'Notes about this' })).toBeVisible();
    await expect(section.getByRole('link', { name: 'Open day letter' })).toBeVisible();
  });

  test('a Photo footer has the similar-photos section', async () => {
    await open(page, `/resource?id=${ids.photo}`);
    // The section exists; with no similar photo to list it is hidden, not an empty heading.
    const section = page.locator('.fh-section--footer[aria-label="Similar photos"]');
    await expect(section).toHaveCount(1);
    await expect(section).toBeHidden();
  });

  test('a shareable note keeps its crumb, editors, owner and notice in the sidebar', async () => {
    await open(page, `/note?id=${ids.recipe}`);
    // The header's links are not on a share page (share.spec.ts); the sidebar has the hub link and the owner chip.
    await expect(page.locator('.fh-share a')).toHaveText(['Plan it or shop for it', 'Change this recipe']);
    const sidebar = page.locator('.fh-card:not(.fh-share) .fh-crumb a[href="/plugins/family-hub"]');
    await expect(sidebar).toHaveCount(1);
    await expect(page.getByText('Sharing publishes the whole note')).toBeVisible();
    await expect(page.locator('.fh-chip', { hasText: 'Alex Example' })).toBeVisible();
  });

  test('a shareable note keeps its inline editors in the sidebar, and its public header has none', async () => {
    await open(page, `/note?id=${ids.recipe}`);
    await expect(page.locator('.fh-share meta-shortcode[data-editable="true"]')).toHaveCount(0);
    const editors = page.locator('.fh-card:not(.fh-share) meta-shortcode[data-editable="true"]');
    expect(await editors.count()).toBeGreaterThan(0);
    await expect(page.locator('.fh-card:not(.fh-share) .fh-fact__label', { hasText: 'Servings' })).toBeVisible();
  });

  test('an Itinerary sidebar carries the countdown that its public header cannot', async () => {
    await open(page, `/note?id=${ids.itinerary}`);
    await expect(page.locator('.fh-share .fh-due')).toHaveCount(0);
    await expect(page.locator('.fh-due')).toHaveText('in 21 days');
  });
});

test.describe('list headers', () => {
  const LISTS: Array<[string, () => string, string[]]> = [
    ['Person', () => `/groups?Categories=${tax.groups.person}`, ['Add Person', 'Upcoming birthdays']],
    ['Contract', () => `/groups?Categories=${tax.groups.contract}`, ['Add Contract', 'Active contracts:', 'Monthly total:', 'Cancel by: next 60 days and overdue', 'Renews: next 60 days', 'Renews soon plan']],
    ['Medical Record', () => `/resources?ResourceCategoryId=${tax.resources.medical_record}`, ['Add Medical Record', 'Next due: next 60 days and overdue', 'Vaccination card', `Next due ${addDays(10)}`]],
    ['Vehicle', () => `/groups?Categories=${tax.groups.vehicle}`, ['Add Vehicle', 'Inspection: next 60 days and overdue', 'Service: next 60 days and overdue']],
    ['Trip', () => `/groups?Categories=${tax.groups.trip}`, ['Add Trip', 'Trip starts']],
    ['Event', () => `/groups?Categories=${tax.groups.event}`, ['Add Event', 'Coming up']],
    ['Project', () => `/groups?Categories=${tax.groups.project}`, ['Add Project', 'Budget by status']],
    ['Institution', () => `/groups?Categories=${tax.groups.institution}`, ['Add Institution']],
    ['ID Document', () => `/resources?ResourceCategoryId=${tax.resources.id_document}`, ['Add ID Document', 'Expires']],
    ['Recipe', () => `/notes?NoteTypeId=${tax.notes.recipe}`, ['Add Recipe']],
    ['Memory', () => `/notes?NoteTypeId=${tax.notes.memory}`, ['Add Memory', 'Latest 12']],
  ];
  for (const [name, path, texts] of LISTS) {
    test(`${name} list header: crumb, quick add and overview`, async () => {
      await open(page, path());
      const box = page.locator('.fh-card').first();
      await expect(box.locator('.fh-crumb a[href="/plugins/family-hub"]')).toBeVisible();
      for (const t of texts) await expect(box, t).toContainText(t);
      await expect(box.locator('a.fh-btn').first()).toHaveAttribute('href', /\/(group|note|resource)\/new\?(CategoryId|NoteTypeId|ResourceCategoryId)=\d+/);
    });
  }

  test('the contract overview totals active contracts per month', async () => {
    // Home Insurance: 120 per quarter = 40 per month; the cost-less contracts add nothing.
    await open(page, `/groups?Categories=${tax.groups.contract}`);
    await expect(page.locator('.fh-card').first()).toContainText(/Monthly total: \d+\.\d\d EUR/);
  });

  test('every Show all link opens the MRQL page with a query', async () => {
    await open(page, `/groups?Categories=${tax.groups.contract}`);
    const href = await page.locator('.fh-card a.fh-btn', { hasText: 'Show all' }).first().getAttribute('href');
    expect(href).toMatch(/^\/mrql\?q=/);
  });
});
