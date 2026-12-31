/**
 * What was read becomes entries of the hub: Save with its photos, what has become open meanwhile, what was left out and is
 * added later, a lost answer, and the way back. Against the real host with a provider in this process.
 */
import { test, expect, request as pwRequest, type Page } from '@playwright/test';
import { offerAI, Reading, startReading } from '../fixtures/ai';
import { day, HUB_PATH, letter, own, pdfFile, photoOf, seedFamily, toCheck } from '../fixtures/letters';
import { Client } from '../fixtures/hub';
import { weekdayOf } from '../fixtures/hub-data';
import { createGroup, createNote } from '../fixtures/seed';

let reading: Reading | undefined;
let family: Awaited<ReturnType<typeof seedFamily>>;

test.beforeAll(async () => {
  test.setTimeout(180_000);
  reading = await startReading();
  if (reading) family = await seedFamily(reading);
});
test.afterAll(async () => { await reading?.stop(); });
test.beforeEach(() => {
  test.skip(!reading, 'this host has no agent for plugins');
  reading!.ai.reset();
});

const title = (page: Page) => page.locator('#read-title');
const groups = async (name: string) => (await (await reading!.hub.admin.get('/v1/groups', { Name: name })).json()) as Array<{ ID: number; Name: string; Meta: Record<string, unknown> }>;
const pictures = async (name: string) => (await (await reading!.hub.admin.get('/v1/resources', { Name: name })).json()) as Array<{ ID: number; Name: string; ResourceCategoryId: number }>;
/** The letter with a trip of its own name and day, so that no test finds what another has saved. */
let at = 30;
const about = (trip: string, form: string) => {
  const out = letter(false);
  at += 2;
  for (const entry of out.entries) Object.assign(entry, { date: day(at), weekday: weekdayOf(day(at)) });
  out.entries[0].title = trip;
  out.entries[1].title = form;
  return out;
};

test('Save writes all of it with its photo, and Undo takes all of it back', async ({ browser }) => {
  const { ctx, page } = await own(browser, reading!);
  await toCheck(page, reading!.ai, about('Trip to the harbour', 'Hand in the harbour form'), { files: await photoOf(browser, 'Harbour', { name: 'harbour.jpg' }) });
  await page.click('#read-save');
  await expect(title(page)).toHaveText('2 entries are saved');
  await expect(title(page)).toBeFocused();
  await expect(page.locator('#read')).toContainText('with its photo');
  const [trip] = await groups('Trip to the harbour');
  expect(trip.Meta).toMatchObject({ date: day(at), time: '08:00' });
  expect((await pictures('harbour')).length).toBe(1);
  // Days later it is all still there, from Today as well.
  await page.reload();
  await expect(page.getByRole('link', { name: 'Trip to the harbour' })).toHaveAttribute('href', new RegExp(`id=${trip.ID}$`));
  await page.goto(HUB_PATH);
  await expect(page.locator('#read-waiting')).toHaveCount(0);
  await page.goBack();
  await page.setViewportSize({ width: 390, height: 500 });
  await page.getByRole('button', { name: 'Undo all 2' }).click();
  await expect(title(page)).toHaveText('Check what was read');
  await expect(title(page)).toBeFocused();
  await expect(title(page)).toBeInViewport();
  await expect(page.locator('#read-large-1 img')).toBeVisible();
  expect(await groups('Trip to the harbour')).toHaveLength(0);
  expect(await pictures('harbour')).toHaveLength(0);
  await expect(page.locator('#read-save')).toHaveText('Save 2 entries');
  await ctx.close();
});

test('what was left out is added later, and taken back alone', async ({ browser }) => {
  const { ctx, page } = await own(browser, reading!);
  await toCheck(page, reading!.ai, about('Trip to the farm', 'Hand in the farm form'), { files: await photoOf(browser, 'Farm', { name: 'farm.jpg' }) });
  await page.uncheck('#read-2-on');
  await expect(page.locator('#read-save')).toHaveText('Save 1 entry');
  await page.click('#read-save');
  await expect(title(page)).toHaveText('1 entry is saved');
  await expect(page.locator('#read-2')).toContainText('Hand in the farm form');
  await page.click('#read-2-add');
  await expect(title(page)).toHaveText('2 entries are saved');
  await page.locator('#fh-toast').getByRole('button', { name: 'Undo' }).click();
  await expect(title(page)).toHaveText('1 entry is saved');
  expect(await groups('Trip to the farm')).toHaveLength(1);
  await ctx.close();
});

test('what comes next is offered beside its line, and joins the Undo', async ({ browser }) => {
  const { admin } = reading!.hub;
  await createGroup(admin, { name: 'Swimming', categoryId: reading!.tax.groups.event, ownerId: family.theo, meta: { kind: 'activity', date: day(9), time: '16:00', repeats: 'weekly' } });
  const bag = await createNote(admin, { name: 'Pack the swimming bag for Theo', noteTypeId: reading!.tax.notes.todo, meta: { status: 'open', due: day(9), repeats: 'weekly' } });
  const due = async () => (await (await admin.get('/v1/note', { id: bag })).json()).Meta.due;
  const { ctx, page } = await own(browser, reading!);
  const off = { letter: 'Note', entries: [{ n: 1, kind: 'event', title: 'Swimming', date: day(9), day_from: 'full', about: ['Theo'], cancelled: true, quote: 'No swimming this week.', files: [1] }] };
  await toCheck(page, reading!.ai, off, { files: await photoOf(browser, 'No swimming', { name: 'swimming.jpg' }) });
  await page.click('#read-save');
  await expect(title(page)).toHaveText('1 entry is saved');
  await page.getByRole('button', { name: 'Skip Pack the swimming bag for Theo too' }).click();
  await expect(page.locator('#read')).toContainText('Skip Pack the swimming bag for Theo too: done');
  expect(await due()).toBe(day(16));
  await page.getByRole('button', { name: 'Undo it' }).click();
  await expect(title(page)).toHaveText('Check what was read');
  expect(await due()).toBe(day(9));
  await ctx.close();
});

test('something came between: she is asked before anything is uploaded', async ({ browser }) => {
  const { ctx, page } = await own(browser, reading!);
  await toCheck(page, reading!.ai, about('Trip to the lighthouse', 'Hand in the lighthouse form'), { files: await photoOf(browser, 'Lighthouse', { name: 'lighthouse.jpg' }) });
  // Jonas has typed it a minute ago, in his words.
  await createGroup(reading!.hub.admin, { name: 'Lighthouse trip', categoryId: reading!.tax.groups.event, ownerId: family.theo, meta: { kind: 'other', date: day(at) } });
  await page.click('#read-save');
  const question = page.locator('#read-1 [data-read-open]');
  await expect(question).toContainText('Lighthouse trip');
  await expect(question.locator('p')).toBeFocused();
  expect(await pictures('lighthouse')).toHaveLength(0);
  await question.getByRole('button').first().click();
  await expect(page.locator('#read-save')).toBeVisible();
  await page.click('#read-save');
  await expect(title(page)).toHaveText('2 entries are saved');
  expect(await groups('Trip to the lighthouse')).toHaveLength(0);
  await ctx.close();
});

test('an answer that got lost: the second try saves nothing twice', async ({ browser }) => {
  const { ctx, page } = await own(browser, reading!);
  await toCheck(page, reading!.ai, about('Trip to the castle', 'Hand in the castle form'), { files: await photoOf(browser, 'Castle', { name: 'castle.jpg' }) });
  let lost = 0;
  await page.route('**/api/do', async (route) => {
    const sent = route.request().postDataJSON();
    if (sent.op !== 'read_save' || sent.check || lost++) return route.continue();
    await route.fetch();
    return route.abort();
  });
  await page.click('#read-save');
  await expect(page.locator('#fh-toast')).toContainText('Nothing is saved twice: try again.');
  await page.click('#read-save');
  await expect(title(page)).toHaveText('2 entries are saved');
  expect(await groups('Trip to the castle')).toHaveLength(1);
  expect(await pictures('castle')).toHaveLength(1);
  await ctx.close();
});

test('what Save would refuse is said before anything is uploaded, and what a lost one has uploaded goes with Discard', async ({ browser }) => {
  const { ctx, page } = await own(browser, reading!);
  const soups = { letter: 'Recipes', entries: [1, 2].map((n) => ({ n, kind: 'recipe', title: 'Tower soup', lines: [`${n} eggs`], files: [1] })) };
  await toCheck(page, reading!.ai, soups, { files: await photoOf(browser, 'Tower', { name: 'tower.jpg' }) });
  await page.click('#read-save');
  await expect(page.locator('#fh-toast')).toContainText('There is a recipe called Tower soup already.');
  expect(await pictures('tower')).toHaveLength(0);
  await page.locator('#read-2-on').uncheck();
  await expect(page.locator('#read-save')).toHaveText('Save 1 entry');
  await page.route('**/api/do', (route) => {
    const sent = route.request().postDataJSON();
    return sent.op === 'read_save' && !sent.check ? route.abort() : route.continue();
  });
  await page.click('#read-save');
  await expect(page.locator('#fh-toast')).toContainText('The connection was lost.');
  expect(await pictures('tower')).toHaveLength(1);
  await page.locator('#read-bar').getByRole('button', { name: 'Discard' }).click();
  await expect(title(page)).toHaveText('This one is discarded');
  expect(await pictures('tower')).toHaveLength(0);
  await ctx.close();
});

test('a paper without its file is not filed: it is chosen again, or saved where it is', async ({ browser }) => {
  const { ctx, page, client } = await own(browser, reading!);
  const contract = { letter: 'Contract', entries: [{ n: 1, kind: 'contract', title: 'Example Power', provider: 'Example Power', amount: 80, billing: 'monthly', files: [1] }] };
  const url = await toCheck(page, reading!.ai, contract, { files: pdfFile('power.pdf') });
  const other = await own(browser, reading!, client);
  await other.page.goto(url);
  await other.page.click('#read-save');
  await expect(other.page.locator('#fh-toast')).toContainText('power.pdf is not on this device');
  await expect(other.page.locator('#read-again-1')).toBeFocused();
  // What says so does not lie over Save, on a phone, in a low window or on a page with room to spare.
  for (const [width, height] of [[390, 700], [390, 420], [1280, 500], [1280, 1400]]) {
    await other.page.setViewportSize({ width, height });
    await expect.poll(() => other.page.evaluate(() => {
      const [toast, save] = ['fh-toast', 'read-save'].map((one) => document.getElementById(one)!.getBoundingClientRect());
      return [toast.bottom <= save.top || toast.top >= save.bottom, toast.top >= 0 && toast.bottom <= innerHeight];
    }), `${width} by ${height}`).toEqual([true, true]);
  }
  await other.page.setViewportSize({ width: 1280, height: 720 });
  await other.page.setInputFiles('#read-again-1', pdfFile('power.pdf'));
  await expect(other.page.locator('[data-read-lacks]')).toHaveCount(0);
  await other.page.click('#read-save');
  await expect(title(other.page)).toHaveText('1 entry is saved');
  expect((await groups('Example Power')).length).toBe(1);
  // The first device had it open all the while.
  await page.click('#read-save');
  await expect(page.locator('#fh-toast')).toContainText('saved already');
  await expect(title(page)).toHaveText('1 entry is saved');
  await other.ctx.close();
  await ctx.close();
});

test('the same photo a second time: what is filed on it is not written over without a word', async ({ browser }) => {
  const { ctx, page } = await own(browser, reading!);
  const receipt = (store: string, amount: number) => ({ letter: 'Receipts', entries: [{ n: 1, kind: 'receipt', store, amount, date: day(-3), day_from: 'full', quote: `${store} ${amount}` }] });
  const papers = async () => (await pictures('Receipt')).map((one) => `${one.ID} ${one.Name}`).sort().join('\n');
  const photo = await photoOf(browser, 'Two receipts on one table', { name: 'table.jpg' });
  await toCheck(page, reading!.ai, receipt('Old Mill Bakery', 4.5), { files: photo });
  await page.click('#read-save');
  await expect(title(page)).toHaveText('1 entry is saved');
  const before = await papers();
  expect(before).toContain('Receipt Old Mill Bakery');

  await toCheck(page, reading!.ai, receipt('Hillside Garage', 890), { files: photo });
  await page.click('#read-save');
  await expect(page.getByRole('status').filter({ hasText: 'Nothing is saved yet' })).toContainText('Nothing is saved yet: that photo is in the library already, filed as “Receipt Old Mill Bakery');
  const question = page.locator('#read-1 [data-read-note]').filter({ hasText: 'is filed on this photo already, and a photo can be filed once.' });
  await expect(question).toBeInViewport();
  expect(await papers()).toBe(before);
  await question.getByRole('button', { name: 'Write this over it' }).click();
  await expect(question.getByRole('button', { name: 'Write this over it' })).toHaveAttribute('aria-pressed', 'true');
  await page.click('#read-save');
  await expect(title(page)).toHaveText('1 entry is saved');
  expect(await papers()).toContain('Receipt Hillside Garage');
  expect(await papers()).not.toContain('Old Mill');
  await page.getByRole('button', { name: 'Undo it' }).click();
  await expect(title(page)).toHaveText('Check what was read');
  expect(await papers()).toBe(before);

  // The same receipt again is there already, and there is nothing to ask. Ticked all the same it is still on that photo.
  await toCheck(page, reading!.ai, receipt('Old Mill Bakery', 4.5), { files: photo });
  await expect(page.locator('#read-1')).toContainText('In the hub already: “Receipt Old Mill Bakery');
  await expect(page.getByText('Everything here is in the hub already')).toBeVisible();
  await page.locator('#read-1 [data-read-on]').check();
  await page.click('#read-save');
  await expect(question.getByRole('button', { name: 'Take a photo of its own' })).toBeVisible();
  expect(await papers()).toBe(before);
  await page.locator('#read-1').getByRole('button', { name: 'Leave it out' }).click();
  await expect(page.locator('#read-1 [data-read-on]')).not.toBeChecked();
  expect(await papers()).toBe(before);
  await ctx.close();
});

test('a series that changes from a day on, and for a while', async ({ browser }) => {
  const { ctx, page } = await own(browser, reading!);
  const admin = reading!.hub.admin;
  const lessons = async (name: string) => (await groups(name)).map(({ Meta: m }) => [m.date, m.repeats_until ?? '', m.time, m.location].join(' ')).sort();
  const series = (name: string) => createGroup(admin, { name, categoryId: reading!.tax.groups.event, ownerId: family.lena, meta: { kind: 'activity', date: day(-28), time: '16:00', repeats: 'weekly', location: 'Gym' } });
  const said = (name: string, more: object) => ({ letter: 'From the club', entries: [{ n: 1, kind: 'event', title: name, day_from: 'full', weekday: weekdayOf(day(42)), date: day(42), about: ['Lena'], change: 'for_good', repeats: 'weekly', time: '16:00', quote: 'From then on in hall 2.', ...more }] });

  await series('Judo');
  await toCheck(page, reading!.ai, said('Judo', { location: 'Hall 2' }), { text: 'Judo is in hall 2 from then on.' });
  await expect(page.locator('#read-1')).toContainText('Hall 2 instead of Gym.');
  await page.click('#read-save');
  await expect(title(page)).toHaveText('1 entry is saved');
  expect(await lessons('Judo')).toEqual([`${day(-28)} ${day(41)} 16:00 Gym`, `${day(42)}  16:00 Hall 2`]);
  await page.getByRole('button', { name: 'Undo it' }).click();
  await expect(title(page)).toHaveText('Check what was read');
  expect(await lessons('Judo')).toEqual([`${day(-28)}  16:00 Gym`]);

  await series('Fencing');
  await toCheck(page, reading!.ai, said('Fencing', { time: '15:00', repeats_until: day(56) }), { text: 'Fencing is an hour earlier for three weeks.' });
  const and_then = page.locator('#read-1 [data-read-note="after"]');
  await expect(and_then).toContainText('And then?');
  await expect(and_then.getByRole('button', { name: 'As before' })).toHaveAttribute('aria-pressed', 'true');
  await page.click('#read-save');
  await expect(title(page)).toHaveText('1 entry is saved');
  expect(await lessons('Fencing')).toEqual([`${day(-28)} ${day(41)} 16:00 Gym`, `${day(42)} ${day(62)} 15:00 Gym`, `${day(63)}  16:00 Gym`]);
  await page.getByRole('button', { name: 'Undo it' }).click();
  await expect(title(page)).toHaveText('Check what was read');
  expect(await lessons('Fencing')).toEqual([`${day(-28)}  16:00 Gym`]);
  await ctx.close();
});

test('a second letter about a series that is in another hall for a while', async ({ browser }) => {
  const { ctx, page } = await own(browser, reading!);
  const lessons = async () => (await groups('Chess')).map(({ Meta: m }) => [m.date, m.repeats_until ?? '', m.time, m.location].join(' ')).sort();
  await createGroup(reading!.hub.admin, { name: 'Chess', categoryId: reading!.tax.groups.event, ownerId: family.lena, meta: { kind: 'activity', date: day(-28), time: '16:00', repeats: 'weekly', location: 'Gym' } });
  // The letters print the day and no weekday, and that of the first one lies between two lessons.
  const said = (from: number, until: number, more: object) => ({ letter: 'From the club', entries: [{ n: 1, kind: 'event', title: 'Chess', day_from: 'full', date: day(from), repeats_until: day(until), about: ['Lena'], change: 'once', repeats: 'weekly', quote: 'Chess', ...more }] });
  const inHall = [`${day(-28)} ${day(41)} 16:00 Gym`, `${day(42)} ${day(62)} 16:00 Hall 2`, `${day(63)}  16:00 Gym`];
  await toCheck(page, reading!.ai, said(38, 58, { location: 'Hall 2' }), { text: 'Chess is in hall 2 for three weeks.' });
  await expect(page.locator('#read-1')).toContainText('Hall 2 instead of Gym.');
  await page.click('#read-save');
  await expect(title(page)).toHaveText('1 entry is saved');
  expect(await lessons()).toEqual(inHall);
  const first = page.url();

  // The same letter once more has nothing new.
  await toCheck(page, reading!.ai, said(38, 58, { location: 'Hall 2' }), { text: 'Chess is in hall 2 for three weeks, says the other parent.' });
  await expect(page.locator('#read')).toContainText('In the hub already');
  await expect(page.locator('#read-1 [data-read-note="after"]')).toHaveCount(0);

  // Another hour, from the hall over its end: only that time changes, and all that comes after it stays.
  await toCheck(page, reading!.ai, said(56, 70, { time: '15:00' }), { text: 'Chess is an hour earlier from the last lesson in the hall on.' });
  await expect(page.locator('#read-1 [data-read-note="after"]').getByRole('button', { name: 'As before' })).toHaveAttribute('aria-pressed', 'true');
  await page.click('#read-save');
  await expect(title(page)).toHaveText('1 entry is saved');
  expect(await lessons()).toEqual([`${day(-28)} ${day(41)} 16:00 Gym`, `${day(42)} ${day(55)} 16:00 Hall 2`, `${day(56)} ${day(62)} 15:00 Hall 2`, `${day(63)} ${day(76)} 15:00 Gym`, `${day(77)}  16:00 Gym`]);
  await page.getByRole('button', { name: 'Undo it' }).click();
  await expect(title(page)).toHaveText('Check what was read');
  expect(await lessons()).toEqual(inHall);
  await page.goto(first);
  await page.getByRole('button', { name: 'Undo it' }).click();
  await expect(title(page)).toHaveText('Check what was read');
  expect(await lessons()).toEqual([`${day(-28)}  16:00 Gym`]);
  await ctx.close();
});

test('two trainings a week: none for a while, and then another hall for both', async ({ browser }) => {
  const { ctx, page } = await own(browser, reading!);
  const lessons = async () => (await groups('Archery')).map(({ Meta: m }) => [m.date, m.repeats_until ?? '', m.time, m.location, m.skips ?? ''].join(' ').trim()).sort();
  for (const [from, time] of [[-28, '16:00'], [-26, '18:00']] as const) {
    await createGroup(reading!.hub.admin, { name: 'Archery', categoryId: reading!.tax.groups.event, ownerId: family.lena, meta: { kind: 'activity', date: day(from), time, repeats: 'weekly', location: 'Gym' } });
  }
  const said = (more: object) => ({ letter: 'From the club', entries: [{ n: 1, kind: 'event', title: 'Archery', day_from: 'full', about: ['Lena'], quote: 'Archery', ...more }] });
  const before = [`${day(-28)}  16:00 Gym`, `${day(-26)}  18:00 Gym`];
  await toCheck(page, reading!.ai, said({ date: day(12), ends_on: day(22), cancelled: true, change: 'once' }), { text: 'No archery for a while: the gym is being painted.' });
  await expect(page.locator('#read-1')).toContainText('Called off: “Archery”');
  await expect(page.locator('#read-1').getByRole('button', { name: 'Take them off' })).toHaveAttribute('aria-pressed', 'true');
  await page.click('#read-save');
  await expect(title(page)).toHaveText('1 entry is saved');
  expect(await lessons()).toEqual([`${day(-28)}  16:00 Gym ${day(14)}, ${day(21)}`, `${day(-26)}  18:00 Gym ${day(16)}`]);
  await page.getByRole('button', { name: 'Undo it' }).click();
  await expect(title(page)).toHaveText('Check what was read');
  expect(await lessons()).toEqual(before);

  await toCheck(page, reading!.ai, said({ date: day(27), repeats_until: day(37), location: 'Hall 2', change: 'once' }), { text: 'Archery is in hall 2 for a week and a half.' });
  await expect(page.locator('#read-1').getByRole('button', { name: 'Both, from then on' })).toHaveAttribute('aria-pressed', 'true');
  await expect(page.locator('#read-1 [data-read-note="after"]').getByRole('button', { name: 'As before' })).toHaveAttribute('aria-pressed', 'true');
  await page.click('#read-save');
  await expect(title(page)).toHaveText('1 entry is saved');
  expect(await lessons()).toEqual([`${day(-28)} ${day(27)} 16:00 Gym`, `${day(-26)} ${day(29)} 18:00 Gym`, `${day(28)} ${day(41)} 16:00 Hall 2`, `${day(30)} ${day(43)} 18:00 Hall 2`, `${day(42)}  16:00 Gym`, `${day(44)}  18:00 Gym`]);
  await page.getByRole('button', { name: 'Undo it' }).click();
  await expect(title(page)).toHaveText('Check what was read');
  expect(await lessons()).toEqual(before);
  await ctx.close();
});

test('a letter that begins a series and changes it from a day on', async ({ browser }) => {
  const { ctx, page } = await own(browser, reading!);
  const entry = { kind: 'event', title: 'Rowing', day_from: 'full', repeats: 'weekly', about: ['Lena'], quote: 'Rowing' };
  const from = (n: number) => ({ date: day(n), weekday: weekdayOf(day(n)) });
  await toCheck(page, reading!.ai, { letter: 'From the club', entries: [
    { ...entry, n: 1, ...from(7), time: '12:00', location: 'Boat house' },
    { ...entry, n: 2, ...from(28), time: '13:00', change: 'for_good' },
    { ...entry, n: 3, ...from(14), location: 'Gym', change: 'once', repeats: undefined },
  ] }, { text: 'Rowing at noon, from the fourth week on at one.' });
  await expect(page.locator('#read-2')).toContainText('From then on');
  await expect(page.locator('#read-3')).toContainText('Gym instead of Boat house.');
  await page.click('#read-save');
  await expect(title(page)).toHaveText('3 entries are saved');
  const lessons = (await groups('Rowing')).map(({ Meta: m }) => [m.date, m.repeats_until ?? '', m.time, m.location, m.repeats ?? ''].join(' ')).sort();
  expect(lessons).toEqual([`${day(7)} ${day(27)} 12:00 Boat house weekly`, `${day(14)}  12:00 Gym `, `${day(28)}  13:00 Boat house weekly`]);
  await page.getByRole('button', { name: 'Undo all 3' }).click();
  await expect(title(page)).toHaveText('Check what was read');
  expect(await groups('Rowing')).toEqual([]);
  await ctx.close();
});

test('signs in the name of a series stay signs when it is divided', async ({ browser }) => {
  const { ctx, page } = await own(browser, reading!);
  const name = String.raw`Origami &\#91;property path=x default="&\#60;img src=x&\#62;" raw=true&\#93;`;
  const entry = { n: 1, kind: 'event', title: name, day_from: 'full', repeats: 'weekly', about: ['Theo'], quote: 'Origami' };
  for (const more of [{ time: '17:00' }, { time: '18:00', change: 'for_good' }]) {
    const on = day(more.change ? 21 : 7);
    await toCheck(page, reading!.ai, { letter: 'Club', entries: [{ ...entry, ...more, date: on, weekday: weekdayOf(on) }] }, { text: `Origami at ${more.time}.` });
    await page.click('#read-save');
    await expect(title(page)).toHaveText('1 entry is saved');
  }
  const all = (await (await reading!.hub.admin.get('/v1/groups', { Name: 'Origami' })).json()) as Array<{ ID: number; Description: string }>;
  expect(all).toHaveLength(2);
  for (const { ID, Description } of all) {
    expect(Description ?? '').not.toMatch(/&\\?[#a-z]/i);
    await page.goto(`/group?id=${ID}`);
    await expect(page.locator('img[src="x"]')).toHaveCount(0);
    if (Description) await expect(page.locator('main')).toContainText('raw=true');
  }
  expect(all.filter(({ Description }) => Description?.includes('From then on:'))).toHaveLength(1);
  await ctx.close();
});

test('what Save refuses leads to its field', async ({ browser }) => {
  const { ctx, page } = await own(browser, reading!);
  await toCheck(page, reading!.ai, { letter: 'Card', entries: [{ n: 1, kind: 'recipe', title: 'Pear cake', lines: ['3 pears'], steps: 'Bake.', files: [1] }] }, { files: await photoOf(browser, 'Pear cake') });
  // Somebody else has saved a recipe of that name while the photo went up.
  let refused = 0;
  await page.route('**/api/do', async (route) => {
    const sent = route.request().postDataJSON();
    if (sent.op !== 'read_save' || sent.check || refused++) return route.continue();
    return route.fulfill({ status: 400, json: { error: '“Pear cake”: There is a recipe called that already. Give this one another name.', field: '1.title' } });
  });
  await page.click('#read-save');
  await expect(page.locator('#fh-toast')).toContainText('Give this one another name.');
  await expect(page.locator('#read-1-change')).toHaveAttribute('open', '');
  await expect(page.locator('#read-1-f-title')).toBeFocused();
  await page.keyboard.press('End');
  await page.keyboard.type(' of Helga');
  // Straight from the field to the button.
  await page.click('#read-save');
  await expect(title(page)).toHaveText('1 entry is saved');
  await expect(page.getByRole('link', { name: 'Pear cake of Helga' })).toBeVisible();
  const recipes = await reading!.hub.admin.get('/v1/notes', { Name: 'Pear cake' });
  expect((await recipes.json() as Array<{ Name: string }>).map((one) => one.Name)).toEqual(['Pear cake of Helga']);
  await ctx.close();
});

test('an account that is limited to Theo keeps a photo with what is nobody\'s', async ({ browser }) => {
  const { hub } = reading!;
  const user = { username: 'sitter', displayName: 'Sitter Example', password: 'sitterpw1' };
  expect((await hub.admin.postJSON('/v1/users', { ...user, role: 'user', scopeGroupId: family.theo })).ok()).toBe(true);
  expect((await hub.admin.postForm('/v1/plugin/scopedAccess', { name: 'family-hub', allowed: 'true' })).ok()).toBe(true);
  const request = await pwRequest.newContext({ baseURL: hub.baseURL });
  await request.post('/v1/auth/login', { data: user });
  const client = new Client(request, (await (await request.get('/v1/auth/me')).json()).csrfToken, user.username);
  const { ctx, page } = await own(browser, reading!, client);
  await toCheck(page, reading!.ai, { letter: 'From school', entries: [
    { n: 1, kind: 'todo', title: 'Return the library card', date: day(5), day_from: 'full', quote: 'card', files: [1] },
    { n: 2, kind: 'event', title: 'Zoo with the class', date: day(6), day_from: 'full', about: ['Theo'], quote: 'zoo', files: [1] },
  ] }, { files: await photoOf(browser, 'Library card', { name: 'card.jpg' }) });
  await page.click('#read-save');
  await expect(title(page)).toHaveText('2 entries are saved');
  await expect(page.locator('#read')).toContainText('with its photo');
  const [card] = await pictures('card') as any[];
  expect(card.OwnerId).toBe(family.theo);
  await request.dispose();
  await ctx.close();
});

test('the AI is off by now: what was read is saved all the same', async ({ browser }) => {
  const { ctx, page } = await own(browser, reading!);
  const url = await toCheck(page, reading!.ai, about('Trip to the island', 'Hand in the island form'), { files: await photoOf(browser, 'Island', { name: 'island.jpg' }) });
  try {
    await offerAI(reading!.hub, 'off');
    await page.goto(url);
    await page.click('#read-save');
    await expect(title(page)).toHaveText('2 entries are saved');
    await expect(page.getByRole('link', { name: 'Read another with AI' })).toHaveCount(0);
  } finally {
    await offerAI(reading!.hub, reading!.ai);
  }
  await ctx.close();
});
