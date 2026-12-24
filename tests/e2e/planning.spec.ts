/**
 * Planning from the hub, as Mira does it (docs/personas/mira.md): one line in the
 * capture box, ticking and moving what is due today, and clearing what needs
 * attention without leaving the page. Every change is undone once.
 */
import { test, expect, Page, BrowserContext, Locator } from '@playwright/test';
import AxeBuilder from '@axe-core/playwright';
import { startHub, Hub, api } from '../fixtures/hub';
import { prepare, signedIn, addDays, HUB_PATH } from '../fixtures/hub-data';
import { seedMira } from '../fixtures/mira';
import { createGroup, createNote } from '../fixtures/seed';

let hub: Hub;
let tax: Awaited<ReturnType<typeof prepare>>;
let seeded: Awaited<ReturnType<typeof seedMira>> | undefined;
let context: BrowserContext;
let page: Page;

test.describe.configure({ mode: 'serial' });

test.beforeAll(async ({ browser }) => {
  hub = await startHub();
  tax = await prepare(hub);
  if (!tax) return;
  seeded = await seedMira(hub, tax);
  context = await signedIn(browser, hub, hub.editor);
  page = await context.newPage();
  await page.setViewportSize({ width: 390, height: 844 });
});

test.afterAll(async () => {
  await context?.close();
  await hub?.stop();
});

test.beforeEach(async () => {
  test.skip(!seeded, 'this binary lacks the host APIs the hub needs');
  await page.goto(HUB_PATH);
});

const field = (label: string) => page.locator('#fh-capture').getByLabel(label, { exact: true });
// Who and when are read from the line; the fields for them open for a change.
const openFields = () => page.getByRole('button', { name: 'Change who or when' }).click();
const status = () => page.locator('#fh-status');
const box = () => page.getByLabel('What do you want to remember?');
const row = (section: string, key: string) => page.locator(`#${section} li[data-key="${key}"]`);
const who = (day: Locator, name: string) => day.locator(`.fh-who[data-who="${seeded!.ids[name]}"]`);
const meta = async (kind: 'note' | 'group', id: number) => (await (await hub.admin.get(`/v1/${kind}`, { id })).json()).Meta;

// The time, who and how often of a panel are behind one more tap.
const unfold = async (p: Page) => {
  const fold = p.locator('.fh-pop[open] .fh-change');
  if (await fold.evaluate((el: HTMLDetailsElement) => !el.open)) await fold.locator('> summary').click();
};

test('one line becomes a to-do for somebody, and Undo takes it back', async () => {
  await box().fill('Jonas: buy cat litter by tomorrow');
  // The box shows how the line was read before anything is saved.
  await expect(page.getByRole('radio', { name: 'To-do' })).toBeChecked();
  await expect(field('Who')).toHaveValue(String(seeded!.ids.jonas));
  await expect(field('When')).toHaveValue(addDays(seeded!.today, 1));
  await page.keyboard.press('Enter');
  await expect(status()).toContainText(/To-do “[^”]*” added for Jonas/);
  const added = page.locator('#today [data-day="tomorrow"] li', { hasText: 'buy cat litter' });
  await expect(added).toHaveCount(1);
  // Ready for the next line.
  await expect(box()).toBeFocused();
  await expect(box()).toHaveValue('');
  await page.getByRole('button', { name: 'Undo' }).click();
  await expect(status()).toContainText('Removed again');
  await expect(added).toHaveCount(0);
  // The line is back in the box, to be put right, and is there after a look at another page.
  await expect(box()).toHaveValue('Jonas: buy cat litter by tomorrow');
  await page.goto(`${HUB_PATH}/shopping`);
  await page.goto(HUB_PATH);
  await expect(box()).toHaveValue('Jonas: buy cat litter by tomorrow');
  await expect(page.locator('#fh-capture-says')).toContainText('To-do: buy cat litter');
  await expect(page.locator('#fh-capture-hint')).toBeHidden();
  await box().fill('');
  await page.reload();
  await expect(box()).toHaveValue('');
});

test('the kind and the fields can be corrected before saving', async () => {
  await box().fill('piano recital Lena tomorrow 18:00');
  await expect(page.getByRole('radio', { name: 'Event' })).toBeChecked();
  await expect(field('Time')).toBeHidden();
  await openFields();
  await field('Time').fill('17:30');
  // More typing keeps what she changed by hand.
  await box().press('End');
  await box().pressSequentially(' in the hall');
  await expect(page.locator('#fh-capture-more')).toHaveAttribute('data-line', /hall/);
  await expect(field('Time')).toHaveValue('17:30');
  await page.getByRole('button', { name: 'Add', exact: true }).click();
  await expect(status()).toContainText('17:30');
  await expect(page.locator('#today [data-day="tomorrow"] li', { has: page.getByRole('link', { name: 'piano recital' }) })).toContainText('17:30');
});

test('a line without a date asks for one when it is an event', async () => {
  await box().fill('coffee with Helga');
  await page.locator('.fh-kind', { hasText: 'Event' }).click();
  await field('When').fill('');
  await page.getByRole('button', { name: 'Add', exact: true }).click();
  await expect(status()).toContainText('When is it?');
  await expect(box()).toHaveValue('coffee with Helga');
});

test('today is by person, late jobs included, and a job is ticked in place', async () => {
  const { ids } = seeded!;
  const today = page.locator('#today [data-day="today"]');
  await expect(who(today, 'lena')).toContainText('Return the library books');
  await expect(row('today', `todo:${ids.late}`)).toContainText('3 days late');
  await expect(who(today, 'theo')).toContainText('15:30');
  await expect(who(today, 'jonas')).toContainText('Late shift');

  await page.getByRole('button', { name: 'Done: Sign the school form' }).click();
  await expect(status()).toContainText('Done: ');
  await expect(row('today', `todo:${ids.form}`)).toHaveCount(0);
  expect((await meta('note', ids.form)).done_on).toBe(seeded!.today);
  await page.getByRole('button', { name: 'Undo' }).click();
  await expect(row('today', `todo:${ids.form}`)).toHaveCount(1);
});

test('a repeating job moves to its next round, and a double tap skips none', async () => {
  const { ids, today } = seeded!;
  const button = page.locator('[data-day="tomorrow"]').getByRole('button', { name: 'Done: Change the bedding' });
  await button.dblclick();
  await expect(status()).toContainText('Next time');
  await expect.poll(async () => (await meta('note', ids.bedding)).due).toBe(addDays(today, 15));
});

test('a job can be moved to another day and given to somebody else', async () => {
  const { ids, today } = seeded!;
  await page.getByLabel('Change: Sign the school form').click();
  const panel = page.locator('.fh-pop[open]');
  await panel.getByLabel('Day', { exact: true }).fill(addDays(today, 1));
  await panel.getByLabel('Who').selectOption({ label: 'Jonas' });
  await panel.getByRole('button', { name: 'Save' }).click();
  await expect(status()).toContainText('given to Jonas');
  const moved = who(page.locator('[data-day="tomorrow"]'), 'jonas');
  await expect(moved).toContainText('Sign the school form');
  await page.getByRole('button', { name: 'Undo' }).click();
  await expect(who(page.locator('[data-day="today"]'), 'mira')).toContainText('Sign the school form');
  expect((await meta('note', ids.form)).due).toBe(today);
});

test('one round of a repeating event can be skipped or moved, and the others stay', async () => {
  const tomorrow = page.locator('[data-day="tomorrow"]');
  await page.getByLabel('Change: Climbing').click();
  await page.getByRole('button', { name: 'Skip it this time: Climbing' }).click();
  await expect(status()).toContainText('Climbing: not on');
  await expect(tomorrow.locator('li', { has: page.getByRole('link', { name: 'Climbing', exact: true }) })).toHaveCount(0);
  await page.getByRole('button', { name: 'Undo' }).click();
  await expect(tomorrow).toContainText('Climbing');

  await page.getByLabel('Change: Climbing').click();
  // The days stand as they come: today, and then those after tomorrow.
  const after = page.locator('.fh-pop[open]').getByRole('group', { name: 'Move this one to' }).getByRole('button').nth(1);
  const day = (await after.innerText()).slice(0, 3);
  await after.click();
  await expect(status()).toContainText(`this time on ${day}`);
  await expect(tomorrow.locator('li', { has: page.getByRole('link', { name: 'Climbing', exact: true }) })).toHaveCount(0);
  await page.getByRole('button', { name: 'Undo' }).click();
  await expect(tomorrow.locator('li', { has: page.getByRole('link', { name: 'Climbing', exact: true }) })).toHaveCount(1);
});

test('Escape closes a panel and returns the focus to its button', async () => {
  const button = page.getByLabel('Change: Sign the school form');
  await button.click();
  await expect(page.locator('.fh-pop[open]')).toHaveCount(1);
  await page.keyboard.press('Escape');
  await expect(page.locator('.fh-pop[open]')).toHaveCount(0);
  await expect(button).toBeFocused();
});

test('a to-do without a date waits in its own section and can be put on a day', async () => {
  const someday = page.locator('#someday');
  await expect(someday).toContainText('Sort the cellar');
  await someday.getByLabel('Change: Sort the cellar').click();
  await page.getByRole('button', { name: 'Tomorrow: Sort the cellar' }).click();
  await expect(page.locator('[data-day="tomorrow"]')).toContainText('Sort the cellar');
  await page.getByRole('button', { name: 'Undo' }).click();
  await expect(someday).toContainText('Sort the cellar');
});

test('on a slow line a second entry and a second tick lose nothing', async () => {
  await page.route('**/api/do', async (route) => {
    await new Promise((resolve) => { setTimeout(resolve, 600); });
    await route.continue();
  });
  await box().fill('mend bike');
  await page.keyboard.press('Enter');
  await expect(box()).toHaveValue('');
  await page.keyboard.type('post letter');
  await page.waitForTimeout(900);
  await expect(box()).toHaveValue('post letter');
  await page.keyboard.press('Enter');
  const someday = page.locator('#someday');
  await expect(someday).toContainText('mend bike');
  await expect(someday).toContainText('post letter');

  await page.getByRole('button', { name: 'Done: mend bike' }).click();
  await page.getByRole('button', { name: 'Done: post letter' }).click();
  // Both show at once that they were taken, and both arrive.
  await expect(page.locator('.fh-item--done')).toHaveCount(2);
  await expect(someday).not.toContainText('mend bike');
  await expect(someday).not.toContainText('post letter');
  await page.unroute('**/api/do');
});

test('a line that could not be sent waits for the connection and is saved once', async () => {
  let tries = 0;
  await page.route('**/api/do', async (route) => {
    tries += 1;
    // The first answer gets lost on the way back.
    if (tries === 1) {
      await route.fetch();
      await route.abort('connectionreset');
      return;
    }
    await route.continue();
  });
  await box().fill('return the drill');
  await page.keyboard.press('Enter');
  await expect(status()).toContainText('No connection');
  await expect(page.locator('#someday')).toContainText('return the drill');
  expect(tries).toBe(2);
  await expect(page.locator('#someday li', { hasText: 'return the drill' })).toHaveCount(1);
  await page.unroute('**/api/do');
  await page.getByRole('button', { name: 'Undo' }).click();
  await expect(page.locator('#someday')).not.toContainText('return the drill');
});

test('the box says in words what it will save', async () => {
  const says = page.locator('#fh-capture-says');
  await box().fill('Lena climbing competition Sat 10:00 with Jonas');
  await expect(says).toHaveText(/^Event: climbing competition · Sat \d+ \w+ 10:00 · Lena, with Jonas$/);
  await box().fill('change the water filter every 9 days');
  await expect(page.locator('#fh-capture-note')).toContainText('cannot repeat');
  await box().fill('pay rent every month on the 1st');
  await expect(says).toContainText('every month');
  await expect(page.locator('#fh-capture-note')).toBeHidden();
});

test('an event with company stands under both, and one person sees what is everyone\'s', async () => {
  const { ids } = seeded!;
  await page.getByLabel('Change: Dentist').click();
  const panel = page.locator('.fh-pop[open]');
  await panel.getByLabel('With', { exact: true }).selectOption({ label: 'Mira' });
  await panel.getByRole('button', { name: 'Save' }).click();
  await expect(status()).toContainText('Dentist: with Mira');
  const day = page.locator('[data-day="today"]');
  await expect(who(day, 'theo')).toContainText('with Mira');
  await expect(who(day, 'mira').locator('li', { hasText: 'Dentist' })).toContainText('with Theo');

  await page.goto(`${HUB_PATH}?person=${ids.mira}`);
  await expect(who(day, 'mira')).toContainText('Dentist');
  await expect(who(day, 'theo')).toHaveCount(0);
  // The car is nobody's in particular, so it is hers to see too.
  await expect(page.locator('#needs-attention')).toContainText('Family Car');
  await expect(page.locator('#someday')).toContainText('Sort the cellar');
});

test('an inspection that is booked stops asking, and stands on its day', async () => {
  const { ids, today } = seeded!;
  const attention = page.locator('#needs-attention');
  await attention.getByLabel('Booked: Family Car').click();
  const panel = page.locator('.fh-pop[open]');
  await panel.getByLabel('Appointment on').fill(addDays(today, 1));
  await panel.getByLabel('Time').fill('10:00');
  await panel.getByRole('button', { name: 'Save' }).click();
  await expect(status()).toContainText('Inspection: Family Car');
  await expect(row('needs-attention', `vehicle:${ids.car}`)).toHaveCount(0);
  await expect(page.locator('[data-day="tomorrow"] li', { hasText: 'Inspection: Family Car' })).toContainText('10:00');
  await page.getByRole('button', { name: 'Undo' }).click();
  await expect(row('needs-attention', `vehicle:${ids.car}`)).toHaveCount(1);
});

test('every row of needs attention can be cleared where it stands', async () => {
  const { ids } = seeded!;
  const attention = page.locator('#needs-attention');
  // The inspection was done: the panel proposes the next one, two years on.
  await attention.getByLabel('Done: Family Car').click();
  await page.locator('.fh-pop[open]').getByRole('button', { name: 'Save' }).click();
  await expect(status()).toContainText('Noted.');
  await expect(row('needs-attention', `vehicle:${ids.car}`)).toHaveCount(0);

  // The contract nobody updated after it renewed.
  await attention.getByLabel('Keep it: Climbing Gym').click();
  await page.locator('.fh-pop[open]').getByRole('button', { name: 'Save' }).click();
  await expect(attention).not.toContainText('Climbing Gym');

  await attention.getByRole('button', { name: /^Done: .*Paediatrician check-up/ }).click();
  await expect(attention).toContainText('Nothing needs attention');
  await page.getByRole('button', { name: 'Undo' }).click();
  await expect(attention).toContainText('Paediatrician check-up');
});

test('a job can be removed from its panel, and comes back whole', async () => {
  await page.getByLabel('Change: Sort the cellar').click();
  await page.getByRole('button', { name: 'Remove: Sort the cellar' }).click();
  await expect(page.locator('#someday')).not.toContainText('Sort the cellar');
  await page.getByRole('button', { name: 'Undo' }).click();
  await expect(page.locator('#someday')).toContainText('Sort the cellar');
});

test('a page left open shows what somebody else added', async () => {
  await page.clock.install();
  await page.reload();
  await createNote(hub.admin, { name: 'Added by somebody else', noteTypeId: seeded!.tax.notes.todo, meta: { due: seeded!.today } });
  await page.clock.runFor(65_000);
  await expect(page.locator('#today')).toContainText('Added by somebody else');
});

test('a rhythm chosen by hand says from when on', async () => {
  await box().fill('descale the iron');
  await openFields();
  await field('Repeats').selectOption('biweekly');
  await expect(page.locator('#fh-capture-says')).toContainText(/starting \w+ \d+ \w+, every 2 weeks/);
  await box().fill('');
  await page.reload();
});

test('the end and the time of a line can be read and changed before saving', async () => {
  await box().fill('piano Lena mondays 17:00 until june');
  await expect(field('Repeats')).toHaveValue('weekly');
  await expect(field('Until')).toHaveValue(/^\d{4}-06-30$/);
  await openFields();
  await field('Repeats').selectOption('');
  await expect(field('Until')).toBeHidden();
  // A day nobody can read is not today.
  await box().fill('call the dentist 31 feb 10:00');
  await expect(page.locator('#fh-capture-note')).toContainText('“31 feb” could not be read as a date.');
  await expect(field('When')).toHaveValue('');
});

test('a to-do without a date is put on today in one tap', async () => {
  await page.goto(HUB_PATH);
  await page.locator('#fh-capture-text').fill('oil the garden gate');
  await page.locator('#fh-capture-text').press('Enter');
  const line = page.locator('#someday li', { hasText: 'oil the garden gate' });
  await line.getByLabel(/^Change: oil/).click();
  await expect(line.getByLabel('Day', { exact: true })).toHaveValue('');
  await line.getByRole('button', { name: /^Today/ }).click();
  await expect(page.locator('#today [data-day="today"]')).toContainText('oil the garden gate');
  // What is over by now says so, by the clock of this device.
  await page.locator('#fh-capture-text').fill('assembly today 00:00 to 00:01');
  await page.locator('#fh-capture-text').press('Enter');
  await expect(page.locator('#today li', { hasText: 'assembly' })).toContainText('over');
});

test('an entry can be renamed and repeated from its panel', async () => {
  await box().fill('gymnastics Lena tomorrow 16:00');
  await page.keyboard.press('Enter');
  await expect(status()).toContainText(/Event “[^”]*” added for Lena/);
  const line = page.locator('#today [data-day="tomorrow"] li', { hasText: /gymnastics/i });
  await line.getByLabel(/^Change: gymnastics/).click();
  // How often it comes is in sight, and the name one tap away.
  await line.getByLabel('Repeats', { exact: true }).selectOption('weekdays');
  await line.getByText(/^Name, /).click();
  await line.getByLabel('Name', { exact: true }).fill('Gymnastics club');
  await line.getByRole('button', { name: 'Save' }).click();
  await expect(status()).toContainText('Gymnastics club: every weekday.');
  await expect(line).toContainText('Gymnastics club');
  await expect(line).toContainText('every weekday');
  await page.getByRole('button', { name: 'Undo' }).click();
  await expect(line).not.toContainText('club');
});

test('somebody who would be in two places at once is named before it is saved, and after', async () => {
  // Mira is at the eye clinic with Helga that morning.
  const day = addDays(seeded!.today, 2);
  await box().fill(`Theo swimming ${Number(day.slice(8))}/${Number(day.slice(5, 7))} 10:30-11:30 with Mira`);
  await expect(field('Ends at')).toHaveValue('11:30');
  await expect(page.locator('#fh-capture-note')).toContainText('At that time Mira has 10:00 Eye clinic');
  await box().fill('');
  // Theo is seven: his dentist needs somebody, and Jonas works.
  await page.getByLabel('Change: Dentist').first().click();
  const panel = page.locator('.fh-pop[open]');
  await panel.getByLabel('With', { exact: true }).selectOption('');
  await panel.getByRole('button', { name: 'Save' }).click();
  await expect(status()).toContainText('Dentist');
  const dentist = row('today', `event:${seeded!.ids.dentist}`);
  await dentist.getByLabel('nobody with Theo yet: Dentist').click();
  await dentist.getByRole('button', { name: /^Jonas \(13:30 Late shift\)/ }).click();
  await expect(status()).toContainText('Dentist: with Jonas. At that time Jonas has 13:30 Late shift.');
  await expect(who(page.locator('#today [data-day="today"]'), 'jonas').locator('li', { has: page.getByRole('link', { name: 'Dentist' }) })).toContainText('Jonas also: 13:30 Late shift');
  await page.getByRole('button', { name: 'Undo' }).click();
  await expect(dentist.getByLabel('nobody with Theo yet: Dentist')).toBeVisible();
});

test('her own row of an appointment with a child can be changed and keeps her on it', async () => {
  await box().fill('Theo eye test tomorrow 11:00 with Mira');
  await page.keyboard.press('Enter');
  await expect(status()).toContainText(/Event “[^”]*” added for Theo/);
  const hers = who(page.locator('#today [data-day="tomorrow"]'), 'mira').locator('li', { hasText: 'eye test' });
  await hers.getByLabel(/^Change: /).click();
  await expect(hers.getByLabel('With', { exact: true })).toHaveValue('Mira');
  await hers.getByLabel('Time').fill('11:15');
  await hers.getByRole('button', { name: 'Save' }).click();
  await expect(status()).toContainText('now at 11:15');
  await expect(hers).toContainText('11:15');
});

test('who picks up the child has it on both days, and is warned like for any appointment', async () => {
  await box().fill('Jonas picks up Theo today 14:00');
  await expect(page.locator('#fh-capture-says')).toContainText('Event: Jonas picks up Theo');
  await expect(page.locator('#fh-capture-says')).toContainText('Theo, with Jonas');
  await expect(page.locator('#fh-capture-note')).toContainText('At that time Jonas has 13:30 Late shift');
  await page.keyboard.press('Enter');
  await expect(status()).toContainText(/Event “[^”]*” added for Theo/);
  const day = page.locator('#today [data-day="today"]');
  for (const name of ['theo', 'jonas']) await expect(who(day, name)).toContainText('Jonas picks up Theo');
  // One mark for one clash, on the later of the two.
  await expect(who(day, 'jonas').locator('.fh-clash', { hasText: 'also' })).toHaveCount(1);
  await page.getByRole('button', { name: 'Undo' }).click();
  await expect(who(day, 'jonas')).not.toContainText('picks up');
  await box().fill('');
});

test('two forms of one entry keep what the other has changed', async () => {
  const other = await context.newPage();
  await other.goto(HUB_PATH);
  const line = (p: Page) => p.locator('#today [data-day="tomorrow"] li', { has: p.getByRole('link', { name: 'Climbing', exact: true }) });
  await line(page).getByLabel('Change: Climbing').click();
  await line(other).getByLabel('Change: Climbing').click();
  await unfold(other);
  await line(other).getByLabel('Ends at').fill('18:45');
  await line(other).getByRole('button', { name: 'Save from now on' }).click();
  await expect(other.locator('#fh-status')).toContainText('until 18:45');
  await other.close();
  await unfold(page);
  await line(page).getByLabel('With', { exact: true }).selectOption('Mira');
  await line(page).getByRole('button', { name: 'Save from now on' }).click();
  await expect(status()).toContainText('with Mira');
  expect((await meta('group', seeded!.ids.climbing)).time_to).toBe('18:45');
  await page.getByRole('button', { name: 'Undo' }).click();
  await expect(status()).not.toContainText('with Mira');
});

test('a job without a name asks whose it is, and a date can be taken off', async () => {
  await box().fill('call the plumber tomorrow');
  await page.keyboard.press('Enter');
  await expect(status()).toContainText('Whose job is it?');
  // Theo is too small to be asked.
  await expect(page.locator('#fh-choices button')).toHaveText(['Jonas', 'Lena', 'Mira', 'All of us']);
  // The question stays on the row for whoever closes the message.
  await expect(page.locator('#today').getByLabel('whose job?: call the plumber')).toBeVisible();
  await page.locator('#fh-choices').getByRole('button', { name: 'Jonas' }).click();
  await expect(status()).toContainText('given to Jonas');
  const job = who(page.locator('#today [data-day="tomorrow"]'), 'jonas').locator('li', { hasText: 'call the plumber' });
  await job.getByLabel(/^Change: /).click();
  await job.getByRole('button', { name: 'No date' }).click();
  await expect(status()).toContainText('no date any more');
  await expect(job).toHaveCount(0);
  await expect(page.locator('#someday')).toContainText('call the plumber');
});

test('what repeats has a button for this time and one for every time', async () => {
  const climbing = page.locator('#today [data-day="tomorrow"] li', { has: page.getByRole('link', { name: 'Climbing', exact: true }) });
  await climbing.getByLabel('Change: Climbing').click();
  await unfold(page);
  await climbing.getByLabel('Ends at').fill('18:30');
  await climbing.getByRole('button', { name: 'Save from now on' }).click();
  await expect(status()).toContainText('until 18:30, from now on');
  expect((await meta('group', seeded!.ids.climbing)).time_to).toBe('18:30');
});

test('an event that moves to another hour keeps its length', async () => {
  const post = async (op: object) => (await hub.editor.postJSON(api('api/do'), op)).json();
  const { undo } = await post({ op: 'capture', text: 'pottery evening 14 January 17:00 to 18:30' });
  expect((await meta('group', undo.id)).time_to).toBe('18:30');
  // The end as the form had it, for the host's Lua: the unit tests run on another one.
  expect(await post({ op: 'move', rule: 'event_date', id: undo.id, time: '18:00', time_to: '18:30' })).toMatchObject({ ok: true });
  expect(await meta('group', undo.id)).toMatchObject({ time: '18:00', time_to: '19:30' });
  await post({ op: 'delete', carrier: 'event', id: undo.id });
});

test('a new name may be for this time, and a last day belongs to all of them', async () => {
  const climbing = page.locator('#today [data-day="tomorrow"] li', { has: page.getByRole('link', { name: 'Climbing', exact: true }) });
  await climbing.getByLabel('Change: Climbing').click();
  await unfold(page);
  await climbing.getByText(/last day, name, /).click();
  await climbing.getByLabel('Name', { exact: true }).fill('Climbing club');
  await expect(climbing.getByRole('button', { name: 'Save this time' })).toBeVisible();
  await climbing.getByLabel('Until', { exact: true }).fill(addDays(seeded!.today, 60));
  await expect(climbing.getByRole('button', { name: 'Save this time' })).toBeHidden();
  await climbing.getByLabel('Until', { exact: true }).fill('');
  await expect(climbing.getByRole('button', { name: 'Save this time' })).toBeVisible();
});

test('a line that is deleted takes what was chosen for it along', async () => {
  await box().fill('Lena swimming friday');
  await page.getByRole('radio', { name: 'Event' }).check({ force: true });
  await openFields();
  await field('Who').selectOption({ label: 'Theo' });
  await box().fill('');
  await box().fill('buy bread');
  await expect(page.getByRole('radio', { name: 'Shopping' })).toBeChecked();
  await box().fill('');
});

test('an appointment of nobody asks who goes, and one of a child every week who takes them', async () => {
  await box().fill('dentist tomorrow 11:30');
  await page.keyboard.press('Enter');
  await expect(status()).toContainText('Who goes?');
  await page.locator('#fh-choices').getByRole('button', { name: 'All of us' }).click();
  await expect(status()).toContainText('dentist: for all of us');
  await box().fill('Theo swimming lesson every week tomorrow 12:15');
  await page.keyboard.press('Enter');
  await expect(status()).toContainText('Who goes along?');
  // Not answered now: the row keeps asking.
  await page.reload();
  const lesson = who(page.locator('#today [data-day="tomorrow"]'), 'theo').locator('li', { hasText: 'swimming lesson' });
  await lesson.getByLabel(/^who takes Theo\?/).click();
  await lesson.getByRole('button', { name: /^Mira.*from now on$/ }).click();
  await expect(status()).toContainText('with Mira, from now on');
  await expect(lesson).toContainText('with Mira');
});

test('what is done stands under today with who did it, and can be opened again', async () => {
  await row('today', `todo:${seeded!.ids.cat}`).first().getByRole('button', { name: 'Done: Clean the litter box' }).click();
  await expect(status()).toContainText('Done: Clean the litter box.');
  await page.reload();
  await page.getByText(/^Done today/).click();
  const done = page.locator('#done-today li', { hasText: 'Clean the litter box' });
  await expect(done).toContainText('sam_editor');
  await done.getByRole('button', { name: 'Open again: Clean the litter box' }).click();
  await expect(status()).toContainText('Clean the litter box is open again.');
  await expect(page.locator('#today [data-day="today"]').getByRole('button', { name: 'Done: Clean the litter box' })).toBeVisible();
});

test('bin day becomes a chore somebody ticks off', async () => {
  const flat = seeded!.ids.home;
  const bins = page.locator('#today li', { hasText: 'Bins out: Our Flat' });
  await expect(bins).toHaveAttribute('data-key', new RegExp(`^bin:${flat}:`));
  await bins.getByLabel('whose job?: Bins out: Our Flat', { exact: true }).click();
  await bins.getByRole('button', { name: /^Jonas: .*, every week$/ }).click();
  await expect(status()).toContainText("Bins out is Jonas's job now");
  await expect(bins).toHaveCount(1);
  await expect(bins.getByRole('button', { name: 'Done: Bins out: Our Flat' })).toBeVisible();
  await page.getByRole('button', { name: 'Undo' }).click();
  await expect(bins).toHaveAttribute('data-key', /^bin:/);
});

test('her own day comes first once the hub knows who she is', async () => {
  const names = page.locator('#today [data-day="today"] .fh-who__name');
  await expect(names.first()).toHaveText('Everyone');
  await page.getByRole('group', { name: 'Who are you?' }).getByRole('button', { name: 'Mira' }).click();
  await expect(names.first()).toContainText('Mira (you)');
  // Her own without a day stand in her day, by name.
  await expect(who(page.locator('#today [data-day="today"]'), 'mira').locator('.fh-undated')).toContainText('Find a new babysitter');
  await expect(page.getByRole('group', { name: 'Who are you?' })).toHaveCount(0);
  // The others are still there, and the answer can be changed.
  await expect(names.filter({ hasText: 'Jonas' })).toHaveCount(1);
  await page.goto(`${HUB_PATH}?person=${seeded!.ids.jonas}`);
  await page.getByRole('button', { name: 'This is me' }).click();
  await expect(names.filter({ hasText: 'Jonas (you)' })).toHaveCount(1);
});

test('a job of two is in both days, and a thing goes to the shopping list with one tap', async () => {
  await box().fill('Jonas and Lena clean the bikes today');
  await expect(page.locator('#fh-capture-says')).toContainText('Jonas, with Lena');
  await box().press('Enter');
  await expect(status()).toContainText(/To-do “[^”]*” added for Jonas and Lena/);
  for (const name of ['jonas', 'lena']) {
    await expect(who(page.locator('#today [data-day="today"]'), name).getByText('clean the bikes')).toHaveCount(1);
  }
  await box().fill('bike pump');
  await box().press('Enter');
  await page.getByRole('button', { name: /^Put it on the shopping list/ }).click();
  await expect(status()).toContainText('Added bike pump to the shopping list');
  await expect(page.locator('#someday')).not.toContainText('bike pump');
  await page.getByRole('button', { name: 'Undo' }).click();
  await expect(page.locator('#someday')).toContainText('bike pump');
});

test('two people take turns, and all of us settles a job', async () => {
  await box().fill('Lena and Jonas take turns emptying the dishwasher every day');
  await expect(page.locator('#fh-capture-says')).toContainText('Lena, in turns with Jonas');
  await box().press('Enter');
  await expect(status()).toContainText(/To-do “[^”]*” added for Lena, in turns with Jonas/);
  const today = page.locator('#today [data-day="today"]');
  await expect(who(today, 'lena').getByText('emptying the dishwasher')).toHaveCount(1);
  await expect(who(page.locator('#today [data-day="tomorrow"]'), 'jonas').getByText('emptying the dishwasher')).toHaveCount(1);
  await today.getByRole('button', { name: 'Done: emptying the dishwasher' }).click();
  await expect(status()).toContainText('Next: you, ');
  await page.getByRole('button', { name: 'Undo' }).click();
  await expect(who(today, 'lena').getByText('emptying the dishwasher')).toHaveCount(1);

  const cellar = page.locator('#someday li', { hasText: 'Sort the cellar' });
  await cellar.locator('summary', { hasText: 'whose job?' }).click();
  await cellar.getByRole('button', { name: /^All of us/ }).click();
  await expect(status()).toContainText('for all of us');
  await expect(cellar).toContainText('all of us');
  await expect(cellar.locator('summary', { hasText: 'whose job?' })).toHaveCount(0);
  await page.getByRole('button', { name: 'Undo' }).click();
  await expect(cellar.locator('summary', { hasText: 'whose job?' })).toHaveCount(1);
});

test('milk and a call tomorrow are two things from one line', async () => {
  await box().fill('buy oat milk, call the plumber tomorrow');
  await expect(page.locator('#fh-capture-says')).toContainText('And a to-do: call the plumber tomorrow');
  await box().press('Enter');
  await expect(status()).toContainText(/And a to-do: call the plumber, \w{3} \d+ \w{3}\./);
  await page.getByRole('button', { name: 'Undo', exact: true }).click();
  await expect(status()).toContainText('Undone');
});

test('a line that waited and was refused is back in the box', async () => {
  await box().fill('');
  await page.evaluate(() => {
    const op = { op: 'capture', text: 'school concert', kind: 'event', touched: 'kind', once: 'zzz-9' };
    const user = document.querySelector<HTMLElement>('script[data-user]')!.dataset.user;
    localStorage.setItem(`family-hub-op:${user}:zzz-9`, JSON.stringify({ op, at: Date.now() - 864e5, lost: true }));
  });
  await page.reload();
  await expect(status()).toContainText('Not saved from earlier: “school concert”: When is it? Choose a date.');
  await expect(box()).toHaveValue('school concert');
  await expect(page.locator('#fh-capture [name=kind][value=event]')).toBeChecked();
  await box().fill('');
  await page.reload();
});

test('Undo stays in one piece beside a long message on a phone', async () => {
  await page.setViewportSize({ width: 390, height: 844 });
  await box().fill('buy shampoo, plasters, dishwasher tablets, baking paper');
  await box().press('Enter');
  await expect(status()).toContainText('baking paper');
  const undo = (await page.getByRole('button', { name: 'Undo', exact: true }).boundingBox())!;
  expect(undo.height).toBeLessThanOrEqual(46);
  expect(undo.width).toBeGreaterThanOrEqual(44);
  await page.setViewportSize({ width: 1280, height: 800 });
});

test('what a child needs is asked, and a wish is a gift idea', async () => {
  await box().fill('Theo needs new boots');
  await box().press('Enter');
  await expect(status()).toContainText('Whose job is it?');
  await page.locator('#fh-choices').getByRole('button', { name: 'Mira' }).click();
  await expect(status()).toContainText('given to Mira');
  await expect(page.locator('#someday li', { hasText: 'Theo needs new boots' })).toContainText('Mira');
  await box().fill('Lena would love a headlamp for Christmas');
  await expect(page.locator('#fh-capture-says')).toHaveText('Gift idea: headlamp · Lena');
  await page.locator('.fh-kind--maybe', { hasText: 'To-do' }).click();
  await expect(page.locator('#fh-capture-says')).toContainText('To-do: Lena would love a headlamp');
  await box().fill('');
  await box().fill('milk, call the landlord');
  await expect(page.locator('#fh-capture-says')).toContainText('And a to-do: call the landlord');
  await box().press('Enter');
  await expect(status()).toContainText('And a to-do: call the landlord.');
  await page.getByRole('button', { name: 'Undo' }).click();
  await expect(status()).toContainText('Undone');
  await expect(page.locator('#someday')).not.toContainText('call the landlord');
});

test('a tap on a name opens the panel of the row, which leads to its page', async () => {
  const item = page.locator('#today li', { has: page.getByRole('link', { name: 'Return the library books' }) }).first();
  await item.getByRole('link', { name: 'Return the library books' }).click();
  await expect(item.locator('.fh-pop')).toHaveAttribute('open', '');
  await expect(item.locator('.fh-pop > summary')).toBeFocused();
  await item.getByRole('link', { name: 'Return the library books' }).click();
  await expect(item.locator('.fh-pop')).not.toHaveAttribute('open', '');
  await item.getByRole('link', { name: 'Return the library books' }).click();
  await item.getByRole('link', { name: 'Open its page' }).click();
  await expect(page).toHaveURL(/\/note\?id=\d+/);
});

const ask = () => page.locator('#fh-capture-ask');
const says = () => page.locator('#fh-capture-says');
const undo = async () => {
  await page.getByRole('button', { name: 'Undo' }).click();
  await expect(status()).toContainText(/Undone|Removed again|No dinner planned|back|is open again/i);
};

test('who Mum is gets asked in place, and one tap is enough', async () => {
  const { ids } = seeded!;
  await box().fill('Mum eye clinic tomorrow 10:15');
  await expect(ask()).toContainText('Who is “Mum”?');
  await expect(ask().getByRole('button').first()).toHaveText('Helga');
  await ask().getByRole('button', { name: 'Helga' }).click();
  await expect(status()).toContainText('The hub knows now that Mum is Helga');
  await expect(says()).toContainText('Helga');
  await expect(ask()).toBeHidden();
  // For the one who says so: her page has no other name for it.
  expect((await meta('group', ids.helga)).called ?? '').toBe('');
  await undo();
  // Not answered: the message asks once more, and the entry gets its person.
  await box().fill('Mum eye clinic tomorrow 10:15');
  await box().press('Enter');
  await expect(status()).toContainText('Who is “Mum”?');
  await page.locator('#fh-choices').getByRole('button', { name: 'Helga' }).click();
  await expect(status()).toContainText('Mum is Helga');
  await undo();
});

test('what is called off is skipped with one tap', async () => {
  // Only one it can be: that is the reading itself, and Enter does it.
  await box().fill('Lena climbing cancelled tomorrow');
  await expect(says()).toHaveText(/^Skip Climbing, .* 17:00, only this time$/);
  await box().press('Enter');
  await expect(status()).toContainText('Climbing: not on');
  await expect(box()).toHaveValue('');
  expect((await meta('group', seeded!.ids.climbing)).called_off).toBe(addDays(seeded!.today, 1));
  await undo();
  await box().fill('climbing off tomorrow');
  await box().press('Enter');
  await page.getByRole('button', { name: /^Skip Climbing on / }).click();
  await expect(status()).toContainText('Climbing: not on');
  await expect(page.locator('.fh-hub')).not.toContainText('climbing off');
  await undo();
  await expect(page.locator('.fh-hub')).toContainText('climbing off');
});

test('with its day there is nothing to ask, and with two of them she says which', async () => {
  await box().fill('no climbing tomorrow');
  await expect(says()).toHaveText(/^Skip Climbing, .*, only this time$/);
  await box().press('Enter');
  await expect(status()).toContainText('Climbing: not on');
  await undo();
  await box().fill('physio tuesday 9:00');
  await box().press('Enter');
  await expect(status()).toContainText('added');
  await box().fill('physio thursday 9:00');
  await box().press('Enter');
  await expect(status()).toContainText('Thu ');
  await box().fill('physio cancelled');
  await expect(says()).toHaveText('Which one?');
  await box().press('Enter');
  await expect(status()).toContainText('Which one?');
  await expect(box()).toHaveValue('physio cancelled');
  await ask().getByRole('button', { name: /^Remove physio, Thu .* 09:00$/ }).click();
  await expect(status()).toContainText(/Removed physio, Thu .* 09:00/);
  // Now there is only one it can be.
  await box().fill('physio cancelled');
  await expect(says()).toHaveText(/^Remove physio, Tue .* 09:00$/);
  await box().press('Enter');
  await expect(status()).toContainText(/Removed physio, Tue .* 09:00/);
});

test('what moves is moved, and no second entry is made', async () => {
  const { ids, today } = seeded!;
  const entries = () => hub.admin.get('/v1/groups', { name: 'Climbing' }).then((response) => response.json()).then((found) => (found as unknown[]).length);
  // It comes round tomorrow: two days after that is never its own day.
  const other = new Date(`${addDays(today, 3)}T00:00:00Z`).toLocaleDateString('en-GB', { weekday: 'long', timeZone: 'UTC' });
  await box().fill(`climbing moved to ${other} 17:30`);
  await expect(says()).toHaveText(/^Move Climbing to \w{3} .+ 17:30, only this time, instead of .+$/);
  await expect(field('When')).toBeHidden();
  await expect(page.getByRole('button', { name: 'Change who or when' })).toBeHidden();
  await box().press('Enter');
  await expect(status()).toContainText('Climbing');
  await expect(status()).toContainText('17:30');
  await expect(box()).toHaveValue('');
  await undo();
  expect((await meta('group', ids.climbing)).time).not.toBe('17:30');
  await box().fill('Eye test tomorrow 10:15');
  await box().press('Enter');
  await expect(status()).toContainText(/Event “[^”]*” added/);
  await box().fill(`eye test moved to ${addDays(today, 40)} 9:00`);
  await expect(says()).toHaveText(/^Move Eye test: .+ 10:15 → .+ 09:00$/);
  await ask().getByRole('button', { name: 'Make a new entry' }).click();
  await expect(says()).toHaveText(/^Event: eye test · /);
  await box().fill('');
  expect(await entries()).toBeGreaterThan(0);
});

test('"sat" is the day, and where it may be one the box asks', async () => {
  await box().fill('burgers sat');
  await expect(says()).toHaveText(/^Dinner: burgers · Sat /);
  await box().fill('swimming sat with Helga');
  await ask().getByRole('button', { name: /^Yes, Sat / }).click();
  await expect(says()).toHaveText(/ · Sat /);
  // On a Saturday it may be this one.
  if (new Date(`${seeded!.today}T00:00:00Z`).getUTCDay() !== 6) await expect(ask()).toBeHidden();
  await box().press('Enter');
  await expect(status()).toContainText(/ Sat /);
  await undo();
  await box().fill('');
});

test('a fact is a note, or goes where it belongs with one tap', async () => {
  const theo = seeded!.ids.theo;
  await box().fill('Theo allergic to cashews too');
  await expect(page.getByRole('radio', { name: 'Note' })).toBeChecked();
  await box().press('Enter');
  await expect(status()).toContainText('Note saved');
  await page.getByRole('button', { name: "Add to Theo's allergies" }).click();
  await expect(status()).toContainText('allergies: ');
  expect((await meta('group', theo)).health.allergies).toContain('cashews');
  await undo();
  expect((await meta('group', theo)).health?.allergies ?? '').not.toContain('cashews');
  await box().fill('');
  await box().fill('wifi password is oak-tree-9');
  await expect(page.locator('#fh-capture-note')).toHaveText('Everybody who can open the hub can read a note.');
  await box().press('Enter');
  await expect(status()).toContainText('Note saved');
  await undo();
  await expect(status()).toContainText('Removed again');
  await box().fill('');
});

test('a rhythm that was not understood opens Repeats, and a dinner says what it replaces', async () => {
  await box().fill('tetanus every 10 years');
  await expect(page.locator('#fh-capture-note')).toContainText('every 10 years');
  await expect(field('Repeats')).toBeVisible();
  await box().fill('');
  await box().fill('pizza tomorrow');
  await box().press('Enter');
  await expect(status()).toContainText('pizza');
  await box().fill('lasagne tomorrow');
  await expect(page.locator('#fh-capture-note')).toHaveText(/ has pizza already\. This takes its place\.$/);
  await box().fill('');
});

test('the message makes room for the next line, and its Undo stays', async () => {
  await box().fill('water the ficus');
  await box().press('Enter');
  await expect(status()).toContainText('Whose job is it?');
  // Back in the box, nothing has changed yet.
  await box().focus();
  await expect(status()).toBeVisible();
  await box().pressSequentially('call the plumber');
  await expect(status()).toBeHidden();
  const button = page.getByRole('button', { name: 'Undo' });
  await expect(button).toBeVisible();
  const [a, b] = [await button.boundingBox(), await page.locator('#fh-toast-close').boundingBox()];
  expect(a!.x + a!.width).toBeLessThanOrEqual(b!.x);
  await button.click();
  await expect(status()).toContainText('Removed again');
  await expect(box()).toHaveValue('call the plumber');
  await box().fill('');
});

test('two dinners in a line are two dinners, and a recipe asks for its evening', async () => {
  await box().fill('tacos tomorrow and pizza tonight');
  await expect(says()).toContainText('And dinner: pizza');
  await box().press('Enter');
  await expect(status()).toContainText('Dinner: ');
  await expect(status()).toContainText('pizza on');
  await expect(status()).toContainText('tacos on');
  await expect(page.locator('#today')).toContainText('pizza');
  await undo();
  await box().fill('lentil soup');
  await expect(says()).toContainText('Dinner: Lentil soup');
  await expect(ask()).toContainText('Which evening?');
  const other = ask().getByRole('button').nth(1);
  const day = await other.textContent();
  await other.click();
  await expect(says()).toHaveText(`Dinner: Lentil soup · ${day}`);
  await expect(ask()).toBeHidden();
  await box().press('Enter');
  await expect(status()).toContainText(`Dinner on ${day}: Lentil soup.`);
  await undo();
  // The line is back in the box, with the evening she had chosen.
  await box().fill('');
  await box().fill('lentil soup');
  await box().press('Enter');
  await expect(status()).toContainText('Another evening?');
  await page.locator('#fh-choices').getByRole('button').first().click();
  await expect(status()).toContainText('Lentil soup moved to');
});

test('a present is a gift idea, a job for one tap, and stands under the birthday', async () => {
  await box().fill('headphones for Jonas');
  await expect(says()).toHaveText('Not sure: Gift idea: headphones · Jonas');
  await box().press('Enter');
  await expect(status()).toContainText('Gift idea saved for Jonas.');
  const birthday = page.locator(`li[data-key="person:${seeded!.ids.jonas}"]`).first();
  // Not for the one whose birthday it is.
  const isMe = async (id: number) => {
    await page.goto(`${HUB_PATH}?person=${id}`);
    const me = page.getByRole('button', { name: 'This is me' });
    if (await me.count()) await me.click();
    await expect(me).toHaveCount(0);
    await page.goto(HUB_PATH);
  };
  await isMe(seeded!.ids.jonas);
  await expect(birthday).toBeVisible();
  await expect(birthday).not.toContainText('gift idea');
  await isMe(seeded!.ids.mira);
  await expect(birthday).toContainText('1 gift idea: headphones');
  await birthday.getByRole('link', { name: /gift idea/ }).click();
  await expect(page).toHaveURL(new RegExp(`/group\\?id=${seeded!.ids.jonas}`));
  await page.goto(HUB_PATH);
  await box().fill('buy Lena a chalk bag');
  await expect(says()).toHaveText('To-do: buy Lena a chalk bag · for Lena, nobody’s job yet');
  await page.locator('.fh-kind--maybe', { hasText: 'Gift idea' }).click();
  await expect(says()).toHaveText('Gift idea: chalk bag · Lena');
  await box().fill('');
  await box().fill('Buy a birthday present for Jonas');
  await box().press('Enter');
  await expect(status()).toContainText('Whose job is it?');
  await undo();
});

test('two entries where each has a name, one where she says so, and what was not read is said', async () => {
  await box().fill('Lena dentist, Theo haircut tomorrow 14:00');
  await expect(says()).toContainText(/And event: haircut · .* 14:00 · Theo/);
  await ask().getByRole('button', { name: 'No, it is one' }).click();
  await expect(says()).toContainText('Event: dentist, Theo haircut');
  await box().fill('');
  await box().fill('Lena dentist, Theo haircut tomorrow 14:00');
  await expect(says()).toContainText(/And event: haircut · .* 14:00 · Theo/);
  await box().press('Enter');
  await expect(status()).toContainText(/Event “[^”]*” added for Lena/);
  await expect(status()).toContainText(/Event “[^”]*” added for Theo/);
  await undo();
  await expect(page.locator('#today')).not.toContainText('Theo haircut');
  await box().fill('Theo dentist tomorrow at half 4');
  await expect(page.locator('#fh-capture-note')).toContainText('For 16:30 write it like that');
});

test('on another week a bare weekday may mean the one on screen', async () => {
  const later = addDays(seeded!.today, 14);
  await page.goto(`${HUB_PATH}/week?week=${later}`);
  const name = new Date(`${later}T12:00`).toLocaleDateString('en', { weekday: 'long' });
  await box().fill(`dentist ${name} 15:30`);
  await ask().getByRole('button', { name: / instead$/ }).click();
  await expect(field('When')).toHaveValue(later);
  await expect(ask()).toBeHidden();
});

test('the Add of a day sends what is to buy to the shopping list, and says so', async () => {
  await page.goto(`${HUB_PATH}/week`);
  const pop = page.locator(`#add-${seeded!.today}`);
  await pop.locator('summary').click();
  await pop.locator('[name="text"]').fill('buy birthday candles');
  await expect(pop.locator('[data-says]')).toHaveText('On the shopping list: birthday candles');
  await expect(pop.getByLabel('Shopping')).toBeChecked();
  // Neither a person nor a time is asked for.
  await expect(pop.getByLabel('Who')).toBeHidden();
  await pop.locator('[name="text"]').fill('dentist 15:30');
  await expect(pop.getByLabel('Event')).toBeChecked();
  await expect(pop.getByLabel('Who')).toBeVisible();
  await expect(pop.locator('[data-shop]')).toBeHidden();
  await pop.locator('[name="text"]').fill('call the bank and buy birthday candles');
  await expect(pop.locator('[data-says]')).toHaveText(/^On the shopping list: birthday candles · And a to-do: call the bank/);
  await pop.locator('[name="text"]').fill('buy birthday candles');
  await expect(pop.locator('[data-says]')).toHaveText('On the shopping list: birthday candles');
  await pop.getByRole('button', { name: 'Add', exact: true }).click();
  await expect(status()).toContainText('to the shopping list');
  await expect(page.locator('#fh-offer')).toHaveText(/^Also as a to-do on /);
  await undo();
});

test('another line typed over the old one starts afresh', async () => {
  await page.setViewportSize({ width: 1280, height: 800 });
  await page.goto(HUB_PATH);
  await box().fill('');
  await box().pressSequentially('swimming friday');
  await expect(says()).toHaveText(/swimming · Fri/);
  await page.locator('#fh-capture-kinds').getByLabel('Memory', { exact: true }).check();
  await expect(says()).toHaveText(/^Memory: /);
  // One letter more is still that line.
  await box().press('End');
  await box().pressSequentially('!');
  await expect(says()).toHaveText(/^Memory: .*!/);
  await box().press('ControlOrMeta+a');
  await box().pressSequentially('dentist friday 15:30');
  await expect(says()).toHaveText(/^Event: dentist/);
  await box().fill('');
  const pop = page.locator(`#add-${seeded!.today}`);
  await page.goto(`${HUB_PATH}/week`);
  await pop.locator('summary').click();
  const line = pop.locator('[name="text"]');
  await line.pressSequentially('choir practice');
  await expect(pop.locator('[data-says]')).toContainText('choir practice');
  await pop.getByLabel('Event').check({ force: true });
  await expect(pop.locator('[data-says]')).toHaveText(/^Event: /);
  await line.press('ControlOrMeta+a');
  await line.pressSequentially('water the plants');
  await expect(pop.locator('[data-says]')).toHaveText(/^To-do: water the plants/);
  await line.fill('');
});

test('"buy" in the cell of a person is a job of theirs, and one tap from the shopping list', async () => {
  const { ids, today } = seeded!;
  await page.goto(`${HUB_PATH}/week`);
  const pop = page.locator(`#add-${today}`);
  await pop.locator('summary').click();
  await pop.locator('[name="cell"]').evaluate((el: HTMLInputElement, id) => { el.value = String(id); }, ids.lena);
  await pop.locator('[name="text"]').fill('Buy new school shoes');
  await expect(pop.locator('[data-says]')).toHaveText(/^To-do: .*school shoes · .+ · Lena$/i);
  await pop.getByRole('button', { name: 'Add', exact: true }).click();
  await expect(status()).toContainText(/To-do “[^”]*” added for Lena/);
  await page.getByRole('button', { name: 'Put it on the shopping list' }).click();
  await expect(status()).toContainText('to the shopping list');
  await undo();
  await expect(page.locator('.fh-hub')).toContainText(/school shoes/i);
});

test('a question passes axe and stays inside a phone and a wide window', async () => {
  for (const width of [390, 1280]) {
    await page.setViewportSize({ width, height: 844 });
    await box().fill('');
    await box().fill('lentil soup');
    await expect(ask()).toBeVisible();
    const results = await new AxeBuilder({ page }).include('#fh-capture').analyze();
    expect(results.violations.map((v) => v.id)).toEqual([]);
    expect(await page.evaluate(() => document.documentElement.scrollWidth - innerWidth)).toBeLessThanOrEqual(0);
    for (const button of await ask().getByRole('button').all()) expect((await button.boundingBox())!.height).toBeGreaterThanOrEqual(44);
  }
  await page.setViewportSize({ width: 390, height: 844 });
});

test('a name with markup stays text in rows, buttons and messages', async () => {
  await createNote(hub.admin, {
    name: '<img src=x onerror=alert(1)> "quoted"', noteTypeId: seeded!.tax.notes.todo, meta: { due: seeded!.today },
  });
  await page.reload();
  await expect(page.locator('#today')).toContainText('<img src=x onerror=alert(1)> "quoted"');
  await expect(page.locator('.fh-hub img[src="x"]')).toHaveCount(0);
  await page.getByRole('button', { name: 'Done: <img src=x' }).click();
  await expect(status()).toContainText('Done: ');
});

test('everything tappable in the working part is at least 44px high', async () => {
  const small = await page.locator('.fh-hub').evaluate((root) =>
    [...root.querySelectorAll<HTMLElement>('button, summary, select, input:not([type=radio]):not([type=hidden]), .fh-strip a, .fh-people-filter a, .fh-item__main a')]
      .filter((el) => el.offsetParent && (el.matches('label input') ? el.closest('label')! : el).getBoundingClientRect().height < 43.5)
      .map((el) => `${el.tagName} ${el.textContent?.trim().slice(0, 30)} ${el.getBoundingClientRect().height}`));
  expect(small).toEqual([]);
});

test('the capture box and an open panel pass axe', async () => {
  await box().fill('dentist for Theo tomorrow 9:00');
  await expect(page.locator('#fh-capture-more')).toBeVisible();
  await page.getByLabel('Change: Return the library books').click();
  const results = await new AxeBuilder({ page }).include('.fh-hub').analyze();
  expect(results.violations.map((v) => `${v.id}: ${v.nodes.map((n) => n.html).join(' | ').slice(0, 400)}`)).toEqual([]);
});

test('a new message stays for its own time, whatever the one before was waiting for', async () => {
  await page.setViewportSize({ width: 390, height: 844 });
  await box().fill('descale kettel');
  await box().press('Enter');
  await expect(status()).toContainText('added');
  await page.getByRole('button', { name: 'Undo' }).click();
  await expect(status()).toContainText('Removed again');
  // The finger still rests on the old message while she corrects the word.
  const old = (await page.locator('#fh-toast').boundingBox())!;
  await page.mouse.move(old.x + old.width / 2, old.y + old.height / 2);
  await box().press('End');
  await box().pressSequentially(' again', { delay: 60 });
  await box().press('Enter');
  await expect(status()).toContainText('added');
  await page.mouse.move(5, 5);
  await page.waitForTimeout(3500);
  await expect(status()).toContainText('added');
  // The next line: the message makes room, and its Undo says what it takes back.
  await box().pressSequentially('x');
  await expect(page.locator('#fh-undo')).toHaveText('Undo: descale kettel again');
  expect((await page.locator('#fh-undo').boundingBox())!.height).toBeLessThanOrEqual(46);
  await box().fill('');
  await page.locator('#fh-undo').click();
  await expect(status()).toContainText('Removed again');
  await expect(page.locator('#fh-undo')).toBeHidden();
  await box().fill('');
});

test('after whose job it is, the entry itself can still go', async () => {
  await box().fill('descale the coffee machine');
  await box().press('Enter');
  await expect(status()).toContainText('Whose job is it?');
  await page.locator('#fh-choices').getByRole('button', { name: 'Jonas' }).click();
  await expect(status()).toContainText('given to Jonas');
  await expect(page.locator('#someday')).toContainText('descale the coffee machine');
  await page.getByRole('button', { name: 'Remove the entry' }).click();
  await expect(status()).toContainText('Removed again');
  await expect(page.locator('#someday')).not.toContainText('descale the coffee machine');
  await expect(box()).toHaveValue('descale the coffee machine');
  await box().fill('');
});

test('several jobs in one line are several entries, unless she says it is one', async () => {
  const rows = page.locator('#fh-capture-rows li');
  await box().fill('get mustard, call the piano tuner and sign the ski form');
  await expect(says()).toHaveText('3 entries: 1 for shopping, 2 to-dos.');
  await expect(rows).toHaveCount(4);
  await page.getByRole('button', { name: 'No, it is one to-do' }).click();
  await expect(says()).toHaveText(/^To-do: get mustard, call the piano tuner and sign the ski form/);
  await expect(rows).toHaveCount(0);
  await expect(box()).toBeFocused();
  await box().fill('');
  await box().fill('get mustard, call the piano tuner and sign the ski form');
  await page.getByRole('button', { name: 'Leave out: mustard' }).click();
  await expect(rows).toHaveCount(2);
  await box().press('Enter');
  await expect(status()).toContainText('2 lines: 2 to-dos. All saved.');
  await expect(page.locator('#someday')).toContainText('call the piano tuner');
  await expect(page.locator('#someday')).toContainText('sign the ski form');
  await page.getByRole('button', { name: 'Undo' }).click();
  await expect(status()).toContainText('Undone');
  await box().fill('');
});

test('a pasted list is read line by line and saved with one Undo', async () => {
  const paste = (text: string) => box().evaluate((el, data) => {
    const clipboardData = new DataTransfer();
    clipboardData.setData('text/plain', data);
    el.focus();
    el.dispatchEvent(new ClipboardEvent('paste', { clipboardData, bubbles: true, cancelable: true }));
  }, text);
  await paste('- mustard\n- honey\n\nskate park lena friday 3pm\ncall the chimney sweep\n');
  await expect(says()).toContainText('4 lines: 2 for shopping, 1 event, 1 to-do');
  await expect(page.locator('#fh-capture-kinds')).toBeHidden();
  // It is still a list after a look at another page.
  await page.reload();
  await expect(says()).toContainText('4 lines: 2 for shopping, 1 event, 1 to-do');
  await box().press('Enter');
  await expect(status()).toContainText('4 lines: 2 for shopping, 1 event, 1 to-do. All saved.');
  await expect(page.locator('#someday')).toContainText('call the chimney sweep');
  await expect(box()).toHaveValue('');
  await box().pressSequentially('x');
  await expect(page.locator('#fh-undo')).toHaveText('Undo: 4 lines');
  await box().fill('');
  await page.getByRole('button', { name: 'Undo' }).click();
  await expect(status()).toContainText('Undone');
  await expect(page.locator('#someday')).not.toContainText('call the chimney sweep');
  await expect(box()).toHaveValue(/mustard.* \/ .*call the chimney sweep/);
  await expect(says()).toContainText('4 lines');
  // Emptied, it is a box for one line again.
  await box().fill('');
  await box().fill('dentist friday 3pm');
  await expect(says()).toHaveText(/^Event: dentist · Fri/);
  await expect(page.locator('#fh-capture-kinds')).toBeVisible();
  await box().fill('');
});

test('each pasted line has a row, and can be left out', async () => {
  await page.setViewportSize({ width: 390, height: 844 });
  const paste = (text: string) => box().evaluate((el, data) => {
    const clipboardData = new DataTransfer();
    clipboardData.setData('text/plain', data);
    el.focus();
    el.dispatchEvent(new ClipboardEvent('paste', { clipboardData, bubbles: true, cancelable: true }));
  }, text);
  const rows = page.getByRole('list', { name: /lines:/ }).getByRole('listitem');
  await paste('Dear parents,\nthe school trip to the zoo is on 8 January at 8:15.\nPlease bring:\n- 12 EUR\n- a packed lunch\nParents evening on 14 January at 19:00\ncall the chimney sweep\nKind regards,\nMrs Brandt');
  await expect(rows).toHaveCount(3);
  await expect(rows.first()).toContainText('Event');
  await expect(rows.first()).toContainText('to bring: 12 EUR, a packed lunch');
  const leave = page.getByRole('button', { name: 'Leave out: call the chimney sweep' });
  const size = (await leave.boundingBox())!;
  expect(size.width).toBeGreaterThanOrEqual(44);
  expect(size.height).toBeGreaterThanOrEqual(44);
  expect((await rows.first().locator('span').boundingBox())!.width).toBeGreaterThan(180);
  const axe = await new AxeBuilder({ page }).include('#fh-capture').analyze();
  expect(axe.violations.map((v) => v.id)).toEqual([]);
  // By keyboard, and the focus stays among the rows.
  await leave.focus();
  await page.keyboard.press('Enter');
  await expect(rows).toHaveCount(2);
  await expect(page.getByRole('button', { name: /^Leave out: Parents evening/ })).toBeFocused();
  await page.keyboard.press('Enter');
  // One thing is left, with its fields and what to bring.
  await expect(rows).toHaveCount(0);
  await expect(box()).toBeFocused();
  await expect(says()).toHaveText(/^Event: school trip to the zoo · Fri|^Event: school trip to the zoo · /);
  await expect(says()).toContainText('to bring: 12 EUR, a packed lunch');
  await box().press('Enter');
  await expect(status()).toContainText(/Event “[^”]*” added/);
  await expect(page.locator('#someday')).not.toContainText('chimney sweep');
  await undo();
  await box().fill('');
  await page.setViewportSize({ width: 1280, height: 800 });
});

test('a message in one line is an event with its place and what is asked for', async () => {
  await box().fill("Hi all, Ben's birthday party is on 9 January 2-5pm at Jump House, please rsvp by 3 Jan!");
  await expect(says()).toHaveText(/^Event: Ben's birthday party · .* 14:00–17:00 · nobody yet · Jump House\. And to-do: rsvp: Ben's birthday party · /);
  await box().press('Enter');
  await expect(status()).toContainText(/Event “[^”]*” added/);
  await expect(status()).toContainText(/To-do “[^”]*” added/);
  await undo();
  await box().fill('');
});

test('what is there already, done already, or cannot be done is asked', async () => {
  const day = addDays(seeded!.today, 2).split('-').reverse().join('.');
  await box().fill(`take helga to eye clinic ${day} at 10`);
  await expect(ask()).toContainText('Is this “Eye clinic, drive Helga”');
  await ask().getByRole('button', { name: "Don't add it again" }).click();
  await expect(status()).toContainText('Nothing was added.');
  await expect(box()).toHaveValue('');
  await box().fill(`take helga to eye clinic ${day} at 10`);
  await box().press('Enter');
  await expect(status()).toContainText('Is this “Eye clinic, drive Helga”');
  await page.locator('#fh-offer').click();
  await expect(status()).toContainText('Removed take helga to eye clinic');
  // The list, and the to-dos.
  await box().fill('buy sultanas');
  await box().press('Enter');
  await expect(status()).toContainText('sultanas');
  await box().fill('bought sultanas');
  await expect(says()).toContainText('Tick off sultanas');
  await box().press('Enter');
  await expect(status()).toContainText('In the basket: sultanas.');
  await box().fill('school form signed');
  await box().press('Enter');
  await expect(status()).toContainText('Done: Sign the school form.');
  await undo();
  // News of the day, and who does it then.
  await box().fill('helga cant pick up theo tomorrow');
  await expect(says()).toHaveText(/^Event: Helga can't pick up Theo · /);
  await box().press('Enter');
  await expect(status()).toContainText('Who picks up Theo on');
  await page.locator('#fh-choices').getByRole('button', { name: 'Jonas' }).click();
  await expect(status()).toContainText(/To-do “[^”]*” added for Jonas/);
  await undo();
  await box().fill('');
});

test('a span has a last day, and it can be changed', async () => {
  await box().fill('jonas nights 10.2.-12.2.');
  await page.locator('#fh-capture-change').click();
  await expect(field('Last day')).toHaveValue(/-02-12$/);
  await field('Last day').fill((await field('Last day').inputValue()).replace('-12', '-13'));
  await expect(says()).toContainText(/to \w{3} 13 Feb/);
  await box().fill('');
  await box().fill('dentist theo friday 3pm');
  await expect(says()).toContainText('dentist');
  await expect(page.locator('#fh-capture-last')).toBeHidden();
  await box().fill('');
});

test('a weekly line whose time is over by the clock of the phone begins next week', async () => {
  const named = new Date(`${seeded!.today}T00:00Z`).toLocaleDateString('en-GB', { weekday: 'long', timeZone: 'UTC' });
  await page.clock.setFixedTime(new Date(`${seeded!.today}T18:05:00`));
  await box().fill(`fencing every ${named} 16:00`);
  await expect(field('When')).toHaveValue(addDays(seeded!.today, 7));
  await box().fill(`fencing every ${named} 19:00`);
  await expect(field('When')).toHaveValue(seeded!.today);
  await box().fill(`Theo fencing every ${named} 16:00`);
  await expect(field('When')).toHaveValue(addDays(seeded!.today, 7));
  const reads = await says().textContent();
  await box().press('Enter');
  await expect(status()).toContainText(/Event “[^”]*” added for Theo/);
  // It is called what the box said.
  expect(reads).toContain('Event: fencing · ');
  const id = Number(new URL((await status().getByRole('link', { name: 'Open' }).getAttribute('href'))!, 'http://hub').searchParams.get('id'));
  expect((await meta('group', id)).date).toBe(addDays(seeded!.today, 7));
  await undo();
  await box().fill('');
  await page.clock.setSystemTime(new Date());
});

test('the message stands above the keyboard of a phone', async () => {
  await page.setViewportSize({ width: 390, height: 844 });
  await page.addInitScript(() => {
    const view = Object.assign(new EventTarget(), { height: innerHeight, offsetTop: 0, scale: 1 });
    Object.defineProperty(window, 'visualViewport', { value: view, configurable: true });
  });
  await page.reload();
  const covers = (height: number, offsetTop = 0, scale = 1) => page.evaluate((now) => {
    Object.assign(window.visualViewport!, now);
    window.visualViewport!.dispatchEvent(new Event('resize'));
  }, { height, offsetTop, scale });
  // With the keyboard open the line is at the top, and what it is read as stands above the keys.
  await box().focus();
  await covers(430);
  const at = (await box().boundingBox())!;
  expect(at.y).toBeGreaterThan(60);
  expect(at.y).toBeLessThan(200);
  await box().fill('yoga friday 7');
  await expect(page.locator('#fh-capture-ask')).toContainText('07:00 or 19:00?');
  const says = (await page.locator('#fh-capture-says').boundingBox())!;
  expect(says.y + says.height).toBeLessThan(430);
  await page.locator('#fh-capture-ask').getByRole('button', { name: 'Make it 19:00' }).click();
  await expect(page.locator('#fh-capture-says')).toContainText('19:00');
  await covers(844);
  await box().fill('');
  await page.reload();
  await box().fill('descale the kettle');
  await box().press('Enter');
  await expect(status()).toContainText(/To-do “[^”]*” added/);
  const bottom = async () => {
    const at = (await page.locator('#fh-toast').boundingBox())!;
    return Math.round(at.y + at.height);
  };
  const usual = await bottom();
  await covers(500);
  expect(await bottom()).toBe(usual - 344);
  await covers(500, 100);
  expect(await bottom()).toBe(usual - 244);
  // Zoomed in is no keyboard, and without one it is where it was.
  await covers(422, 0, 2);
  expect(await bottom()).toBe(usual);
  await covers(844);
  expect(await bottom()).toBe(usual);
  await page.getByRole('button', { name: 'Undo' }).click();
  await expect(status()).toContainText('Removed again');
  await box().fill('');
  await page.setViewportSize({ width: 1280, height: 800 });
});

test('on a phone the kinds take one line, and all of them are one tap away', async () => {
  await page.setViewportSize({ width: 390, height: 844 });
  await box().fill('dentist theo friday 3pm');
  await expect(says()).toHaveText(/^Event: dentist · .* 15:00 · Theo$/);
  const more = page.getByRole('button', { name: 'More', exact: true });
  await expect(more).toHaveAttribute('aria-expanded', 'false');
  expect((await page.locator('.fh-capture__as').boundingBox())!.height).toBeLessThanOrEqual(50);
  await more.click();
  await expect(page.getByRole('button', { name: 'Less' })).toHaveAttribute('aria-expanded', 'true');
  for (const kind of ['To-do', 'Event', 'Dinner', 'Shopping', 'Memory', 'Gift idea', 'Note']) {
    const label = page.locator('#fh-capture-kinds label', { hasText: kind });
    expect((await label.boundingBox())!.height, kind).toBeGreaterThanOrEqual(44);
  }
  const axe = await new AxeBuilder({ page }).include('#fh-capture').analyze();
  expect(axe.violations.map((v) => v.id)).toEqual([]);
  await page.getByRole('button', { name: 'Less' }).click();
  // The keyboard reaches every kind, and shows them all when it does.
  await page.getByRole('radio', { name: 'Event' }).focus();
  await page.keyboard.press('ArrowRight');
  await expect(page.getByRole('radio', { name: 'Dinner' })).toBeChecked();
  await expect(page.getByRole('button', { name: 'Less' })).toBeVisible();
  await box().fill('');
  await page.setViewportSize({ width: 1280, height: 800 });
  await box().fill('dentist theo friday 3pm');
  await expect(page.locator('#fh-capture-kinds label', { hasText: 'Gift idea' })).toBeVisible();
  await expect(more).toBeHidden();
  await box().fill('');
});

test('a day that cannot be read is asked for, and picking it keeps the time', async () => {
  await box().fill('dentist wdnsday 4pm');
  await expect(page.locator('#fh-capture')).toContainText('Which day is “wdnsday”?');
  await field('When').fill(addDays(seeded!.today, 2));
  await expect(says()).toContainText('16:00');
  await expect(says()).toContainText('Event: dentist');
  await box().fill('');
});

test('who takes a child in turns, and what a series is from now on, are typed in one line', async () => {
  const add = async (line: string, read: RegExp) => {
    await page.goto(HUB_PATH);
    await box().fill(line);
    await expect(says()).toHaveText(read);
    await box().press('Enter');
  };
  await add('Theo trampoline every tuesday 16:00, Mira and Jonas take turns', /^Event: trampoline · .* 16:00, every week · Theo, with Mira and Jonas in turns$/);
  await expect(status()).toContainText('added for Theo, with Mira and Jonas in turns');
  await add('trampoline at 17:00 from now on', /^Move trampoline: .* 17:00, from then on$/);
  await expect(status()).toContainText('trampoline: now at 17:00');
  await add('Helga takes Theo to trampoline from now on', /^trampoline: Helga goes along, from /);
  await expect(status()).toContainText('trampoline: with Helga');

  // A chore that is there is given away, and nothing is written beside it.
  const chore = await createNote(hub.admin, { name: 'Rake the leaves', noteTypeId: tax!.notes.todo, ownerId: seeded!.ids.mira, meta: { status: 'open', due: addDays(seeded!.today, 3), repeats: 'weekly' } });
  await page.goto(HUB_PATH);
  await box().fill('Jonas rakes the leaves');
  await page.locator('#fh-capture').getByRole('button', { name: 'Give “Rake the leaves” to Jonas, from now on' }).click();
  await expect(status()).toContainText('Rake the leaves: given to Jonas');
  expect((await (await hub.admin.get('/v1/note', { id: chore })).json()).OwnerId).toBe(seeded!.ids.jonas);
  await expect(box()).toHaveValue('');
});

test('with the keyboard of a phone open, the line and what it is read as are to be seen', async () => {
  const size = page.viewportSize()!;
  await page.setViewportSize({ width: 390, height: 844 });
  await page.goto(HUB_PATH);
  await box().fill('paint');
  await expect(says()).toContainText('paint');
  // Where the browser makes the window smaller for it.
  await page.setViewportSize({ width: 390, height: 460 });
  await expect.poll(async () => Math.round((await box().boundingBox())!.y)).toBeLessThan(130);
  await box().fill('paint the birdhouse on Saturday');
  await expect(says()).toContainText('birdhouse');
  await expect(says()).toBeInViewport({ ratio: 1 });
  await expect(page.locator('#fh-capture-change')).toBeInViewport({ ratio: 1 });
  await box().fill('');
  await page.setViewportSize(size);
});

test('whose job the last line is can still be said while the next one is typed', async () => {
  await box().fill('regrout the bathroom');
  await page.keyboard.press('Enter');
  const toast = page.locator('#fh-toast');
  await expect(status()).toContainText('Whose job is it?');
  await box().pressSequentially('visit Helga');
  await expect(toast).toHaveClass(/fh-toast--tucked/);
  await expect(toast.getByRole('button', { name: 'Undo: regrout the bathroom' })).toBeVisible();
  await toast.getByRole('button', { name: 'Jonas', exact: true }).click();
  await expect(status()).toContainText('given to Jonas');
  await expect(box()).toHaveValue('visit Helga');
  await box().fill('');
});

test('late chores: the next day stays and can be left out, stopping takes the open one off, and what was paused goes on', async () => {
  const chore = (name: string, days: number, repeats: string) =>
    createNote(hub.admin, { name, noteTypeId: tax!.notes.todo, ownerId: seeded!.ids.mira, meta: { status: 'open', due: addDays(seeded!.today, days), repeats } });
  const meta = async (id: number) => (await (await hub.admin.get('/v1/note', { id })).json()).Meta;
  const toast = page.locator('#fh-toast');
  const airing = await chore('Air the mattresses', -13, 'biweekly');
  const oiling = await chore('Oil the hinges', -10, 'weekly');
  await page.goto(HUB_PATH);

  await page.getByRole('button', { name: 'Done: Air the mattresses' }).first().click();
  await expect(status()).toContainText('Air the mattresses');
  expect((await meta(airing)).due).toBe(addDays(seeded!.today, 1));
  await toast.getByRole('button', { name: /^Leave out / }).click();
  await expect(status()).toContainText('skipped');
  expect((await meta(airing)).due).toBe(addDays(seeded!.today, 15));

  await box().fill('stop oil the hinges');
  await expect(says()).toContainText(/Stop Oil the hinges, and take off the open one of /);
  await page.keyboard.press('Enter');
  await expect(status()).toContainText('It is no longer open.');
  expect((await meta(oiling)).status).toBe('done');
  await toast.getByRole('button', { name: /^Undo/ }).click();
  await expect.poll(async () => (await meta(oiling)).status).toBe('open');

  await box().fill(`pause air the mattresses until ${addDays(seeded!.today, 40)}`);
  await expect(says()).toContainText(/Pause Air the mattresses/);
  await page.keyboard.press('Enter');
  await expect(status()).toContainText('not on');
  await box().fill('resume air the mattresses');
  await expect(says()).toContainText('Air the mattresses goes on now');
  await page.keyboard.press('Enter');
  await expect(status()).toContainText('the pause is over');
  // The one left out before touches the pause, and is back with it.
  await expect.poll(async () => (await meta(airing)).due).toBe(addDays(seeded!.today, 1));
  for (const id of [airing, oiling]) await hub.admin.postForm(`/v1/note/delete?Id=${id}`, {});
});

test('who picks a child up every week cannot once, and a second weekday joins what is there', async () => {
  const wednesday = (() => { let day = addDays(seeded!.today, 2); while (new Date(`${day}T12:00:00Z`).getUTCDay() !== 3) day = addDays(day, 1); return day; })();
  await page.goto(HUB_PATH);
  await box().fill(`Helga picks up Theo every Wednesday 06:10 from ${wednesday}`);
  await expect(says()).toContainText('Event: Pick up Theo');
  await page.keyboard.press('Enter');
  await expect(status()).toContainText('“Pick up Theo” added for Theo, with Helga');
  await box().fill(`Helga can not pick up Theo on ${wednesday} 06:10`);
  await expect(says()).toContainText('without Helga: who does it then?');
  await page.locator('#fh-capture').getByRole('button', { name: 'Jonas', exact: true }).click();
  await expect(status()).toContainText('Jonas');
  await page.goto(`/plugins/family-hub/week?week=${wednesday}`);
  const day = page.locator(`#day-${wednesday}`);
  await expect(day.getByRole('link', { name: 'Pick up Theo' }).first()).toBeVisible();
  await expect(day).not.toContainText("can't pick up");
  await expect(day.locator('li', { hasText: 'Pick up Theo' }).filter({ hasText: '06:10' }).first()).toContainText('Jonas');

  await page.goto(HUB_PATH);
  await box().fill('Lena quidditch every Thursday 06:20');
  await page.keyboard.press('Enter');
  await expect(status()).toContainText('added for Lena');
  await box().fill('quidditch every Tuesday and Thursday 06:20');
  await page.locator('#fh-capture').getByRole('button', { name: 'Add only Tuesday for Lena' }).click();
  await expect(status()).toContainText('added for Lena, Tue');
  const all = (await (await hub.admin.get('/v1/groups', { name: 'quidditch' })).json()) as { ID: number; Name: string }[];
  expect(all.filter((one) => one.Name === 'quidditch')).toHaveLength(2);
  const lifts = (await (await hub.admin.get('/v1/groups', { name: 'Pick up Theo' })).json()) as { ID: number; Name: string; Meta: { time?: string } }[];
  for (const one of [...all, ...lifts.filter((it) => it.Meta.time === '06:10')]) await hub.admin.postForm(`/v1/group/delete?Id=${one.ID}`, {});
});

test('a pick-up that is somebody\'s chore is off when the child is ill, and a lesson called off on the wrong day is asked about', async () => {
  // A day in a week that no other test looks at.
  const on = addDays(seeded!.today, 200);
  const lift = await createNote(hub.admin, { name: 'Fetch Theo', noteTypeId: tax!.notes.todo, ownerId: seeded!.ids.jonas, meta: { status: 'open', due: on, repeats: 'weekly' } });
  await page.goto(HUB_PATH);
  await box().fill(`Theo sick ${on}`);
  await page.keyboard.press('Enter');
  await expect(status()).toContainText('“Theo sick” added');
  await page.goto(`/plugins/family-hub/week?week=${on}`);
  await expect(page.locator(`#day-${on} li`, { hasText: 'Fetch Theo' }).first()).toContainText('Theo sick that day');
  const list = page.locator('.fh-away', { hasText: 'Theo sick' });
  await list.locator('summary').first().click();
  await expect(list.getByRole('checkbox', { name: /^Fetch Theo/ })).toBeChecked();
  const ill = (await (await hub.admin.get('/v1/groups', { name: 'Theo sick' })).json()) as { ID: number; Meta: { date?: string } }[];
  for (const one of ill.filter((it) => it.Meta.date === on)) await hub.admin.postForm(`/v1/group/delete?Id=${one.ID}`, {});
  await hub.admin.postForm(`/v1/note/delete?Id=${lift}`, {});

  await page.goto(HUB_PATH);
  await box().fill('Lena quidditch every week from tomorrow 06:20');
  await page.keyboard.press('Enter');
  await expect(status()).toContainText('added for Lena');
  await box().fill(`no quidditch on ${addDays(seeded!.today, 3)}`);
  await expect(says()).toContainText('Which one is off?');
  await page.locator('#fh-capture').getByRole('button', { name: /^Skip it on / }).first().click();
  await expect(status()).toContainText('quidditch: not on');
  const lessons = (await (await hub.admin.get('/v1/groups', { name: 'quidditch' })).json()) as { ID: number; Meta: { skips?: string } }[];
  expect(lessons).toHaveLength(1);
  expect(lessons[0].Meta.skips).toBe(addDays(seeded!.today, 1));
  await hub.admin.postForm(`/v1/group/delete?Id=${lessons[0].ID}`, {});
});

test('where all of them are going is asked, and then there is the list of what to skip', async () => {
  const from = addDays(seeded!.today, 230);
  const pick = await createNote(hub.admin, { name: 'Collect Theo', noteTypeId: tax!.notes.todo, ownerId: seeded!.ids.helga, meta: { status: 'open', due: addDays(seeded!.today, -1), repeats: 'weekly', let_go: true } });
  await page.goto(HUB_PATH);
  // Nobody ticks off that he was picked up yesterday.
  for (const row of await page.locator('li', { hasText: 'Collect Theo' }).all()) await expect(row).not.toContainText('late');
  await box().fill(`Portugal ${from} to ${addDays(from, 9)}`);
  await page.locator('#fh-capture').getByRole('button', { name: 'Yes, all of us' }).click();
  await expect(says()).toContainText('all of us');
  await box().press('Enter');
  await expect(status()).toContainText('“Portugal” added for all of us');
  await page.locator('#fh-toast').getByText('Skip what repeats then', { exact: true }).click();
  await expect(page.locator('.fh-away', { hasText: 'Portugal' }).getByRole('checkbox', { name: /^Collect Theo/ })).toBeChecked();
  const trips = (await (await hub.admin.get('/v1/groups', { name: 'Portugal' })).json()) as { ID: number }[];
  for (const one of trips) await hub.admin.postForm(`/v1/group/delete?Id=${one.ID}`, {});
  await hub.admin.postForm(`/v1/note/delete?Id=${pick}`, {});
});

test('one day of a week of shifts that comes again and again is changed or taken out', async () => {
  // The Monday of the week after next.
  const monday = addDays(seeded!.today, 14 - ((new Date(`${seeded!.today}T12:00:00Z`).getUTCDay() + 6) % 7));
  const shift = await createGroup(hub.admin, {
    name: 'Baker shift', categoryId: tax!.groups.event, ownerId: seeded!.ids.jonas,
    meta: { date: monday, ends_on: addDays(monday, 4), time: '06:00', repeats: 'three_weekly', kind: 'shift' },
  });
  const week = async (iso: string) => {
    await page.goto(`${HUB_PATH}/week?week=${iso}`);
    return page.locator('li', { has: page.getByRole('link', { name: 'Baker shift', exact: true }) });
  };
  let days = await week(monday);
  await expect(days).toHaveCount(5);
  await days.nth(2).locator('summary').first().click();
  await expect(days.nth(2).getByRole('button', { name: /^Skip all 5 days/ })).toBeVisible();
  await expect(days.nth(2).getByLabel('Day', { exact: true })).toHaveValue(addDays(monday, 2));
  await days.nth(2).locator('.fh-change').evaluate((el) => { (el as HTMLDetailsElement).open = true; });
  await days.nth(2).locator('input[name="time"]').first().fill('10:00');
  await days.nth(2).getByRole('button', { name: /^Only Wed/ }).click();
  await expect(status()).toContainText('10:00, only this day. The other days stay.');
  days = await week(monday);
  await expect(days).toHaveCount(5);
  await expect(days.filter({ hasText: '10:00' })).toHaveCount(1);
  // Three weeks later all of it is there, and one day is taken out.
  days = await week(addDays(monday, 21));
  await expect(days).toHaveCount(5);
  await days.nth(4).locator('summary').first().click();
  await days.nth(4).getByRole('button', { name: /^Take out Fri/ }).click();
  await expect(status()).toContainText('The other days stay.');
  await expect(await week(addDays(monday, 21))).toHaveCount(4);
  const left = (await (await hub.admin.get('/v1/groups', { name: 'Baker shift' })).json()) as { ID: number }[];
  expect(left.length).toBe(5);
  for (const one of left) await hub.admin.postForm(`/v1/group/delete?Id=${one.ID}`, {});
  expect(left.map((one) => one.ID)).toContain(shift);
});

test('taking turns on two weekdays says who has which day, and a week each is one tap away', async () => {
  await page.goto(HUB_PATH);
  await box().fill('Lena and Theo take turns brushing the rabbit every Monday and Thursday');
  await expect(says()).toContainText(/(Mon|Thu) Lena, (Mon|Thu) Theo/);
  await page.locator('#fh-capture').getByRole('button', { name: 'A week each instead' }).click();
  await expect(status()).toContainText('2 to-dos added');
  const made = (await (await hub.admin.get('/v1/notes', { name: 'brushing the rabbit' })).json()) as { ID: number; Meta: Record<string, unknown> }[];
  expect(made.map((one) => String(one.Meta.with)).every((text) => text.startsWith('in turns with'))).toBe(true);
  expect(made.length).toBe(2);
  for (const one of made) await hub.admin.postForm(`/v1/note/delete?Id=${one.ID}`, {});
});

test('days from one to another are once or every week, and nobody has the floor twice because of a holiday', async () => {
  await page.goto(HUB_PATH);
  await box().fill('pottery tue to thu');
  await page.locator('#fh-capture').getByRole('button', { name: 'Every Tue to Thu' }).click();
  await expect(status()).toContainText('3 events added');
  const pottery = (await (await hub.admin.get('/v1/groups', { name: 'pottery' })).json()) as { ID: number }[];
  expect(pottery.length).toBe(3);
  for (const one of pottery) await hub.admin.postForm(`/v1/group/delete?Id=${one.ID}`, {});
  // The Monday of the week after next is Jonas's, and they are away then.
  const monday = addDays(seeded!.today, 14 - ((new Date(`${seeded!.today}T12:00:00Z`).getUTCDay() + 6) % 7));
  const polish = await createNote(hub.admin, { name: 'Polish the banister', noteTypeId: tax!.notes.todo, ownerId: seeded!.ids.jonas, meta: { status: 'open', due: monday, repeats: 'weekly', with: 'in turns with Lena' } });
  const away = await createGroup(hub.admin, { name: 'Trip to Norway', categoryId: tax!.groups.event, meta: { date: monday, ends_on: addDays(monday, 2), with: 'all of us' } });
  await page.goto(`${HUB_PATH}/week?week=${monday}&skip=${away}#away-${away}`);
  const list = page.locator('.fh-away', { hasText: 'Trip to Norway' });
  await list.locator('details').evaluateAll((all) => all.forEach((el) => { (el as HTMLDetailsElement).open = true; }));
  await expect(list.getByRole('checkbox', { name: /^Polish the banister/ })).toBeChecked();
  await list.getByRole('button', { name: 'Save', exact: true }).click();
  await page.locator('#fh-toast').getByRole('button', { name: /^Jonas does Polish the banister on Mon .* instead/ }).click();
  await expect(status()).toContainText('Polish the banister');
  await expect.poll(async () => {
    const note = await (await hub.admin.get('/v1/note', { id: polish })).json();
    return `${note.OwnerId ?? note.Owner?.ID} ${note.Meta.due} ${note.Meta.with}`;
  }).toBe(`${seeded!.ids.jonas} ${addDays(monday, 7)} in turns with Lena`);
  await hub.admin.postForm(`/v1/note/delete?Id=${polish}`, {});
  await hub.admin.postForm(`/v1/group/delete?Id=${away}`, {});
});

test('a late job without a day of its own counts from today, and a course keeps its length', async () => {
  await page.goto(HUB_PATH);
  await box().fill('Descale the samovar every 6 weeks');
  await page.keyboard.press('Enter');
  await expect(status()).toContainText('Descale the samovar');
  const row = page.locator('#today li', { hasText: 'Descale the samovar' }).first();
  await expect(row).toBeVisible();
  const samovar = ((await (await hub.admin.get('/v1/notes', { Name: 'Descale the samovar' })).json()) as { ID: number; Meta: Record<string, unknown> }[])[0];
  expect(samovar.Meta.from_done).toBe(true);
  await hub.admin.postForm(`/v1/note/delete?Id=${samovar.ID}`, {});
  const late = await createNote(hub.admin, { name: 'Descale the teapot', noteTypeId: tax!.notes.todo, meta: { status: 'open', due: addDays(seeded!.today, -35), repeats: 'six_weekly', from_done: true } });
  await page.goto(HUB_PATH);
  await page.getByRole('button', { name: 'Done: Descale the teapot' }).first().click();
  await expect(status()).toContainText('counted from today');
  await page.locator('#fh-toast').getByRole('button', { name: /^Keep to / }).click();
  await expect(status()).toContainText('Descale the teapot: next time');
  expect((await meta('note', late)).due).toBe(addDays(seeded!.today, 7));
  await hub.admin.postForm(`/v1/note/delete?Id=${late}`, {});
  await box().fill('Curling Theo Tue and Thu 16:00 for 8 weeks');
  await expect(page.locator('#fh-capture')).toContainText('2 events: Curling');
  await box().fill('Vacuum Mira and Jonas every Saturday');
  await expect(page.locator('#fh-capture').getByRole('button', { name: 'In turns' })).toBeVisible();
  await box().fill('');
});

test('holidays in which nothing is off are answered once, and "instead of" changes what is there', async () => {
  const today = seeded!.today;
  const lesson = await createGroup(hub.admin, { name: 'Puppet theatre', categoryId: tax!.groups.event, ownerId: seeded!.ids.lena, meta: { date: today, time: '18:10', repeats: 'weekly' } });
  const free = await createGroup(hub.admin, { name: 'School holidays', categoryId: tax!.groups.event, meta: { date: today, ends_on: addDays(today, 6) } });
  await page.goto(HUB_PATH);
  const row = page.locator('#today li', { has: page.getByRole('link', { name: 'School holidays', exact: true }) }).first();
  await row.getByRole('link', { name: /^Skip what repeats/ }).click();
  const list = page.locator('.fh-away', { hasText: 'School holidays' }).first();
  await list.locator('details').first().evaluate((el) => { (el as HTMLDetailsElement).open = true; });
  for (const box of await list.getByRole('checkbox').all()) await box.uncheck();
  await list.getByRole('button', { name: 'Skip what is ticked' }).click();
  await expect(status()).toContainText('Nothing is skipped. It all goes on.');
  await expect(list.locator('summary').first()).toContainText('It all goes on · See list');
  await page.goto(HUB_PATH);
  await expect(row).toBeVisible();
  await expect(row.getByRole('link', { name: /^Skip what repeats|See list/ })).toHaveCount(0);
  const named = (iso: string) => new Date(`${iso}T00:00:00Z`).toLocaleDateString('en-GB', { weekday: 'long', timeZone: 'UTC' });
  await box().fill(`puppet theatre every ${named(addDays(today, 2))} instead of ${named(today)}`);
  await expect(page.locator('#fh-capture')).toContainText('Move Puppet theatre');
  await box().fill('');
  await hub.admin.postForm(`/v1/group/delete?Id=${free}`, {});
  await hub.admin.postForm(`/v1/group/delete?Id=${lesson}`, {});
});

test('"instead of" gives one round to somebody else, and a week of shifts offers what is theirs', async () => {
  const today = seeded!.today;
  const job = await createNote(hub.admin, { name: 'Wind the cuckoo clock', noteTypeId: tax!.notes.todo, ownerId: seeded!.ids.jonas, meta: { status: 'open', due: addDays(today, 3), repeats: 'weekly' } });
  const named = (iso: string) => new Date(`${iso}T00:00:00Z`).toLocaleDateString('en-GB', { weekday: 'long', timeZone: 'UTC' });
  await page.goto(HUB_PATH);
  await box().fill(`Mira winds the cuckoo clock on ${named(addDays(today, 3))} instead of Jonas`);
  await expect(page.locator('#fh-capture')).toContainText(/Wind the cuckoo clock.*only this time/);
  await page.keyboard.press('Enter');
  await expect(status()).toContainText('Mira');
  await page.locator('#fh-toast').getByRole('button', { name: 'Undo' }).click();
  await expect(status()).toContainText(/./);
  await page.goto(HUB_PATH);
  await box().fill(`Jonas night shift ${addDays(today, 1)} to ${addDays(today, 6)}`);
  await expect(page.locator('#fh-capture')).toContainText('night shift');
  await page.keyboard.press('Enter');
  await page.locator('#fh-toast').getByRole('button', { name: 'Skip or give away what Jonas has then' }).click();
  await expect(page).toHaveURL(/skip=/);
  // (Other shifts of his may have a list of their own.)
  const shift = new URL(page.url()).searchParams.get('skip');
  const list = page.locator(`#away-${shift}`);
  await expect(list.getByRole('checkbox', { name: /Wind the cuckoo clock/ })).not.toBeChecked();
  await hub.admin.postForm(`/v1/group/delete?Id=${shift}`, {});
  await hub.admin.postForm(`/v1/note/delete?Id=${job}`, {});
});

test('the Week page says a daily ride once, whose job is open while they are away, and takes a range of days', async () => {
  // A whole week that lies ahead, whatever day it is.
  const today = seeded!.today;
  const monday = addDays(today, 8 - (new Date(`${today}T00:00:00Z`).getUTCDay() || 7) + 7);
  const ride = await createGroup(hub.admin, { name: 'Take Theo to chess', categoryId: tax!.groups.event, ownerId: seeded!.ids.theo, meta: { date: today, time: '06:10', repeats: 'daily', with: 'Mira' } });
  const job = await createNote(hub.admin, { name: 'Air the cellar', noteTypeId: tax!.notes.todo, ownerId: seeded!.ids.jonas, meta: { status: 'open', due: today, repeats: 'daily' } });
  const trip = await createGroup(hub.admin, { name: 'Jonas away', categoryId: tax!.groups.event, ownerId: seeded!.ids.jonas, meta: { date: addDays(monday, 1), ends_on: addDays(monday, 2) } });
  await page.goto(`${HUB_PATH}/week?week=${monday}`);
  const every = page.locator('#week-every');
  await expect(every.locator('summary').first()).toContainText('Air the cellar (Jonas away Tue, Wed)');
  await every.evaluate((el) => { (el as HTMLDetailsElement).open = true; });
  await expect(every.locator('.fh-week__daily > ul > li', { hasText: 'Take Theo to chess' })).toHaveCount(1);
  await expect(page.locator('.fh-week').getByRole('link', { name: 'Take Theo to chess' })).toHaveCount(0);
  // One thing of the list of Jonas' days takes place after all, and is not asked about again.
  await page.goto(`${HUB_PATH}/week?week=${monday}&skip=${trip}#away-${trip}`);
  const list = page.locator('.fh-away', { hasText: 'Jonas away' }).first();
  const fold = list.locator('summary').first();
  if (!(await list.getByRole('checkbox', { name: /^Air the cellar/ }).isVisible())) await fold.click();
  await list.getByRole('checkbox', { name: /^Air the cellar/ }).check();
  await list.getByRole('button', { name: /^(Save|Skip what is ticked)$/ }).click();
  await expect(status()).toContainText('Skipped');
  const back = list.getByRole('button', { name: 'Put back: Air the cellar' });
  if (!(await back.isVisible())) await fold.click();
  expect((await new AxeBuilder({ page }).include('.fh-away').analyze()).violations).toEqual([]);
  await back.click();
  await expect(status()).toContainText('Air the cellar: back on ');
  await expect(back).toHaveCount(0);
  await page.goto(HUB_PATH);
  await box().fill(`Mira airs the cellar ${addDays(monday, 1)} to ${addDays(monday, 2)}`);
  await expect(says()).toContainText('Give “Air the cellar” to Mira');
  await box().press('Enter');
  await expect(status()).toContainText('Mira has it');
  await undo();
  for (const id of [ride, trip]) await hub.admin.postForm(`/v1/group/delete?Id=${id}`, {});
  await hub.admin.postForm(`/v1/note/delete?Id=${job}`, {});
});

test('a line with the name of what comes back is asked about, and one answer is for all that is left on a trip', async () => {
  const today = seeded!.today;
  const at = addDays(today, 5);
  const named = (iso: string) => new Date(`${iso}T00:00:00Z`).toLocaleDateString('en-GB', { weekday: 'long', timeZone: 'UTC' });
  const jobs: number[] = [];
  jobs.push(await createNote(hub.admin, { name: 'Polish the tuba', noteTypeId: tax!.notes.todo, ownerId: seeded!.ids.jonas, meta: { status: 'open', due: at, repeats: 'weekly' } }));
  await page.goto(HUB_PATH);
  await box().fill(`polish tuba on ${named(addDays(at, 1))}`);
  await expect(ask()).toContainText('“Polish the tuba” is there already');
  await ask().getByRole('button', { name: /^Move it to / }).click();
  await expect(status()).toContainText('Polish the tuba');
  await undo();
  for (const name of ['Dust the globe', 'Wind the clock', 'Feed the newts']) {
    jobs.push(await createNote(hub.admin, { name, noteTypeId: tax!.notes.todo, ownerId: seeded!.ids.jonas, meta: { status: 'open', due: at, repeats: 'daily' } }));
  }
  const trip = await createGroup(hub.admin, { name: 'Jonas away', categoryId: tax!.groups.event, ownerId: seeded!.ids.jonas, meta: { date: at, ends_on: addDays(at, 2) } });
  await page.goto(`${HUB_PATH}/week?week=${at}&skip=${trip}#away-${trip}`);
  const list = page.locator('.fh-away', { hasText: 'Jonas away' }).first();
  const all = list.getByLabel(/^All \d+ with nobody yet, meanwhile$/);
  if (!(await all.isVisible())) await list.locator('summary').first().click();
  await all.selectOption({ label: 'Mira' });
  for (const name of ['Dust the globe', 'Wind the clock', 'Feed the newts']) await expect(list.getByLabel(`Meanwhile, ${name}`)).toHaveValue(/ \d+$/);
  await list.getByLabel('Meanwhile, Wind the clock').selectOption({ label: 'nobody, skip it' });
  expect((await new AxeBuilder({ page }).include('.fh-away').analyze()).violations).toEqual([]);
  await list.getByRole('button', { name: 'Save', exact: true }).click();
  // Of four or more it says by person who has what.
  await expect(status()).toContainText(/Dust the globe: Mira, |Mira has [^.]*Dust the globe/);
  await expect(status()).toContainText(/Skipped .*Wind the clock/);
  await undo();
  await hub.admin.postForm(`/v1/group/delete?Id=${trip}`, {});
  for (const id of jobs) await hub.admin.postForm(`/v1/note/delete?Id=${id}`, {});
});

test('what I do myself, and what somebody does every week, changes the entry that is there', async () => {
  const today = seeded!.today;
  const day = addDays(today, 3);
  const named = new Date(`${day}T00:00:00Z`).toLocaleDateString('en-GB', { weekday: 'long', timeZone: 'UTC' });
  const walk = await createGroup(hub.admin, { name: 'Pick up Theo', categoryId: tax!.groups.event, ownerId: seeded!.ids.theo, meta: { date: day, time: '12:10', repeats: 'weekly', with: 'Helga' } });
  await page.goto(HUB_PATH);
  await box().fill(`Jonas picks up Theo every ${named}`);
  await expect(says()).toHaveText('Jonas does “Pick up Theo”, instead of Helga, from now on');
  await box().fill(`Jonas picks up Theo on ${named}`);
  await expect(says()).toHaveText(/^Jonas does “Pick up Theo”, .+ 12:10, instead of Helga, only this time$/);
  await expect(ask().getByRole('button', { name: 'From now on' })).toBeVisible();
  await box().press('Enter');
  await expect(status()).toContainText('with Jonas');
  await undo();
  await page.goto(HUB_PATH);
  const who = page.getByRole('group', { name: 'Who are you?' });
  if (await who.count()) await who.getByRole('button', { name: 'Mira' }).click();
  await box().fill(`I'm picking up Theo on ${named}`);
  await expect(says()).toHaveText(/^Mira does “Pick up Theo”, .+ 12:10, instead of Helga, only this time$/);
  await ask().getByRole('button', { name: 'Make a new entry' }).click();
  await expect(says()).not.toContainText('instead of Helga');
  await box().fill('');
  await hub.admin.postForm(`/v1/group/delete?Id=${walk}`, {});
});

test('school holidays that move leave the lessons of the days before on again', async () => {
  // On days of their own, far from what the other tests put on the calendar.
  let monday = addDays(seeded!.today, 280);
  while (new Date(`${monday}T00:00:00Z`).getUTCDay() !== 1) monday = addDays(monday, 1);
  const lesson = await createGroup(hub.admin, { name: 'Glockenspiel lesson', categoryId: tax!.groups.event, ownerId: seeded!.ids.lena, meta: { date: addDays(monday, -20), time: '15:00', repeats: 'weekly', school_days: true } });
  const long = (iso: string) => new Date(`${iso}T00:00:00Z`).toLocaleDateString('en-GB', { day: 'numeric', month: 'long', year: 'numeric', timeZone: 'UTC' });
  await page.goto(HUB_PATH);
  await box().fill(`school holidays ${long(monday)} to ${long(addDays(monday, 11))}`);
  await expect(says()).toContainText('School holidays', { ignoreCase: true });
  await box().press('Enter');
  await expect(status()).toContainText('Glockenspiel lesson');
  const meta = async (id: number) => (await (await hub.admin.get('/v1/group', { id })).json()).Meta;
  expect((await meta(lesson)).skips).toBe(`${addDays(monday, 1)}, ${addDays(monday, 8)}`);
  await page.goto(`${HUB_PATH}/week?week=${monday}`);
  // "All days, begin on: … Mon 24", which stands in the menu of the holidays.
  await page.evaluate(() => {
    const all = [...document.querySelectorAll('button')];
    all.find((b) => /All days, begin on/.test(b.closest('[role=group],fieldset,div')?.textContent ?? '') && b.textContent?.trim().startsWith('Mon '))!.click();
  });
  await expect(status()).toContainText('moved to');
  expect((await meta(lesson)).skips).toBe(`${addDays(monday, 8)}, ${addDays(monday, 15)}`);
  await undo();
  // (The message before says "is back" as well.)
  await expect.poll(async () => (await meta(lesson)).skips).toBe(`${addDays(monday, 1)}, ${addDays(monday, 8)}`);
  await hub.admin.postForm(`/v1/group/delete?Id=${lesson}`, {});
  const about = await (await hub.admin.get('/v1/groups', { name: 'School holidays' })).json();
  for (const row of about.groups ?? about) if (row.Meta?.date === monday) await hub.admin.postForm(`/v1/group/delete?Id=${row.ID}`, {});
});

test('who takes a child changes a week at a time, and one week goes to somebody else', async () => {
  let monday = addDays(seeded!.today, 7);
  while (new Date(`${monday}T00:00:00Z`).getUTCDay() !== 1) monday = addDays(monday, -1);
  const run = await createGroup(hub.admin, { name: 'Bus to school', categoryId: tax!.groups.event, ownerId: seeded!.ids.theo, meta: { date: addDays(monday, -7), time: '07:30', repeats: 'weekdays', with: 'in turns with Jonas, Mira' } });
  const meta = async () => (await (await hub.admin.get('/v1/group', { id: run })).json()).Meta;
  await page.goto(HUB_PATH);
  await box().fill('Bus to school: Jonas and Mira take turns, a week each');
  await expect(says()).toContainText('Jonas and Mira in turns, a week each');
  await box().press('Enter');
  await expect(status()).toContainText('a week each');
  expect((await meta()).turns_by).toBe('week');
  // Helga has all five days of next week in one step.
  await box().fill('Helga does the bus to school next week');
  await expect(says()).toContainText('Helga does “Bus to school”');
  await box().press('Enter');
  await expect(status()).toContainText('with Helga');
  expect((await meta()).skips.split(', ')).toHaveLength(5);
  await page.goto(`${HUB_PATH}/week?week=${monday}`);
  await expect(page.locator('main')).toContainText('Helga');
  await page.goto(HUB_PATH);
  await box().fill('Bus to school: Jonas and Mira take turns');
  await expect(says()).not.toContainText('a week each');
  await box().fill('');
  const all = await (await hub.admin.get('/v1/groups', { name: 'Bus to school' })).json();
  for (const row of all.groups ?? all) await hub.admin.postForm(`/v1/group/delete?Id=${row.ID}`, {});
});

test('who does it when somebody cannot is one tap, and the list of a week of shifts stays with the shifts', async () => {
  const today = seeded!.today;
  const on = addDays(today, 9);
  const day = new Date(`${on}T00:00:00Z`).toLocaleDateString('en-GB', { day: 'numeric', month: 'long', timeZone: 'UTC' });
  const lamp = await createNote(hub.admin, { name: 'Dust the lamps', noteTypeId: tax!.notes.todo, ownerId: seeded!.ids.jonas, meta: { status: 'open', due: addDays(today, 2), repeats: 'weekly' } });
  await page.goto(HUB_PATH);
  await box().fill(`Jonas can't dust the lamps on ${day}`);
  await expect(says()).toContainText("who does it, when Jonas can't?");
  await ask().getByRole('button', { name: 'Mira', exact: true }).click();
  await expect(status()).toContainText('Dust the lamps');
  expect((await (await hub.admin.get('/v1/note', { id: lamp })).json()).Meta.skips).toBe(on);
  const events = await (await hub.admin.get('/v1/groups', { name: 'dust the lamps' })).json();
  expect((events.groups ?? events).length).toBe(0);
  // The message about the shifts may be long gone.
  const shift = await createGroup(hub.admin, { name: 'Jonas late shift', categoryId: tax!.groups.event, ownerId: seeded!.ids.jonas, meta: { date: addDays(today, 14), ends_on: addDays(today, 18), time: '14:00' } });
  await page.goto(HUB_PATH);
  await page.locator('#coming-up li', { hasText: 'Jonas late shift' }).first().getByRole('link', { name: 'Skip or give away what Jonas has then' }).click();
  const list = page.locator(`#away-${shift}`);
  await expect(list).toContainText('Dust the lamps');
  await list.getByRole('combobox', { name: /Dust the lamps/ }).selectOption({ label: 'Mira' });
  await list.getByRole('button', { name: 'Save' }).click();
  await expect(page.locator('main')).toContainText('given away');
  const all = await (await hub.admin.get('/v1/notes', { name: 'Dust the lamps' })).json();
  for (const row of all.notes ?? all) await hub.admin.postForm(`/v1/note/delete?Id=${row.ID}`, {});
  await hub.admin.postForm(`/v1/group/delete?Id=${shift}`, {});
});

test('turns end where one of them gets the chore, its own page leads to its menu, and daily chores are one line tomorrow', async () => {
  const today = seeded!.today;
  const made: number[] = [];
  const chore = async (name: string, meta: object) => {
    const id = await createNote(hub.admin, { name, noteTypeId: tax!.notes.todo, ownerId: seeded!.ids.mira, meta: { status: 'open', due: today, ...meta } });
    made.push(id);
    return id;
  };
  const rugs = await chore('Beat the rugs', { due: addDays(today, 3), repeats: 'weekly', with: 'in turns with Jonas' });
  for (const name of ['Feed the guinea pig', 'Air the attic', 'Wipe the hob']) await chore(name, { repeats: 'daily' });
  await page.goto(HUB_PATH);
  const daily = page.locator('#daily-tomorrow');
  await expect(daily.locator('summary').first()).toContainText('Every day:');
  await expect(daily.getByRole('link', { name: 'Wipe the hob' })).toBeHidden();
  await daily.locator('summary').first().click();
  await expect(daily.getByRole('link', { name: 'Wipe the hob' })).toBeVisible();
  await expect(page.locator('[data-day="today"]').getByRole('link', { name: 'Wipe the hob' })).toBeVisible();
  expect((await new AxeBuilder({ page }).include('#today').analyze()).violations).toEqual([]);
  // From its own page to its menu, on its day.
  await page.goto(`/note?id=${rugs}`);
  await page.getByRole('link', { name: 'Skip, move or pause it' }).click();
  const panel = page.locator('details.fh-pop[open]');
  await expect(panel).toHaveCount(1);
  await expect(panel.locator('summary').first()).toBeFocused();
  await panel.getByText('Change the turns', { exact: true }).first().click();
  await panel.getByRole('group', { name: 'No more turns, only' }).getByRole('button', { name: /^Mira/ }).click();
  await expect(status()).toContainText('Beat the rugs');
  expect((await (await hub.admin.get('/v1/note', { id: rugs })).json()).Meta.with).toBeUndefined();
  for (const id of made) await hub.admin.postForm(`/v1/note/delete?Id=${id}`, {});
});

test('a chore of every day keeps the weekdays that are ticked, and a change in unknown words is asked about', async () => {
  const today = seeded!.today;
  const note = async () => (await (await hub.admin.get('/v1/notes?name=Polish%20the%20lamps', {})).json()) as { ID: number; Meta: { due: string; repeats: string } }[];
  await createNote(hub.admin, { name: 'Polish the lamps', noteTypeId: tax!.notes.todo, ownerId: seeded!.ids.lena, meta: { status: 'open', due: today, repeats: 'daily' } });
  await page.goto(HUB_PATH);
  const row = page.locator('[data-day="today"] li.fh-item', { hasText: 'Polish the lamps' }).first();
  await row.locator('.fh-pop summary').first().click();
  await row.getByText('Time, who or how often', { exact: true }).click();
  const days = row.getByRole('group', { name: 'On which days?' });
  await expect(days).toBeHidden();
  await row.getByLabel('Repeats').selectOption('weekly');
  await expect(days.getByRole('checkbox')).toHaveCount(7);
  expect((await new AxeBuilder({ page }).include('details.fh-pop[open]').analyze()).violations).toEqual([]);
  await days.getByText('Sat', { exact: true }).click();
  await days.getByText('Sun', { exact: true }).click();
  await row.getByRole('button', { name: 'Save from now on' }).click();
  await expect(status()).toContainText('only on Sat and Sun from now on');
  const both = await note();
  expect(both.map((one) => [new Date(`${one.Meta.due}T00:00`).getDay(), one.Meta.repeats].join(' ')).sort()).toEqual(['0 weekly', '6 weekly']);
  await undo();
  await expect(status()).toContainText('Undone');
  expect((await note()).map((one) => one.Meta.repeats)).toEqual(['daily']);
  // The box knows it, whatever is said about it.
  await box().fill('polish the lamps less often');
  await expect(says()).toContainText('is there already, next on');
  await expect(ask()).toContainText('Make a new entry');
  // What was read says nothing about a line that could not be.
  await page.route('**/api/parse', (route) => route.fulfill({ status: 500, body: '{}' }));
  await box().fill('polish the lamps on some other day');
  await expect(ask()).toBeHidden();
  await page.unroute('**/api/parse');
  await box().fill('');
  for (const one of await note()) await hub.admin.postForm(`/v1/note/delete?Id=${one.ID}`, {});
});

test('turns taken over for somebody away stand on their days, and one tick is for what was late before as well', async () => {
  const today = seeded!.today;
  const { mira, lena, theo } = seeded!.ids as Record<string, number>;
  // A week in which nothing else is.
  const from = addDays(today, 84 - ((new Date(`${today}T00:00`).getDay() + 6) % 7));
  const lunch = await createGroup(hub.admin, { name: 'Lunch duty', categoryId: tax!.groups.event, ownerId: theo, meta: { date: from, time: '12:15', repeats: 'weekdays', with: 'in turns with Mira, Jonas', skips: addDays(from, 1) } });
  const stand = await createGroup(hub.admin, { name: 'Lunch duty', categoryId: tax!.groups.event, ownerId: theo, meta: { date: addDays(from, 1), time: '12:15', repeats: 'weekdays', repeats_until: addDays(from, 1), with: 'Mira', round_of: lunch } });
  await page.goto(`${HUB_PATH}/week?week=${from}`);
  await expect(page.locator('li.fh-item', { hasText: 'Lunch duty' }).filter({ hasText: 'instead of' }).first()).toBeAttached();
  await expect(page.locator('#week-every').filter({ hasText: 'Lunch duty' })).toHaveCount(0);
  for (const id of [stand, lunch]) await hub.admin.postForm(`/v1/group/delete?Id=${id}`, {});
  const late = await createNote(hub.admin, { name: 'Mist the orchids', noteTypeId: tax!.notes.todo, ownerId: lena, meta: { status: 'open', due: addDays(today, -7), repeats: 'weekly', skips: today } });
  const does = await createNote(hub.admin, { name: 'Mist the orchids', noteTypeId: tax!.notes.todo, ownerId: mira, meta: { status: 'open', due: today, round_of: late } });
  await page.goto(HUB_PATH);
  const row = page.locator('[data-day="today"] li.fh-item', { hasText: 'Mist the orchids' });
  await expect(row).toHaveCount(1);
  await expect(row).toContainText('not ticked since');
  await row.getByRole('button', { name: /^Done|Mark/ }).first().click();
  await expect(status()).toContainText('Mist the orchids');
  // It stands with what is done, and the late one waits for its next day.
  await expect(page.locator('#done-today li', { hasText: 'Mist the orchids' })).toHaveCount(1);
  await expect(row).toHaveCount(1);
  expect((await (await hub.admin.get('/v1/note', { id: late })).json()).Meta.due > today).toBe(true);
  for (const id of [does, late]) await hub.admin.postForm(`/v1/note/delete?Id=${id}`, {});
});

test('a time that was changed can end the series, and a week of repeating shifts has its list', async () => {
  const today = seeded!.today;
  const { mira, lena } = seeded!.ids as Record<string, number>;
  const from = addDays(today, 91 - ((new Date(`${today}T00:00`).getDay() + 6) % 7));
  const lesson = await createGroup(hub.admin, { name: 'Marimba', categoryId: tax!.groups.event, ownerId: lena, meta: { date: addDays(from, -6), time: '18:00', repeats: 'weekly', with: 'Mira', skips: addDays(from, 1) } });
  const once = await createGroup(hub.admin, { name: 'Marimba', categoryId: tax!.groups.event, ownerId: lena, meta: { date: addDays(from, 1), time: '18:15', with: 'Mira', round: addDays(from, 1), round_of: lesson, usual: 'Tue 18:00' } });
  const shift = await createGroup(hub.admin, { name: 'Mira late shift', categoryId: tax!.groups.event, ownerId: mira, meta: { date: from, ends_on: addDays(from, 4), time: '13:30', kind: 'shift', repeats: 'three_weekly' } });
  await page.goto(`${HUB_PATH}/week?week=${from}`);
  const row = page.locator('li.fh-item').filter({ has: page.getByRole('link', { name: 'Marimba', exact: true }) }).first();
  await row.locator('summary', { hasText: '⋯' }).click();
  await row.locator('summary', { hasText: 'Stop or remove' }).click();
  await row.getByRole('button', { name: /^Stop after this one/ }).click();
  await expect(status()).toContainText('the last one');
  expect((await (await hub.admin.get('/v1/group', { id: lesson })).json()).Meta.repeats_until).toBe(addDays(from, 1));

  const harp = await createGroup(hub.admin, { name: 'Harp', categoryId: tax!.groups.event, ownerId: lena, meta: { date: addDays(from, -4), time: '17:00', repeats: 'weekly', with: 'Mira' } });
  await page.goto(`${HUB_PATH}/week?week=${from}`);
  await page.locator('.fh-away').getByRole('button', { name: /Skip or give away what Mira has then/ }).click();
  await expect(page).toHaveURL(/skip=\d+/);
  await expect(page.locator('.fh-away', { hasText: 'Mira late shift' })).toContainText('Harp');
  const apart = Number(new URL(page.url()).searchParams.get('skip'));
  expect((await (await hub.admin.get('/v1/group', { id: apart })).json()).Meta.ends_on).toBe(addDays(from, 4));
  // When it was done last stands in the panel of a chore.
  const filter = await createNote(hub.admin, { name: 'Rinse the fish filter', noteTypeId: tax!.notes.todo, ownerId: mira, meta: { status: 'open', due: today, repeats: 'monthly', done_on: addDays(today, -31), done_by: 'Lena Example' } });
  await page.goto(HUB_PATH);
  const chore = page.locator('[data-day="today"] li.fh-item', { hasText: 'Rinse the fish filter' });
  await chore.locator('summary', { hasText: '⋯' }).click();
  await expect(chore).toContainText(/Last done .*, Lena\./);
  await hub.admin.postForm(`/v1/note/delete?Id=${filter}`, {});
  for (const id of [apart, shift, once, lesson, harp]) await hub.admin.postForm(`/v1/group/delete?Id=${id}`, {});
});

test('one time of a lesson has another place, a change from now on goes back, and an illness lasts longer', async () => {
  const today = seeded!.today;
  const { lena } = seeded!.ids as Record<string, number>;
  const from = addDays(today, 98 - ((new Date(`${today}T00:00`).getDay() + 6) % 7));
  const lesson = await createGroup(hub.admin, { name: 'Bouldering', categoryId: tax!.groups.event, ownerId: lena, meta: { date: addDays(from, -6), time: '17:00', repeats: 'weekly', with: 'Mira' } });
  const meta = async (id: number) => (await (await hub.admin.get('/v1/group', { id })).json()).Meta;
  const row = page.locator('li.fh-item').filter({ has: page.getByRole('link', { name: 'Bouldering', exact: true }) }).first();
  const open = async () => {
    await page.goto(`${HUB_PATH}/week?week=${from}`);
    await row.locator('summary', { hasText: '⋯' }).click();
  };
  await open();
  await row.locator('summary', { hasText: /^Time, who or how often/ }).click();
  await row.locator('.fh-about > summary', { hasText: 'Other weekdays' }).click();
  await row.getByLabel('Where').fill('Boulder Barn');
  const once = row.getByRole('button', { name: /^Save this time/ });
  await expect(once).toBeVisible();
  await once.click();
  await expect(status()).toContainText('At Boulder Barn.');
  expect((await meta(lesson)).location).toBeUndefined();
  await undo();

  // From now on, and back once its message is gone.
  await open();
  await row.locator('summary', { hasText: /^Time, who or how often/ }).click();
  await row.locator('[name=time]').fill('18:00');
  await row.getByRole('button', { name: /^Save from now on/ }).click();
  await expect(status()).toContainText('now at 18:00, from');
  await open();
  await expect(row).toContainText('now at 18:00');
  expect((await new AxeBuilder({ page }).include('.fh-pop__body').analyze()).violations).toEqual([]);
  await row.getByRole('button', { name: /^Back to how it was/ }).click();
  await expect(status()).toContainText('Bouldering: as it was before.');
  expect((await meta(lesson)).time).toBe('17:00');
  await hub.admin.postForm(`/v1/group/delete?Id=${lesson}`, {});

  const ill = await createGroup(hub.admin, { name: 'Lena sick', categoryId: tax!.groups.event, ownerId: lena, meta: { date: today } });
  await page.goto(HUB_PATH);
  await box().fill(`Lena sick until ${addDays(today, 2)}`);
  await expect(says()).toContainText('instead of only');
  await box().press('Enter');
  await expect(status()).toContainText('until');
  expect((await meta(ill)).ends_on).toBe(addDays(today, 2));
  await hub.admin.postForm(`/v1/group/delete?Id=${ill}`, {});
});

test('after a bad stretch the late chores are let go at once, and a missed collection is ticked for its own day', async () => {
  const today = seeded!.today;
  const made: number[] = [];
  const chore = async (name: string, meta: object) => made.push(await createNote(hub.admin, { name, noteTypeId: tax!.notes.todo, ownerId: seeded!.ids.jonas, meta: { status: 'open', ...meta } }));
  for (let i = 1; i < 8; i++) await chore(`Neglected job ${i}`, { due: addDays(today, -9 - i), repeats: 'weekly' });
  await chore('Glass recycling out', { due: addDays(today, -3), repeats: 'biweekly' });
  await page.goto(HUB_PATH);
  const fresh = page.locator('.fh-fresh');
  await expect(fresh).toContainText(/\d+ chores that repeat are late/);
  expect((await new AxeBuilder({ page }).include('.fh-fresh').analyze()).violations).toEqual([]);
  await fresh.getByRole('button', { name: 'Let them go until their next day' }).click();
  await expect(status()).toContainText('Each comes again on its next day');
  await expect(fresh).toHaveCount(0);
  await undo();
  await expect(fresh).toHaveCount(1);
  // Not ticked three days ago, and the next one is eleven days off.
  const glass = page.locator('#coming-up li', { hasText: 'Glass recycling out' }).first();
  await expect(glass).toContainText('not ticked last');
  await glass.locator('.fh-tick').first().click();
  await expect(status()).toContainText('Glass recycling out: done on');
  await expect(page.locator('#fh-toast').getByRole('button', { name: /is done too$/ })).toBeVisible();
  const { Meta } = await (await hub.admin.get('/v1/note', { id: made[7] })).json();
  expect([Meta.done_on, Meta.due]).toEqual([addDays(today, -3), addDays(today, 11)]);
  for (const id of made) await hub.admin.postForm(`/v1/note/delete?Id=${id}`, {});
});
