/**
 * The create and edit forms of the host as the hub lays them out (src/12-schema.lua) and with its controls
 * (src/32-editors.lua, public/family-hub-editors.js). The one thing that must never break: opening a form and saving it
 * changes nothing. A host without form layouts shows one long form, in which the controls do the same; the tests of the
 * layout skip themselves there.
 */
import { test, expect, request, type BrowserContext, type Locator, type Page } from '@playwright/test';
import AxeBuilder from '@axe-core/playwright';
import { Client, EDITOR, startHub, listAll, type Hub } from '../fixtures/hub';
import { prepare, seedHousehold, signedIn, addDays, type Seeded, type Tax } from '../fixtures/hub-data';
import { createGroup, createNote, uploadResource } from '../fixtures/seed';

let hub: Hub;
let tax: Tax | undefined;
let s: Seeded;
let ctx: BrowserContext;
let page: Page;
let laidOut = false;

type Kind = 'group' | 'note' | 'resource';
const LISTS: Record<Kind, string> = { group: '/v1/categories', note: '/v1/note/noteTypes', resource: '/v1/resourceCategories' };
const NEW: Record<Kind, string> = { group: '/group/new?CategoryId=', note: '/note/new?NoteTypeId=', resource: '/resource/new?ResourceCategoryId=' };

test.beforeAll(async ({ browser }) => {
  hub = await startHub();
  tax = await prepare(hub);
  if (!tax) return;
  s = await seedHousehold(hub, tax);
  ctx = await signedIn(browser, hub, hub.admin);
  page = await ctx.newPage();
  await page.goto(NEW.note + tax.notes.todo);
  laidOut = (await page.getByTestId('form-more-fields').count()) > 0;
});
test.beforeEach(() => test.skip(!tax, 'this binary lacks the host APIs'));
const needsLayout = () => test.skip(!laidOut, 'this binary has no form layouts');
test.afterAll(async () => {
  await ctx?.close();
  await hub?.stop();
});

const field = (on: Page, key: string): Locator => on.locator(`[data-field-path="${key}"]`);
/** The text field for somebody who is not among the names. */
const other = (within: Locator) => within.locator('input[type=text]');
const pressed = (within: Locator) => within.locator('[aria-pressed="true"]').allTextContents();

/** Opens a folded part of the form, where there are any. */
const unfold = async (on: Page, title: string) => { if (laidOut) await on.getByText(title).click(); };

/** Opens a form and waits until each control of the hub has taken the place of its field. */
async function form(on: Page, path: string): Promise<void> {
  await on.goto(path);
  await expect(on.locator('schema-form-mode')).toBeVisible();
  await ready(on);
}
async function ready(on: Page): Promise<void> {
  await expect.poll(() => on.evaluate(() => {
    const hosts = [...document.querySelectorAll('plugin-meta-editor-host')];
    return hosts.filter((host) => !host.querySelector('.fh-ed')?.childElementCount).length;
  }), { timeout: 15_000 }).toBe(0);
}
async function save(on: Page): Promise<void> {
  await on.locator('#entity-form button[type=submit]').click();
  await on.waitForURL(/\/(group|note|resource)\?id=\d+/);
}
async function metaOf(kind: Kind, id: number): Promise<any> {
  const body = (await Client.read(await hub.admin.get(`/v1/${kind}`, { id }))).body;
  return typeof body.Meta === 'string' ? JSON.parse(body.Meta) : body.Meta;
}
async function make(kind: Kind, key: string, meta: Record<string, unknown>, name = `Kept ${key}`): Promise<number> {
  if (kind === 'group') return createGroup(hub.admin, { name, categoryId: tax!.groups[key], meta });
  if (kind === 'note') return createNote(hub.admin, { name, noteTypeId: tax!.notes[key], meta });
  return uploadResource(hub.admin, { name, resourceCategoryId: tax!.resources[key], meta });
}
/** The new id, from the page a saved form leads to. */
const idOf = (on: Page) => Number(new URL(on.url()).searchParams.get('id'));

// ---- Nothing changes by itself ------------------------------------------------

const SPECIAL: Record<string, unknown> = {
  time: '15:30', time_to: '17:00', with: 'Robin, the neighbours', skips: '2026-12-23, 2026-12-30', rating: 4, rounds: '2026-12-20, 2026-12-27 > 2026-12-28 Alex',
  done_undo: '{"due":"2026-12-27"}',
};
/** A value for a field, from its schema. */
function filled(key: string, schema: any): unknown {
  if (key in SPECIAL) return SPECIAL[key];
  if (schema.type === 'object') return Object.fromEntries(Object.entries<any>(schema.properties).map(([k, v]) => [k, filled(k, v)]));
  if (schema.type === 'array') return schema.items.oneOf ? [schema.items.oneOf[4].const, schema.items.oneOf[0].const] : [filled(key, schema.items)];
  if (schema.oneOf) return schema.oneOf[schema.oneOf.length - 1].const;
  if (schema.type === 'boolean') return false;
  if (schema.type === 'integer') return 3;
  if (schema.type === 'number') return 12.5;
  if (schema.format === 'date') return '2026-02-28';
  if (schema.format === 'uri') return 'https://example.org/a?b=c';
  if (schema.format === 'email') return 'alex@example.org';
  return key.startsWith('often') || key === 'at_home' ? 'Milk; Bread ;Eggs' : `Some ${key}`.slice(0, schema.maxLength ?? 99);
}
// What the hub writes and no schema names.
const UNNAMED = { skipped: { '12': ['2026-12-24'] }, school_days: true, shares: '1,2', given: '2026-12-29' };

for (const kind of ['group', 'note', 'resource'] as Kind[]) {
  test(`opening and saving leaves every ${kind} type as it was`, async () => {
    const types = await listAll(hub.admin, LISTS[kind]);
    const carriers = Object.entries(tax![`${kind}s`]);
    expect(carriers.length).toBe({ group: 8, note: 10, resource: 7 }[kind]);
    for (const [key, id] of carriers) {
      const schema = JSON.parse(types.find((one) => one.ID === id).MetaSchema);
      const meta = { ...Object.fromEntries(Object.entries<any>(schema.properties).map(([k, v]) => [k, filled(k, v)])), ...UNNAMED };
      const made = await make(kind, key, meta);
      await form(page, `/${kind}/edit?id=${made}`);
      await save(page);
      expect(await metaOf(kind, made), key).toEqual(meta);
    }
  });
}

test('an entry with nothing in it stays empty, and so does what a control cannot read', async () => {
  const empty = await make('note', 'todo', {});
  await form(page, `/note/edit?id=${empty}`);
  await save(page);
  expect(await metaOf('note', empty)).toEqual({});

  const odd = { due: 'next spring', time: 'after lunch', with: 'Robin & whoever is free', skips: '2026-12-23, the last one', status: 'open' };
  const id = await make('note', 'todo', odd, 'Odd one');
  await form(page, `/note/edit?id=${id}`);
  await expect(field(page, 'due')).toContainText('It says “next spring”');
  await expect(field(page, 'time')).toContainText('It says “after lunch”');
  await save(page);
  expect(await metaOf('note', id)).toEqual(odd);

  // Somebody chooses something else: then it is replaced, and the rest is left alone.
  await form(page, `/note/edit?id=${id}`);
  await field(page, 'due').getByRole('button', { name: 'Tomorrow' }).click();
  await expect(field(page, 'due')).not.toContainText('It says');
  await save(page);
  expect(await metaOf('note', id)).toEqual({ ...odd, due: addDays(s.today, 1) });

  const many = { rating: 9, servings: 2 };
  const recipe = await make('note', 'recipe', many, 'Nine stars');
  await form(page, `/note/edit?id=${recipe}`);
  await expect(field(page, 'rating')).toContainText('It says “9”');
});

// ---- The layout ----------------------------------------------------------------

test('a new to-do asks for what matters, and nothing the hub writes can be typed', async ({ browser }) => {
  needsLayout();
  const phone = await browser.newContext({ baseURL: hub.baseURL, storageState: await hub.admin.ctx.storageState(), viewport: { width: 390, height: 844 } });
  const on = await phone.newPage();
  await form(on, NEW.note + tax!.notes.todo);
  await expect(on.getByTestId('form-guide')).toContainText('Quicker on Today');
  await expect(on.getByRole('combobox', { name: 'Who does it' })).toBeVisible();
  await expect(on.getByRole('heading', { name: 'Details' })).toBeVisible();
  for (const key of ['due', 'time', 'status', 'repeats', 'repeats_until', 'with']) await expect(field(on, key)).toBeVisible();
  for (const key of ['skips', 'let_go', 'turns_by', 'from_done']) await expect(field(on, key)).toBeHidden();
  await expect(on.getByTestId('form-more-fields').locator('summary')).toHaveText('More fields: Tags, Groups, Note Type');
  await expect(on.locator('input[name=startDate]')).toBeHidden();
  const size = await on.evaluate(() => ({ height: document.documentElement.scrollHeight, width: document.documentElement.scrollWidth }));
  expect(size.width, 'nothing sticks out at the side').toBe(390);
  expect(size.height, 'it was 4168').toBeLessThan(1800);

  const id = await make('note', 'todo', { status: 'done', due: s.today, done_on: '2026-12-27', done_by: 'Alex', rounds: '2026-12-20', done_undo: '{"due":"x"}', series: 'a1', bins_of: 4 }, 'Long done');
  await form(on, `/note/edit?id=${id}`);
  const hubs = on.locator('details[data-form-group="hub"]');
  await expect(hubs.locator('summary')).toContainText('Filled in by the hub (3 filled)');
  await hubs.locator('summary').click();
  await expect(hubs).toContainText('Alex');
  await expect(hubs.locator('input, select, textarea, button')).toHaveCount(0);
  // What means nothing to anybody is not shown at all.
  for (const key of ['done_undo', 'series', 'bins_of']) await expect(field(on, key)).toHaveCount(0);
  await phone.close();
});

test('start and end are asked for where they mean something', async () => {
  needsLayout();
  for (const [key, shown] of [['itinerary', true], ['visit_log', true], ['todo', false], ['recipe', false]] as const) {
    await form(page, NEW.note + tax!.notes[key]);
    await expect(page.locator('input[name=startDate]'), key).toBeVisible({ visible: shown });
  }
});

// ---- The controls ----------------------------------------------------------------

test('a to-do made with the controls is stored as the hub reads it', async () => {
  await form(page, NEW.note + tax!.notes.todo);
  await page.getByLabel('Title').fill('Water the balcony');
  const due = field(page, 'due');
  await due.getByRole('button', { name: 'Today' }).click();
  expect(await pressed(due)).toContain('Today');
  await expect(due.locator('input')).toHaveValue(s.today);
  await due.getByRole('button', { name: 'Today' }).click();
  await expect(due.locator('input')).toHaveValue('');
  await due.locator('input').fill('2027-03-04');
  await due.locator('input').blur();
  await expect(due).toContainText('Thursday');
  await field(page, 'time').locator('input').fill('09:05');
  await field(page, 'time').locator('input').blur();

  const who = field(page, 'with');
  await expect(who.getByLabel('They take turns')).toBeHidden(); // nothing repeats yet
  await who.getByRole('button', { name: 'Robin' }).click();
  await who.getByRole('button', { name: 'Sam' }).click();
  await field(page, 'repeats').locator('select').selectOption({ label: 'Every week' });
  await who.getByLabel('They take turns').check();
  await expect(who).toContainText('Whoever does it now, then Robin, then Sam.');
  await other(who).pressSequentially('Helga, Tom');
  await expect(other(who)).toHaveValue('Helga, Tom');

  await unfold(page, 'More about repeating');
  const skips = field(page, 'skips');
  await skips.locator('input').fill('2027-03-18');
  await skips.getByRole('button', { name: 'Add' }).click();
  await expect(skips.getByRole('status')).toHaveText('Thu, 18 Mar 2027 added.');
  // Enter adds as well, and does not save the form. An earlier day comes first.
  await skips.locator('input').fill('2027-03-11');
  await skips.locator('input').press('Enter');
  await expect(skips.locator('li')).toHaveCount(2);
  expect(page.url()).toContain('/note/new');
  // A day that was only typed counts.
  await skips.locator('input').fill('2027-04-01');
  await save(page);
  expect(await metaOf('note', idOf(page))).toEqual({
    due: '2027-03-04', time: '09:05', repeats: 'weekly', with: 'in turns with Robin, Sam, Helga, Tom', skips: '2027-03-11, 2027-03-18, 2027-04-01',
  });
  const id = idOf(page);

  await form(page, `/note/edit?id=${id}`);
  expect(await pressed(who)).toEqual(['Robin', 'Sam']);
  await expect(other(who)).toHaveValue('Helga, Tom');
  await who.getByRole('button', { name: 'All of us' }).click();
  expect(await pressed(who)).toEqual(['All of us']);
  await expect(other(who)).toHaveValue('');
  await unfold(page, 'More about repeating');
  await skips.getByRole('button', { name: 'Take out Thu, 11 Mar 2027' }).click();
  await expect(skips.getByRole('button', { name: 'Take out Thu, 18 Mar 2027' })).toBeFocused();
  await field(page, 'time').getByRole('button', { name: 'No time' }).click();
  await save(page);
  expect(await metaOf('note', id)).toEqual({ due: '2027-03-04', repeats: 'weekly', with: 'all of us', skips: '2027-03-18, 2027-04-01' });
});

test('an event says when it ends on the next day, and that turns need two', async () => {
  await form(page, NEW.group + tax!.groups.event);
  await page.getByLabel('Name').fill('Night shift');
  await field(page, 'time').locator('input').fill('22:00');
  await field(page, 'time_to').locator('input').fill('06:00');
  await field(page, 'time_to').locator('input').blur();
  await expect(field(page, 'time_to')).toContainText('Ends on the next day.');
  await field(page, 'time').locator('input').fill('05:00');
  await field(page, 'time').locator('input').blur();
  await expect(field(page, 'time_to')).not.toContainText('Ends on the next day.');

  await field(page, 'repeats').locator('select').selectOption({ label: 'Every week' });
  const who = field(page, 'with');
  await who.getByRole('button', { name: 'Robin' }).click();
  await who.getByLabel('They take turns').check();
  await page.locator('#entity-form button[type=submit]').click();
  await expect(who.getByRole('alert')).toContainText('Turns need two people');
  expect(page.url()).toContain('/group/new');
  await who.getByRole('button', { name: 'Alex' }).click();
  await expect(who).toContainText('Robin, then Alex.');
  // With nobody left there are no turns either.
  await who.getByRole('button', { name: 'Robin' }).click();
  await who.getByRole('button', { name: 'Alex' }).click();
  await save(page);
  expect(await metaOf('group', idOf(page))).toEqual({ time: '05:00', time_to: '06:00', repeats: 'weekly' });
});

test('with is too long, and says so before anything is lost', async () => {
  await form(page, NEW.note + tax!.notes.todo);
  await page.getByLabel('Title').fill('Too many');
  await other(field(page, 'with')).fill('A name that goes on and on, '.repeat(5));
  await page.locator('#entity-form button[type=submit]').click();
  await expect(field(page, 'with').getByRole('alert')).toContainText('and 100 fit');
  expect(page.url()).toContain('/note/new');
});

test('a trip has no “All of us”: nobody chosen is everybody', async () => {
  await form(page, NEW.group + tax!.groups.trip);
  await expect(field(page, 'with').getByRole('button', { name: 'Robin' })).toBeVisible();
  await expect(field(page, 'with').getByRole('button', { name: 'All of us' })).toHaveCount(0);
  await expect(field(page, 'with')).toContainText('Nobody chosen means everybody.');
});

test('bin days, stars and lists', async () => {
  const home = await make('group', 'residence', { trash_days: ['friday'] }, 'Second Home');
  await form(page, `/group/edit?id=${home}`);
  const days = field(page, 'trash_days');
  expect(await pressed(days)).toEqual(['Fri']);
  await days.getByRole('button', { name: 'Tuesday' }).click();
  await save(page);
  expect(await metaOf('group', home)).toEqual({ trash_days: ['tuesday', 'friday'] });
  await form(page, `/group/edit?id=${home}`);
  for (const day of ['Tuesday', 'Friday']) await days.getByRole('button', { name: day }).click();
  await save(page);
  expect(await metaOf('group', home), 'none is no list of none').toEqual({});

  await form(page, NEW.note + tax!.notes.recipe);
  await page.getByLabel('Title').fill('Lentil soup');
  const stars = field(page, 'rating');
  await expect(stars.getByRole('radio', { name: 'No stars' })).toBeChecked();
  await stars.getByRole('radio', { name: '4 stars' }).check();
  await save(page);
  const recipe = idOf(page);
  expect(await metaOf('note', recipe)).toEqual({ rating: 4 });
  await form(page, `/note/edit?id=${recipe}`);
  await stars.getByRole('radio', { name: 'No stars' }).check();
  await save(page);
  expect(await metaOf('note', recipe)).toEqual({});

  const list = await make('note', 'shopping_list', { often: 'Milk; Bread' }, 'Big shop');
  await form(page, `/note/edit?id=${list}`);
  await unfold(page, 'What is offered and what is at home');
  const often = field(page, 'often').getByRole('textbox');
  await expect(often).toHaveValue('Milk\nBread');
  await expect(field(page, 'often')).not.toContainText('semicolons');
  await often.press('ControlOrMeta+End');
  await often.pressSequentially('\nOat milk\n\n');
  await expect(often).toHaveValue('Milk\nBread\nOat milk\n\n');
  await save(page);
  expect(await metaOf('note', list)).toEqual({ often: 'Milk; Bread; Oat milk' });
});

test('all of it works with the keyboard', async () => {
  await form(page, NEW.note + tax!.notes.todo);
  await field(page, 'due').getByRole('button', { name: 'Tomorrow' }).focus();
  await page.keyboard.press('Space');
  expect(await pressed(field(page, 'due'))).toContain('Tomorrow');
  // A label that is pressed, and a pressed button, keep the focus where it was.
  await expect(field(page, 'due').getByRole('button', { name: 'Tomorrow' })).toBeFocused();
  await field(page, 'with').getByRole('button', { name: 'Alex' }).focus();
  await page.keyboard.press('Enter');
  await page.keyboard.press('Tab');
  await page.keyboard.press('Enter');
  expect(await pressed(field(page, 'with'))).toEqual(['Alex', 'Robin']);
  expect(page.url()).toContain('/note/new');

  await form(page, NEW.note + tax!.notes.recipe);
  const stars = field(page, 'rating');
  await stars.getByRole('radio', { name: 'No stars' }).focus();
  await page.keyboard.press('ArrowRight');
  await expect(stars.getByRole('radio', { name: '1 star', exact: true })).toBeChecked();
  await page.keyboard.press('ArrowRight');
  await expect(stars.getByRole('radio', { name: '2 stars' })).toBeChecked();
  await expect(stars.getByRole('radio', { name: '2 stars' })).toBeFocused();
});

test('with a finger: each thing to tap is large enough, and taps work', async ({ browser }) => {
  const phone = await browser.newContext({
    baseURL: hub.baseURL, storageState: await hub.admin.ctx.storageState(), viewport: { width: 390, height: 844 }, hasTouch: true, isMobile: true,
  });
  const on = await phone.newPage();
  await form(on, NEW.note + tax!.notes.todo);
  await field(on, 'due').getByRole('button', { name: 'Saturday' }).tap();
  expect(await pressed(field(on, 'due'))).toContain('Saturday');
  await field(on, 'with').getByRole('button', { name: 'Robin' }).tap();
  const small = await on.evaluate(() => [...document.querySelectorAll<HTMLElement>('.fh-ed button, .fh-ed input')]
    .filter((el) => el.offsetParent && el.getAttribute('type') !== 'checkbox')
    .map((el) => ({ what: el.textContent || el.getAttribute('type'), h: el.getBoundingClientRect().height }))
    .filter((el) => el.h < 44));
  expect(small).toEqual([]);
  expect(await on.evaluate(() => document.documentElement.scrollWidth)).toBe(390);
  await phone.close();
});

// ---- Who uses it -------------------------------------------------------------------

test('an editor gets the same form, and somebody limited only the names they may see', async ({ browser }) => {
  const editor = await signedIn(browser, hub, hub.editor);
  const on = await editor.newPage();
  await form(on, NEW.note + tax!.notes.todo);
  await expect(field(on, 'with').getByRole('button', { name: 'Robin' })).toBeVisible();
  await on.getByLabel('Title').fill(`From ${EDITOR.username}`);
  await field(on, 'with').getByRole('button', { name: 'Sam' }).click();
  await save(on);
  expect(await metaOf('note', idOf(on))).toEqual({ with: 'Sam' });
  await editor.close();

  const user = { username: 'sitter', displayName: 'Sitter Example', password: 'sitterpw1' };
  expect((await hub.admin.postJSON('/v1/users', { ...user, role: 'user', scopeGroupId: s.ids.robin })).ok()).toBe(true);
  const api = await request.newContext({ baseURL: hub.baseURL });
  expect((await api.post('/v1/auth/login', { data: user })).ok()).toBe(true);
  const limited = await browser.newContext({ baseURL: hub.baseURL, storageState: await api.storageState() });
  const theirs = await limited.newPage();
  const who = field(theirs, 'with');
  // The host keeps such accounts out of a plugin until an administrator lets them in. Until then the field is a plain one.
  await form(theirs, NEW.note + tax!.notes.todo);
  await expect(who.locator('input')).toHaveCount(1);
  await expect(theirs.locator('.fh-ed')).toHaveCount(0);
  expect((await hub.admin.postForm('/v1/plugin/scopedAccess', { name: 'family-hub', allowed: 'true' })).ok()).toBe(true);
  await form(theirs, NEW.note + tax!.notes.todo);
  await expect(who.getByRole('button', { name: 'Robin' })).toBeVisible();
  const html = await who.innerHTML();
  for (const name of ['Alex', 'Sam']) expect(html).not.toContain(name);
  await limited.close();
  await api.dispose();
});

test('axe: the forms, with everything open, on a laptop and on a phone', async ({ browser }) => {
  needsLayout(); // the long form has colours too faint for axe, which are the host's
  const todo = await make('note', 'todo', { status: 'done', due: s.today, time: '09:00', repeats: 'weekly', with: 'in turns with Robin, Sam', skips: `${addDays(s.today, 7)}, 2020-01-01, some day`, done_by: 'Alex', rounds: '2026-12-20' }, 'For axe');
  const odd = await make('note', 'todo', { due: 'next spring', time: 'late' }, 'Odd for axe');
  for (const width of [1280, 390]) {
    const at = await browser.newContext({ baseURL: hub.baseURL, storageState: await hub.admin.ctx.storageState(), viewport: { width, height: 900 } });
    const on = await at.newPage();
    for (const path of [`/note/edit?id=${todo}`, `/note/edit?id=${odd}`, NEW.group + tax!.groups.event, NEW.group + tax!.groups.residence,
      NEW.note + tax!.notes.recipe, NEW.note + tax!.notes.shopping_list, NEW.resource + tax!.resources.id_document]) {
      await form(on, path);
      await on.evaluate(() => { for (const one of document.querySelectorAll<HTMLDetailsElement>('#entity-form details')) one.open = true; window.scrollTo(0, 0); });
      const found = await new AxeBuilder({ page: on }).include('#entity-form').withTags(['wcag2a', 'wcag2aa', 'wcag21a', 'wcag21aa', 'wcag22aa']).analyze();
      expect(found.violations.map((v) => `${v.id}: ${v.nodes.map((n) => n.target.join(' ')).slice(0, 4).join(' | ')}`), `${path} at ${width}`).toEqual([]);
    }
    await at.close();
  }
});

// Last, because it switches the plugin off.
test('without the plugin the fields are plain ones, and keep what they hold', async () => {
  const meta = { due: s.today, time: '09:00', with: 'Robin', skips: '2026-12-23' };
  const id = await make('note', 'todo', meta, 'Plain');
  expect((await hub.admin.postForm('/v1/plugin/disable', { name: 'family-hub' })).ok()).toBe(true);
  await page.goto(`/note/edit?id=${id}`);
  await expect(field(page, 'due').locator('input[type=date]')).toHaveValue(s.today);
  await expect(field(page, 'with').locator('input')).toHaveValue('Robin');
  await expect(page.locator('.fh-ed')).toHaveCount(0);
  await save(page);
  expect(await metaOf('note', id)).toEqual(meta);
});
