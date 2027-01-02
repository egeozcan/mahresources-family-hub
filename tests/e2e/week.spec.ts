/**
 * The Week page against a real server, in Mira's household: adding to a day,
 * putting an undated to-do on a day, the dinners and their undo, what is left
 * and done, the shopping checklist, and the page at both of her screen sizes.
 */
import { test, expect, Page, Locator, BrowserContext } from '@playwright/test';
import AxeBuilder from '@axe-core/playwright';
import { startHub, listAll, Hub } from '../fixtures/hub';
import { prepare, signedIn, addDays, isoDay, HUB_PATH, Tax } from '../fixtures/hub-data';
import { createGroup, createNote } from '../fixtures/seed';
import { seedMira } from '../fixtures/mira';

const WEEK = `${HUB_PATH}/week`;
let hub: Hub;
let tax: Tax | undefined;
let ids: Record<string, number>;
let context: BrowserContext;
let page: Page;
let today: string;
let monday: string; // of the coming week: every day of it is still ahead
const errors: string[] = [];

test.describe.configure({ mode: 'serial' });

test.beforeAll(async ({ browser }) => {
  hub = await startHub();
  tax = await prepare(hub);
  if (!tax) return;
  ({ ids } = await seedMira(hub, tax));
  today = isoDay(new Date());
  monday = addDays(today, 7 - ((new Date(`${today}T00:00:00Z`).getUTCDay() + 6) % 7));
  await createNote(hub.admin, { name: 'Soup <img src=x onerror=alert(1)> "best"', noteTypeId: tax.notes.recipe, description: '- 1 <b>leek</b>' });
  context = await signedIn(browser, hub, hub.editor);
  page = await context.newPage();
  page.on('pageerror', (e) => errors.push(e.message));
});

test.afterAll(async () => {
  await context?.close();
  await hub?.stop();
});

test.beforeEach(() => {
  test.skip(!tax, 'this binary lacks the host APIs the hub needs');
});

const status = () => page.locator('#fh-status');
const undo = async () => {
  await page.locator('#fh-undo').click();
  await expect(page.locator('#fh-undo')).toBeHidden();
};
const col = (date: string) => page.locator(`.fh-week__col[data-date="${date}"]`);
const dinner = (date: string) => col(date).locator('.fh-dinner__dish');
const plans = async () => (await listAll(hub.admin, '/v1/notes')).filter((n) => n.NoteTypeId === tax!.notes.week_plan || n.noteTypeId === tax!.notes.week_plan);

const plan = async (args: Record<string, unknown>, client = hub.editor) => {
  expect((await client.postJSON('/v1/plugins/family-hub/api/do', { op: 'dinners', ...args })).ok()).toBe(true);
};

// Before the others: they share one hub, and with some fifty series left in it a week a year ahead takes its time to draw.
test('the day chosen for a daily chore goes for all of its menu, and who fetches a child stands on the days that do not work out', async () => {
  const at = (n: number) => addDays(monday, 392 + n);
  const short = (iso: string) => new Date(`${iso}T00:00`).toLocaleDateString('en-GB', { weekday: 'short', day: 'numeric', month: 'short' }).replace(',', '');
  const hens = await createNote(hub.admin, { name: 'Feed the hens', noteTypeId: tax!.notes.todo, ownerId: ids.lena, meta: { status: 'open', due: at(0), repeats: 'daily' } });
  const run = await createGroup(hub.admin, { name: 'Pick up Theo from Zumba', categoryId: tax!.groups.event, ownerId: ids.theo, meta: { date: at(0), time: '15:00', repeats: 'weekdays', with: 'Jonas' } });
  const away = await createGroup(hub.admin, { name: 'Jonas away', categoryId: tax!.groups.event, ownerId: ids.jonas, meta: { date: at(1), ends_on: at(3) } });
  await page.goto(`${WEEK}?week=${at(0)}`);
  // Said once for Monday and Friday, and the line points to the others.
  await expect(page.locator('.fh-week__daily')).toContainText(/Pick up Theo from Zumba.*but see Tue, Wed, Thu/);
  await expect(page.locator(`#day-${at(2)}`)).toBeAttached();
  const runs = page.locator('.fh-item').filter({ has: page.getByRole('link', { name: 'Pick up Theo from Zumba' }) });
  await expect(runs).toHaveCount(6);
  await expect(runs.filter({ hasText: 'Jonas leaves that day' })).toHaveCount(2);
  await expect(runs.filter({ hasText: 'Jonas away that day' })).toHaveCount(2);
  await expect(runs.filter({ hasText: 'Jonas is back that day' })).toHaveCount(2);

  const open = async () => {
    await page.getByLabel('Change: Feed the hens').first().click();
    return page.locator('.fh-pop[open]');
  };
  let pop = await open();
  await unfold(pop);
  await expect(pop.getByRole('button', { name: `Only ${short(at(0))}` })).toBeVisible();
  await pop.getByRole('radio').nth(3).check();
  await expect(pop.getByLabel('Day', { exact: true })).toHaveValue(at(3));
  await unfold(pop);
  await pop.getByLabel('Who', { exact: true }).selectOption({ label: 'Mira' });
  await pop.getByRole('button', { name: `Only ${short(at(3))}` }).click();
  await expect(status()).toContainText(short(at(3)));
  const meta = async () => (await (await hub.admin.get('/v1/note', { id: hens })).json()).Meta;
  expect((await meta()).skips).toBe(at(3));
  await undo();
  pop = await open();
  await pop.getByRole('radio').nth(2).check();
  await pop.getByText('Pause until …').click();
  await pop.getByRole('button', { name: `1 week, until ${short(at(9))}` }).click();
  await expect.poll(async () => String((await meta()).called_off).split(', ').slice(0, 1).concat(String((await meta()).called_off).split(', ').slice(-1))).toEqual([at(2), at(8)]);
  await undo();
  pop = await open();
  await pop.getByRole('radio').nth(4).check();
  await pop.getByText('Stop or remove').click();
  await pop.getByRole('button', { name: new RegExp(`^Stop after ${short(at(4))}( \\d{4})?: Feed the hens$`) }).click();
  await expect.poll(async () => (await meta()).repeats_until).toBe(at(4));
  expect(errors).toEqual([]);
  for (const id of [run, away]) await hub.admin.postForm(`/v1/group/delete?Id=${id}`, {});
  await hub.admin.postForm(`/v1/note/delete?Id=${hens}`, {});
});

test('what is overdue and no to-do stands above the week, with what clears it', async () => {
  await page.goto(`${HUB_PATH}/week`);
  const late = page.locator('#late');
  // One line with a count, so that the days begin on the first screen.
  await expect(late.locator('summary').first()).toContainText('Overdue');
  await expect(late.getByRole('listitem').first()).toBeHidden();
  await late.locator('summary').first().click();
  await expect(late.getByRole('listitem')).toHaveCount(2);
  await expect(late).toContainText('Family Car');
  await late.getByRole('button', { name: "Done: Theo's Paediatrician check-up" }).click();
  await expect(page.locator('#fh-status')).toContainText('Follow-up done.');
  await expect(late.getByRole('listitem')).toHaveCount(1);
  await page.getByRole('button', { name: 'Undo' }).click();
  await expect(late.getByRole('listitem')).toHaveCount(2);
  await page.goto(`${HUB_PATH}/week?week=${addDays(today, -7)}`);
  await expect(late).toHaveCount(0);
});

test('a round that is called off stays in sight, and can be put back', async () => {
  const next = `${HUB_PATH}/week?week=${addDays(today, 7)}`;
  await page.goto(next);
  const climbing = page.locator('#week .fh-week__col li', { hasText: 'Climbing' }).filter({ has: page.locator('.fh-clock') });
  await climbing.locator('summary.fh-dots').click();
  await climbing.getByRole('button', { name: /^Skip it this time/ }).click();
  const off = page.locator('#week .fh-item--off', { hasText: 'Climbing' });
  await expect(off).toContainText('not this time');
  await off.getByRole('button', { name: 'Put back: Climbing' }).click();
  await expect(page.locator('#fh-status')).toContainText('Climbing: back on');
  await expect(off).toHaveCount(0);
  await expect(climbing).toHaveCount(1);
});

/** What is about the series and seldom asked for: last day, weekdays, school holidays, name. */
// The form of what repeats is folded until it is wanted.
const unfold = async (pop: Locator) => {
  const fold = pop.locator('.fh-change:not([open]) > summary').first();
  if (await fold.isVisible()) await fold.click();
};
const everyTime = async (pop: Locator) => {
  await unfold(pop);
  await pop.locator('.fh-change .fh-about > summary').first().click();
};

async function openPop(name: string) {
  await page.locator(`summary[aria-label="${name}"]`).click();
  return page.locator('.fh-pop[open]');
}

test('the week lists each day by person, and the strip leads there', async () => {
  await page.goto(HUB_PATH);
  await page.locator('.fh-strip').getByRole('link', { name: 'Week' }).click();
  await expect(page.locator('#week > h2')).toContainText('This week');
  await expect(page.locator('.fh-week__col')).toHaveCount(7);
  await expect(col(today)).toContainText('Sign the school form');
  await expect(col(today)).toContainText('3 days late');
  const mira = col(today).locator('.fh-who', { has: page.locator('h4', { hasText: 'Mira' }) });
  await expect(mira).toContainText('Sign the school form');
  await expect(page.getByRole('navigation', { name: 'Choose a week' })).toContainText(/Next week|Plan next week/);
});

test('any day opens its week, and nonsense opens this one', async () => {
  await page.goto(`${WEEK}?week=${addDays(monday, 3)}`);
  await expect(page.locator('#week > h2')).toContainText('Next week');
  await expect(col(monday)).toHaveCount(1);
  await page.goto(`${WEEK}?week=2026-99-99`);
  await expect(page.locator('#week > h2')).toContainText('This week');
});

test('Add puts an entry on that very day, for that person, and Undo removes it', async () => {
  await page.goto(`${WEEK}?week=${monday}`);
  const thursday = addDays(monday, 3);
  const label = await col(thursday).locator('.fh-week__add summary').getAttribute('aria-label');
  let pop = await openPop(label!);
  await pop.getByLabel(/What happens on/).fill('Bake the cake before Friday');
  await pop.getByLabel('Who').selectOption({ label: 'Jonas' });
  await pop.getByRole('button', { name: 'Add' }).click();
  await expect(status()).toContainText(/To-do “[^”]*” added for Jonas/);
  const row = col(thursday).locator('.fh-who', { hasText: 'Jonas' }).getByRole('link', { name: 'Bake the cake before Friday' });
  await expect(row).toBeVisible();
  await undo();
  await expect(row).toHaveCount(0);

  pop = await openPop(label!);
  await pop.getByLabel(/What happens on/).fill('Swimming 17:00');
  await pop.getByRole('button', { name: 'Add' }).click();
  await expect(status()).toContainText(/Event “[^”]*” added/);
  await expect(col(thursday)).toContainText('17:00');
});

test('Add on a day reads the line as the capture box does', async () => {
  const add = page.locator('.fh-week__add:visible').last();
  await add.locator('summary').click();
  await add.getByRole('textbox').first().fill('Lena judo 16-17:30');
  await expect(add.getByRole('radio', { name: 'Event' })).toBeChecked();
  await expect(add.getByLabel('Time')).toHaveValue('16:00');
  await expect(add.getByLabel('Who')).toHaveValue(String(ids.lena));
  // What she chose by hand stays.
  await add.getByRole('radio', { name: 'To-do' }).check();
  await add.getByRole('textbox').first().fill('Lena judo form 16:30');
  await expect(add.getByLabel('Time')).toHaveValue('16:30');
  await expect(add.getByRole('radio', { name: 'To-do' })).toBeChecked();
  await add.getByRole('button', { name: 'Add', exact: true }).click();
  await expect(page.locator('#fh-status')).toContainText(/To-do “[^”]*” added/);
  await page.getByRole('button', { name: 'Undo' }).click();
});

test('a click into an empty cell adds for that day and that person, beside what is there', async () => {
  await page.setViewportSize({ width: 1280, height: 900 });
  await page.goto(`${WEEK}?week=${addDays(monday, 7)}`);
  const day = col(addDays(monday, 8));
  const place = () => day.evaluate((el) => (el.querySelector('.fh-week__add') as HTMLElement).offsetTop - (el as HTMLElement).offsetTop);
  const before = await place();
  await day.locator(`.fh-week__plus[data-who="${ids.jonas}"]`).click();
  const panel = page.locator('.fh-pop[open]');
  await expect(panel.getByLabel('Who')).toHaveValue(String(ids.jonas));
  // What that person has on the other days stays in view, and "Add" where it was.
  await expect.poll(() => panel.locator('.fh-pop__body').evaluate((el, who) => {
    const [box, cell] = [el, el.closest('.fh-week__col')!.querySelector(`.fh-week__plus[data-who="${who}"]`)!].map((one) => one.getBoundingClientRect());
    return box.top >= cell.bottom - 1 || box.bottom <= cell.top + 1;
  }, ids.jonas)).toBe(true);
  expect(await place()).toBe(before);
  await expect(panel).toContainText(/choir every Tuesday 19:00/);
  await expect(panel.getByRole('textbox').first()).toBeFocused();
  await page.keyboard.type('fix the bike');
  await page.keyboard.press('Enter');
  await expect(status()).toContainText(/To-do “[^”]*” added for Jonas/);
  await expect(day.locator('.fh-who').filter({ has: page.locator('.fh-who__name', { hasText: 'Jonas' }) })).toContainText('fix the bike');
  await undo();
});

test('an undated to-do gets a day in two taps, and Undo takes it off again', async () => {
  await page.goto(`${WEEK}?week=${monday}`);
  const pop = await openPop('Put on a day: Sort the cellar');
  await pop.getByRole('group', { name: 'Move to' }).getByRole('button').nth(2).click();
  await expect(col(addDays(monday, 2))).toContainText('Sort the cellar');
  await expect(page.locator('#tray')).not.toContainText('Sort the cellar');
  await undo();
  await expect(page.locator('#tray')).toContainText('Sort the cellar');
});

test('ticking and moving work in the grid', async () => {
  await page.goto(WEEK);
  await col(today).getByRole('button', { name: 'Done: Sign the school form' }).click();
  await expect(status()).toHaveText('Done: Sign the school form.');
  // What is done stays on its day.
  const done = page.locator('#week .fh-item--ticked', { hasText: 'Sign the school form' });
  await expect(done).toHaveCount(1);
  await undo();
  await expect(done).toHaveCount(0);
  await expect(col(today)).toContainText('Sign the school form');
  const pop = await openPop('Change: Sign the school form');
  await pop.getByRole('button', { name: 'Tomorrow: Sign the school form' }).click();
  await expect(status()).toContainText('moved to');
  await undo();
});

test('one night of three shifts is swapped by itself', async () => {
  const [first, second, third] = [3, 4, 5].map((n) => addDays(today, n));
  const swapped = addDays(today, 6);
  await page.goto(`${WEEK}?week=${second}`);
  const shifts = (date: string) => col(date).locator('li', { hasText: 'Night shifts' });
  await shifts(second).getByLabel('Change: Night shifts').click();
  const panel = page.locator('.fh-pop[open]');
  await expect(panel.getByRole('button', { name: 'Save all days' })).toBeVisible();
  await expect(panel.getByLabel('Day', { exact: true })).toHaveValue(second);
  await panel.getByLabel('Day', { exact: true }).fill(swapped);
  await panel.getByRole('button', { name: 'Save this day' }).click();
  await expect(status()).toContainText('Night shifts: this day on');
  const nights = async () => (await listAll(hub.admin, '/v1/groups')).filter((g) => (g.Name ?? g.name) === 'Night shifts')
    .map((g) => (g.Meta ?? g.meta).date).sort();
  expect(await nights()).toEqual([first, third, swapped]);
  await undo();
  expect(await nights()).toEqual([first]);
});

test('what is done every day stands once above the week, with its tick', async () => {
  await page.goto(WEEK);
  const daily = page.locator('.fh-week__daily');
  await expect(daily).toContainText('Clean the litter box');
  await expect(page.locator('.fh-week')).not.toContainText('Clean the litter box');
  await daily.getByRole('button', { name: 'Done: Clean the litter box' }).click();
  await expect(status()).toContainText('Done: Clean the litter box');
  await expect(daily.getByRole('button', { name: 'Done: Clean the litter box' })).toHaveCount(0);
  await undo();
  await expect(daily.getByRole('button', { name: 'Done: Clean the litter box' })).toBeVisible();
});

test('one time that differs can become the rule', async () => {
  // Climbing is on the weekday of tomorrow.
  const day = addDays(today, 8);
  const short = new Date(`${day}T00:00:00Z`).toLocaleDateString('en-GB', { weekday: 'short', timeZone: 'UTC' });
  await page.goto(`${WEEK}?week=${addDays(day, 7)}`);
  const line = page.locator(`#week [data-date="${addDays(day, 7)}"] li`, { has: page.getByRole('link', { name: 'Climbing', exact: true }) });
  await line.getByLabel('Change: Climbing', { exact: true }).click();
  await unfold(line);
  await line.getByLabel('Time', { exact: true }).fill('16:15');
  await line.getByRole('button', { name: 'Save this time' }).click();
  await expect(line).toContainText(`usually ${short} 17:00`);
  await line.getByLabel('Change: Climbing', { exact: true }).click();
  await line.getByRole('button', { name: /^Like this from now on/ }).click();
  await expect(status()).toContainText('now at 16:15');
  await expect(status()).not.toContainText('At that time');
  await expect(line).toContainText(`every ${short}`);
  await expect(line).toHaveCount(1);
  await undo();
  await expect(line).toContainText(`usually ${short} 17:00`);
  await line.getByLabel('Change: Climbing', { exact: true }).click();
  await line.getByRole('button', { name: /^Skip it this time/ }).click();
  await expect(status()).toContainText('Climbing: not on');
  await expect(line).toHaveCount(0);
});

test('bins ticked ahead on Today are done on the Week page too', async () => {
  await page.goto(HUB_PATH);
  await page.locator('#today').getByRole('button', { name: 'Done: Bins out: Our Flat' }).click();
  await expect(page.locator('#fh-status')).toContainText('Done: Bins out: Our Flat. Next time');
  const on = addDays(today, 1);
  await page.goto(`${WEEK}?week=${on}`);
  await expect(page.locator(`#week [data-date="${on}"] li`, { hasText: 'Bins out: Our Flat' })).toHaveCount(1);
  await expect(page.locator(`#week [data-date="${on}"] li.fh-item--ticked`, { hasText: 'Bins out: Our Flat' })).toHaveCount(1);
  await page.goto(`${WEEK}?week=${addDays(on, 7)}`);
  await expect(page.locator(`#week [data-date="${addDays(on, 7)}"] li`, { hasText: 'Bins out: Our Flat' })).toHaveCount(1);
  await page.goto(HUB_PATH);
  await page.getByText(/^Done today/).click();
  await expect(page.locator('#done-today')).toContainText('Bins out: Our Flat');
});

test('the four weeks after hold what is dated, without what comes every week', async () => {
  await page.goto(WEEK);
  const later = page.locator('#later');
  await later.locator('summary').first().click();
  await expect(later.locator('li').first()).toBeVisible();
  await expect(later).not.toContainText('Climbing kit');
  await expect(later.getByRole('link', { name: /12 months/ })).toBeVisible();
});

test('the dinners of a week are saved together in one note', async () => {
  await page.goto(`${WEEK}?week=${monday}`);
  const form = page.locator('#plan-form');
  // Each day saves itself, while she types on without waiting for it.
  await page.route('**/api/do', async (route) => {
    await new Promise((r) => setTimeout(r, 300));
    await route.continue();
  });
  await form.getByLabel('Monday').click();
  for (const dish of ['lentil soup', 'Potato pancakes', 'Fish fingers']) {
    await page.keyboard.type(dish, { delay: 15 });
    await page.keyboard.press('Tab');
  }
  await expect(form.getByLabel('Thursday')).toBeFocused();
  await expect(status()).toHaveText(/^Dinner on Wed .*: Fish fingers\. No recipe yet\.$/);
  await expect(form.getByLabel('Monday')).toHaveValue('Lentil soup');
  await expect(form.getByLabel('Tuesday')).toHaveValue('Potato pancakes');
  await page.unroute('**/api/do');
  await expect(dinner(monday).getByRole('link', { name: 'Lentil soup' })).toHaveAttribute('href', `/note?id=${ids.soup}`);
  await expect(dinner(addDays(monday, 2))).toHaveText('Fish fingers');
  await expect(dinner(addDays(monday, 2)).locator('a')).toHaveCount(0);

  // One dinner from its own cell, and the undo of it.
  const label = await col(addDays(monday, 2)).locator('.fh-week__dinner .fh-pop > summary').getAttribute('aria-label');
  const pop = await openPop(label!);
  await pop.getByLabel(/Dinner on/).fill('Pasta with tomato sauce');
  await pop.getByRole('button', { name: 'Save' }).click();
  await expect(status()).toContainText('Pasta with tomato sauce');
  await expect(dinner(addDays(monday, 2)).locator('a')).toHaveCount(1);
  await undo();
  await expect(dinner(addDays(monday, 2))).toHaveText('Fish fingers');
  expect(await plans()).toHaveLength(1);
});

test('dinners typed while the line is slow all stay in their fields', async () => {
  const form = page.locator('#plan-form');
  const typed = { Monday: 'Soup', Tuesday: 'Rice', Wednesday: 'Fish', Thursday: 'Eggs' };
  for (const [i, [wait, delay]] of [[150, 0], [150, 40], [400, 20], [900, 60]].entries()) {
    await page.goto(`${WEEK}?week=${addDays(monday, 21 + i * 7)}`);
    await page.route('**/api/do', async (route) => {
      await new Promise((r) => setTimeout(r, wait));
      await route.continue();
    });
    await form.getByLabel('Monday').click();
    for (const dish of Object.values(typed)) {
      await page.keyboard.type(dish, { delay });
      await page.keyboard.press('Tab');
    }
    await expect(status()).toContainText('Eggs', { timeout: 10_000 });
    await page.waitForTimeout(wait + 600);
    for (const [day, dish] of Object.entries(typed)) {
      await expect(form.getByLabel(day), `${day} with ${wait} ms`).toHaveValue(dish, { timeout: 200 });
    }
    await page.unroute('**/api/do');
    await page.reload();
    for (const [day, dish] of Object.entries(typed)) await expect(form.getByLabel(day)).toHaveValue(dish);
  }
});

test('the ingredients of the planned recipes go to the shopping list', async () => {
  await page.goto(`${WEEK}?week=${monday}`);
  await page.locator('#week-shop > summary').click();
  const shop = page.locator('#week-shop-form');
  // Seven ingredients, and the dinner without a recipe by its name.
  await expect(shop.getByRole('checkbox')).toHaveCount(8);
  await expect(shop.getByRole('checkbox', { name: /^Fish fingers/ })).not.toBeChecked();
  await expect(shop.getByLabel('2 onions for Lentil soup and Potato pancakes')).toBeChecked();
  await shop.getByLabel('2 eggs for Potato pancakes').uncheck();
  const sent = page.waitForRequest((r) => r.url().endsWith('/api/do'));
  await shop.getByRole('button').click();
  const op = (await sent).postDataJSON();
  expect(op.op).toBe('week_shop');
  expect(op.items).toEqual(['250 g red lentils', '2 carrots', '2 onions', 'vegetable stock', '1 kg potatoes', 'apple sauce']);
  await expect(status()).toContainText('to the shopping list');
  // Done: it folds away, and the keyboard is where it was opened.
  await expect(shop).toBeHidden();
  await expect(page.locator('#week-shop > summary')).toBeFocused();

  // They are on the list now; what she left out is at home.
  await page.reload();
  await page.locator('#week-shop > summary').click();
  await expect(shop.getByRole('checkbox', { checked: true })).toHaveCount(0);
  await expect(shop.getByLabel(/2 eggs left out/)).not.toBeChecked();
  await expect(shop.getByLabel(/2 onions already on the list/)).not.toBeChecked();
  // What the list cannot speak for has a line of its own, and is bought in one tap.
  await expect(page.locator('#week-shop > summary')).toHaveText('Check ingredients');
  await expect(page.locator('#week-bare li')).toContainText('no recipe');
  await page.getByRole('button', { name: 'Put it on the list: Fish fingers' }).click();
  await expect(status()).toContainText('Added fish fingers to the shopping list.');
  await expect(page.locator('#week-shop > summary')).toHaveText('Ingredients: nothing is missing');
  // Bought and cleared, they are not offered a second time.
  await page.goto(`${HUB_PATH}/shopping`);
  for (const box of await page.locator('#fh-live [data-fh-set]').all()) await box.click();
  await page.getByRole('button', { name: /^Clear/ }).click();
  await expect(page.locator('#fh-live')).toContainText('Nothing to buy');
  await page.goto(`${WEEK}?week=${monday}`);
  await page.locator('#week-shop > summary').click();
  await expect(shop.getByLabel(/2 onions bought already/)).not.toBeChecked();
  await expect(shop.getByRole('checkbox', { checked: true })).toHaveCount(0);
});

test('a dinner typed last is not lost: neither to the button nor to a reload', async () => {
  const week = `${WEEK}?week=${addDays(monday, 14)}`;
  await page.goto(week);
  const form = page.locator('#plan-form');
  const shop = page.locator('#week-shop-form');
  await form.getByLabel('Monday').fill('Lentil soup');
  await form.getByLabel('Tuesday').focus();
  await expect(status()).toContainText('Lentil soup');
  await page.locator('#week-shop > summary').click();
  // Straight from the field to the button.
  await form.getByLabel('Saturday').fill('Vegetable curry');
  await shop.getByRole('button').click();
  await expect(status()).toContainText('to the shopping list');
  await expect(form.getByLabel('Saturday')).toHaveValue('Vegetable curry');
  await page.locator('#week-shop > summary').click();
  await expect(shop.getByLabel(/4 carrots already on the list/)).not.toBeChecked();
  await expect(shop.getByLabel(/1 cauliflower already on the list/)).not.toBeChecked();
  await form.getByLabel('Sunday').fill('Leftovers');
  await page.reload();
  await expect(async () => {
    await page.goto(week);
    await expect(form.getByLabel('Sunday')).toHaveValue('Leftovers', { timeout: 500 });
  }).toPass({ timeout: 5000 });
});

test('another dish: what only the old one needed can leave the list', async () => {
  const form = page.locator('#plan-form');
  const labels = async () => page.locator('#to-buy .fh-buy__label').allTextContents();
  await form.getByLabel('Saturday').fill('Pizza');
  await page.keyboard.press('Tab');
  await expect(status()).toContainText('Dinner on Sat');
  await expect(status()).toContainText('Still on the shopping list: 2 of the 4 carrots, 1 cauliflower, 400 ml coconut milk and rice.');
  await expect(page.locator('#week-leftover')).toContainText('400 ml coconut milk');
  await page.locator('#fh-toast').getByRole('button', { name: 'Take them off' }).click();
  await expect(status()).toContainText('Off the list: 2 of the 4 carrots');
  await expect(page.locator('#week-leftover')).toHaveCount(0);
  await undo();
  await expect(page.locator('#week-leftover')).toBeVisible();
  await page.locator('#week-leftover').getByRole('button', { name: 'Take the ticked ones off' }).click();
  await expect(page.locator('#week-leftover')).toHaveCount(0);
  await page.goto(`${HUB_PATH}/shopping`);
  expect(await labels()).toContain('2 carrots');
  expect(await labels()).not.toContain('1 cauliflower');
});

test('a dish becomes a recipe in place, and brings its ingredients', async () => {
  await page.goto(`${WEEK}?week=${addDays(monday, 14)}`);
  await page.locator('#week-recipe > summary').click();
  const form = page.locator('#recipe-form');
  await form.getByRole('button', { name: 'Pizza' }).click();
  await expect(form.getByLabel('Name of the dish')).toHaveValue('Pizza');
  await expect(form.getByLabel('Ingredients, one per line')).toBeFocused();
  await page.keyboard.type('500 g flour\n2 balls of mozzarella\nsalt and pepper');
  await form.getByText('More: steps, link, photos, or a cake').click();
  await form.getByLabel(/How to make it/).fill('Bake it.');
  await form.getByRole('button', { name: 'Save the recipe' }).click();
  await expect(status()).toContainText('Recipe saved: Pizza.');
  await page.locator('#week-shop > summary').click();
  await expect(page.locator('#week-shop-form').getByLabel('500 g flour for Pizza')).toBeChecked();
  await expect(page.locator('#week-shop-form').getByLabel(/^\s*salt and pepper usually at home, for Pizza/)).not.toBeChecked();
  await undo();
  await expect(page.locator('#week-shop-form').getByLabel('500 g flour for Pizza')).toHaveCount(0);

  // A recipe without ingredients asks for them here, too.
  const id = await createNote(hub.editor, { name: 'Dumplings', noteTypeId: tax!.notes.recipe, description: 'Ask Helga.' });
  await page.locator('#plan-form').getByLabel('Friday').fill('Dumplings');
  await page.keyboard.press('Enter');
  await page.getByRole('link', { name: 'Add the ingredients: Dumplings' }).click();
  const change = page.locator(`#recipe-${id}`);
  await expect(change.getByLabel('How to make it (optional)')).toHaveValue('Ask Helga.');
  await change.getByLabel('Ingredients, one per line').fill('1 kg potatoes');
  await change.getByRole('button', { name: 'Save the recipe' }).click();
  await expect(status()).toContainText('Dumplings saved. 1 ingredient: 1 kg potatoes.');
  await status().getByRole('link', { name: 'Back to the recipe' }).click();
  await expect(page.getByRole('heading', { name: 'How to make it' })).toBeVisible();
});

test('"dinner <day>: <dish>" in the box plans the dinner, and says what it replaces', async () => {
  const box = page.getByLabel('What do you want to remember?');
  await page.goto(HUB_PATH);
  await box.fill('dinner tomorrow: lasagne');
  await expect(page.locator('#fh-capture-says')).toContainText('Dinner: lasagne');
  await page.keyboard.press('Enter');
  await expect(page.locator('[data-day="tomorrow"]')).toContainText('lasagne');
  await box.fill('fish for dinner tomorrow');
  await page.keyboard.press('Enter');
  await expect(page.locator('#fh-status')).toContainText('fish instead of lasagne');
  await page.getByRole('button', { name: 'Undo' }).click();
  await expect(page.locator('[data-day="tomorrow"]')).toContainText('lasagne');
});

test('tonight\'s dinner stands on the hub, and an empty evening leads to the plan', async () => {
  await page.goto(HUB_PATH);
  await page.locator('#today').getByRole('link', { name: /^Plan (dinners|next week's dinners)$/ }).click();
  await expect(page.locator('#dinners')).toBeVisible();
  await page.goto(`/note?id=${ids.pasta}`);
  await page.getByRole('link', { name: 'Plan it or shop for it' }).click();
  await expect(page.locator('#pick')).toContainText('Which day for Pasta with tomato sauce?');
  await page.locator('#pick button').first().click();
  await expect(status()).toContainText('Pasta with tomato sauce');
  await page.goto(HUB_PATH);
  await expect(page.locator('#today .fh-dinner a').first()).toHaveAttribute('href', `/note?id=${ids.pasta}`);

  // It says what is missing for it, and one tap puts that on the list.
  const need = page.locator('#today [data-day="today"] .fh-need');
  await expect(need).toContainText(/\d+ ingredients missing/);
  await need.getByRole('button', { name: /^Add/ }).click();
  await expect(status()).toContainText('to the shopping list');
  await expect(need).toHaveCount(0);
  await page.goto(`${HUB_PATH}/shopping`);
  await expect(page.locator('#to-buy .fh-need', { hasText: 'Tonight' })).toHaveCount(0);
  await expect(page.locator('#to-buy .fh-buy', { hasText: 'Pasta with tomato sauce' }).first()).toBeVisible();
});

test('from a dinner to the list in one tap, on a phone', async () => {
  await page.setViewportSize({ width: 390, height: 844 });
  await page.goto(`${WEEK}?week=${addDays(monday, 49)}`);
  const form = page.locator('#plan-form');
  await form.getByLabel('Saturday').fill('Vegetable curry');
  await page.keyboard.press('Tab');
  await expect(status()).toContainText(/Vegetable curry\. \d+ ingredients missing\./);
  expect((await page.locator('#fh-toast').boundingBox())!.height).toBeLessThanOrEqual(120);
  await form.getByLabel('Sunday').fill('Leftovers');
  await page.keyboard.press('Tab');
  await expect(status()).toContainText(/Leftovers\./);
  // The keyboard goes on from where it was, and the button below the days is not under the message.
  await expect(page.locator('#plan-next')).toBeFocused();
  await page.keyboard.press('Tab');
  await expect(page.locator('#week-shop > summary')).toBeFocused();
  await form.getByLabel('Sunday').fill('');
  await form.getByLabel('Saturday').fill('');
  await page.keyboard.press('Tab');
  await expect(status()).toContainText('No dinner planned for Sat');
  await form.getByLabel('Saturday').fill('Vegetable curry');
  await page.keyboard.press('Enter');
  await expect(status()).toContainText(/Vegetable curry\. \d+ ingredients/);
  const box = (await page.locator('#week-shop > summary').boundingBox())!;
  expect(box.y + box.height).toBeLessThanOrEqual((await page.locator('#fh-toast').boundingBox())!.y);
  await page.locator('#fh-toast').getByRole('button', { name: /^Add all \d+$/ }).click();
  await expect(status()).toContainText(/^(Added|On the shopping list now)/);
  await expect(page.locator('#week-shop > summary')).toHaveText('Ingredients: nothing is missing');
  await undo();
  await expect(page.locator('#week-shop > summary')).toHaveText(/^Check ingredients \(\d+ missing\)$/);
  await page.setViewportSize({ width: 1280, height: 720 });
});

test('what is at home stays unticked, and a wrong ingredient is put right in place', async () => {
  const shop = page.locator('#week-shop-form');
  await page.locator('#week-shop > summary').click();
  await shop.getByLabel(/^\s*rice/).uncheck();
  await shop.getByRole('button').click();
  await expect(status()).toContainText('Left out this time: rice.');
  await page.locator('#fh-toast').getByRole('button', { name: 'Usually at home' }).click();
  await expect(status()).toContainText('Usually at home from now on: rice.');
  await page.reload();
  await page.locator('#week-shop > summary').click();
  await expect(shop.getByLabel(/^\s*rice (left out|usually at home)/)).not.toBeChecked();
  // Ticked once more, it is ordinary again.
  await shop.getByLabel(/^\s*rice/).check();
  await shop.getByRole('button').click();
  await expect(status()).toContainText('rice');
  await page.locator('#week-shop > summary').click();
  await expect(shop.getByLabel(/^\s*rice already on the list/)).not.toBeChecked();

  await page.locator('.fh-correct summary', { hasText: 'Vegetable curry' }).click();
  const recipe = page.getByRole('form', { name: 'Change Vegetable curry' });
  const list = recipe.getByLabel('Ingredients, one per line');
  const before = await list.inputValue();
  expect(before).toContain('1 cauliflower');
  await list.fill(before.replace('1 cauliflower', '1 broccoli'));
  await recipe.getByRole('button', { name: 'Save the recipe' }).click();
  await expect(status()).toContainText('Vegetable curry saved.');
  await expect(shop.getByLabel(/^\s*1 broccoli/)).toBeChecked();
  await undo();
  await expect(shop.getByLabel(/^\s*1 broccoli/)).toHaveCount(0);

  // A name that is taken leads to the recipe that has it, and nothing typed is lost.
  await page.locator('#week-recipe > summary').click();
  await page.locator('#recipe-name').fill('vegetable CURRY');
  await page.locator('#recipe-form').getByLabel('Ingredients, one per line').fill('1 leek');
  await page.locator('#recipe-save').click();
  await expect(status()).toContainText('There is a recipe called Vegetable curry already.');
  await expect(status().getByRole('link', { name: 'Open' })).toHaveAttribute('href', /\/note\?id=\d+/);
  await expect(page.locator('#recipe-name')).toHaveValue('vegetable CURRY');
});

test('a dinner moves to another day, and changes places with the one there', async () => {
  const week = addDays(monday, 49);
  await page.goto(`${WEEK}?week=${week}`);
  await page.locator('#plan-form').getByLabel('Friday').fill('Leftovers');
  await page.keyboard.press('Enter');
  await expect(dinner(addDays(week, 4))).toHaveText('Leftovers');
  await openPop(`Change dinner: ${await col(addDays(week, 5)).locator('h3').innerText().then((t) => t.replace(/\s+/g, ' ').trim())}`);
  await page.locator('.fh-pop[open]').getByRole('button', { name: /^Fri .*Vegetable curry in exchange for Leftovers/ }).click();
  await expect(status()).toContainText(/^Vegetable curry moved to Fri .*, and Leftovers to Sat /);
  await expect(dinner(addDays(week, 4))).toHaveText('Vegetable curry');
  await expect(dinner(addDays(week, 5))).toHaveText('Leftovers');
  await undo();
  await expect(dinner(addDays(week, 5))).toHaveText('Vegetable curry');
});

test('a postponed dinner takes its shopping along to the next week', async () => {
  const week = addDays(monday, 70);
  await page.setViewportSize({ width: 390, height: 844 });
  await page.goto(`${WEEK}?week=${week}`);
  const form = page.locator('#plan-form');
  await form.getByLabel('Tuesday').fill('Potato pancakes');
  await page.keyboard.press('Tab');
  await page.locator('#fh-toast').getByRole('button', { name: /^Add (ingredients|all \d+)$/ }).click();
  await expect(page.locator('#week-shop > summary')).toHaveText('Ingredients: nothing is missing');
  const cell = col(addDays(week, 1));
  await cell.locator('.fh-dinner-pop, .fh-pop').filter({ hasText: 'No dinner' }).locator('> summary').click();
  const pop = page.locator('.fh-pop[open]');
  await pop.getByText(/^Week of /).last().click();
  const target = pop.getByRole('button', { name: /^Mon .*Potato pancakes/ }).last();
  expect((await target.boundingBox())!.height).toBeGreaterThanOrEqual(44);
  expect(await page.evaluate(() => document.documentElement.scrollWidth)).toBeLessThanOrEqual(390);
  await target.click();
  await expect(status()).toHaveText(/^Potato pancakes moved to Mon [^.]*\.$/);
  await expect(page.locator('#week-leftover')).toHaveCount(0);
  await page.goto(`${WEEK}?week=${addDays(week, 7)}`);
  await expect(dinner(addDays(week, 7))).toHaveText('Potato pancakes');
  await expect(page.locator('#week-shop > summary')).toHaveText('Ingredients: nothing is missing');
  await page.setViewportSize({ width: 1280, height: 720 });
});

test('a recipe with a new name stays planned, and one begun is not lost', async () => {
  const id = await createNote(hub.admin, { name: 'Bean chilli', noteTypeId: tax!.notes.recipe, description: '## Ingredients\n\n- 3 red peppers\n- https://example.org/chilli' });
  await page.goto(WEEK);
  const input = page.locator('#plan-form input').last();
  const before = await input.inputValue();
  await input.fill('bean chilli and rice');
  await input.press('Tab');
  await expect(status()).toContainText('ean chilli');
  await hub.admin.postForm(`/v1/note/editName?id=${id}`, { name: 'Smoky chilli' });
  await page.goto(WEEK);
  await expect(input).toHaveValue('Smoky chilli and rice');
  await expect(page.locator('#week-shop')).toContainText('red peppers');
  await expect(page.locator('#week-shop-form')).not.toContainText('example.org');
  await input.fill(before);
  await input.press('Tab');
  await expect(status()).toContainText(/^(No dinner planned|Dinner on)/);
  await hub.admin.postForm(`/v1/note/delete?Id=${id}`, {});

  // She looks something up in between. The one refused further up is still there.
  const form = page.locator('#recipe-form');
  await page.goto(WEEK);
  await expect(form.getByLabel('Name of the dish')).toHaveValue('vegetable CURRY');
  // It waits behind its button, and does not stand in the way.
  await expect(form).toBeHidden();
  await page.getByText('Unfinished recipe: vegetable CURRY', { exact: true }).click();
  await form.getByRole('button', { name: 'Discard it' }).click();
  await expect(page.locator('#week-recipe-open')).toHaveText('Write down a recipe');
  await form.getByLabel('Name of the dish').fill('Leek pie');
  await form.getByLabel('Ingredients, one per line').fill('3 leeks');
  await page.goto(HUB_PATH);
  await page.goto(WEEK);
  await expect(form.getByLabel('Ingredients, one per line')).toHaveValue('3 leeks');
  await expect(form).toContainText('You had begun this one. It is not saved yet.');
  await page.locator('#week-recipe-open').click();
  expect((await new AxeBuilder({ page }).include('#week-recipe').analyze()).violations).toEqual([]);
  await form.getByRole('button', { name: 'Discard it' }).click();
  await expect(form.getByLabel('Name of the dish')).toHaveValue('');
  await page.goto(WEEK);
  await expect(form).toBeHidden();
});

test('a nearly right name asks for the recipe it is meant for, or offers to write one', async () => {
  const week = addDays(monday, 84);
  await page.goto(`${WEEK}?week=${week}`);
  const form = page.locator('#plan-form');
  await form.getByLabel('Thursday').fill('pasta');
  await page.keyboard.press('Enter');
  await expect(status()).toHaveText(/^Dinner on Thu .*: pasta\. Did you mean Pasta with tomato sauce\?$/);
  await expect(page.locator('#week-bare li', { hasText: 'Did you mean' }).getByRole('button', { name: 'Pasta with tomato sauce: in place of pasta' })).toBeVisible();
  await page.locator('#fh-toast').getByRole('button', { name: 'Use that recipe' }).click();
  await expect(form.getByLabel('Thursday')).toHaveValue('Pasta with tomato sauce');
  await expect(page.locator('#fh-toast').getByRole('button', { name: /^Add (ingredients|all \d+)$/ })).toBeVisible();
  await form.getByLabel('Friday').fill('Goulash');
  await page.keyboard.press('Enter');
  await expect(status()).toContainText('No recipe yet.');
  await page.locator('#fh-toast').getByRole('button', { name: 'Write it down' }).click();
  await expect(page.locator('#recipe-form').getByLabel('Name of the dish')).toHaveValue('Goulash');
  await page.locator('#recipe-form').getByLabel('Ingredients, one per line').fill('500 g goulash meat');
  await page.locator('#recipe-save').click();
  await expect(page.locator('#fh-toast').getByRole('button', { name: 'Look through them' })).toBeVisible();
  await page.locator('#fh-toast').getByRole('button', { name: /^Add all of th(is|at) week$/ }).click();
  await expect(status()).toContainText('Added 500 g goulash meat');

  // The box says and offers the same.
  await createNote(hub.admin, { name: 'Barley stew', noteTypeId: tax!.notes.recipe, description: '## Ingredients\n\n- 200 g barley\n- 1 celeriac' });
  await page.goto(HUB_PATH);
  await page.getByLabel('What do you want to remember?').fill('dinner tomorrow barely stew');
  await page.keyboard.press('Enter');
  await expect(status()).toContainText('Did you mean Barley stew?');
  await page.locator('#fh-toast').getByRole('button', { name: 'Use that recipe' }).click();
  await expect(status()).toContainText('Barley stew. Not on the list: 200 g barley and 1 celeriac.');
  await expect(page.locator('#fh-toast').getByRole('button', { name: /^Add (ingredients|all \d+)$/ })).toBeVisible();
  await undo();
  await expect(page.locator('[data-day="tomorrow"]')).toContainText('barely stew');
});

test('a dish with a side keeps its recipe, and the side is something to buy', async () => {
  await page.goto(`${WEEK}?week=${addDays(monday, 91)}`);
  const form = page.locator('#plan-form');
  await form.getByLabel('Monday').fill('Lentil soup and bread');
  await page.keyboard.press('Enter');
  await expect(status()).toContainText('Lentil soup and bread. Not on the list: 250 g red lentils and bread.');
  await expect(dinner(addDays(monday, 91))).toHaveText('Lentil soup and bread');
  await expect(dinner(addDays(monday, 91)).getByRole('link', { name: 'Lentil soup', exact: true })).toHaveAttribute('href', new RegExp(`id=${ids.soup}$`));
  await page.locator('#week-shop > summary').click();
  await expect(page.locator('#week-shop-form').getByLabel('bread for Lentil soup and bread')).toBeChecked();
  await undo();
});

test('two people plan the same day: the second one is told, and Undo gives it back', async () => {
  const week = addDays(monday, 98);
  await page.goto(`${WEEK}?week=${week}`);
  const form = page.locator('#plan-form');
  await form.getByLabel('Monday').fill('Risotto');
  const other = (args: object) => hub.admin.postJSON('/v1/plugins/family-hub/api/do', { op: 'dinners', week, ...args });
  expect((await other({ monday: 'Pizza' })).ok()).toBe(true);
  await page.keyboard.press('Enter');
  await expect(status()).toContainText(/: Risotto instead of Pizza, which .+ just added\./);
  await undo();
  await expect(form.getByLabel('Monday')).toHaveValue('Pizza');

  // The page draws itself anew when something has changed, and asks only for a number else.
  await page.goto(`${WEEK}?week=${week}`);
  const asked: string[] = [];
  page.on('request', (r) => { if (/api\/version|\/week\?/.test(r.url())) asked.push(/version/.test(r.url()) ? 'version' : 'week'); });
  await page.waitForRequest(/api\/version/, { timeout: 40000 });
  await page.waitForTimeout(500);
  expect(asked).toEqual(['version']);
  expect((await other({ tuesday: 'Stew' })).ok()).toBe(true);
  await expect(form.getByLabel('Tuesday')).toHaveValue('Stew', { timeout: 40000 });
});

test('what is ticked for one dinner is asked for again by the next, everywhere', async () => {
  const week = addDays(monday, 140);
  await page.goto(`${WEEK}?week=${week}`);
  const form = page.locator('#plan-form');
  await form.getByLabel('Wednesday').fill('Lentil soup');
  await page.keyboard.press('Enter');
  await expect(status()).toContainText('Lentil soup');
  await page.locator('#fh-toast').getByRole('button', { name: /^Add (ingredients|all \d+)$/ }).click();
  await expect(status()).toContainText(/2 carrots|instead of|and \d+ more/);
  await page.goto(`${HUB_PATH}/shopping`);
  for (const box of await page.locator('#to-buy [data-fh-set]').all()) await box.click();
  await expect(page.locator('#to-buy [aria-checked=false]')).toHaveCount(0);
  await page.waitForTimeout(1500);
  await page.goto(`${WEEK}?week=${week}`);
  await form.getByLabel('Friday').fill('Vegetable curry');
  await page.keyboard.press('Enter');
  await expect(status()).toContainText(/Vegetable curry\. .*2 carrots/);
  await page.locator('#week-shop > summary').click();
  const row = page.locator('#week-shop-form').getByLabel(/carrots/);
  await expect(row).toBeChecked();
  await expect(row).toHaveAccessibleName(/^2 carrots for Vegetable curry, besides the \d+ in the basket$/);
  // The message has folded, and its button stands in the panel she has opened.
  await page.locator('#week-shop-form').getByRole('button', { name: 'Add the ticked ones to the list' }).click();
  await expect(status()).toContainText(/2 carrots/);
  await expect(page.locator('#week-shop > summary')).toHaveText('Ingredients: nothing is missing');
});

test('a dinner without a recipe is suggested again', async () => {
  await plan({ week: addDays(monday, -14), monday: 'Tacos', tuesday: 'Eating out', wednesday: 'tacos' });
  await page.goto(`${WEEK}?week=${monday}`);
  const names = await page.locator('#fh-recipes option').evaluateAll((all) => all.map((el) => (el as HTMLOptionElement).value));
  expect(names).toContain('Lentil soup');
  expect(names.filter((n) => /taco/i.test(n))).toEqual(['tacos']);
  expect(names).not.toContain('Eating out');
  // Not over the trip that is a month from now: nobody shops for a dinner nobody is there for.
  await page.goto(`${WEEK}?week=${addDays(monday, 42)}`);
  await page.locator('#dinners').getByRole('group', { name: /^Ideas for/ }).getByRole('button', { name: 'tacos' }).click();
  await expect(status()).toContainText('tacos. No recipe yet.');
  await undo();
});

test('the dinners offer a few recipes for the empty day she is at', async () => {
  await page.goto(`${WEEK}?week=${addDays(monday, 105)}`);
  const ideas = page.locator('#dinners').getByRole('group', { name: /^Ideas for/ });
  await expect(ideas).toHaveAccessibleName('Ideas for Monday, not had lately:');
  // Side by side, so they do not push the days down.
  const tops = await ideas.getByRole('button').evaluateAll((all) => all.map((el) => el.getBoundingClientRect().top));
  expect(tops[1]).toBe(tops[0]);
  await page.locator('#plan-form').getByLabel('Wednesday').focus();
  await expect(ideas).toHaveAccessibleName('Ideas for Wednesday, not had lately:');
  const first = ideas.getByRole('button').first();
  const name = (await first.textContent())!;
  await first.click();
  await expect(page.locator('#plan-form').getByLabel('Wednesday')).toHaveValue(name);
  await undo();
});

test('typing and tapping take turns: an idea goes to the next empty day, not over what she just typed', async () => {
  await page.goto(`${WEEK}?week=${addDays(monday, 112)}`);
  const ideas = page.locator('#dinners').getByRole('group', { name: /^Ideas for/ });
  const day = (name: string) => page.locator('#plan-form').getByLabel(name);
  await day('Monday').click();
  await page.keyboard.type('Omelette');
  await expect(ideas).toHaveAccessibleName(/^Ideas for Tuesday/);
  await day('Monday').fill('');
  await expect(ideas).toHaveAccessibleName(/^Ideas for Monday/);
  await day('Monday').fill('Omelette');
  const first = ideas.getByRole('button').first();
  const name = (await first.textContent())!;
  await first.click();
  await expect(day('Tuesday')).toHaveValue(name);
  await expect(day('Monday')).toHaveValue('Omelette');
  await expect(status()).not.toContainText('somebody');
  await expect(page.locator('#dinners').getByRole('link', { name: /^Dinners of/ })).toHaveAttribute('href', new RegExp(`week=${addDays(monday, 119)}`));
  await plan({ week: addDays(monday, 112), monday: '', tuesday: '' });
});

test('a day keeps its place while a recipe is being written, and a link brings its name', async () => {
  await page.setViewportSize({ width: 390, height: 844 });
  const week = addDays(monday, 308);
  await page.goto(`${WEEK}?week=${week}#dinners`);
  await page.locator('#week-recipe-open').click();
  await page.locator('#recipe-form').getByLabel('Name of the dish').fill('Something new');
  const friday = page.locator('#plan-friday');
  await friday.scrollIntoViewIfNeeded();
  await friday.fill('Omelette');
  const before = (await friday.boundingBox())!.y;
  await friday.press('Enter');
  await expect(status()).toContainText('Omelette');
  await expect(page.locator('#week-recipe')).toHaveAttribute('open', '');
  expect(Math.abs((await friday.boundingBox())!.y - before)).toBeLessThan(5);
  await page.locator('#recipe-form').getByLabel('Name of the dish').fill('');
  const saturday = page.locator('#plan-saturday');
  await saturday.fill('https://example.org/recipes/chicken-tikka-masala');
  await saturday.press('Enter');
  await expect(page.locator('#recipe-form').getByLabel('Name of the dish')).toHaveValue('Chicken tikka masala');
  // The hub can read that page itself; where it cannot, it says that they are to be copied (recipe_form_test.lua).
  const link = page.locator('#week-recipe').getByRole('textbox', { name: 'Address of the page' });
  await expect(link).toHaveValue('https://example.org/recipes/chicken-tikka-masala');
  await expect(page.locator('#week-recipe').getByRole('button', { name: 'Read the page' })).toBeVisible();
  await plan({ week, friday: '' });
});

test('the ideas stay under the thumb, day after day', async () => {
  await page.setViewportSize({ width: 390, height: 844 });
  const week = addDays(monday, 322);
  await page.goto(`${WEEK}?week=${week}#dinners`);
  const first = page.locator('#plan-idea-1');
  await first.scrollIntoViewIfNeeded();
  const { x, y, width, height } = (await first.boundingBox())!;
  for (const day of ['Tuesday', 'Wednesday', 'Thursday']) {
    await page.touchscreen.tap(x + Math.min(width, 60) / 2, y + height / 2).catch(() => page.mouse.click(x + Math.min(width, 60) / 2, y + height / 2));
    await expect(page.locator('#dinners').getByRole('group', { name: /^Ideas for/ })).toHaveAccessibleName(new RegExp(`^Ideas for ${day}`));
  }
  await plan({ week, monday: '', tuesday: '', wednesday: '' });
});

test('the page of a recipe says what it takes for the eight of tonight', async () => {
  const soup = await createNote(hub.admin, { name: 'Leek soup', noteTypeId: tax!.notes.recipe, description: 'Serves 4\n\n## Ingredients\n\n- 2 leeks\n- 300 g potatoes\n\n## Steps\n\nSweat the leeks.' });
  const key = ['sunday', 'monday', 'tuesday', 'wednesday', 'thursday', 'friday', 'saturday'][new Date(`${today}T12:00:00Z`).getUTCDay()];
  await page.goto(WEEK);
  const was = await page.locator(`#plan-${key}`).inputValue();
  await plan({ week: today, [key]: 'Leek soup for 8' });
  await page.goto(`/note?id=${soup}`);
  await expect(page.getByText('Tonight it is for 8.')).toBeVisible();
  await expect(page.getByRole('listitem').filter({ hasText: '600 g potatoes' })).toBeVisible();
  await expect(page.getByText('Sweat the leeks.').first()).toBeVisible();
  await plan({ week: today, [key]: was });
});

test('when every recipe is planned they are still suggested, and say why they come later', async () => {
  const week = addDays(monday, 175);
  await page.setViewportSize({ width: 390, height: 844 });
  await plan({ week, monday: 'Lentil soup', tuesday: 'Vegetable curry', wednesday: 'Pasta with tomato sauce', thursday: 'Potato pancakes' });
  for (const name of ['Barley bake', 'Celery soup', 'Dal']) await createNote(hub.admin, { name, noteTypeId: tax!.notes.recipe, description: '## Ingredients\n\n- 1 onion' });
  await page.goto(`${WEEK}?week=${week}`);
  const ideas = page.locator('#dinners').getByRole('group', { name: /^Ideas for/ });
  await page.locator('#plan-more > summary').click();
  await expect(ideas.getByRole('button', { name: /^Lentil soup planned Mon/ })).toBeVisible();

  // From the panel of a day to all of them, for that day.
  const pop = page.locator('.fh-pop[open]');
  await page.goto(`${WEEK}?week=${week}`);
  await col(addDays(week, 5)).locator('.fh-pop > summary').filter({ hasText: 'Dinner' }).click();
  const all = pop.getByRole('link', { name: 'More ideas' });
  expect((await all.boundingBox())!.height).toBeGreaterThanOrEqual(44);
  await all.click();
  await expect(page.locator('#plan-more > summary')).toBeFocused();
  await expect(ideas).toHaveAccessibleName(/^Ideas for Saturday/);
  expect((await new AxeBuilder({ page }).include('#dinners').analyze()).violations).toEqual([]);
  await ideas.getByRole('button', { name: /^Lentil soup planned Mon/ }).click();
  await expect(page.locator('#plan-form').getByLabel('Saturday')).toHaveValue('Lentil soup');
  await undo();
  await page.setViewportSize({ width: 1280, height: 720 });
});

test('pizza every Friday is one line, and one Undo', async () => {
  const week = addDays(monday, 203);
  await plan({ week: addDays(week, 14), friday: 'Lentil soup' });
  await page.goto(`${WEEK}?week=${week}`);
  const form = page.locator('#plan-form');
  await form.getByLabel('Friday').fill('Flammkuchen every Friday');
  await page.keyboard.press('Tab');
  await expect(status()).toContainText(/^Flammkuchen is the dinner every Friday until \d+ \w+( \d+)? \(you are asked before it ends\)\. Fri .+ keeps Lentil soup\./);
  await expect(form.getByLabel('Friday')).toHaveValue('Flammkuchen');
  await page.goto(`${WEEK}?week=${addDays(week, 77)}`);
  await expect(form.getByLabel('Friday')).toHaveValue('Flammkuchen');
  await page.goto(`${WEEK}?week=${addDays(week, 84)}`);
  await expect(form.getByLabel('Friday')).toHaveValue('');

  // The box says which days before it is saved, and one Undo takes all of them back.
  await page.goto(`${WEEK}?week=${monday}`);
  await page.goto(HUB_PATH);
  await page.getByLabel('What do you want to remember?').fill('ramen for dinner every Sunday');
  await expect(page.locator('.fh-capture__says')).toContainText(/ramen · Sun .+, every week until Sun /);
  await page.keyboard.press('Enter');
  await expect(status()).toContainText('ramen is the dinner every Sunday until');
  await undo();
  await page.goto(`${WEEK}?week=${addDays(monday, 28)}`);
  await expect(form.getByLabel('Sunday')).toHaveValue('');
});

test('a dinner of every week says so, and all of it is changed or stopped with one Undo', async () => {
  const form = page.locator('#plan-form');
  const friday = async (of: string) => {
    await page.goto(`${WEEK}?week=${of}`);
    return form.getByLabel('Friday');
  };
  // The rhythm is read from the coming weeks, so this one begins with the next.
  await (await friday(monday)).fill('Flatbread every Friday');
  await page.keyboard.press('Tab');
  await expect(status()).toContainText('Flatbread is the dinner every Friday until');
  await expect(form.getByText('every Fri', { exact: true })).toBeVisible();

  await form.getByLabel('Friday').fill('Gnocchi');
  await page.keyboard.press('Tab');
  await expect(status()).toContainText('Flatbread stays on the later days.');
  await page.locator('#fh-toast').getByRole('button', { name: 'Later Fridays too' }).click();
  await expect(status()).toContainText('Gnocchi in place of Flatbread on the later Fridays');
  await undo();
  await expect(form.getByLabel('Friday')).toHaveValue('Flatbread');
  await expect(await friday(addDays(monday, 21))).toHaveValue('Flatbread');

  await page.goto(HUB_PATH);
  await page.getByLabel('What do you want to remember?').fill('no more flatbread fridays');
  await expect(page.locator('.fh-capture__says')).toContainText('No more Flatbread on Fridays, from');
  await page.keyboard.press('Enter');
  await expect(status()).toContainText('No more Flatbread on Fridays, from');
  await expect(await friday(addDays(monday, 77))).toHaveValue('');
});

test('a dinner of every week says when it ends, and goes on with one button', async () => {
  // Five Sundays, of which the last is the one of next week.
  const weeks = [-28, -21, -14, -7, 0].map((days) => addDays(monday, days));
  for (const week of weeks) await plan({ week, sunday: 'Crepes' });
  await page.goto(WEEK);
  const ends = page.locator('#dinners .fh-need', { hasText: 'Crepes every Sunday ends on ' });
  await ends.getByRole('button', { name: /^Go on for 12 more weeks/ }).click();
  await expect(status()).toContainText('Crepes is the dinner every Sunday until');
  await expect(ends).toHaveCount(0);
  await undo();
  await expect(ends).toHaveCount(1);
  for (const week of weeks) await plan({ week, sunday: '' });
});

test('on a phone the message does not lie over the day she writes in', async () => {
  await page.setViewportSize({ width: 390, height: 844 });
  await page.goto(`${WEEK}?week=${addDays(monday, 294)}`);
  const form = page.locator('#plan-form');
  // Scrolled so that the last days are at the bottom, where the message comes.
  await form.getByLabel('Tuesday').focus();
  await form.getByLabel('Sunday').evaluate((el) => el.scrollIntoView({ block: 'end' }));
  const free = async (label: string) => {
    const field = form.getByLabel(label);
    await expect(field).toBeFocused();
    const [box, message] = [(await field.boundingBox())!, (await page.locator('#fh-toast').boundingBox())!];
    expect(box.y).toBeGreaterThan(40);
    expect(box.y + box.height).toBeLessThanOrEqual(message.y);
  };
  for (const [day, next, dish] of [['Tuesday', 'Wednesday', 'Leftovers'], ['Wednesday', 'Thursday', 'Lentil soup'], ['Thursday', 'Friday', 'Vegetable curry'], ['Friday', 'Saturday', 'Pancakes']]) {
    await form.getByLabel(day).focus();
    await page.keyboard.type(dish);
    await page.keyboard.press('Tab');
    await expect(status()).toContainText(`${dish}.`);
    await free(next);
  }
  // A tap on a field that lies under it does the same.
  await form.getByLabel('Sunday').evaluate((el) => { el.scrollIntoView({ block: 'end' }); (el as HTMLElement).focus({ preventScroll: true }); });
  await free('Sunday');
  await expect(page.locator('#fh-toast').getByRole('button', { name: 'Undo' })).toBeVisible();
  await page.setViewportSize({ width: 1280, height: 720 });
});

test('from Shopping to the recipe form of that very dish', async () => {
  const res = await hub.editor.postJSON('/v1/plugins/family-hub/api/do', { op: 'dinners', week: monday, sunday: 'Ratatouille' });
  expect(res.ok()).toBe(true);
  await page.goto(`${HUB_PATH}/shopping`);
  // It is a dinner of the next week, which is a line to unfold.
  await page.locator('#shop-next-open').click();
  await page.getByRole('link', { name: /^Write it down.*Ratatouille$/ }).click();
  const form = page.locator('#recipe-form');
  await expect(form.getByLabel('Name of the dish')).toHaveValue('Ratatouille');
  // For those at home, unless the recipe says otherwise.
  await expect(form.getByLabel('For how many (optional)')).not.toHaveValue('');
  await expect(form.getByLabel('Ingredients, one per line')).toBeFocused();
  await page.keyboard.type('2 courgettes, 1 aubergine, garlic (2 cloves)');
  await page.locator('#recipe-save').click();
  await expect(status()).toContainText('Recipe saved: Ratatouille. 3 ingredients: 2 courgettes, 1 aubergine and garlic (2 cloves).');
});

test('a recipe that was just written gets its day, and its amounts go into the bare line on the list', async () => {
  const week = addDays(monday, 63);
  await page.setViewportSize({ width: 390, height: 844 });
  await page.goto(`${HUB_PATH}/shopping`);
  await page.locator('#shop-add input:not([type=hidden])').fill('parsnips, fennel');
  await page.keyboard.press('Enter');
  await expect(status()).toContainText('Added parsnips and fennel');

  // From the message after saving to the days.
  await page.goto(`${WEEK}?week=${week}#week-recipe`);
  await page.locator('#recipe-name').fill('Parsnip bake');
  await page.locator('#recipe-ingredients').fill('2 kg parsnips\nfennel\n4 turnips\nsalt');
  // The button stands right below what a recipe needs: the rest is folded.
  await expect(page.locator('#recipe-how')).toBeHidden();
  await page.locator('#recipe-more-open').click();
  await page.locator('#recipe-how').fill('Slice.\nBake.');
  await page.locator('#recipe-save').click();
  await expect(status()).toContainText('Recipe saved: Parsnip bake.');
  await page.locator('#fh-toast').getByRole('button', { name: 'Plan it' }).click();
  await expect(page.locator('#pick')).toContainText('Which day for Parsnip bake?');
  await page.locator('#pick button').nth(2).click();

  // The line without an amount counts as missing, and one tap gives it the amount and the dinner.
  await expect(status()).toContainText('Parsnip bake. Not on the list: 4 turnips. On the list without the amount: 2 kg parsnips.');
  await page.locator('#fh-toast').getByRole('button', { name: /^Add (ingredients|all \d+)$/ }).click();
  await expect(status()).toContainText('Now 2 kg parsnips instead of parsnips.');
  await undo();

  // What is missing comes first, and the rest is one fold below, from the keyboard as well.
  const shop = page.locator('#week-shop-form');
  await page.locator('#week-shop > summary').click();
  await expect(page.locator('#week-shop > summary')).toHaveText('Check ingredients (2 missing)');
  await expect(shop.getByRole('checkbox')).toHaveCount(2);
  const rest = page.locator('#week-shop-rest > summary');
  await expect(rest).toHaveText('2 already on the list or at home');
  expect((await rest.boundingBox())!.height).toBeGreaterThanOrEqual(44);
  await shop.getByRole('checkbox').nth(1).focus();
  await page.keyboard.press('Tab');
  await expect(rest).toBeFocused();
  await page.keyboard.press('Enter');
  await page.keyboard.press('Tab');
  await expect(shop.getByLabel(/^\s*fennel already on the list/)).toBeFocused();
  await expect(shop.getByLabel(/^\s*salt usually at home/)).toBeVisible();
  expect((await new AxeBuilder({ page }).include('#fh-live').analyze()).violations).toEqual([]);
  await shop.getByRole('button', { name: 'Add the ticked ones to the list' }).click();
  await expect(status()).toContainText('Now 2 kg parsnips instead of parsnips.');
  await expect(page.locator('#week-shop > summary')).toHaveText('Ingredients: nothing is missing');
  await page.goto(`${HUB_PATH}/shopping`);
  await expect(page.locator('.fh-buy', { hasText: 'parsnips' })).toHaveCount(1);
  await expect(page.locator('.fh-buy', { hasText: '2 kg parsnips' })).toBeVisible();
  await page.setViewportSize({ width: 1280, height: 720 });
});

test('a dinner that needs nothing is not asked about again', async () => {
  const week = addDays(monday, 70);
  await page.goto(`${WEEK}?week=${week}#dinners`);
  const form = page.locator('#plan-form');
  await form.getByLabel('Monday').fill('Pizza from Luigi');
  await page.keyboard.press('Tab');
  await expect(status()).toContainText(/Pizza from Luigi\.$/);
  await form.getByLabel('Tuesday').fill('Fondue with the Millers');
  await page.keyboard.press('Tab');
  await expect(status()).toContainText('Fondue with the Millers. No recipe yet.');
  await expect(page.locator('#dinners').getByRole('button', { name: 'Put it on the list: Fondue with the Millers' })).toBeVisible();
  await page.getByLabel('More for: Fondue with the Millers').click();
  await page.getByRole('button', { name: 'Needs nothing: Fondue with the Millers' }).click();
  await expect(status()).toContainText('Fondue with the Millers needs nothing, from now on.');
  await expect(page.locator('#week-bare')).toHaveCount(0);
  await undo();
  await expect(page.locator('#week-bare li')).toHaveText(/Fondue with the Millers\s*no recipe/);
  await page.getByLabel('More for: Fondue with the Millers').click();
  await page.getByRole('button', { name: 'Needs nothing: Fondue with the Millers' }).click();
  await expect(page.locator('#week-bare')).toHaveCount(0);
  await form.getByLabel('Thursday').fill('Fondue with the Millers');
  await page.keyboard.press('Tab');
  await expect(status()).toContainText(/Fondue with the Millers\.$/);
  await expect(page.locator('#week-bare')).toHaveCount(0);
});

test('a recipe is changed from its own page, and not over what somebody else wrote meanwhile', async () => {
  const text = 'From an aunt.\n\n## Ingredients\n\n* 3 **beets**\n* salt\n\n## Steps\nCook them.\n\n## Notes\nGood cold.';
  const beets = await createNote(hub.admin, { name: 'Beet salad', noteTypeId: tax!.notes.recipe, description: text });
  const stored = async () => {
    const note = (await listAll(hub.admin, '/v1/notes')).find((n) => (n.ID ?? n.id) === beets)!;
    return `${note.Name ?? note.name}: ${note.Description ?? note.description}`;
  };
  await page.goto(`/note?id=${beets}`);
  await page.getByRole('link', { name: 'Change this recipe' }).click();
  const form = page.getByRole('form', { name: 'Change Beet salad' });
  const how = form.getByLabel('How to make it (optional)');
  await expect(form.getByLabel('Name of the dish')).toHaveValue('Beet salad');
  await expect(form.getByLabel('Ingredients, one per line')).toHaveValue('3 beets\nsalt');
  await expect(how).toHaveValue('Cook them.');
  expect((await new AxeBuilder({ page }).include('#fh-live').analyze()).violations).toEqual([]);

  await form.getByLabel('Ingredients, one per line').fill('3 beets\n1 apple\nsalt');
  await form.getByRole('button', { name: 'Save the recipe' }).click();
  await expect(status()).toContainText('Beet salad saved. 3 ingredients: 3 beets, 1 apple and salt.');
  expect(await stored()).toBe(`Beet salad: ${text.replace('* salt', '* 1 apple\n* salt')}`);
  await expect(form).toBeHidden();
  await expect(page.locator('#change summary')).toBeFocused();
  await undo();
  expect(await stored()).toBe(`Beet salad: ${text}`);

  // Somebody else was faster.
  await page.locator('#change summary').click();
  await how.fill('Roast them.');
  expect((await hub.admin.postJSON('/v1/plugins/family-hub/api/do', { op: 'recipe_change', id: beets, how: 'Steam them.' })).ok()).toBe(true);
  await form.getByRole('button', { name: 'Save the recipe' }).click();
  await expect(status()).toContainText('Beet salad was changed since you opened it, so yours was not saved.');
  await expect(how).toHaveValue('Roast them.');
  await page.getByRole('button', { name: 'Load the newer one' }).click();
  await expect(how).toHaveValue('Steam them.');
  await expect(how).toBeFocused();
  await page.getByRole('button', { name: 'Back to mine' }).click();
  await expect(how).toHaveValue('Roast them.');
  await form.getByRole('button', { name: 'Save the recipe' }).click();
  await expect(status()).toContainText('Beet salad saved.');
  expect(await stored()).toBe(`Beet salad: ${text.replace('Cook them.', 'Roast them.')}`);

  // How long it takes and what it is, the same way.
  await page.locator('#change summary').click();
  const cook = form.getByLabel('Minutes to cook it');
  await form.getByLabel('Minutes to prepare it').fill('10');
  await cook.fill('1 h 30');
  await form.getByLabel('What it is').selectOption('side');
  expect((await hub.admin.postJSON('/v1/plugins/family-hub/api/do', { op: 'recipe_change', id: beets, cook_minutes: '45' })).ok()).toBe(true);
  await form.getByRole('button', { name: 'Save the recipe' }).click();
  await expect(status()).toContainText('Beet salad was changed since you opened it, so yours was not saved.');
  await page.getByRole('button', { name: 'Load the newer one' }).click();
  await expect(cook).toHaveValue('45');
  await expect(cook).toBeFocused();
  await form.getByRole('button', { name: 'Save the recipe' }).click();
  await expect(status()).toContainText('Beet salad saved.');
  await page.reload();
  await expect(form.getByLabel('Minutes to prepare it')).toHaveValue('10');
  await expect(cook).toHaveValue('45');
  await expect(form.getByLabel('What it is')).toHaveValue('side');
});

test('a recipe is planned from the top of its page, on a phone', async () => {
  await page.setViewportSize({ width: 390, height: 844 });
  await page.goto(`/note?id=${ids.pasta}`);
  const link = page.getByRole('link', { name: 'Plan it or shop for it' });
  await expect(link).toBeVisible();
  expect((await link.boundingBox())!.y).toBeLessThan(844);
  await page.setViewportSize({ width: 1280, height: 720 });
});

test('a dinner says whose allergy it may not agree with', async () => {
  await createNote(hub.admin, { name: 'Peanut noodles', noteTypeId: tax!.notes.recipe, description: '## Ingredients\n\n- 250 g noodles\n- 3 tbsp peanut butter\n- 1 pinch nutmeg' });
  await page.goto(WEEK);
  await page.locator('#fh-live').waitFor();
  const res = await hub.editor.postJSON('/v1/plugins/family-hub/api/do', { op: 'dinners', week: today, [['monday', 'tuesday', 'wednesday', 'thursday', 'friday', 'saturday', 'sunday'][(new Date(`${today}T00:00:00Z`).getUTCDay() + 6) % 7]]: 'Peanut noodles' });
  expect(res.ok()).toBe(true);
  await page.reload();
  await expect(col(today).locator('.fh-allergy')).toHaveText('Allergy, Peanuts: Theo');
  await page.goto(HUB_PATH);
  await expect(page.locator('#today .fh-dinner .fh-allergy')).toHaveText('Allergy, Peanuts: Theo');
  await page.locator('#today .fh-need').first().getByRole('button', { name: /^Add/ }).click();
  await expect(status()).toContainText('to the shopping list');
  await page.goto(`${HUB_PATH}/shopping`);
  await expect(page.locator('.fh-buy', { hasText: 'peanut butter' }).locator('.fh-allergy')).toHaveText('Allergy, Peanuts: Theo');
  await expect(page.locator('.fh-buy', { hasText: 'nutmeg' }).locator('.fh-allergy')).toHaveCount(0);

  // It is said right after planning, and on a phone the mark stands below the ingredient.
  await page.setViewportSize({ width: 390, height: 844 });
  await page.goto(`${WEEK}?week=${addDays(monday, 112)}`);
  await page.locator('#plan-form').getByLabel('Monday').fill('Peanut noodles');
  await page.keyboard.press('Enter');
  await expect(status()).toContainText('Contains peanuts: Theo.');
  await page.locator('#week-shop > summary').click();
  const row = page.locator('#week-shop .fh-check', { hasText: 'peanut butter' });
  // At one moment: opening the panel scrolls.
  const [text, mark, box] = await row.evaluate((el) => ['strong', '.fh-allergy', '[type=checkbox]'].map((what) => el.querySelector(what)!.getBoundingClientRect().toJSON()));
  expect(text.x).toBeLessThan(box.x + box.width + 24);
  expect(mark.x).toBeGreaterThanOrEqual(box.x + box.width);
  expect(mark.y).toBeGreaterThanOrEqual(text.y + text.height - 2);
  await page.setViewportSize({ width: 1280, height: 720 });
});

test('what a past week left open can be carried to today', async () => {
  await createNote(hub.admin, { name: 'Pay the club fee', noteTypeId: tax!.notes.todo, meta: { status: 'open', due: addDays(monday, -14) } });
  await createNote(hub.admin, { name: 'Oil the bikes', noteTypeId: tax!.notes.todo, meta: { status: 'open', due: addDays(monday, -13) } });
  await page.goto(`${WEEK}?week=${addDays(monday, -14)}`);
  const left = page.locator('#left');
  await left.locator('summary').first().click();
  await expect(left).toContainText('Pay the club fee');
  await left.getByRole('button', { name: 'Move all to today' }).click();
  await expect(status()).toContainText('moved to');
  await expect(left).toHaveCount(0);
  await undo();
  await expect(left).toContainText('Oil the bikes');
});

test('a recipe name with markup stays text', async () => {
  await page.goto(`${WEEK}?week=${addDays(monday, 7)}`);
  await page.locator('#plan-form').getByLabel('Friday').fill('Soup <img src=x onerror=alert(1)> "best"');
  await page.keyboard.press('Enter');
  await expect(dinner(addDays(monday, 11)).locator('a')).toHaveText('Soup <img src=x onerror=alert(1)> "best"');
  await expect(page.locator('#fh-live img')).toHaveCount(0);
  await expect(page.locator('#week-shop-form li')).toHaveText(['1 leek for Soup <img src=x onerror=alert(1)> "best"']);
});

for (const [width, height] of [[1280, 900], [390, 844]]) {
  test(`at ${width} px there is no horizontal scroll and axe finds nothing`, async () => {
    await page.setViewportSize({ width, height });
    for (const url of [WEEK, `${WEEK}?week=${monday}`, `${WEEK}?week=${addDays(monday, -14)}`]) {
      await page.goto(url);
      await expect(page.locator('#week')).toBeVisible();
      expect(await page.evaluate(() => document.documentElement.scrollWidth - document.documentElement.clientWidth)).toBeLessThanOrEqual(0);
      const repeated = await page.evaluate(() => [...document.querySelectorAll('.fh-hub [id]')].map((e) => e.id).filter((id, i, all) => all.indexOf(id) !== i));
      expect(repeated).toEqual([]);
      // Seen from the top: opening scrolls, and the host's sticky header would lie over a row.
      await page.evaluate(() => document.querySelectorAll('.fh-reveal').forEach((d) => d.setAttribute('open', '')));
      await page.waitForTimeout(700);
      await page.evaluate(() => scrollTo({ top: 0, behavior: 'instant' }));
      const found = (await new AxeBuilder({ page }).include('.fh-hub').withTags(['wcag2a', 'wcag2aa', 'wcag21a', 'wcag21aa', 'wcag22aa']).analyze())
        .violations.filter((v) => v.impact === 'serious' || v.impact === 'critical');
      expect(found.map((v) => `${v.id}: ${v.nodes.map((n) => n.target.join(' ')).slice(0, 3).join(' | ')}`)).toEqual([]);
    }
    // A panel opens inside the window, whatever column it belongs to.
    await page.goto(`${WEEK}?week=${monday}`);
    for (const summary of await page.locator('.fh-week .fh-pop > summary').all()) {
      await summary.click();
      // It is moved into the window once it has opened, a moment after the tap.
      await expect.poll(async () => {
        const box = (await page.locator('.fh-pop[open] .fh-pop__body').boundingBox())!;
        return box.x >= 0 && box.x + box.width <= width;
      }).toBe(true);
      await page.keyboard.press('Escape');
    }
  });
}

test('a trip skips what repeats while they are away, and one Undo takes it back', async () => {
  const [first, last] = [addDays(today, 30), addDays(today, 37)];
  const week = (date: string) => `${WEEK}?week=${date}`;
  await page.setViewportSize({ width: 1280, height: 800 });
  // The way there from Coming up on Today.
  await page.goto(HUB_PATH);
  await page.locator('#coming-up').getByRole('link', { name: 'Skip what repeats while we are away' }).click();
  await expect(page).toHaveURL(new RegExp(`/week\\?week=.*#away-${ids.trip}$`));
  const away = page.locator('.fh-away');
  const line = (name: string) => away.getByRole('checkbox', { name: new RegExp(`^${name}`) });
  // Pets are fed and cleaned meanwhile, unless she says that nobody has to.
  await expect(line('Clean the litter box')).not.toBeChecked();
  await expect(away.locator('li', { hasText: 'Clean the litter box' })).toContainText('every day · 8 times');
  await expect(line('Climbing')).toBeChecked();
  expect((await new AxeBuilder({ page }).include('.fh-away').analyze()).violations).toEqual([]);
  await line('Climbing').focus();
  await away.getByRole('button', { name: 'Save', exact: true }).click();
  await expect(status()).toContainText('Skipped while you are away: ');
  await expect(status()).not.toContainText('litter box');
  // What goes on is not ticked when she comes back to the list.
  await expect(line('Clean the litter box')).not.toBeChecked();
  await expect(away).toContainText('Skipped already:');
  await undo();
  await expect(line('Climbing')).toBeChecked();
  // Helga does it meanwhile: hers for these days, and not skipped.
  await away.getByLabel('Meanwhile, Clean the litter box').selectOption({ label: 'Helga' });
  await away.getByRole('button', { name: 'Save', exact: true }).click();
  await expect(status()).toContainText('Clean the litter box: Helga, ');
  await expect(away).toContainText('Somebody does it meanwhile: Clean the litter box (Helga).');
  await expect(page.locator('.fh-week__daily')).toContainText('Clean the litter box (Helga');
  await undo();
  await expect(page.locator('.fh-week__daily')).not.toContainText('Clean the litter box (Helga');
  // With nothing left to skip the fold was gone. It comes back closed.
  if (!(await line('Clean the litter box').isVisible())) await away.getByText('Skip what repeats while we are away').click();
  await line('Clean the litter box').check();

  // The daily chore as well: one line in each of the two weeks, and one way back.
  await away.getByRole('button', { name: 'Save', exact: true }).click();
  await expect(status()).toContainText('Clean the litter box');
  const daily = page.locator('.fh-week__daily');
  for (const date of [first, last]) {
    await page.goto(week(date));
    // Off on some days of the week that is said in its line, and off all week it is crossed out.
    await expect(daily.locator('li', { hasText: /Clean the litter box.*not / })).toHaveCount(1);
    await expect(page.locator('.fh-item--off', { hasText: 'litter box' })).toHaveCount(0);
  }
  await expect(page.locator('.fh-item--off', { hasText: 'Climbing' }).or(page.locator('.fh-away', { hasText: 'Climbing' })).first()).toBeVisible();
  await daily.getByRole('button', { name: /^Do it on .+: Clean the litter box$/ }).click();
  await expect(status()).toContainText('Clean the litter box: back on');
  await expect(daily.locator('li', { hasText: /Clean the litter box.*not / })).toHaveCount(0);
  // A name has come to where the button was, and the card the host shows for it would lie over Undo.
  await page.mouse.move(0, 0);
  await undo();
  await expect(daily.locator('li', { hasText: /Clean the litter box.*not / })).toHaveCount(1);
});

test('while everybody is away no dinner is shopped for, and they are skipped with the rest', async () => {
  // The Friday to Sunday of a week without anything else.
  const week = addDays(monday, 35);
  await createGroup(hub.admin, { name: 'Harbour days', categoryId: tax!.groups.trip, meta: { starts_on: addDays(week, 4), ends_on: addDays(week, 6) } });
  await plan({ week, thursday: 'Vegetable curry', friday: 'Lentil soup', sunday: 'Ramen' });
  await page.goto(`${WEEK}?week=${week}`);
  await expect(page.locator('#week-shop-away')).toContainText('Not counted, because nobody is at home: Fri ');
  await page.locator('#week-shop-open').click();
  await expect(page.locator('#week-shop-form')).toContainText('cauliflower');
  await expect(page.locator('#week-shop-form')).not.toContainText('lentils');
  const away = page.locator('.fh-away', { hasText: 'Harbour days' });
  await away.getByText('Skip what repeats while we are away').click();
  const soup = away.getByRole('checkbox', { name: /^Lentil soup dinner · Fri / });
  await expect(soup).toBeChecked();
  await expect(away.getByRole('checkbox', { name: /^Ramen dinner · Sun / })).toBeChecked();
  await expect(away.getByRole('checkbox', { name: /^Vegetable curry/ })).toHaveCount(0);
  await away.getByRole('checkbox', { name: /^Ramen/ }).uncheck();
  await away.getByRole('button', { name: 'Save', exact: true }).click();
  await expect(status()).toContainText(/^Skipped while you are away: .*Lentil soup/);
  const form = page.locator('#plan-form');
  await expect(form.getByLabel('Friday')).toHaveValue('');
  await expect(form.getByLabel('Sunday')).toHaveValue('Ramen');
  await undo();
  await expect(form.getByLabel('Friday')).toHaveValue('Lentil soup');
});

test('what is added on a day of a trip says so, in the box and on its day', async () => {
  const inside = addDays(today, 32);
  await page.goto(`${WEEK}?week=${inside}`);
  await page.locator('#fh-capture-text').fill(`Pottery ${inside} 10:00`);
  await expect(page.locator('#fh-capture-note')).toContainText('You are away that day: Lake Holiday.');
  await page.locator('#fh-capture').getByRole('button', { name: 'Add', exact: true }).click();
  await expect(status()).toContainText('You are away that day: Lake Holiday.');
  await expect(col(inside).locator('li', { hasText: 'Pottery' })).toContainText('Lake Holiday that day');
  await undo();
  await expect(col(inside)).not.toContainText('Pottery');
  // Undo has put the line back into the box.
  await page.locator('#fh-capture-text').fill('');
});

test('a line without a day appears among those without one, and the message says so', async () => {
  await page.goto(WEEK);
  await page.locator('#fh-capture-text').fill('Descale the kettle');
  await expect(page.locator('#fh-capture-says')).toContainText('To-do: Descale the kettle');
  await page.locator('#fh-capture').getByRole('button', { name: 'Add', exact: true }).click();
  await expect(status()).toContainText(/To-do “[^”]*” added under “To do, no date yet”/);
  await expect(page.locator('#tray')).toContainText('Descale the kettle', { timeout: 2000 });
  await undo();
  // Undo has put the line back into the box.
  await page.locator('#fh-capture-text').fill('');
});

test('the names of the days stay in view on a laptop, under every panel', async () => {
  await page.setViewportSize({ width: 1280, height: 900 });
  await page.goto(`${WEEK}?week=${monday}`);
  const name = col(monday).locator('.fh-week__day');
  await page.evaluate((date) => {
    const column = document.querySelector(`[data-date="${date}"]`)!.getBoundingClientRect();
    scrollBy({ top: column.bottom - 260, behavior: 'instant' });
  }, monday);
  await expect(name).toBeInViewport({ ratio: 0.99 });
  // Below the bar of the host, which sticks as well.
  const header = await page.locator('header.header').boundingBox();
  expect((await name.boundingBox())!.y).toBeGreaterThanOrEqual(header!.y + header!.height - 1);
  await page.locator('.fh-week__plus').nth(1).evaluate((plus: HTMLElement) => plus.click());
  const panel = page.locator('.fh-pop[open] .fh-pop__body');
  await expect(panel).toBeVisible();
  const covered = await panel.evaluate((el) => {
    const box = el.getBoundingClientRect();
    const top = document.elementFromPoint(box.left + box.width / 2, Math.max(box.top, 60) + 12);
    return el.contains(top);
  });
  expect(covered).toBe(true);
  await page.keyboard.press('Escape');
});

test('after a dinner was chosen the page stays at that day, with the focus on its button', async () => {
  await page.setViewportSize({ width: 390, height: 844 });
  await page.goto(`${WEEK}?week=${addDays(monday, 140)}`);
  const cell = col(addDays(monday, 142)).locator('.fh-week__dinner');
  await cell.locator('summary').first().click();
  await cell.locator('input[type=text]').fill('Dumplings');
  await cell.locator('.fh-pop__body').getByRole('button', { name: 'Save', exact: true }).click();
  await expect(status()).toContainText('Dumplings');
  await expect(cell.locator('summary').first()).toBeFocused();
  await expect(cell).toBeInViewport();
});

test('on a phone the week of one person can be seen, and what comes every day is a row like the others', async () => {
  const chores: number[] = [];
  for (const name of ['wipe the table', 'water the herbs', 'fold the towels', 'sort the socks', 'feed the snail']) {
    chores.push(await createNote(hub.admin, { name, noteTypeId: tax!.notes.todo, meta: { status: 'open', due: today, repeats: 'daily' } }));
  }
  await page.setViewportSize({ width: 390, height: 844 });
  await page.goto(WEEK);
  // One line until she opens it: the days come first.
  const daily = page.locator('.fh-week__daily');
  await expect(daily).toBeHidden();
  await page.locator('#week-every > summary').click();
  await expect(page.locator('#week-every > summary')).toContainText(/\d+ of \d+ open/);
  const first = daily.locator('li').filter({ visible: true }).first();
  const [row, dots] = [await first.boundingBox(), await first.locator('summary.fh-dots').boundingBox()];
  expect(dots!.x + dots!.width).toBeGreaterThan(row!.x + row!.width - 12);
  expect(dots!.y).toBeLessThan(row!.y + 12);
  await expect(daily).toBeVisible();
  await expect(daily.getByText('feed the snail').or(daily.getByText('wipe the table')).first()).toBeVisible();

  // The days gone by are folded, with the names in them.
  await expect(page.locator('.fh-who__name', { hasText: 'Lena' }).filter({ visible: true }).first()).toBeVisible();
  await page.getByRole('navigation', { name: 'Filter by person' }).getByRole('link', { name: 'Mira' }).click();
  await expect(page.locator('.fh-who__name', { hasText: 'Mira' }).filter({ visible: true }).first()).toBeVisible();
  await expect(page.locator('.fh-who__name', { hasText: 'Lena' })).toHaveCount(0);
  // It holds for the next week as well.
  await page.getByRole('link', { name: /^(Next week|Plan next week)$/ }).click();
  await expect(page.getByRole('navigation', { name: 'Filter by person' }).locator('[aria-current]')).toContainText('Mira');
  for (const id of chores) await hub.admin.postForm(`/v1/note/delete?Id=${id}`, {});
});

test('the "+" of a cell keeps the page where it is and leads to the new entry', async () => {
  await page.setViewportSize({ width: 1280, height: 800 });
  await page.goto(`${WEEK}?week=${addDays(monday, 147)}`);
  const plus = col(addDays(monday, 149)).locator('[data-fh-add]').last();
  await plus.scrollIntoViewIfNeeded();
  await plus.click();
  await expect(page.locator(':focus')).toHaveAttribute('name', 'text');
  const before = await page.evaluate(() => scrollY);
  await page.keyboard.type('call the piano tuner');
  await page.keyboard.press('Enter');
  // On the button beside it: on the link the host would open the card of the entry over the next cells.
  await expect(col(addDays(monday, 149)).getByLabel('Change: call the piano tuner')).toBeFocused();
  await page.waitForTimeout(400);
  await expect(page.locator('#hovercard-popover')).toBeHidden();
  expect(Math.abs(await page.evaluate(() => scrollY) - before)).toBeLessThan(200);
});

test('what comes every day keeps its tick for today, and it opens it again', async () => {
  const id = await createNote(hub.admin, { name: 'brush the cat', noteTypeId: tax!.notes.todo, ownerId: ids.lena, meta: { status: 'open', due: today, repeats: 'daily' } });
  await page.goto(WEEK);
  const row = page.locator('.fh-week__daily li', { hasText: 'brush the cat' });
  await row.getByRole('button', { name: 'Done: brush the cat' }).click();
  await expect(row).toContainText('(Lena, done today)');
  await row.getByRole('button', { name: 'Open again: brush the cat' }).click();
  await expect(row.getByRole('button', { name: 'Done: brush the cat' })).toBeVisible();
  // Whose it is can be changed for one round with one more tap.
  await row.getByLabel('Change: brush the cat').click();
  await row.getByRole('group', { name: 'Give this one to' }).getByRole('button', { name: 'Mira' }).click();
  await expect(status()).toContainText('Mira');
  await hub.admin.postForm(`/v1/note/delete?Id=${id}`, {});
});

test('a panel opened right after a tick stays, with what she types', async () => {
  const id = await createNote(hub.admin, { name: 'post the parcel', noteTypeId: tax!.notes.todo, meta: { status: 'open', due: addDays(monday, 156) } });
  await page.goto(`${WEEK}?week=${addDays(monday, 154)}`);
  // The page is fetched after the tick, and the answer comes while she types.
  let slow = 0;
  await page.route(`**${WEEK}?week=*`, async (route) => {
    slow++;
    await new Promise((resolve) => { setTimeout(resolve, 900); });
    await route.continue();
  });
  await page.getByRole('button', { name: 'Done: post the parcel' }).click();
  await expect.poll(() => slow).toBeGreaterThan(0);
  const add = col(addDays(monday, 157)).locator('.fh-week__add');
  await add.locator('summary').click();
  await expect(add.locator('[name=text]')).toBeFocused();
  await page.keyboard.type('call the plumber', { delay: 80 });
  await expect(add.locator('[name=text]')).toHaveValue('call the plumber');
  // Closed, the page is brought up to date: what is done has left the days ahead.
  await add.locator('[name=text]').fill('');
  await page.keyboard.press('Escape');
  await expect(page.getByRole('link', { name: 'post the parcel', exact: true })).toHaveCount(0);
  await page.unroute(`**${WEEK}?week=*`);
  await hub.admin.postForm(`/v1/note/delete?Id=${id}`, {});
});

test('on a phone the days gone by are folded, and today comes first', async () => {
  await page.setViewportSize({ width: 390, height: 844 });
  await page.goto(WEEK);
  const past = page.locator('.fh-week__col--past');
  await expect(page.locator('.fh-week__col:visible').first()).toHaveAttribute('data-date', today);
  if (await past.count()) {
    await page.getByText('Earlier this week').click();
    await expect(past.first()).toBeVisible();
  }
  // Today's heading is on the first screen, with everything overdue in one line above it.
  await page.goto(WEEK);
  const heading = await col(today).locator('.fh-week__day').boundingBox();
  expect(heading!.y + heading!.height).toBeLessThan(844);
  const late = page.locator('#late');
  await expect(late.getByRole('listitem').first()).toBeHidden();
  await late.locator('summary').first().click();
  await expect(late.getByRole('listitem')).toHaveCount(2);

  // Monday to Sunday stay in reach, and lead to their day.
  const days = page.getByRole('navigation', { name: 'Days of this week' });
  await expect(days.getByRole('link')).toHaveCount(7);
  await expect(days.locator('[aria-current="date"]')).toHaveAttribute('href', `#day-${today}`);
  for (const link of [days.getByRole('link').first(), days.getByRole('link').last()]) {
    await link.click();
    const target = page.locator((await link.getAttribute('href'))!);
    await expect(target).toBeInViewport();
    const [strip, day] = [await days.boundingBox(), await target.boundingBox()];
    expect(strip!.height).toBeLessThanOrEqual(52);
    expect(strip!.y).toBeLessThan(60);
    expect(day!.y).toBeGreaterThanOrEqual(strip!.y + strip!.height - 1);
    expect((await link.boundingBox())!.height).toBeGreaterThanOrEqual(44);
  }
  // The examples of the box come up over the page: nothing below it moves.
  await page.goto(WEEK);
  const before = await page.locator('.fh-week__nav').boundingBox();
  expect(before!.y).toBeLessThan(400);
  await page.locator('#fh-capture-text').focus();
  await expect(page.locator('#fh-capture-hint')).toBeVisible();
  expect((await page.locator('.fh-week__nav').boundingBox())!.y).toBe(before!.y);
  expect(errors).toEqual([]);
});

const DAYS = ['monday', 'tuesday', 'wednesday', 'thursday', 'friday', 'saturday', 'sunday'];
const dayOf = (date: string) => DAYS[(new Date(`${date}T00:00:00Z`).getUTCDay() + 6) % 7];
const sideways = () => page.evaluate(() => document.documentElement.scrollWidth - document.documentElement.clientWidth);

test('tonight\'s dinner is changed where it stands, on Today and on Shopping', async () => {
  await page.setViewportSize({ width: 390, height: 844 });
  await plan({ week: today, [dayOf(today)]: 'Mushroom risotto' });
  await createNote(hub.admin, { name: 'Barley broth', noteTypeId: tax!.notes.recipe, description: '## Ingredients\n\n- 200 g barley\n- 3.5 leeks' });
  for (const [url, box] of [[HUB_PATH, '#today .fh-dinnerline'], [`${HUB_PATH}/shopping`, '.fh-shop__dinner .fh-dinnerline']]) {
    await page.goto(url);
    const line = page.locator(box).first();
    await expect(line).toContainText('Mushroom risotto');
    await line.getByLabel(/^Change dinner/).click();
    const panel = line.locator('.fh-pop__body').first();
    const edge = (await panel.boundingBox())!;
    expect(edge.x).toBeGreaterThanOrEqual(0);
    expect(edge.x + edge.width).toBeLessThanOrEqual(390);
    await expect(panel.getByRole('button', { name: /^No dinner/ })).toBeVisible();
    await expect(panel.getByRole('group', { name: 'Move to another day' })).toBeVisible();
    await panel.getByLabel(/^Dinner on/).fill('Barley broth');
    await panel.getByRole('button', { name: 'Save' }).click();
    // What is missing is named, and half a leek is not sold.
    await expect(status()).toContainText('Barley broth. Not on the list');
    await expect(line).toContainText('Barley broth');
    await expect(page.locator('.fh-need').first()).toContainText('200 g barley and 4 leeks.');
    expect(await sideways()).toBeLessThanOrEqual(0);
    await undo();
    await expect(line).toContainText('Mushroom risotto');
  }
});

test('more than three missing things lead to the open list of the week', async () => {
  await createNote(hub.admin, { name: 'Okra stew', noteTypeId: tax!.notes.recipe, description: '## Ingredients\n\n- 300 g okra\n- 2 limes\n- allspice\n- sumac' });
  await plan({ week: today, [dayOf(today)]: 'Okra stew' });
  await page.goto(HUB_PATH);
  // Right here, and only those of tonight.
  const need = page.locator('#today .fh-need').first();
  await need.getByText('Look through them').click();
  await expect(need.locator('form')).toContainText('300 g okra');
  expect((await new AxeBuilder({ page }).include('#today .fh-need').analyze()).violations).toEqual([]);
  await need.getByLabel('sumac').uncheck();
  await need.getByRole('button', { name: 'Add the ticked ones to the list' }).click();
  await expect(status()).toContainText('Left out this time: sumac.');
  await expect(page.locator('#today .fh-need', { hasText: 'Look through them' })).toHaveCount(0);
  await undo();
  await page.goto(`${WEEK}?week=${today}`);
  // The message after planning leads to the list of the week, however often.
  await plan({ week: today, [dayOf(today)]: '' });
  await page.reload();
  await page.locator(`#plan-${dayOf(today)}`).fill('Okra stew');
  await page.keyboard.press('Enter');
  await expect(status()).toContainText('ingredients missing');
  if (await page.locator('#week-shop').getAttribute('open') !== null) await page.locator('#week-shop > summary').click();
  await expect(page.locator('#week-shop-form')).toBeHidden();
  await page.locator('#fh-toast').getByRole('button', { name: 'Look through them' }).click();
  await expect(page.locator('#week-shop-form')).toBeVisible();
  await expect(page.locator('#week-shop > summary')).toBeFocused();
  // The message would lie over the button of the list.
  await expect(page.locator('#fh-toast')).toBeHidden();
});

test('Return goes on to the next day of the plan', async () => {
  await page.goto(`${WEEK}?week=${addDays(monday, 371)}`);
  const form = page.locator('#plan-form');
  await form.getByLabel('Monday').fill('Beetroot soup');
  await page.keyboard.press('Enter');
  await expect(form.getByLabel('Tuesday')).toBeFocused();
  await page.keyboard.type('Celery bake');
  await page.keyboard.press('Enter');
  await expect(form.getByLabel('Wednesday')).toBeFocused();
  await expect(status()).toContainText('Celery bake');
  await page.reload();
  await expect(form.getByLabel('Monday')).toHaveValue('Beetroot soup');
  await expect(form.getByLabel('Tuesday')).toHaveValue('Celery bake');
});

test('a wrong number for a new recipe is said, and stays to be read beside its field', async () => {
  await page.goto(WEEK);
  await page.locator('#week-recipe-open').click();
  const form = page.locator('#recipe-form');
  await form.getByLabel('Name of the dish').fill('Sauerbraten');
  await form.getByLabel(/^For how many/).fill('four');
  await page.locator('#recipe-save').click();
  await expect(status()).toHaveText('For how many is it? Write a number, like 4.');
  await expect(form.getByLabel(/^For how many/)).toBeFocused();
  await expect(page.locator('#fh-toast')).toBeVisible();
  await form.getByLabel(/^For how many/).fill('');
  await form.getByLabel('Name of the dish').fill('');
});

test('a dish that is nearly a recipe is asked about on Shopping, and a long name stays on the card', async () => {
  await page.setViewportSize({ width: 390, height: 844 });
  await plan({ week: today, [dayOf(today)]: 'tomato pasta' });
  await page.goto(`${HUB_PATH}/shopping`);
  await page.getByRole('button', { name: 'Pasta with tomato sauce: in place of tomato pasta' }).click();
  await expect(page.locator('.fh-shop__dinner .fh-dinner a')).toHaveText('Pasta with tomato sauce');
  const words = 'Slowly braised shoulder of something with roots and herbs from the garden and a sauce that has simmered all day long';
  for (const name of [words.slice(0, 112).trim(), 'Rindfleischetikettierung'.repeat(5).slice(0, 112)]) {
    await plan({ week: today, [dayOf(today)]: name });
    for (const url of [HUB_PATH, `${HUB_PATH}/shopping`, WEEK]) {
      await page.goto(url);
      await page.evaluate(() => document.querySelectorAll('.fh-reveal').forEach((d) => d.setAttribute('open', '')));
      expect(await sideways(), url).toBeLessThanOrEqual(0);
      const out = await page.evaluate((start) => [...document.querySelectorAll<HTMLElement>('.fh-hub #fh-live .fh-btn, .fh-hub .fh-dinner')].filter((el) => el.checkVisibility() && el.textContent!.toLowerCase().includes(start))
        .filter((el) => el.getBoundingClientRect().right > innerWidth || el.scrollWidth > el.clientWidth + 1).map((el) => el.textContent), name.slice(0, 12).toLowerCase());
      expect(out, url).toEqual([]);
    }
  }
  // Beside a long dish the day to change places with stays in one piece.
  const tomorrow = addDays(today, 1);
  await plan({ week: tomorrow, [dayOf(tomorrow)]: words });
  await plan({ week: today, [dayOf(today)]: 'Lentil soup' });
  await page.goto(HUB_PATH);
  await page.locator('#today .fh-dinnerline').first().locator('details').evaluateAll((all) => all.forEach((d) => d.setAttribute('open', '')));
  const label = page.locator('#today .fh-dinnerline').first().locator('.fh-btn', { hasText: words }).locator('.fh-day');
  expect((await label.boundingBox())!.height).toBeLessThan(30);
  await plan({ week: tomorrow, [dayOf(tomorrow)]: '' });
  await plan({ week: today, [dayOf(today)]: '' });
  await page.setViewportSize({ width: 1280, height: 720 });
});

test('a dinner without reception waits in its field, says so, and is sent later', async () => {
  const week = addDays(monday, 119);
  await page.goto(`${WEEK}?week=${week}`);
  const form = page.locator('#plan-form');
  await page.route('**/api/do', (route) => route.abort());
  await form.getByLabel('Monday').fill('Ramen');
  await page.keyboard.press('Tab');
  await expect(status()).toContainText('No connection. This is kept on this device');
  await expect(form.getByLabel('Monday')).toHaveValue('Ramen');
  await expect(form.getByLabel('Monday')).toHaveAccessibleDescription('not sent yet');
  await form.getByLabel('Tuesday').fill('Tacos');
  await page.keyboard.press('Tab');
  await expect(form.getByText('not sent yet')).toHaveCount(2);
  // She thinks again, still without a line: the last word counts.
  await form.getByLabel('Monday').fill('Udon');
  await page.keyboard.press('Tab');
  // Meanwhile somebody else plans that Tuesday.
  await plan({ week, tuesday: 'Pizza' }, hub.admin);
  await page.unroute('**/api/do');
  await expect(form.getByText('not sent yet')).toHaveCount(0, { timeout: 15_000 });
  await expect(form.getByLabel('Monday')).toHaveValue('Udon');
  await page.reload();
  await expect(form.getByLabel('Monday')).toHaveValue('Udon');
  await expect(form.getByLabel('Tuesday')).toHaveValue('Tacos');

  // The page is closed before the line is back.
  await page.route('**/api/do', (route) => route.abort());
  await form.getByLabel('Friday').fill('Sushi');
  await page.keyboard.press('Tab');
  await expect(form.getByText('not sent yet')).toHaveCount(1);
  await plan({ week, friday: 'Stew' }, hub.admin);
  await page.goto('about:blank');
  await page.unroute('**/api/do');
  await page.goto(HUB_PATH);
  await expect(status()).toContainText(/1 change from earlier was sent\. Dinner on .+: Sushi instead of Stew, which .+ just added\./, { timeout: 10_000 });
  await undo();
  await page.goto(`${WEEK}?week=${week}`);
  await expect(form.getByLabel('Friday')).toHaveValue('Stew');
});

test('the form for a recipe folds away once it is saved, and one line in the box is a recipe, too', async () => {
  await page.goto(`${WEEK}?week=${addDays(monday, 126)}`);
  await page.locator('#week-recipe-open').click();
  const form = page.locator('#recipe-form');
  await form.getByLabel('Name of the dish').fill('Pea soup');
  await form.getByLabel('Ingredients, one per line').fill('500 g peas');
  await page.locator('#recipe-save').click();
  await expect(status()).toContainText('Recipe saved: Pea soup.');
  await expect(form).toBeHidden();
  await expect(page.locator('#week-recipe-open')).toBeFocused();
  await page.locator('#week-recipe-open').click();
  await expect(form.getByLabel('Name of the dish')).toHaveValue('');

  await page.goto(HUB_PATH);
  await page.locator('#fh-capture-text').fill('recipe pancakes: 200 g flour, 2 eggs');
  await expect(page.locator('#fh-capture-says')).toHaveText('Recipe: pancakes · 200 g flour, 2 eggs');
  await expect(page.locator('#fh-capture [name=kind]:checked')).toHaveCount(0);
  await page.keyboard.press('Enter');
  await expect(status()).toContainText('Recipe saved: pancakes. 2 ingredients: 200 g flour and 2 eggs.');
  await undo();
  expect((await listAll(hub.admin, '/v1/notes')).some((n) => (n.Name ?? n.name) === 'pancakes')).toBe(false);
  expect(errors).toEqual([]);
});

test('a link typed as a dinner asks for the name, and the recipe is that link and a photo', async () => {
  const week = addDays(monday, 168);
  const link = `https://www.example.org/${'a-very-long-way/'.repeat(14)}satay?id=4&x=1`;
  await page.setViewportSize({ width: 390, height: 844 });
  await page.goto(`${WEEK}?week=${week}`);
  await page.locator('#plan-form').getByLabel('Thursday').fill(link);
  await page.keyboard.press('Tab');
  const form = page.locator('#recipe-form');
  await expect(form.getByLabel('Ingredients, one per line')).toBeFocused();
  await expect(form.getByLabel('Name of the dish')).toHaveValue('Satay');
  await expect(form.getByLabel('Link (optional)')).toHaveValue(link);
  expect((await new AxeBuilder({ page }).include('#recipe-form').analyze()).violations).toEqual([]);
  await form.getByLabel('Name of the dish').fill('Cashew noodles');
  await form.locator('#recipe-photos').setInputFiles({ name: 'page.png', mimeType: 'image/png',
    buffer: Buffer.from('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==', 'base64') });
  await page.locator('#recipe-save').click();
  await expect(status()).toContainText('Recipe saved: Cashew noodles, with its photo. No ingredients yet. It is the dinner on Thu ');
  await expect(page.locator('#plan-form').getByLabel('Thursday')).toHaveValue('Cashew noodles');
  await expect(page.locator('#week-bare li', { hasText: 'Cashew noodles' })).toContainText('no ingredients yet');

  await status().getByRole('link', { name: 'Open' }).click();
  await expect(page.getByRole('link', { name: 'example.org', exact: true })).toHaveAttribute('href', link);
  expect(await page.evaluate(() => document.documentElement.scrollWidth)).toBeLessThanOrEqual(390);

  // No other address becomes a link.
  await page.goto(`${WEEK}?week=${week}`);
  await page.locator('#week-recipe-open').click();
  await form.getByLabel('Name of the dish').fill('Trap');
  await page.locator('#recipe-more-open').click();
  await form.getByLabel('Link (optional)').fill('javascript:alert(1)');
  await page.locator('#recipe-save').click();
  await expect(status()).toContainText('That is no web address');
  await expect(form.getByLabel('Name of the dish')).toHaveValue('Trap');
  await form.getByLabel('Link (optional)').fill('');
  await form.getByLabel('Name of the dish').fill('');
  await page.setViewportSize({ width: 1280, height: 720 });
});

test('"Recipe lasagne" with a photo, in the box, is a recipe', async () => {
  await page.goto(HUB_PATH);
  await page.locator('#fh-capture-photos').setInputFiles({ name: 'page.png', mimeType: 'image/png',
    buffer: Buffer.from('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==', 'base64') });
  await page.locator('#fh-capture-text').fill('Recipe lasagne');
  await expect(page.locator('#fh-capture-says')).toHaveText('Recipe: lasagne · no ingredients yet');
  await page.locator('#fh-capture-text').press('Enter');
  await expect(status()).toContainText('Recipe saved: lasagne, with its photo. No ingredients yet.');
  await undo();
  await expect(status()).toContainText('Removed again, with its photo.');
  // Undo gives the line and its photo back to the box, where the next line would take the photo along.
  await expect(page.locator('#fh-capture-text')).toHaveValue('Recipe lasagne');
  await page.getByRole('button', { name: 'Remove page.png' }).click();
  await page.locator('#fh-capture-text').fill('');
});

test('"No dinner", eating out and a number of people work in the box and in the field of a day', async () => {
  await createNote(hub.admin, { name: 'Bean stew', noteTypeId: tax!.notes.recipe, meta: { servings: 4 }, description: '## Ingredients\n\n- 500 g beans\n- 3 leeks' });
  const week = addDays(monday, 301);
  await page.goto(`${WEEK}?week=${week}`);
  const thursday = page.locator('#plan-form').getByLabel('Thursday');
  await thursday.fill('bean stew for 8');
  await page.keyboard.press('Tab');
  await expect(status()).toContainText('Bean stew for 8. Not on the list: 1 kg beans and 6 leeks.');
  await expect(thursday).toHaveValue('Bean stew for 8');
  await page.locator('#week-shop-open').click();
  await expect(page.locator('#week-shop-form')).toContainText('1 kg beans');
  await expect(page.locator('#week-shop-form')).toContainText('6 leeks');

  await page.goto(HUB_PATH);
  const box = page.locator('#fh-capture-text');
  const day = addDays(week, 3);
  await box.fill(`no dinner on ${day}`);
  await expect(page.locator('#fh-capture-says')).toContainText('No dinner on Thu ');
  await expect(page.locator('#fh-capture-says')).toContainText('instead of Bean stew for 8');
  await box.press('Enter');
  await expect(status()).toContainText('No dinner planned for Thu ');
  await undo();
  await page.goto(`${WEEK}?week=${week}`);
  await expect(thursday).toHaveValue('Bean stew for 8');
  await thursday.fill('we eat out');
  await page.keyboard.press('Tab');
  await expect(thursday).toHaveValue('Eating out');
  await thursday.fill('No dinner');
  await page.keyboard.press('Tab');
  await expect(status()).toContainText('No dinner planned for Thu ');
  await expect(thursday).toHaveValue('');
});

test('a recipe that is only a photo shows it on its page and above the ingredients, and its form has every field', async () => {
  const photo = { name: 'page.png', mimeType: 'image/png',
    buffer: Buffer.from('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==', 'base64') };
  await page.goto(WEEK);
  await page.locator('#week-recipe-open').click();
  const form = page.locator('#recipe-form');
  await form.getByLabel('Name of the dish').fill('Cheese dumplings');
  await form.locator('#recipe-photos').setInputFiles(photo);
  // The words of a recipe that was begun are kept, a photo cannot be.
  await page.reload();
  await page.getByText('Unfinished recipe: Cheese dumplings').click();
  await expect(page.locator('#recipe-draft')).toBeVisible();
  await expect(page.locator('#recipe-draft')).toContainText('It is not saved yet. Add the photo again.');
  await expect(form.getByLabel('Name of the dish')).toHaveValue('Cheese dumplings');
  await form.locator('#recipe-photos').setInputFiles(photo);
  await page.locator('#recipe-save').click();
  await expect(status()).toContainText('Recipe saved: Cheese dumplings, with its photo.');

  await status().getByRole('link', { name: 'Open' }).click();
  await expect(page.getByRole('img', { name: 'Photo of Cheese dumplings' })).toBeVisible();
  await page.getByRole('link', { name: 'Change this recipe' }).click();
  const change = page.getByRole('form', { name: 'Change Cheese dumplings' });
  await expect(change.getByRole('img', { name: 'Photo of Cheese dumplings' })).toBeVisible();
  expect((await new AxeBuilder({ page }).include('#fh-live').analyze()).violations).toEqual([]);
  await change.getByLabel('For how many (optional)').fill('4');
  await change.getByLabel('Link (optional)').fill('https://example.org/dumplings');
  await change.getByLabel('Ingredients, one per line').fill('500 g flour\n4 eggs');
  await change.getByRole('button', { name: 'Save the recipe' }).click();
  await expect(status()).toContainText('Cheese dumplings saved. It is for 4. 2 ingredients: 500 g flour and 4 eggs.');
  await page.reload();
  await expect(change.getByLabel('For how many (optional)')).toHaveValue('4');
  await expect(change.getByLabel('Link (optional)')).toHaveValue('https://example.org/dumplings');
  await expect(change.getByRole('img')).toHaveCount(0);
});

test('the message folds to its Undo when she goes on, and does not cover what she opened', async () => {
  const week = addDays(monday, 161);
  for (const [width, height] of [[1280, 800], [390, 844]]) {
    await page.setViewportSize({ width, height });
    await plan({ week, monday: 'Vegetable curry', wednesday: 'Lentil soup' });
    await page.goto(`${WEEK}?week=${week}`);
    await page.locator('#week-recipe-open').click();
    const form = page.locator('#recipe-form');
    await form.getByLabel('Name of the dish').fill(`Crumble ${width}`);
    await form.getByLabel('Ingredients, one per line').fill('4 apples');
    await page.locator('#recipe-save').click();
    await expect(status()).toContainText('Recipe saved: Crumble');
    await page.locator('#week-shop-open').click();
    const toast = page.locator('#fh-toast');
    await expect(toast).toHaveClass(/fh-toast--tucked/);
    await expect(toast.getByRole('button', { name: /^Undo: / })).toBeVisible();
    await expect(status()).toBeHidden();
    const add = page.locator('#week-shop-form').getByRole('button', { name: 'Add the ticked ones to the list' });
    await expect.poll(async () => {
      const [button, message] = [(await add.boundingBox())!, (await toast.boundingBox())!];
      return button.y + button.height <= message.y && button.y > 0;
    }).toBe(true);
    // It still takes back what it says.
    await toast.getByRole('button', { name: /^Undo: / }).click();
    await expect(status()).toContainText('Removed again.');
  }
  await page.setViewportSize({ width: 1280, height: 720 });
});

test('a cell is for its person unless the line names somebody else, and its + is not covered', async () => {
  const week = addDays(monday, 133);
  await page.goto(`${WEEK}?week=${week}`);
  const plus = page.locator(`[data-fh-add="add-${addDays(week, 4)}"][data-who="${ids.jonas}"]`);
  const says = page.locator('.fh-pop[open] [data-says]');
  await plus.click();
  await expect(page.locator(`#add-${addDays(week, 4)} [name=text]`)).toBeFocused();
  await page.keyboard.type('tidy shelf');
  await expect(says).toContainText('Jonas');
  await page.keyboard.press('Enter');
  await expect(status()).toContainText(/To-do “[^”]*” added for Jonas/);
  // One short row: the + has a strip of its own under the dots.
  await plus.click();
  await expect(page.locator(`#add-${addDays(week, 4)} [name=text]`)).toBeFocused();
  await expect(page.locator(`#add-${addDays(week, 4)}`)).toHaveAttribute('open', '');
  await page.keyboard.type('Lena: tidy desk');
  await expect(says).toContainText('Lena');
  await page.keyboard.press('Enter');
  await expect(status()).toContainText(/To-do “[^”]*” added for Lena/);
  await plus.click();
  await expect(page.locator(`#add-${addDays(week, 4)} [name=text]`)).toBeFocused();
  await page.keyboard.type('Theo dentist 15:00');
  await expect(says).toContainText('Theo, with Jonas');
  await page.keyboard.press('Escape');
  // Begun and left there: still there in that cell, and not in the one of somebody else.
  const text = page.locator(`#add-${addDays(week, 4)} [name=text]`);
  await plus.click();
  await expect(text).toHaveValue('Theo dentist 15:00');
  await page.keyboard.press('Escape');
  await page.locator(`[data-fh-add="add-${addDays(week, 4)}"][data-who=""]`).click();
  await expect(text).toHaveValue('');
  await page.keyboard.press('Escape');

  // The dish can be typed at once.
  await page.goto(`${WEEK}?week=${addDays(week, 7)}`);
  await page.locator('.fh-week__dinner summary').first().click();
  await expect(page.locator('.fh-pop[open] input[type=text]')).toBeFocused();
  await page.keyboard.type('Udon');
  await page.keyboard.press('Enter');
  await expect(status()).toContainText(': Udon.');
  // The next week opens at its days.
  await page.getByRole('navigation', { name: 'Choose a week' }).getByRole('link', { name: 'Following week' }).click();
  await expect(page.locator('.fh-week__day').first()).toBeInViewport();
});

test('two days of one course change together when she says so, and two people take turns', async () => {
  await page.goto(HUB_PATH);
  const box = page.locator('#fh-capture-text');
  await box.fill('Lena piano every Monday and Thursday 17:00');
  await box.press('Enter');
  await expect(status()).toContainText('Lena');
  const week = addDays(monday, 21);
  await page.goto(`${WEEK}?week=${week}`);
  await page.getByLabel('Change: piano').first().click();
  const panel = page.locator('.fh-pop[open]');
  await unfold(panel);
  await panel.getByLabel('Time', { exact: true }).fill('18:00');
  await panel.getByRole('button', { name: 'Only Mon from now on' }).click();
  await expect(status()).toContainText('now at 18:00');
  await page.getByRole('button', { name: 'Thursday as well' }).click();
  await expect(page.locator('.fh-week .fh-item', { hasText: 'piano' }).getByText('18:00')).toHaveCount(2);

  // Each day knows the other one: it is ticked, and to untick it ends it.
  await expect(page.locator('.fh-week .fh-item', { hasText: 'piano' }).first()).toContainText('every Mon and Thu');
  await page.getByLabel('Change: piano').first().click();
  const thursday = panel.getByRole('checkbox', { name: 'Thu' });
  await everyTime(panel);
  await expect(thursday).toBeChecked();
  await thursday.uncheck();
  await panel.getByRole('button', { name: 'Only Mon from now on' }).click();
  await expect(status()).toContainText('no longer on Thursday');
  await expect(page.locator('.fh-week .fh-item', { hasText: 'piano' })).toHaveCount(1);
  await page.getByRole('button', { name: 'Undo' }).click();
  await expect(page.locator('.fh-week .fh-item', { hasText: 'piano' })).toHaveCount(2);

  // The round before a change does not say that it is the last one.
  await page.getByLabel('Change: piano').last().click();
  await unfold(panel);
  await panel.getByLabel('Time', { exact: true }).fill('18:30');
  await panel.getByRole('button', { name: 'Only Thu from now on' }).click();
  await expect(status()).toContainText('now at 18:30');
  await page.goto(`${WEEK}?week=${addDays(week, -7)}`);
  const before = page.locator('.fh-week .fh-item', { hasText: 'piano' }).last();
  await expect(before).toContainText('at 18:30');
  await expect(before).not.toContainText('for the last time');
  await page.goto(`${WEEK}?week=${week}`);

  // One time that was moved goes with the series, and comes back with it.
  await page.getByLabel('Change: piano').first().click();
  await unfold(panel);
  await panel.getByLabel('Day', { exact: true }).fill(addDays(week, 1));
  await panel.getByRole('button', { name: /^Only \w+ \d/ }).click();
  await expect(status()).toContainText('this time on');
  await page.goto(`${WEEK}?week=${addDays(week, 7)}`);
  await page.locator('.fh-week .fh-item', { hasText: 'piano' }).first().getByLabel('Change: piano').click();
  await panel.getByText('Stop or remove').click();
  await panel.getByRole('button', { name: /^Remove every Mon/ }).click();
  await expect(status()).toContainText(/^Removed piano on Monday, also Tue \d+ \w+\. Thursday stays as before/);
  await page.getByRole('button', { name: 'Undo' }).click();
  await expect(status()).toContainText('Undone.');
  await expect(page.locator('.fh-week .fh-item', { hasText: 'piano' })).not.toHaveCount(0);

  await page.goto(HUB_PATH);
  await box.fill('empty the compost every Saturday');
  await box.press('Enter');
  await expect(status()).toContainText('Whose job is it?');
  await page.goto(`${WEEK}?week=${week}`);
  await page.getByLabel('whose job?: empty the compost').click();
  await page.locator('.fh-pop[open]').getByLabel(/^On \w+/).selectOption({ label: 'Jonas' });
  await page.locator('.fh-pop[open]').getByLabel('Then', { exact: true }).selectOption({ label: 'Jonas' });
  await page.getByRole('button', { name: 'Take turns' }).click();
  await expect(status()).toContainText('Jonas is chosen twice.');
  await page.locator('.fh-pop[open]').getByLabel('Then', { exact: true }).selectOption({ label: 'Mira' });
  await page.locator('.fh-pop[open]').getByLabel('And then').selectOption({ label: 'Lena' });
  await page.getByRole('button', { name: 'Take turns' }).click();
  await expect(status()).toContainText(/from Sat .* on Jonas in turns with Mira and Lena\. What comes before that stays as it is\./);

  // Every day by turns: the line above the week says who has which day.
  await page.goto(HUB_PATH);
  await box.fill('Jonas and Lena take turns: feed the hamster every day');
  await box.press('Enter');
  await expect(status()).toContainText('every day');
  await page.goto(`${WEEK}?week=${week}`);
  // The holidays on the lake begin on that weekend.
  await expect(page.locator('.fh-week__daily li', { hasText: 'feed the hamster' })).toContainText(/\((Jonas|Lena) Mon, Wed, Fri, Sun(, away [\w ,]+)? · (Lena|Jonas) Tue, Thu, Sat(, away [\w ,]+)?\)/);
  expect(errors).toEqual([]);
});

test('what was done stays in its week, round by round, also when it is ticked on its own page', async () => {
  await page.goto(HUB_PATH);
  const box = page.locator('#fh-capture-text');
  await box.fill('Lena feed the turtle every week on Sundays');
  await box.press('Enter');
  await expect(status()).toContainText('Lena');
  const url = (await page.locator('.fh-toast a').first().getAttribute('href'))!;
  // `monday` is the one of next week.
  const sunday = addDays(monday, -1);
  // "Done" on the page of a chore is about this round, and the chore goes on.
  await page.goto(url);
  await page.getByRole('button', { name: 'Done this time' }).click();
  await expect(page.locator('.fh-done-once')).toContainText('Next time');
  await page.locator('.fh-done-once').getByRole('button', { name: 'Undo' }).click();
  await expect(page.locator('.fh-done-once')).toContainText('is open again');
  await page.getByRole('button', { name: 'Done this time' }).click();
  await expect(page.locator('.fh-done-once')).toContainText('Next time');
  await page.goto(`${WEEK}?week=${monday}`);
  await col(addDays(sunday, 7)).getByRole('button', { name: 'Done: feed the turtle' }).click();
  await expect(status()).toContainText('Next time');
  const done = (day: string) => col(day).locator('.fh-item--ticked', { hasText: 'feed the turtle' });
  await expect(done(addDays(sunday, 7))).toHaveCount(1);
  await page.goto(`${WEEK}?week=${addDays(monday, -7)}`);
  await expect(done(sunday)).toHaveCount(1);
  await expect(done(sunday).getByRole('button')).toHaveCount(0);

  // The last one can be named without looking for "Until", and on a phone what opens there is on the screen.
  const wide = page.viewportSize()!;
  await page.setViewportSize({ width: 390, height: 844 });
  await page.goto(`${WEEK}?week=${addDays(monday, 7)}`);
  const pop = await openPop('Change: feed the turtle');
  await pop.getByText('Stop or remove').click();
  await expect(pop.locator('.fh-more .fh-btn').last()).toBeInViewport({ ratio: 1 });
  await page.setViewportSize(wide);
  await pop.getByRole('button', { name: /^Stop after this one/ }).click();
  await expect(status()).toContainText('until');
  await page.goto(`${WEEK}?week=${addDays(monday, 14)}`);
  await expect(page.locator('#week .fh-week')).not.toContainText('feed the turtle');
  expect(errors).toEqual([]);
});

test('bins that are nobody\'s can go out on another day after a holiday, and one time does not become a second series', async () => {
  // In turns from the first tap on: the row is the first one's, and the next week's the other's.
  const shed = await createGroup(hub.admin, { name: 'Garden Shed', categoryId: tax!.groups.residence, meta: { trash_days: ['tuesday'] } });
  await page.goto(`${WEEK}?week=${monday}`);
  // Nobody's yet, it has the menu of every chore.
  const menu = await openPop('Change: Bins out: Garden Shed');
  await unfold(menu);
  await menu.getByLabel('Repeats').selectOption('biweekly');
  await menu.getByRole('button', { name: /from now on/ }).click();
  await expect(status()).toContainText('every 2 weeks');
  await page.getByRole('button', { name: 'Undo' }).click();
  await expect(status()).toContainText('Undone.');
  await page.getByLabel('whose job?: Bins out: Garden Shed').click();
  await page.locator('.fh-pop[open]').getByRole('button', { name: 'Take turns' }).click();
  await expect(status()).toContainText(/Jonas (has )?Tue/);
  const bins = (day: string, who: string) => col(day).locator('.fh-who', { has: page.locator('.fh-who__name', { hasText: who }) }).getByText('Bins out: Garden Shed');
  await expect(bins(addDays(monday, 1), 'Jonas')).toBeVisible();
  await page.goto(`${WEEK}?week=${addDays(monday, 7)}`);
  await expect(bins(addDays(monday, 8), 'Lena')).toBeVisible();
  for (const n of await listAll(hub.admin, '/v1/notes')) {
    if ((n.Name ?? n.name) === 'Bins out: Garden Shed') await hub.admin.postForm(`/v1/note/delete?Id=${n.ID ?? n.id}`, {});
  }
  await hub.admin.postForm(`/v1/group/delete?Id=${shed}`, {});

  await page.goto(HUB_PATH);
  const box = page.locator('#fh-capture-text');
  await box.fill('Lena chess every Friday 16:00');
  await box.press('Enter');
  await expect(status()).toContainText('Lena');
  const week = addDays(monday, 14);
  await page.goto(`${WEEK}?week=${week}`);
  let pop = await openPop('Change: Lena chess');
  await unfold(pop);
  await pop.getByLabel('Day').first().fill(addDays(week, 5));
  await pop.getByRole('button', { name: /^Only Sat/ }).click();
  await expect(status()).toContainText('this time on');
  pop = await openPop('Change: Lena chess');
  await unfold(pop);
  await pop.locator('.fh-about > summary').click();
  await expect(pop).toContainText('Once in place of Fri 16:00');
  await expect(pop.getByLabel('Repeats')).toHaveCount(0);
  expect(errors).toEqual([]);
});


test('one time that was moved goes back with one tap, and a later round says why it cannot be ticked', async () => {
  const day = addDays(monday, 16);
  const id = await createNote(hub.admin, { name: 'shake the rugs', noteTypeId: tax!.notes.todo, ownerId: ids.lena, meta: { status: 'open', due: day, repeats: 'weekly', with: 'in turns with Theo' } });
  await page.goto(HUB_PATH);
  const box = page.locator('#fh-capture-text');
  await box.fill('Lena recorder every Wednesday 16:30');
  await box.press('Enter');
  await expect(status()).toContainText('Lena');
  await page.goto(`${WEEK}?week=${addDays(monday, 14)}`);
  const recorder = () => page.locator('#week li.fh-item', { has: page.getByRole('link', { name: 'recorder' }) });
  let pop = await openPop('Change: recorder');
  await pop.getByRole('group', { name: 'Move this one to' }).getByRole('button', { name: /^Fri/ }).click();
  await expect(recorder()).toContainText('usually Wed 16:30');
  pop = await openPop('Change: recorder');
  await pop.getByRole('button', { name: /^Back to Wed/ }).click();
  await expect(status()).toContainText('back to Wed');
  await expect(recorder()).toHaveCount(1);
  await expect(col(day).getByRole('link', { name: 'recorder' })).toBeVisible();
  await expect(recorder()).toContainText('every Wed');

  // Another weekday, with a time changed in the same go: nothing typed is lost, one Undo.
  pop = await openPop('Change: recorder');
  await unfold(pop);
  await pop.getByLabel('Time', { exact: true }).fill('16:45');
  await everyTime(pop);
  await pop.getByRole('group', { name: 'Every Wed, and as well on' }).getByLabel('Fri', { exact: true }).check();
  await expect(pop.getByRole('button', { name: 'Save this time' })).toBeHidden();
  // Only what comes every week has further weekdays.
  await pop.getByLabel('Repeats', { exact: true }).selectOption('biweekly');
  await expect(pop.getByRole('group', { name: 'Every Wed, and as well on' })).toBeHidden();
  await pop.getByLabel('Repeats', { exact: true }).selectOption('weekly');
  await expect(pop.getByLabel('Fri', { exact: true })).toBeChecked();
  await pop.getByRole('button', { name: 'Save from now on' }).click();
  await expect(status()).toContainText('every Fri as well');
  await expect(recorder()).toHaveCount(2);
  await expect(recorder().first()).toContainText('16:45');
  await expect(recorder().last()).toContainText('16:45');
  await undo();
  await expect(recorder()).toHaveCount(1);
  await expect(recorder()).toContainText('16:30');

  // Skipped and put back, it is whose it was; whoever takes turns with her comes first.
  pop = await openPop('Change: shake the rugs');
  await expect(pop.getByRole('group', { name: 'Give this one to' }).getByRole('button').first()).toContainText('Theo');
  await pop.getByRole('button', { name: /^Skip it this time/ }).click();
  const rugs = () => col(day).locator('.fh-who', { hasText: 'shake the rugs' });
  await expect(rugs()).toContainText('Lena');
  await rugs().getByRole('button', { name: /^Put back/ }).click();
  await expect(rugs().getByRole('button', { name: 'Done: shake the rugs' })).toBeVisible();
  await expect(rugs()).toContainText('Lena');

  await page.goto(`${WEEK}?week=${addDays(monday, 21)}`);
  await page.getByRole('button', { name: 'Not yet: shake the rugs' }).click();
  await expect(status()).toContainText('is done');
  await page.getByRole('button', { name: /^Tick Wed/ }).click();
  await expect(status()).toContainText('Done: shake the rugs');
  await expect(page.getByRole('button', { name: 'Done: shake the rugs' })).toBeVisible();
  await hub.admin.postForm(`/v1/note/delete?Id=${id}`, {});
  expect(errors).toEqual([]);
});

test('school holidays pause the lessons of the children, and an event can get a tick', async () => {
  const at = (n: number) => addDays(monday, n);
  const named = (iso: string) => new Date(`${iso}T00:00:00Z`).toLocaleDateString('en-GB', { day: 'numeric', month: 'long', year: 'numeric', timeZone: 'UTC' });
  await page.setViewportSize({ width: 390, height: 844 });
  await page.goto(HUB_PATH);
  const box = page.locator('#fh-capture-text');
  const say = async (line: string) => {
    await box.fill(line);
    await expect(page.locator('#fh-capture-says')).not.toBeEmpty();
    await box.press('Enter');
    await expect(status()).toContainText('added');
  };
  await say('Ballet Lena every Tuesday 16:00');
  await say(`School holidays ${named(at(21))} to ${named(at(34))}`);
  await page.getByRole('button', { name: 'Skip what repeats then' }).click();
  await expect(page).toHaveURL(/skip=\d+#away-\d+$/);
  const list = page.locator('.fh-away', { hasText: 'School holidays' });
  await expect(list.locator('details').first()).toHaveAttribute('open', '');
  await expect(list).toContainText('Ticked is what the children go to, and what is for school');
  await expect(list.getByRole('checkbox', { name: /ballet/i })).toBeChecked();
  const results = await new AxeBuilder({ page }).include('.fh-away').analyze();
  expect(results.violations).toEqual([]);
  await list.getByRole('button', { name: 'Skip what is ticked' }).click();
  await expect(status()).toContainText('Ballet');
  await expect(status()).toContainText('Skipped from');

  // Every day at a time: practice, or something to tick.
  await page.goto(HUB_PATH);
  await say('kettle bells every day 23:58');
  await page.getByRole('button', { name: 'Make it a to-do' }).click();
  await expect(status()).toContainText('kettle bells: a to-do now');
  await page.goto(WEEK);
  await page.locator('#week-every > summary').click();
  const pop = await openPop('Change: kettle bells');
  await pop.getByText('Time, who or how often').click();
  await expect(pop.getByRole('group', { name: 'Move this one to' })).toBeHidden();
  // On another day the buttons say what they do, and the monthly rhythms follow it.
  await pop.getByLabel('Repeats', { exact: true }).selectOption('weekly');
  const thursday = new Date(`${addDays(monday, 40).slice(0, 8)}01T00:00Z`);
  while (thursday.getUTCDay() !== 4) thursday.setUTCDate(thursday.getUTCDate() + 1);
  await pop.getByLabel('Day', { exact: true }).fill(thursday.toISOString().slice(0, 10));
  await expect(pop.getByRole('button', { name: 'Thu from now on' })).toBeVisible();
  await expect(pop.getByLabel('Repeats', { exact: true }).locator('option[value=month_weekday]')).toHaveText('Every month on the first Thursday');
  await expect(pop.getByLabel('Repeats', { exact: true }).locator('option[value=month_last]')).toHaveText('Every month on the last Thursday');
  await page.setViewportSize({ width: 1280, height: 900 });
  expect(errors).toEqual([]);
});

test('a new hour is for all days of a club or for one, a lesson is off in the holidays for good, and nobody needs to take him', async () => {
  const errors: string[] = [];
  page.on('pageerror', (e) => errors.push(e.message));
  await page.setViewportSize({ width: 1280, height: 900 });
  const small = await createGroup(hub.admin, { name: 'Pim Example', categoryId: tax!.groups.person, meta: { role: 'child', birthday: `${Number(today.slice(0, 4)) - 6}-01-02` } });
  const week = addDays(monday, 56);
  const clubs: number[] = [];
  for (const n of [0, 2, 4]) {
    clubs[clubs.length] = await createGroup(hub.admin, { name: 'Unicycle club', categoryId: tax!.groups.event, ownerId: small, meta: { date: addDays(monday, 7 + n), time: '14:00', time_to: '15:00', repeats: 'weekly' } });
  }
  await page.goto(`${WEEK}?week=${week}`);
  const rows = page.locator('.fh-week .fh-item', { hasText: 'Unicycle club' });
  await expect(rows).toHaveCount(3);
  const open = async () => {
    await rows.first().getByLabel('Change: Unicycle club').click();
    const pop = page.locator('.fh-pop[open]');
    const more = pop.locator('.fh-change');
    if (await more.count() && !(await more.evaluate((el) => (el as HTMLDetailsElement).open))) await more.locator('> summary').click();
    return pop;
  };
  let pop = await open();
  const each = pop.getByRole('button', { name: 'Mon, Wed and Fri from now on' });
  await expect(pop.getByRole('button', { name: 'Only Mon from now on' })).toBeVisible();
  // Another day is for one of them.
  await pop.getByLabel('Day', { exact: true }).fill(addDays(week, 1));
  await expect(each).toBeHidden();
  await pop.getByLabel('Day', { exact: true }).fill(week);
  await expect(each).toBeVisible();
  await pop.getByLabel('Time', { exact: true }).fill('14:30');
  await each.click();
  await expect(status()).toContainText('Unicycle club: at 14:30 on Mon, Wed and Fri');
  await expect(rows.locator('.fh-clock', { hasText: '14:30' })).toHaveCount(3);
  await page.goto(`${WEEK}?week=${addDays(week, -7)}`);
  await expect(rows.locator('.fh-clock', { hasText: '14:00' })).toHaveCount(3);

  // Not in the school holidays: said once, and the ones that are added later leave it out as well.
  await page.goto(`${WEEK}?week=${week}`);
  pop = await open();
  await everyTime(pop);
  const results = await new AxeBuilder({ page }).include('.fh-pop[open]').analyze();
  expect(results.violations).toEqual([]);
  await pop.getByLabel('Not in the school holidays').check();
  await expect(pop.getByRole('button', { name: 'Save this time' })).toBeHidden();
  await each.click();
  await expect(status()).toContainText('Unicycle club: not in the school holidays');
  await expect(rows.first()).toContainText('in term time');
  pop = await open();
  await everyTime(pop);
  await expect(pop.getByLabel('Not in the school holidays')).toBeChecked();
  await expect(pop.getByLabel('Repeats', { exact: true }).locator('option', { hasText: 'Every school day' })).toHaveCount(1);
  await pop.getByLabel('Not in the school holidays').uncheck();
  await pop.getByRole('button', { name: 'Only Mon from now on' }).click();
  await expect(status()).toContainText('in the school holidays as well');

  // The club is at school.
  await page.goto(`${WEEK}?week=${week}`);
  await rows.first().getByText('who takes Pim?').click();
  await page.locator('.fh-pop[open]').getByRole('button', { name: /^Nobody needs to/ }).click();
  await expect(status()).toContainText('nobody needs to take Pim');
  await expect(rows).toHaveCount(3);
  await expect(rows.getByText('who takes Pim?')).toHaveCount(0);
  // The later tests have their own evenings, and nobody of that name.
  const parts = await rows.locator('a[href*="/group?id="]').evaluateAll((all) => all.map((a) => new URL((a as HTMLAnchorElement).href).searchParams.get('id')));
  for (const id of new Set([...clubs.map(String), ...parts, String(small)])) await hub.admin.postForm(`/v1/group/delete?Id=${id}`, {});
  expect(errors).toEqual([]);
});

test('another rhythm that is typed changes what is there, and its own page has the way to skip it', async () => {
  const club = await createGroup(hub.admin, { name: 'Trapeze', categoryId: tax!.groups.event, ownerId: ids.lena, meta: { date: addDays(today, 2), time: '17:00', repeats: 'weekly' } });
  const chore = await createNote(hub.admin, { name: 'Rinse the aquarium', noteTypeId: tax!.notes.todo, meta: { status: 'open', due: addDays(today, 3), repeats: 'biweekly' } });
  await page.setViewportSize({ width: 390, height: 844 });
  await page.goto(HUB_PATH);
  const box = page.locator('#fh-capture-text');
  const says = page.locator('#fh-capture-says');
  await box.fill('trapeze every two weeks from now on');
  await expect(says).toContainText('Trapeze: every 2 weeks instead of every');
  await box.press('Enter');
  await expect(status()).toContainText('Trapeze: every 2 weeks, next on');
  const read = async (path: string, id: number) => (await (await hub.admin.get(path, { id })).json());
  expect((await read('/v1/group', club)).Meta).toMatchObject({ repeats: 'biweekly', date: addDays(today, 2) });
  await page.getByRole('button', { name: 'Undo' }).click();
  await expect(status()).toContainText('Undone');
  expect((await read('/v1/group', club)).Meta.repeats).toBe('weekly');

  await box.fill('rinse aquarium every 3 weeks');
  await page.getByRole('button', { name: 'Change it to every 3 weeks' }).click();
  await expect(status()).toContainText('Rinse the aquarium: every 3 weeks, next on');
  expect((await read('/v1/note', chore)).Meta.repeats).toBe('three_weekly');
  await page.goto(`/note?id=${chore}`);
  await page.getByRole('link', { name: 'Skip, move or pause it' }).click();
  await expect(page.locator('.fh-week .fh-item', { hasText: 'Rinse the aquarium' })).toHaveCount(1);
  await hub.admin.postForm(`/v1/group/delete?Id=${club}`, {});
  await hub.admin.postForm(`/v1/note/delete?Id=${chore}`, {});
  await page.setViewportSize({ width: 1280, height: 900 });
});

test('each daily chore has its own tick, and what was changed and then skipped can be put back', async () => {
  // One after the other, so that their numbers are: the tick of the first was on the second.
  const first = await createNote(hub.admin, { name: 'Feed the geese', noteTypeId: tax!.notes.todo, meta: { status: 'open', due: today, repeats: 'daily' } });
  await createNote(hub.admin, { name: 'Water the herbs', noteTypeId: tax!.notes.todo, meta: { status: 'open', due: addDays(today, 1), repeats: 'daily' } });
  await createGroup(hub.admin, { name: 'Fencing', categoryId: tax!.groups.event, meta: { date: addDays(today, 7), time: '17:00', repeats: 'weekly' } });
  expect((await (await hub.editor.postJSON('/v1/plugins/family-hub/api/do', { op: 'done', rule: 'todo_due', id: first, due: today })).json()).ok).toBe(true);
  await page.goto(WEEK);
  const every = page.locator('#week-every');
  if (!(await every.evaluate((el: HTMLDetailsElement) => el.open))) await every.locator('> summary').click();
  await expect(every.getByRole('button', { name: 'Open again: Feed the geese' })).toHaveCount(1);
  await expect(every.locator('li', { hasText: 'Water the herbs' })).not.toContainText('done');
  await expect(every.locator('li', { hasText: 'Water the herbs' }).locator('.fh-item--ticked')).toHaveCount(0);

  const next = `${WEEK}?week=${monday}`;
  await page.goto(next);
  let pop = await openPop('Change: Fencing');
  await unfold(pop);
  await pop.getByLabel('Time', { exact: true }).fill('18:00');
  await pop.getByRole('button', { name: 'Save this time' }).click();
  await expect(status()).toContainText('this time on');
  await page.goto(next);
  pop = await openPop('Change: Fencing');
  await pop.getByRole('button', { name: 'Skip it this time' }).click();
  await expect(status()).toContainText('Fencing: not on');
  await page.goto(next);
  await page.getByRole('button', { name: 'Put back: Fencing' }).click();
  await expect(status()).toContainText('Fencing: back on');
  await expect(page.locator('.fh-week .fh-item', { hasText: 'Fencing' })).toContainText('17:00');
});

test('the Add of a day reads an hour, a round that is off or moved, and asks at the line', async () => {
  const week = addDays(monday, 147);
  const jumps = await createGroup(hub.admin, { name: 'Trampoline', categoryId: tax!.groups.event, meta: { date: addDays(week, 2), time: '17:00', repeats: 'weekly' } });
  await page.goto(`${WEEK}?week=${week}`);
  const add = page.locator(`#add-${addDays(week, 2)}`);
  const line = add.locator('[name=text]');
  const says = add.locator('[data-says]');
  await add.locator('summary').first().click();
  await line.fill('Theo dentist 9');
  await expect(says).toContainText('09:00 · Theo');
  await expect(add.getByLabel('Time', { exact: true })).toHaveValue('09:00');
  await line.fill('all of us zoo');
  await expect(says).toContainText('all of us');
  await expect(add.getByLabel('Who')).toHaveValue('all');
  // It stands between the line and the fields, not under them.
  expect((await says.boundingBox())!.y).toBeLessThan((await add.getByLabel('Who').boundingBox())!.y);
  await line.fill('yoga 7');
  await add.getByRole('button', { name: 'Make it 19:00' }).click();
  await expect(says).toContainText('19:00');
  await expect(line).toBeFocused();
  await page.keyboard.press('Enter');
  await expect(status()).toContainText('19:00');
  await add.locator('summary').first().click();
  await line.fill('trampoline moved to friday');
  await expect(says).toContainText('only this time, instead of Wed');
  await line.fill('trampoline cancelled');
  await expect(says).toContainText('Skip Trampoline');
  await page.keyboard.press('Enter');
  await expect(status()).toContainText('Trampoline: not on Wed');
  await page.goto(`${WEEK}?week=${week}`);
  await expect(page.getByRole('button', { name: 'Put back: Trampoline' })).toHaveCount(1);
  await hub.admin.postForm(`/v1/group/delete?Id=${jumps}`, {});
});

test('what the holidays skipped comes back when they end sooner or are cancelled', async () => {
  const at = (n: number) => addDays(monday, 175 + n);
  const lena = ids.lena;
  await createGroup(hub.admin, { name: 'Tap dance', categoryId: tax!.groups.event, ownerId: lena, meta: { date: at(1), time: '16:00', repeats: 'weekly' } });
  await createGroup(hub.admin, { name: 'School holidays', categoryId: tax!.groups.event, meta: { date: at(0), ends_on: at(13) } });
  await page.goto(`${WEEK}?week=${at(0)}`);
  const list = page.locator('.fh-away', { hasText: 'School holidays' });
  await list.getByText('Skip what repeats on these days').click();
  await list.getByRole('button', { name: 'Skip what is ticked' }).click();
  await expect(status()).toContainText('Skipped from');
  const off = page.locator('.fh-item--off', { hasText: 'Tap dance' });
  await expect(off).toHaveCount(1);

  const pop = page.locator('.fh-pop[open]');
  await page.getByLabel('Change: School holidays').first().click();
  await pop.getByLabel('Last day', { exact: true }).fill(at(6));
  await pop.getByRole('button', { name: /^Save all/ }).click();
  await expect(status()).toContainText(/School holidays: until .*\. .* (is|are) back\./);
  await expect(off).toHaveCount(1);
  await page.goto(`${WEEK}?week=${at(7)}`);
  await expect(off).toHaveCount(0);

  await page.goto(`${WEEK}?week=${at(0)}`);
  await page.getByLabel('Change: School holidays').first().click();
  await pop.getByRole('button', { name: 'Remove all days' }).click();
  await expect(status()).toContainText(/Removed School holidays\. .* (is|are) back\./);
  await expect(off).toHaveCount(0);
  await undo();
  await expect(off).toHaveCount(1);
});

test('who takes Theo goes in turns, one day of a daily chore is skipped, and the bins are Jonas\'s just this week', async () => {
  const at = (n: number) => addDays(monday, 196 + n);
  const theo = ids.theo;
  await createGroup(hub.admin, { name: 'Judo', categoryId: tax!.groups.event, ownerId: theo, meta: { date: at(2), time: '16:00', repeats: 'weekly' } });
  await createNote(hub.admin, { name: 'Brush the pony', noteTypeId: tax!.notes.todo, meta: { status: 'open', due: at(0), repeats: 'daily' } });
  await page.goto(`${WEEK}?week=${at(0)}`);
  const judo = page.locator('.fh-week .fh-item', { hasText: 'Judo' });
  await judo.locator('summary', { hasText: 'who takes Theo?' }).click();
  const ask = page.locator('.fh-pop[open]');
  expect((await new AxeBuilder({ page }).include('.fh-pop[open]').analyze()).violations).toEqual([]);
  await ask.getByLabel(/^On Wed/).selectOption({ label: 'Mira' });
  await ask.getByLabel('Then', { exact: true }).selectOption({ label: 'Jonas' });
  await ask.getByRole('button', { name: 'Take turns' }).click();
  await expect(status()).toContainText('from now on Mira in turns with Jonas. Mira has Wed');
  await expect(judo.filter({ hasText: 'with Mira, in turns with Jonas' })).toHaveCount(1);

  // Its panel gives this one away, and shows the turns as they are.
  const own = judo.filter({ has: page.locator('.fh-item__meta', { hasText: 'in turns with' }) });
  await own.getByLabel('Change: Judo').click();
  await ask.locator('summary', { hasText: 'Change the turns' }).click();
  await expect(ask.getByLabel(/^On Wed/)).toHaveValue('Mira');
  await ask.getByRole('group', { name: 'This time with' }).getByRole('button', { name: 'Helga' }).click();
  await expect(status()).toContainText('Judo: this time on');
  await page.goto(`${WEEK}?week=${at(7)}`);
  await expect(judo.filter({ hasText: 'with Jonas, in turns with Mira' })).toHaveCount(1);

  // The day first, by keyboard, then what happens on it.
  await page.goto(`${WEEK}?week=${at(0)}`);
  await openPop('Change: Brush the pony');
  await expect(ask.getByRole('radio')).toHaveCount(7);
  await ask.getByRole('radio').first().focus();
  await page.keyboard.press('ArrowRight');
  await expect(ask.getByRole('radio').nth(1)).toBeChecked();
  expect((await new AxeBuilder({ page }).include('.fh-pop[open]').analyze()).violations).toEqual([]);
  await ask.getByRole('button', { name: 'Skip it: Brush the pony' }).click();
  await expect(status()).toContainText(/Brush the pony: not on Tue /);
  await openPop('Change: Brush the pony');
  await ask.getByRole('radio').nth(1).check();
  await ask.getByRole('button', { name: 'Jonas: Brush the pony, this one' }).click();
  await expect(status()).toContainText(/Brush the pony: this time on Wed .*, Jonas\./);

  const shed = await createGroup(hub.admin, { name: 'Allotment', categoryId: tax!.groups.residence, meta: { trash_days: ['tuesday'] } });
  await page.goto(`${WEEK}?week=${monday}`);
  await page.getByLabel('whose job?: Bins out: Allotment').click();
  await ask.getByRole('button', { name: 'Jonas: Bins out: Allotment, this time' }).click();
  await expect(status()).toContainText(/Bins out: Allotment: (given to Jonas this time|this time on Tue .*, Jonas)\./);
  await undo();
  await hub.admin.postForm(`/v1/group/delete?Id=${shed}`, {});
  expect(errors).toEqual([]);
});

test('dinners without a recipe are one line each, and go on the list together', async () => {
  const week = addDays(monday, 308);
  await createNote(hub.admin, { name: 'Shakshuka deluxe', noteTypeId: tax!.notes.recipe, description: 'From [example.org](https://example.org/shakshuka)' });
  await page.setViewportSize({ width: 390, height: 844 });
  await page.goto(`${WEEK}?week=${week}#dinners`);
  const form = page.locator('#plan-form');
  await form.getByLabel('Monday').fill('Shakshuka deluxe');
  await page.keyboard.press('Tab');
  await expect(status()).toContainText('Shakshuka deluxe. No ingredients yet.');
  await expect(page.locator('#fh-toast').getByRole('button', { name: 'Add them' })).toBeVisible();
  await form.getByLabel('Tuesday').fill('Kohlrabi schnitzel');
  await page.keyboard.press('Tab');
  await expect(status()).toContainText('Kohlrabi schnitzel. No recipe yet.');
  const bare = page.locator('#week-bare');
  await expect(bare).toContainText('2 dinners without a recipe');
  await expect(bare.getByRole('listitem')).toHaveCount(2);
  // To buy it as it is or to write it down for good, and the rest behind the dots.
  await expect(bare.getByRole('link', { name: 'Write it down: Kohlrabi schnitzel' })).toBeVisible();
  await expect(bare.getByRole('link', { name: 'Add the ingredients: Shakshuka deluxe' })).toBeVisible();
  await bare.getByLabel('More for: Kohlrabi schnitzel').click();
  await expect(bare.getByRole('button', { name: 'Needs nothing: Kohlrabi schnitzel' })).toBeVisible();
  expect((await new AxeBuilder({ page }).include('#week-bare').analyze()).violations).toEqual([]);
  expect(await page.evaluate(() => document.documentElement.scrollWidth)).toBeLessThanOrEqual(390);
  await page.keyboard.press('Escape');
  await page.getByRole('button', { name: 'Put both on the list' }).click();
  await expect(status()).toContainText('Added shakshuka deluxe and kohlrabi schnitzel to the shopping list.');
  await expect(bare).toHaveCount(0);
  await undo();
  await expect(bare.getByRole('listitem')).toHaveCount(2);
  await page.setViewportSize({ width: 1280, height: 720 });
});

test('a recipe without steps has an empty field for them, on both ways to it', async () => {
  const week = addDays(monday, 315);
  const id = await createNote(hub.admin, { name: 'Plain pancakes', noteTypeId: tax!.notes.recipe, description: '## Ingredients\n\n- 3 eggs\n- 1 l milk\n- flour' });
  await plan({ week, monday: 'Plain pancakes' });
  await page.goto(`${WEEK}?week=${week}`);
  await page.locator('#week-shop > summary').click();
  await page.locator(`#ing-${id} > summary`).click();
  await expect(page.locator(`#ing-${id}`).getByLabel('How to make it (optional)')).toHaveValue('');
  await page.goto(`/note?id=${id}`);
  await page.getByRole('link', { name: 'Change this recipe' }).click();
  const how = page.locator(`#recipe-${id}`).getByLabel('How to make it (optional)');
  await expect(how).toHaveValue('');
  await how.fill('Mix and fry.');
  await page.locator(`#recipe-${id}`).getByRole('button', { name: 'Save the recipe' }).click();
  await expect(status()).toContainText('Plain pancakes saved.');
  const note = (await listAll(hub.admin, '/v1/notes')).find((n) => (n.ID ?? n.id) === id)!;
  expect(note.Description ?? note.description).toBe('## Ingredients\n\n- 3 eggs\n- 1 l milk\n- flour\n\n## How to make it\n\nMix and fry.');
});

test('"What is for dinner?" is answered, and "move" asks before two dinners swap', async () => {
  await plan({ week: today, [dayOf(today)]: 'Lentil soup' });
  await page.goto(HUB_PATH);
  const box = page.locator('#fh-capture-text');
  await box.fill('what is for dinner');
  await expect(page.locator('#fh-capture-says')).toHaveText('Dinner tonight: Lentil soup.');
  await box.press('Enter');
  await expect(status()).toContainText('Dinner tonight: Lentil soup.');
  await expect(page.locator('#fh-toast').getByRole('button', { name: 'Undo' })).toBeHidden();
  await expect(box).toHaveValue('');
  const [from, to] = [addDays(monday, 7), addDays(monday, 8)];
  await plan({ week: from, monday: 'Quince tagine', tuesday: 'Fennel gratin' });
  await box.fill(`move quince tagine to ${to}`);
  await expect(page.locator('#fh-capture-says')).toContainText('has Fennel gratin already.');
  await box.press('Enter');
  await expect(status()).toContainText('Nothing has changed.');
  await page.locator('#fh-toast').getByRole('button', { name: 'Swap them' }).click();
  await expect(status()).toContainText('Quince tagine moved to');
  await page.goto(`${WEEK}?week=${from}`);
  await expect(page.locator('#plan-form').getByLabel('Tuesday')).toHaveValue('Quince tagine');
  await expect(page.locator('#plan-form').getByLabel('Monday')).toHaveValue('Fennel gratin');
  await plan({ week: from, monday: '', tuesday: '' });
  await plan({ week: today, [dayOf(today)]: '' });
});

test('a series that moves takes along what was left out of it, and one Undo brings it back', async () => {
  const at = (n: number) => addDays(monday, 224 + n);
  await createGroup(hub.admin, { name: 'Unicycling', categoryId: tax!.groups.event, ownerId: ids.lena, meta: { date: at(1), time: '16:00', repeats: 'weekly' } });
  await createGroup(hub.admin, { name: 'School holidays', categoryId: tax!.groups.event, meta: { date: at(14), ends_on: at(20) } });
  const off = (date: string) => col(date).locator('.fh-item--off', { hasText: 'Unicycling' });
  const pop = page.locator('.fh-pop[open]');
  await page.goto(`${WEEK}?week=${at(7)}`);
  await openPop('Change: Unicycling');
  await pop.getByRole('button', { name: 'Skip it this time' }).click();
  await expect(status()).toContainText('Unicycling: not on Tue');
  await page.goto(`${WEEK}?week=${at(14)}`);
  const list = page.locator('.fh-away', { hasText: 'School holidays' });
  await list.getByText('Skip what repeats on these days').click();
  await list.getByRole('button', { name: 'Skip what is ticked' }).click();
  await expect(off(at(15))).toHaveCount(1);

  await page.goto(`${WEEK}?week=${at(0)}`);
  await openPop('Change: Unicycling');
  await unfold(pop);
  await pop.getByLabel('Day', { exact: true }).fill(at(2));
  await pop.getByRole('button', { name: 'Wed from now on' }).click();
  await expect(status()).toContainText(/Wed .* is skipped in place of Tue /);
  await expect(status()).toContainText(/Wed .* stays skipped: School holidays\./);
  await undo();
  await page.goto(`${WEEK}?week=${at(7)}`);
  await expect(off(at(8))).toHaveCount(1);
  await page.goto(`${WEEK}?week=${at(14)}`);
  await expect(off(at(15))).toHaveCount(1);

  await page.goto(`${WEEK}?week=${at(0)}`);
  await openPop('Change: Unicycling');
  await unfold(pop);
  await pop.getByLabel('Day', { exact: true }).fill(at(2));
  await pop.getByRole('button', { name: 'Wed from now on' }).click();
  await expect(status()).toContainText('stays skipped');
  for (const n of [9, 16]) {
    await page.goto(`${WEEK}?week=${at(n)}`);
    await expect(off(at(n))).toHaveCount(1);
    const quiet = col(at(n)).locator('.fh-paused > details > summary', { hasText: 'Unicycling' });
    if (await quiet.count()) await quiet.click();
    await expect(off(at(n)).getByRole('button', { name: /^(Put back|It takes place on .+): Unicycling$/ })).toBeVisible();
  }
  await page.goto(`${WEEK}?week=${at(21)}`);
  await expect(col(at(23)).getByRole('link', { name: 'Unicycling', exact: true })).toHaveCount(1);
  await expect(off(at(23))).toHaveCount(0);
});

test('while Jonas is away only what is his waits, and Mira has his turn', async () => {
  const at = (n: number) => addDays(monday, 252 + n);
  await createNote(hub.admin, { name: 'Sweep the stairs', noteTypeId: tax!.notes.todo, ownerId: ids.jonas, meta: { status: 'open', due: at(1), repeats: 'weekly', with: 'in turns with Mira' } });
  await createNote(hub.admin, { name: 'Rinse the bird bath', noteTypeId: tax!.notes.todo, ownerId: ids.mira, meta: { status: 'open', due: at(1), repeats: 'weekly' } });
  await createGroup(hub.admin, { name: 'Rowing', categoryId: tax!.groups.event, ownerId: ids.theo, meta: { date: at(1), time: '17:00', repeats: 'weekly', with: 'Jonas' } });
  await createGroup(hub.admin, { name: 'Jonas away', categoryId: tax!.groups.event, ownerId: ids.jonas, meta: { date: at(0), ends_on: at(2) } });
  await page.setViewportSize({ width: 390, height: 844 });
  await page.goto(`${WEEK}?week=${at(0)}`);
  const list = page.locator('.fh-away', { hasText: 'Jonas away' });
  await list.getByText('Skip or give away what Jonas has then').click();
  await expect(list).toContainText('Say who does it meanwhile, or tick what nobody has to do.');
  await expect(list.getByRole('checkbox', { name: /^Sweep the stairs/ })).not.toBeChecked();
  await expect(list.getByRole('checkbox', { name: /^Rowing/ })).not.toBeChecked();
  await expect(list.getByRole('checkbox', { name: /^Rinse the bird bath/ })).toHaveCount(0);
  const stairs = list.getByLabel('Meanwhile, Sweep the stairs');
  await expect(stairs.locator('option:checked')).toHaveText('Mira');
  // Ticked, nobody has to: then there is nothing to choose.
  await list.getByRole('checkbox', { name: /^Sweep the stairs/ }).check();
  await expect(stairs).toBeHidden();
  await list.getByRole('checkbox', { name: /^Sweep the stairs/ }).uncheck();
  await list.getByLabel('Who takes Theo?, Rowing').selectOption({ label: 'Mira' });
  expect((await new AxeBuilder({ page }).include('.fh-away').analyze()).violations).toEqual([]);
  expect((await stairs.boundingBox())!.height).toBeGreaterThanOrEqual(44);
  await list.getByRole('button', { name: 'Save', exact: true }).click();
  await expect(status()).toContainText('Rowing: with Mira, Tue');
  await expect(status()).toContainText('Sweep the stairs: Mira, Tue');
  await expect(status()).not.toContainText('Skipped');
  await expect(list).toContainText('Somebody does it meanwhile');
  await expect(col(at(1)).locator('.fh-item--off')).toHaveCount(0);
  await expect(col(at(1)).locator('.fh-item').filter({ has: page.getByRole('link', { name: 'Rowing' }) }).first()).toContainText('instead of Jonas');
  await undo();
  await expect(stairs.locator('option:checked')).toHaveText('Mira');
  await page.setViewportSize({ width: 1280, height: 900 });
});

test('Grandma has the bins while all of them are away, and a deleted trip gives back what it had skipped', async () => {
  const at = (n: number) => addDays(monday, 266 + n);
  const club = await createGroup(hub.admin, { name: 'Chess club', categoryId: tax!.groups.event, ownerId: ids.lena, meta: { date: at(2), time: '16:00', repeats: 'weekly' } });
  const trip = await createGroup(hub.admin, { name: 'Forest cabin', categoryId: tax!.groups.trip, meta: { starts_on: at(0), ends_on: at(7) } });
  await page.goto(`${WEEK}?week=${at(0)}`);
  // On these days only she is offered for the one time.
  await page.getByLabel(/^whose job\?: Bins out/).first().click();
  const once = page.locator('.fh-pop[open]').getByRole('button', { name: /this time$/ });
  await expect(once).toHaveCount(1);
  await expect(once).toHaveText('Helga');
  await page.keyboard.press('Escape');
  const list = page.locator('.fh-away', { hasText: 'Forest cabin' });
  await list.getByText('Skip what repeats while we are away').click();
  await list.getByLabel(/^Meanwhile, Bins out/).first().selectOption({ label: 'Helga' });
  await list.getByRole('button', { name: 'Save', exact: true }).click();
  await expect(status()).toContainText(/Skipped while you are away: .*Chess club/);
  await expect(status()).toContainText(/Bins out: .*: Helga, /);
  await undo();
  await list.getByRole('button', { name: 'Save', exact: true }).click();
  await expect(status()).toContainText('Skipped while you are away');

  // Its own page shows nothing the hub keeps for itself.
  await page.goto(`/group?id=${trip}`);
  await expect(page.locator('body')).toContainText('Forest cabin');
  await expect(page.locator('body')).not.toContainText(`group:${club}`);
  await hub.admin.postForm(`/v1/group/delete?Id=${trip}`, {});
  await page.goto(`${WEEK}?week=${at(0)}`);
  await expect(list).toContainText('Forest cabin was deleted.');
  expect((await new AxeBuilder({ page }).include('.fh-away').analyze()).violations).toEqual([]);
  await list.getByRole('button', { name: /^Put back / }).click();
  await expect(status()).toContainText(/ are back\./);
  await expect(list).toHaveCount(0);
  await expect(col(at(2)).locator('.fh-item--off')).toHaveCount(0);
  await expect(col(at(2)).getByRole('link', { name: 'Chess club', exact: true })).toHaveCount(1);
});

test('the further weekdays show as soon as a single event comes every week, and follow its day', async () => {
  const at = (n: number) => addDays(monday, 280 + n);
  await createGroup(hub.admin, { name: 'Pottery course', categoryId: tax!.groups.event, ownerId: ids.lena, meta: { date: at(3), time: '16:00' } });
  await page.goto(`${WEEK}?week=${at(0)}`);
  await openPop('Change: Pottery course');
  const pop = page.locator('.fh-pop[open]');
  const days = pop.locator('[data-fh-weekly]');
  await expect(days).toBeHidden();
  await expect(pop.getByLabel('Until', { exact: true })).toBeHidden();
  await pop.getByLabel('Repeats', { exact: true }).selectOption('weekly');
  await expect(pop.getByLabel('Until', { exact: true })).toBeVisible();
  await expect(pop.getByRole('group', { name: 'Every Thu, and as well on' })).toBeVisible();
  await expect(days.getByRole('checkbox')).toHaveCount(6);
  await pop.getByLabel('Day', { exact: true }).fill(at(4));
  await expect(pop.getByRole('group', { name: 'Every Fri, and as well on' })).toBeVisible();
  await expect(days.getByRole('checkbox', { name: 'Fri' })).toHaveCount(0);
  await days.getByRole('checkbox', { name: 'Tue' }).check();
  expect((await new AxeBuilder({ page }).include('.fh-pop[open]').analyze()).violations).toEqual([]);
  await pop.getByRole('button', { name: 'Save', exact: true }).click();
  await expect(status()).toContainText('And every Tue as well');
  await page.goto(`${WEEK}?week=${at(7)}`);
  for (const n of [8, 11]) await expect(col(at(n)).getByRole('link', { name: 'Pottery course', exact: true })).toHaveCount(1);
  expect(errors).toEqual([]);
});

test('a long dinner name stays inside the panels, and all recipes can be read on one page', async () => {
  await page.setViewportSize({ width: 390, height: 844 });
  const week = addDays(monday, 329);
  await plan({ week, monday: 'Omelette', tuesday: "Grandma Helga's slow-cooked beef stew with red wine, pearl onions, mushrooms, buttered noodles and a green salad" });
  await page.goto(`${WEEK}?week=${week}`);
  await page.locator('summary[aria-label^="Change dinner: Monday"]').click();
  const panel = page.locator('.fh-pop[open] .fh-pop__body');
  const edge = (await panel.boundingBox())!;
  for (const button of await panel.locator('button:visible, input:visible').all()) {
    const at = (await button.boundingBox())!;
    expect(at.x + at.width, await button.innerText()).toBeLessThanOrEqual(edge.x + edge.width);
  }
  await page.getByRole('link', { name: /^All recipes \(/ }).click();
  await expect(page.getByRole('heading', { name: /^Recipes \(\d+\)$/ })).toBeVisible();
  const row = page.locator('.fh-recipes li').filter({ hasText: 'Vegetable curry' }).first();
  await expect(row).toContainText('carrots');
  await row.getByRole('link', { name: 'Plan it' }).click();
  await expect(page.locator('#pick')).toContainText('Vegetable curry');
  await page.goto(`${WEEK}?recipes=1`);
  await page.locator('#week-recipe-open').click();
  const form = page.locator('#recipe-form');
  await form.getByLabel('Name of the dish').fill('Walnut loaf');
  await page.locator('#recipe-more-open').click();
  await form.getByLabel('What it is').selectOption('baking');
  await form.getByLabel('For how many').fill('a few');
  await form.getByRole('button', { name: 'Save the recipe' }).click();
  await expect(status()).toContainText('Write a number');
  await expect(form.getByLabel('For how many')).toBeFocused();
  await expect(form.getByLabel('For how many')).toBeInViewport();
  await form.getByLabel('For how many').fill('8-10');
  await form.getByRole('button', { name: 'Save the recipe' }).click();
  await expect(status()).toContainText('Recipe saved: Walnut loaf.');
  await expect(status()).toContainText('It is for 8.');
  // It is there, on the same page.
  await expect(page.locator('#recipes-list li').filter({ hasText: 'Walnut loaf' })).toContainText('for 8');
  await expect(page).toHaveURL(/recipes=1/);
  await plan({ week, monday: '', tuesday: '' });
  await page.setViewportSize({ width: 1280, height: 720 });
});

test('an idea leaves its place to the next one, and the others stay', async () => {
  const week = addDays(monday, 336);
  await page.goto(`${WEEK}?week=${week}#dinners`);
  const ideas = page.locator('[data-fh-ideas] > .fh-btn');
  const names = () => ideas.evaluateAll((all) => all.map((one) => one.firstChild!.textContent!.trim()));
  const before = await names();
  await ideas.first().click();
  await expect(page.locator('#plan-monday')).toHaveValue(before[0]);
  const after = await names();
  if (after.length === before.length) expect(after.slice(1)).toEqual(before.slice(1));
  // Two in a row, faster than the page is drawn, are two days.
  await ideas.nth(1).click({ noWaitAfter: true });
  await page.locator('[data-fh-ideas] > .fh-btn').nth(2).click();
  await expect(page.locator('#plan-tuesday')).toHaveValue(before[1]);
  await expect(page.locator('#plan-wednesday')).toHaveValue(before[2]);
  await plan({ week, monday: '', tuesday: '', wednesday: '' });
});

test('one series is paused from its menu on a phone, and its kit with it', async () => {
  const at = (n: number) => addDays(monday, 294 + n);
  await page.setViewportSize({ width: 390, height: 844 });
  await createGroup(hub.admin, { name: 'Karate', categoryId: tax!.groups.event, ownerId: ids.lena, meta: { date: at(1), time: '16:00', repeats: 'weekly' } });
  await createNote(hub.admin, { name: 'Pack the karate kit', noteTypeId: tax!.notes.todo, ownerId: ids.lena, meta: { status: 'open', due: at(1), repeats: 'weekly' } });
  await page.goto(`${WEEK}?week=${at(0)}`);
  let pop = await openPop('Change: Karate');
  await pop.getByText('Pause until …').click();
  const day = pop.getByLabel('It goes on from');
  await expect(day).toBeFocused();
  await expect(day).toBeInViewport();
  expect((await new AxeBuilder({ page }).include('.fh-pop[open]').analyze()).violations).toEqual([]);
  await day.fill(at(14));
  await pop.getByRole('button', { name: 'Pause it' }).click();
  await expect(status()).toContainText(/^Karate: not on Tue .* and Tue .*\. It goes on Tue /);
  await page.getByRole('button', { name: 'Skip Pack the karate kit too' }).click();
  await expect(status()).toContainText(/^Pack the karate kit: not on /);
  await expect(col(at(1)).locator('.fh-item--off')).toHaveCount(2);

  // The whole form is in view, with its button, and nothing runs out at the side.
  await page.goto(`${WEEK}?week=${at(14)}`);
  pop = await openPop('Change: Karate');
  await pop.getByText('Time, who or how often').click();
  await expect(pop.getByLabel('Day', { exact: true })).toBeInViewport({ ratio: 1 });
  await expect(pop.getByRole('button', { name: 'Save this time' })).toBeInViewport({ ratio: 1 });
  await expect(pop.getByRole('button', { name: /^Remove every / })).toBeHidden();
  expect(await page.evaluate(() => document.documentElement.scrollWidth - window.innerWidth)).toBeLessThanOrEqual(0);
  await page.setViewportSize({ width: 1280, height: 900 });
  expect(errors).toEqual([]);
});

test('a page that is out of date brings itself up to date', async () => {
  const at = (n: number) => addDays(monday, 308 + n);
  const id = await createGroup(hub.admin, { name: 'Aikido', categoryId: tax!.groups.event, ownerId: ids.lena, meta: { date: at(2), time: '16:00', repeats: 'weekly' } });
  await page.goto(`${WEEK}?week=${at(0)}`);
  const pop = await openPop('Change: Aikido');
  // Somebody else skips it meanwhile.
  expect((await hub.admin.postJSON('/v1/plugins/family-hub/api/do', { op: 'skip', rule: 'event_date', id, date: at(2) })).ok()).toBe(true);
  await pop.getByRole('button', { name: 'Skip it this time' }).click();
  await expect(status()).toHaveText('That one was moved or skipped already. The page is up to date now.');
  await expect(col(at(2)).locator('.fh-item--off', { hasText: 'Aikido' })).toHaveCount(1);
  expect(errors).toEqual([]);
});

test('while one of them is in another town, his turn is marked and offered', async () => {
  const at = (n: number) => addDays(monday, 322 + n);
  await createNote(hub.admin, { name: 'Descale the kettle', noteTypeId: tax!.notes.todo, ownerId: ids.jonas, meta: { status: 'open', due: at(2), repeats: 'monthly' } });
  await createGroup(hub.admin, { name: 'Jonas in Lisbon', categoryId: tax!.groups.event, ownerId: ids.jonas, meta: { date: at(0), ends_on: at(4) } });
  await page.goto(`${WEEK}?week=${at(0)}`);
  await expect(col(at(2)).getByText('Jonas in Lisbon that day')).toBeVisible();
  const list = page.locator('.fh-away', { hasText: 'Jonas in Lisbon' });
  await list.getByText('Skip or give away what Jonas has then').click();
  await expect(list.getByLabel(/^Meanwhile, Descale the kettle/)).toBeVisible();
  // What is Lena's or everybody's is none of his.
  await expect(list).not.toContainText('Climbing');
  expect((await new AxeBuilder({ page }).include('.fh-away').analyze()).violations).toEqual([]);
});

test('a recipe is changed on a page of its own, and its dinner follows the name it gets', async () => {
  const week = addDays(monday, 343);
  await page.setViewportSize({ width: 390, height: 844 });
  await plan({ week, tuesday: 'Barley hotpot' });
  const res = await hub.editor.postJSON('/v1/plugins/family-hub/api/do', { op: 'recipe_add', name: 'Barley hotpot', ingredients: '200 g barley', servings: '4' });
  expect(res.ok()).toBe(true);
  await page.goto(`${WEEK}?recipes=1`);
  await page.getByRole('link', { name: 'Barley hotpot', exact: true }).click();
  await page.getByRole('link', { name: 'Change this recipe' }).click();
  await page.getByLabel('Name of the dish').fill('Winter hotpot');
  await page.getByRole('button', { name: 'Save the recipe' }).click();
  await expect(status()).toContainText('Barley hotpot is called Winter hotpot now.');
  await expect(page.getByRole('heading', { name: 'Change a recipe' })).toBeInViewport();
  await expect(page.locator('#change .fh-actions').getByRole('link', { name: 'Back to the recipe' })).toBeVisible();
  expect((await new AxeBuilder({ page }).include('#fh-live').analyze()).violations).toEqual([]);
  await page.getByRole('button', { name: 'Delete this recipe: Winter hotpot' }).click();
  await expect(status()).toContainText('Removed Winter hotpot');
  await expect(page.locator('#change')).toContainText('That recipe is gone.');
  await page.locator('#fh-toast').getByRole('button', { name: 'Undo' }).click();
  await expect(status()).toContainText('Back again.');
  await page.goto(`${WEEK}?week=${week}#dinners`);
  await expect(page.locator('#plan-tuesday')).toHaveValue('Winter hotpot');
  await plan({ week, tuesday: '' });
  await page.setViewportSize({ width: 1280, height: 720 });
});

test('a long list of recipes is searched by name or ingredient', async () => {
  for (let i = 1; i <= 13; i += 1) {
    const res = await hub.editor.postJSON('/v1/plugins/family-hub/api/do', { op: 'recipe_add', name: `Test dish ${i}`, ingredients: i === 7 ? '1 mangelwurzel' : '1 swede' });
    expect(res.ok()).toBe(true);
  }
  await page.goto(`${WEEK}?recipes=1`);
  await page.getByLabel('Find a recipe, by name or ingredient').fill('MANGEL');
  await expect(page.locator('#recipes-list li:visible')).toHaveCount(1);
  await expect(page.locator('#recipes-find-says')).toHaveText('1 found');
  await page.getByLabel('Find a recipe, by name or ingredient').fill('');
  await expect(page.locator('#recipes-list li:visible')).not.toHaveCount(1);
});

test('a dinner stands beside what else there is that evening, and is called off when they eat out', async () => {
  const week = addDays(monday, 350);
  const friday = addDays(week, 4);
  await plan({ week, friday: 'Fennel bake' });
  // (The first of that afternoon: what the family has on the same weekday stands behind it.)
  const entry = await hub.editor.postJSON('/v1/plugins/family-hub/api/do', { op: 'capture', text: 'Origami club 15:00', kind: 'event', touched: 'kind date', date: friday });
  expect(entry.ok()).toBe(true);
  await page.goto(`${WEEK}?week=${week}#dinners`);
  await expect(page.locator('#plan-friday-evening')).toContainText('15:00 Origami club');
  await expect(page.locator('#plan-friday')).toHaveAttribute('aria-describedby', 'plan-friday-evening');
  const box = page.getByLabel('What do you want to remember?');
  await box.fill(`dinner at the Bergers ${friday.slice(8)}.${friday.slice(5, 7)}.${friday.slice(0, 4)} 19:00`);
  await box.press('Enter');
  await expect(status()).toContainText('Fennel bake is the dinner planned for that day.');
  await page.locator('#fh-toast').getByRole('button', { name: /^No Fennel bake on/ }).click();
  await expect(page.locator('#plan-friday')).toHaveValue('');
});

test('"early" in the row of a person is a shift', async () => {
  const day = addDays(monday, 358);
  const people = await (await hub.editor.ctx.get('/v1/plugins/family-hub/api/parse', { params: { text: 'Jonas late shift', kind: 'event' } })).json();
  const cell = String(people.person_id);
  const read = async (text: string) => (await hub.editor.ctx.get('/v1/plugins/family-hub/api/parse', { params: { text, day, cell } })).json();
  expect(await read('early')).toMatchObject({ kind: 'event', title: 'early shift', person_id: people.person_id });
  expect(await read('late for school')).toMatchObject({ kind: 'todo' });
});

test('a pasted recipe is sorted, and how many it is for is said beside the plan', async () => {
  const week = addDays(monday, 77);
  await page.goto(`${WEEK}?week=${week}#dinners`);
  await page.locator('#week-recipe-open').click();
  const recipe = page.locator('#recipe-form');
  await recipe.getByLabel('Name of the dish').fill('Salsify stew');
  await recipe.getByLabel(/^Ingredients/).fill('Prep time: 10 mins\nIngredients\n500 g salsify\n1 shallot\nMethod\n1. Fry the shallot.\n2. Add the salsify.');
  await page.locator('#recipe-save').click();
  await expect(status()).toContainText('2 ingredients: 500 g salsify and 1 shallot. The steps are under “How to make it”.');
  const form = page.locator('#plan-form');
  await form.getByLabel('Monday').fill('Salsify stew for 6');
  await page.keyboard.press('Tab');
  await expect(status()).toContainText('Salsify stew does not say for how many it is');
  await form.getByLabel('Tuesday').fill('Pizza rustica');
  await page.keyboard.press('Tab');
  await expect(status()).toContainText('Pizza rustica');
  await page.locator('#week-shop-open').click();
  await page.getByLabel(/For how many is it\?.*Salsify stew/).fill('3');
  await page.locator('.fh-unsized').getByRole('button', { name: 'Save' }).click();
  // The plan stays where it is, and the amounts follow.
  await expect(page.locator('.fh-unsized')).toHaveCount(0);
  await expect(page.locator('#week-shop-form')).toContainText('1 kg salsify');
  await page.getByRole('checkbox', { name: /^Pizza rustica/ }).check();
  await page.locator('#week-shop-form').getByRole('button', { name: 'Add the ticked ones to the list' }).click();
  await expect(status()).toContainText('to the shopping list');
  await page.goto('/plugins/family-hub/shopping');
  await expect(page.locator('.fh-buy', { hasText: '1 kg salsify' })).toBeVisible();
  await expect(page.locator('.fh-buy', { hasText: 'Pizza rustica' })).toBeVisible();
});

// What is read while the line is typed, before "Add".
const box = async (line: string) => {
  await page.goto(HUB_PATH);
  await page.locator('#fh-capture-text').fill(line);
};

test('a pause typed in the box says until when, and ends in one tap', async () => {
  const at = (n: number) => addDays(monday, 7 * n + 1);
  await createGroup(hub.admin, { name: 'Handball', categoryId: tax!.groups.event, ownerId: ids.theo, meta: { date: at(0), time: '16:00', repeats: 'weekly' } });
  await box(`pause handball until ${at(3)}`);
  await expect(page.locator('#fh-capture-says')).toContainText('Pause Handball until ');
  await page.locator('#fh-capture-text').press('Enter');
  await expect(status()).toContainText('It goes on ');
  const off = (n: number) => col(at(n)).locator('.fh-item--off', { hasText: 'Handball' });
  await page.setViewportSize({ width: 390, height: 844 });
  await page.goto(`${WEEK}?week=${addDays(monday, 7)}`);
  await expect(off(1)).toContainText('paused until ');
  expect((await new AxeBuilder({ page }).include('.fh-week').analyze()).violations).toEqual([]);
  expect(await page.evaluate(() => document.documentElement.scrollWidth <= window.innerWidth)).toBe(true);
  // One quiet line, which says more on a tap.
  const says = (n: number) => col(at(n)).locator('.fh-paused > details > summary');
  await expect(off(1)).toBeHidden();
  expect((await says(1).boundingBox())!.height).toBeGreaterThanOrEqual(44);
  await says(1).click();
  expect((await new AxeBuilder({ page }).include('.fh-week').analyze()).violations).toEqual([]);
  await off(1).getByRole('button', { name: /^Go on (now|from .+): Handball$/ }).click();
  await expect(status()).toContainText(/Handball: (the pause is over|goes on from .+)\./);
  await expect(off(1)).toHaveCount(0);
  await undo();
  await expect(off(1)).toHaveCount(1);
  if (!(await off(1).isVisible())) await says(1).click();
  await off(1).getByRole('button', { name: /^It takes place on .+: Handball$/ }).click();
  await expect(status()).toContainText('Handball: back on');
  await page.goto(`${WEEK}?week=${addDays(monday, 14)}`);
  await expect(off(2)).toHaveCount(1);
  await page.setViewportSize({ width: 1280, height: 800 });
  await box('stop handball');
  await expect(page.locator('#fh-capture-says')).toContainText('Stop Handball now, without ');
});

test('what came every day and was not ticked is over, and today it is the next one in the turns', async () => {
  // Three days ago it was Lena's turn: today it is Theo's.
  const id = await createNote(hub.admin, { name: 'Sort the marbles', noteTypeId: tax!.notes.todo, ownerId: ids.lena, meta: { status: 'open', due: addDays(today, -3), repeats: 'daily', with: 'in turns with Theo' } });
  await page.goto(HUB_PATH);
  const row = page.locator('#today .fh-item', { hasText: 'Sort the marbles' }).first();
  await expect(row).toContainText('not ticked yesterday');
  await expect(row).not.toContainText('late');
  await expect(page.locator('#needs-attention')).not.toContainText('Sort the marbles');
  await row.locator('summary[aria-label="Change: Sort the marbles"]').click();
  await page.getByRole('button', { name: 'It was done yesterday: Sort the marbles' }).click();
  await expect(status()).toContainText("Today's is still to do.");
  await expect(row).not.toContainText('not ticked');
  await page.locator('#today').getByRole('button', { name: 'Done: Sort the marbles' }).first().click();
  await expect(status()).toContainText('Next: Lena');
  const note = (await listAll(hub.admin, '/v1/notes')).find((n) => (n.ID ?? n.id) === id);
  const meta = note.Meta ?? note.meta;
  expect((typeof meta === 'string' ? JSON.parse(meta) : meta).rounds).toMatch(new RegExp(`^${today} Theo .*, ${addDays(today, -1)} Lena `));
});

test('somebody who is ill leaves the chores to the others, for a single day as well', async () => {
  const day = addDays(monday, 331);
  await createNote(hub.admin, { name: 'Polish the taps', noteTypeId: tax!.notes.todo, ownerId: ids.lena, meta: { status: 'open', due: day, repeats: 'weekly' } });
  await box(`Lena class trip ${day}`);
  await page.locator('#fh-capture-text').press('Enter');
  const offer = page.locator('#fh-toast').getByText('Skip or give away what Lena has then');
  await expect(offer).toBeVisible();
  await offer.click();
  const list = page.locator('.fh-away', { hasText: 'Class trip' }).or(page.locator('.fh-away', { hasText: 'class trip' })).first();
  await expect(list.getByLabel(/^Meanwhile, Polish the taps/)).toBeVisible();
  await expect(list).not.toContainText('Clean the litter box');
});

test('what is about Theo stands in his row, and with him chosen the day adds for him', async () => {
  const day = addDays(monday, 340);
  await page.goto(`${WEEK}?week=${day}&person=${ids.theo}`);
  await page.locator(`#add-${day} > summary`).click();
  const form = page.locator(`#add-${day}-form`);
  await expect(form.getByLabel('Who')).toHaveValue(String(ids.theo));
  await form.getByLabel(/^What happens/).fill('origami homework chapter 3');
  await page.keyboard.press('Enter');
  // The number stays in the name.
  await expect(status()).toContainText('origami homework chapter 3');
  await expect(status()).not.toContainText('15:00');
  await page.goto(`${WEEK}?week=${day}`);
  await page.locator(`#add-${day} > summary`).click();
  await form.getByLabel(/^What happens/).fill('Theo flippers');
  await expect(form.locator('[data-says]')).toContainText('for Theo, nobody’s job yet');
  await page.keyboard.press('Enter');
  await expect(status()).toContainText('It stands under Theo.');
  // Under the name of whoever does not do it, it still asks who does.
  await page.goto(`${WEEK}?week=${day}&person=${ids.theo}`);
  await expect(page.locator('.fh-week .fh-item', { hasText: 'Theo flippers' }).first()).toContainText('whose job?');
});

test('a series is removed by its name, stays offered under Today and the week, and comes back once', async () => {
  const on = addDays(monday, 344);
  await createGroup(hub.admin, { name: 'Archery', categoryId: tax!.groups.event, ownerId: ids.theo, meta: { date: on, time: '15:00', repeats: 'weekly' } });
  await page.setViewportSize({ width: 390, height: 844 });
  await page.goto(`${WEEK}?week=${on}`);
  await col(on).getByLabel('Change: Archery').click();
  // Its days say what they do.
  await expect(col(on).locator('.fh-pop[open]')).toContainText('This time, move it to:');
  await page.locator('.fh-pop[open]').getByText('Stop or remove').click();
  await page.getByRole('button', { name: /^Remove every [A-Z][a-z]+day: Archery$/ }).click();
  await expect(status()).toContainText('Removed Archery');
  for (const url of [HUB_PATH, `${WEEK}?week=${on}`]) {
    await page.goto(url);
    await expect(page.locator('.fh-removed')).toContainText(/Removed: Archery, every \w{3}/);
    expect((await new AxeBuilder({ page }).include('.fh-removed').analyze()).violations).toEqual([]);
    expect(await page.evaluate(() => document.documentElement.scrollWidth <= window.innerWidth)).toBe(true);
  }
  await page.getByRole('button', { name: /^Put it back: Archery/ }).click();
  await expect(status()).toContainText('back again');
  await expect(page.locator('.fh-removed li', { hasText: 'Archery' })).toHaveCount(0);
  await expect(col(on).locator('.fh-item', { hasText: 'Archery' })).toHaveCount(1);
  await page.setViewportSize({ width: 1280, height: 800 });
});

test('the holidays are said once above the week, and who is away in the line of every day', async () => {
  const from = addDays(monday, 357);
  await createGroup(hub.admin, { name: 'School holidays', categoryId: tax!.groups.event, meta: { date: from, ends_on: addDays(from, 4) } });
  await createGroup(hub.admin, { name: 'Lena class trip', categoryId: tax!.groups.event, ownerId: ids.lena, meta: { date: from, ends_on: addDays(from, 6) } });
  await createNote(hub.admin, { name: 'Fold the napkins', noteTypeId: tax!.notes.todo, ownerId: ids.lena, meta: { status: 'open', due: from, repeats: 'daily', with: 'in turns with Theo' } });
  await page.goto(`${WEEK}?week=${from}`);
  await expect(page.locator('.fh-away', { hasText: 'School holidays' })).toHaveCount(1);
  for (const [n, count] of [[0, 1], [1, 0], [2, 0], [3, 0], [4, 1]]) await expect(col(addDays(from, n)).getByRole('link', { name: 'School holidays', exact: true })).toHaveCount(count);
  await expect(page.locator('#week-every li', { hasText: 'Fold the napkins' })).toContainText('Lena Mon, Wed, Fri, Sun, away · Theo Tue, Thu, Sat)');
  // Whoever takes turns with her is there, and first.
  const meanwhile = page.locator('.fh-away', { hasText: 'Lena class trip' });
  await meanwhile.locator('summary').click();
  await expect(meanwhile.getByLabel(/^Meanwhile, Fold the napkins/).locator('option:checked')).toHaveText('Theo');
});

test('what a stand-in does goes on with whose it is, and the menu names the weekdays', async () => {
  const lena = ids.lena;
  const chore = await createNote(hub.admin, { name: 'Feed the newts', noteTypeId: tax!.notes.todo, ownerId: lena, meta: { status: 'open', due: today, repeats: 'daily' } });
  await createGroup(hub.admin, { name: 'Lena at camp', categoryId: tax!.groups.event, ownerId: lena, meta: { date: today, ends_on: today } });
  await page.goto(WEEK);
  const list = page.locator('.fh-away', { hasText: 'Lena at camp' });
  await list.locator('summary').first().click();
  await list.getByLabel(/^Meanwhile, Feed the newts/).selectOption({ label: 'Jonas' });
  await list.getByRole('button', { name: 'Save', exact: true }).click();
  await expect(status()).toContainText('Feed the newts: Jonas');
  await page.goto(HUB_PATH);
  const row = page.locator('[data-day="today"] .fh-item', { hasText: 'Feed the newts' });
  await expect(row).toContainText('instead of Lena');
  await expect(row).not.toContainText('last time');
  await row.getByRole('button', { name: 'Done: Feed the newts' }).click();
  await expect(status()).toContainText('Done: Feed the newts. Tomorrow it is Lena again.');
  await undo();
  await row.getByLabel('Change: Feed the newts').click();
  const pop = page.locator('.fh-pop[open]');
  await expect(pop.getByText(/^(Stop|Keep going|Remove)/)).toHaveCount(0);
  await pop.getByRole('button', { name: /^Back to Lena/ }).click();
  await expect(status()).toContainText('Feed the newts: back to Lena');
  await expect(row).not.toContainText('instead of');
  expect((await (await hub.admin.get('/v1/note', { id: chore })).json()).Meta.due).toBe(today);

  // Two weekdays, an exception said with them, and the folded end of the menu.
  const at = (n: number) => addDays(monday, 21 + n);
  await box(`Theo curling every Monday and Wednesday 17:00 but not on ${at(2)}`);
  await expect(page.locator('#fh-capture-says')).toContainText('not on Wed ');
  await page.locator('#fh-capture-text').press('Enter');
  await expect(status()).toContainText('2 events added for Theo');
  await page.goto(`${WEEK}?week=${at(0)}`);
  await expect(col(at(2)).locator('.fh-item--off', { hasText: 'curling' })).toHaveCount(1);
  for (const width of [1280, 390]) {
    await page.setViewportSize({ width, height: 844 });
    await page.goto(`${WEEK}?week=${at(7)}`);
    await col(at(9)).getByLabel('Change: curling').click();
    await expect(pop.getByRole('button').first()).toHaveText('Skip it this time');
    const more = pop.locator('.fh-more > summary');
    await expect(pop.getByRole('button', { name: /^Remove every Wed/ })).toBeHidden();
    expect((await more.boundingBox())!.height).toBeGreaterThanOrEqual(44);
    await more.focus();
    await page.keyboard.press('Enter');
    await expect(pop.getByRole('button', { name: /^Remove Mon and Wed/ })).toBeVisible();
    expect((await new AxeBuilder({ page }).include('.fh-pop[open]').analyze()).violations).toEqual([]);
    expect(await page.evaluate(() => document.documentElement.scrollWidth <= window.innerWidth)).toBe(true);
  }
  await pop.getByRole('button', { name: /^Stop only Wed after this one/ }).click();
  await expect(status()).toContainText('Monday stays as before.');
  await page.goto(`${WEEK}?week=${at(7)}`);
  await expect(col(at(9)).locator('.fh-item').filter({ has: page.getByRole('link', { name: 'curling', exact: true }) })).toContainText('every Mon and Wed, the last Wed');
  await page.setViewportSize({ width: 1280, height: 800 });
  await box('curling at 18:00 from now on');
  await page.locator('#fh-capture').getByRole('button', { name: 'All of them: Mon and Wed' }).click();
  await expect(status()).toContainText('at 18:00 on Mon and Wed');
  await box('no curling next week');
  await expect(page.locator('#fh-capture-says')).toContainText('next week');
});

test('a cake goes on the shopping list without a day, and Shopping knows the recipes', async () => {
  await page.setViewportSize({ width: 390, height: 844 });
  await page.goto(`${WEEK}?recipes=1`);
  await page.locator('#week-recipe-open').click();
  const form = page.locator('#recipe-form');
  await form.getByLabel('Name of the dish').fill('Quince cake');
  await form.getByLabel('Ingredients, one per line').fill('3 quinces\n1 tbsp mixed nuts');
  await page.locator('#recipe-more-open').click();
  await form.getByLabel('What it is').selectOption('baking');
  await page.locator('#recipe-save').click();
  await expect(page.locator('#fh-toast').getByRole('button', { name: 'Put its ingredients on the list' })).toBeVisible();
  await page.locator('#recipes-list').getByRole('button', { name: 'Onto the list: the ingredients of Quince cake' }).click();
  await expect(status()).toContainText('to the shopping list');
  await page.locator('#fh-toast').getByRole('button', { name: /^Undo/ }).click();
  await expect(status()).toContainText('Undone');

  await page.goto('/plugins/family-hub/shopping');
  const field = page.locator('form[data-fh-form="shop_add"] [name="text"]').first();
  await field.fill('Quince cake');
  await field.press('Enter');
  await page.locator('#fh-toast').getByRole('button', { name: 'Add its 2 ingredients instead' }).click();
  await expect(status()).toContainText('3 quinces');
  await expect(page.locator('main')).toContainText('mixed nuts');
  await expect(page.getByRole('checkbox', { name: /Quince cake/ })).toHaveCount(0);
  await page.locator('#fh-toast').getByRole('button', { name: /^Undo/ }).click();
  await expect(page.getByRole('checkbox', { name: /Quince cake/ })).toHaveCount(1);

  // On a laptop the mark of a dinner leaves the dots of its day where they belong.
  const week = addDays(monday, 343);
  await plan({ week, monday: 'Quince cake', tuesday: 'Omelette' });
  for (const width of [1024, 1280]) {
    await page.setViewportSize({ width, height: 844 });
    await page.goto(`${WEEK}?week=${week}`);
    const dots = (await page.locator('summary[aria-label^="Change dinner: Monday"]').boundingBox())!;
    const next = (await page.locator('.fh-week__dinner .fh-dinner__dish').filter({ hasText: 'Omelette' }).boundingBox())!;
    expect(dots.x + dots.width).toBeLessThanOrEqual(next.x);
  }
});

test('who cooks is one tap in the menu of a dinner', async () => {
  const week = addDays(monday, 350);
  await plan({ week, friday: 'Jonas cooks vegetable curry' });
  await page.goto(`${WEEK}?week=${week}`);
  const dots = page.locator('summary[aria-label^="Change dinner: Friday"]');
  await dots.click();
  const menu = page.locator('.fh-pop[open]').getByRole('group', { name: 'Who cooks?' });
  await expect(menu.getByRole('button', { name: /^Jonas/ })).toHaveAttribute('aria-pressed', 'true');
  expect((await new AxeBuilder({ page }).include('.fh-pop[open]').analyze()).violations).toEqual([]);
  await menu.getByRole('button', { name: /^Mira/ }).click();
  await expect(status()).toContainText('Vegetable curry (Mira cooks)');
  await expect(page.locator('.fh-week__dinner', { hasText: 'Mira cooks' }).getByRole('link', { name: 'Vegetable curry' })).toBeVisible();
  await plan({ week, friday: '' });
});

test('two people on one day, typed under it, are two entries, and the card of neither opens', async () => {
  await page.setViewportSize({ width: 1280, height: 900 });
  const week = addDays(monday, 357);
  await page.goto(`${WEEK}?week=${week}`);
  await page.getByLabel(/^Add: Saturday/).first().click();
  await expect(page.locator('.fh-pop[open]').getByRole('textbox').first()).toBeFocused();
  await page.keyboard.type('Theo bouldering 9:00 and Lena fencing 11:00');
  await page.keyboard.press('Enter');
  await expect(status()).toContainText('fencing');
  const day = page.locator('.fh-week');
  await expect(day.getByRole('link', { name: /bouldering/ })).toHaveCount(1);
  await expect(day.getByRole('link', { name: /fencing/ })).toHaveCount(1);
  await expect(page.locator('#hovercard-popover')).toBeHidden();
});

test('a recipe half changed is still so when she comes back, and can be discarded', async () => {
  const id = await createNote(hub.admin, { name: 'Marrow bake', noteTypeId: tax!.notes.recipe, description: '## Ingredients\n\n- 1 marrow\n\n## How to make it\n\nBake it.' });
  await page.goto(`${WEEK}?change=${id}`);
  const steps = page.getByLabel('How to make it (optional)');
  await expect(page.locator('#change .fh-draft')).toBeHidden();
  await steps.fill('Bake it for 40 minutes.');
  await page.getByRole('link', { name: 'Back to the recipe' }).click();
  await expect(page).toHaveURL(/\/note\?id=/);
  await page.goto(`${WEEK}?change=${id}`);
  await expect(steps).toHaveValue('Bake it for 40 minutes.');
  await expect(page.locator('#change')).toContainText('You had begun to change this. It is not saved yet.');
  await page.getByRole('button', { name: 'Discard them' }).click();
  await expect(steps).toHaveValue('Bake it.');
  await steps.fill('Bake it for 50 minutes.');
  await page.reload();
  await expect(steps).toHaveValue('Bake it for 50 minutes.');
  await page.getByRole('button', { name: 'Save the recipe' }).click();
  await expect(status()).toContainText('Marrow bake');
  // What was saved is no draft any more.
  await page.goto(`${WEEK}?change=${id}`);
  await expect(steps).toHaveValue('Bake it for 50 minutes.');
  await expect(page.locator('#change')).not.toContainText('You had begun');
  await hub.admin.postForm(`/v1/note/delete?Id=${id}`, {});
});

test('what is there for several days is known when it is typed again, and "delete" takes it away', async () => {
  const from = addDays(monday, 366);
  const to = addDays(from, 2);
  const days = `${from.split('-').reverse().join('.')} to ${to.split('-').reverse().join('.')}`;
  await page.goto(HUB_PATH);
  const line = page.locator('#fh-capture-text');
  await line.fill(`Jonas night shift ${days}`);
  await line.press('Enter');
  await expect(status()).toContainText('added for Jonas');
  await line.fill(`Jonas nights ${days}`);
  const ask = page.locator('.fh-capture__ask').first();
  await expect(ask).toContainText('is there already');
  await expect(ask.getByRole('button', { name: "Don't add it again" })).toBeVisible();
  await line.fill('');
  await line.fill(`Zither recital ${addDays(monday, 12)} 16:00`);
  await line.press('Enter');
  await expect(status()).toContainText('Zither recital');
  await line.fill('zither recital at 15:00 not 16:00');
  await expect(page.locator('.fh-capture__read')).toContainText('Move Zither recital');
  await line.fill('delete zither recital');
  await expect(page.locator('.fh-capture__read')).toContainText('Remove Zither recital');
});

test('from now on in any order, one round to another Friday, and a menu that opens with its buttons', async () => {
  const theo = ids.theo;
  const at = (n: number) => addDays(monday, 28 + n);
  await page.setViewportSize({ width: 390, height: 844 });
  for (const n of [1, 3]) await createGroup(hub.admin, { name: 'Handstand club', categoryId: tax!.groups.event, ownerId: theo, meta: { date: addDays(monday, n - 7), time: '17:00', repeats: 'weekly' } });
  await box('handstand club moved to 18:00 from now on');
  await expect(page.locator('#fh-capture-says')).toContainText('which days?');
  await page.locator('#fh-capture').getByRole('button', { name: 'All of them: Tue and Thu' }).click();
  await expect(status()).toContainText('at 18:00 on Tue and Thu');
  await undo();
  await box('handstand club only on Tuesdays from now on');
  await expect(page.locator('#fh-capture-says')).toContainText('only on Tue from now on, no longer on Thu');
  await page.locator('#fh-capture-text').press('Enter');
  await expect(status()).toContainText('No longer on Thu.');
  await page.goto(`${WEEK}?week=${at(0)}`);
  await expect(col(at(1)).locator('.fh-item', { hasText: 'Handstand club' })).toHaveCount(1);
  await expect(col(at(3)).locator('.fh-item', { hasText: 'Handstand club' })).toHaveCount(0);

  // The form it was left in is closed with the menu.
  const menu = col(at(1)).getByLabel('Change: Handstand club');
  const pop = page.locator('.fh-pop[open]');
  await menu.click();
  await expect(pop.getByRole('button', { name: 'Skip it this time' })).toBeVisible();
  await pop.locator('.fh-change > summary').click();
  await expect(pop.getByRole('button', { name: 'Skip it this time' })).toBeHidden();
  await page.keyboard.press('Escape');
  await expect(pop).toHaveCount(0);
  await menu.click();
  await expect(pop.getByRole('button', { name: 'Skip it this time' })).toBeVisible();
  await expect(pop.locator('.fh-change[open]')).toHaveCount(0);

  // The round of the Monday after next is moved: it says which one, and offers the Friday of that week.
  const first = addDays(monday, 7);
  await createGroup(hub.admin, { name: 'Lantern walk', categoryId: tax!.groups.event, ownerId: theo, meta: { date: first, time: '17:00', repeats: 'weekly' } });
  await box('lantern walk moved to Friday');
  await expect(page.locator('#fh-capture-says')).toContainText(/Move Lantern walk to Fri .+, only this time, instead of Mon /);
  await page.locator('#fh-capture-text').press('Enter');
  await expect(status()).toContainText(/Lantern walk: this time on Fri .+ 17:00, instead of Mon /);

  // Three crossed-out lines of a day are one that opens, and who does a daily job meanwhile stands in its line.
  for (const name of ['Kite class', 'Drum class', 'Clay class']) await createGroup(hub.admin, { name, categoryId: tax!.groups.event, ownerId: ids.lena, meta: { date: at(9), time: '15:00', repeats: 'weekly', skips: at(9), called_off: at(9) } });
  const job = await createNote(hub.admin, { name: 'Fold the towels', noteTypeId: tax!.notes.todo, ownerId: ids.lena, meta: { status: 'open', due: at(10), repeats: 'daily' } });
  await createNote(hub.admin, { name: 'Fold the towels', noteTypeId: tax!.notes.todo, ownerId: theo, meta: { status: 'open', due: at(7), round: at(7), repeats: 'daily', repeats_until: at(9), round_of: job } });
  await page.goto(`${WEEK}?week=${at(7)}`);
  const fold = col(at(9)).locator('.fh-paused', { hasText: 'Skipped: 3' });
  await expect(fold.getByText('Kite class')).toBeHidden();
  await fold.locator('summary').click();
  await expect(fold.getByText('Kite class')).toBeVisible();
  await expect(fold.getByRole('button', { name: /^Put back/ })).toHaveCount(3);
  await page.setViewportSize({ width: 1280, height: 800 });
  await page.goto(`${WEEK}?week=${at(7)}`);
  const towels = page.locator('#week-every li', { hasText: 'Fold the towels' });
  await expect(towels).toHaveCount(1);
  await expect(towels).toContainText(/Theo Mon, Tue, Wed · Lena Thu, Fri, Sat, Sun/);
  expect((await new AxeBuilder({ page }).include('#week-every').analyze()).violations).toEqual([]);
});

test('in the row of a child the child stays on it, "until" begins on that day, and nothing is added twice', async () => {
  const iso = addDays(monday, 9);
  await page.setViewportSize({ width: 1280, height: 900 });
  await page.goto(`${WEEK}?week=${iso}`);
  const write = async (who: number, line: string) => {
    await col(iso).locator(`.fh-week__plus[data-who="${who}"]`).click();
    const box = page.locator('.fh-pop[open]').getByRole('textbox').first();
    await expect(box).toBeFocused();
    await box.fill(line);
    await box.press('Enter');
  };
  await write(ids.theo, 'underwater rugby 16:00 Jonas');
  await expect(status()).toContainText('added for Theo');
  await write(ids.jonas, 'gone fishing away until Sunday');
  await expect(status()).toContainText(/to Sun \d/);
  await page.goto(HUB_PATH);
  const line = page.locator('#fh-capture-text');
  await line.fill('sharpen the ice skates');
  await line.press('Enter');
  await expect(status()).toContainText('added');
  await line.fill('sharpen ice skates');
  await expect(page.locator('.fh-capture__read')).toContainText('is there already');
  await line.press('Enter');
  await expect(status()).toContainText('Nothing was added.');
  await page.locator('#fh-toast').getByRole('button', { name: 'Add it anyway' }).click();
  await expect(status()).toContainText('To-do “sharpen ice skates” added');
});

test('no school: what is every school day is off by itself, the rest is ticked; a pause ends from any menu, and the bins can be skipped', async () => {
  const at = (n: number) => addDays(monday, 385 + n);
  const spoken = (iso: string) => iso.split('-').reverse().join('.');
  const list = page.locator('.fh-away');
  await page.setViewportSize({ width: 390, height: 844 });
  await box('Macrame homework every school day Lena');
  await expect(page.locator('#fh-capture-says')).toContainText('every school day');
  await page.locator('#fh-capture-text').press('Enter');
  await expect(status()).toContainText('every school day');
  await createNote(hub.admin, { name: 'Puppet PE bag', noteTypeId: tax!.notes.todo, ownerId: ids.theo, meta: { status: 'open', due: at(1), repeats: 'weekly' } });
  await createNote(hub.admin, { name: 'Dust the globe', noteTypeId: tax!.notes.todo, ownerId: ids.lena, meta: { status: 'open', due: at(1), repeats: 'weekly' } });

  // The holidays, and one day.
  for (const line of [`School holidays ${spoken(at(0))} to ${spoken(at(6))}`, `School closed ${spoken(at(8))}`]) {
    await box(line);
    await page.locator('#fh-capture-text').press('Enter');
    await expect(status()).toContainText(/Macrame homework.* off then: no school\./);
    await page.getByRole('button', { name: 'Skip what repeats then' }).click();
    await expect(page).toHaveURL(/skip=\d+#away-\d+$/);
    await expect(list.getByRole('checkbox', { name: /Puppet PE bag/ })).toBeChecked();
    // Many of them fold, and how many there are depends on the tests before this one.
    const calm = list.getByText(/^Goes on as usual \(\d+\)$/);
    if (await calm.count()) await calm.click();
    await expect(list.getByRole('checkbox', { name: /Dust the globe/ })).not.toBeChecked();
    await expect(list.getByRole('checkbox', { name: /Macrame homework/ })).toHaveCount(0);
    expect((await new AxeBuilder({ page }).include('.fh-away').analyze()).violations).toEqual([]);
    expect(await page.evaluate(() => document.documentElement.scrollWidth <= window.innerWidth)).toBe(true);
  }

  // A pause, begun and ended in the menu of Upcoming.
  await createNote(hub.admin, { name: 'Feed the axolotl', noteTypeId: tax!.notes.todo, ownerId: ids.mira, meta: { status: 'open', due: today, repeats: 'daily' } });
  const row = page.locator('li.fh-item', { hasText: 'Feed the axolotl' }).first();
  const pop = page.locator('.fh-pop[open]');
  await page.goto(`${HUB_PATH}/upcoming`);
  await row.getByLabel('Change: Feed the axolotl').click();
  await pop.locator('.fh-pause > summary').click();
  await pop.getByRole('button', { name: /^2 weeks, until / }).click();
  await expect(status()).toContainText('It goes on ');
  await page.goto(`${HUB_PATH}/upcoming`);
  await expect(row).toContainText('paused until ');
  await row.getByLabel('Change: Feed the axolotl').click();
  await expect(pop).toContainText('Off until ');
  expect((await new AxeBuilder({ page }).include('.fh-pop[open]').analyze()).violations).toEqual([]);
  await pop.getByRole('button', { name: 'Go on now: Feed the axolotl' }).click();
  await expect(status()).toContainText('Feed the axolotl: the pause is over.');
  await undo();
  await page.goto(HUB_PATH);
  await page.locator('#skipped-today > summary').click();
  await expect(page.locator('#skipped-today li', { hasText: 'Feed the axolotl' }).getByRole('button', { name: /^Go on now/ })).toBeVisible();
  // From the week she looks at.
  await page.goto(`${WEEK}?week=${monday}`);
  const every = page.locator('#week-every');
  if (!(await every.getByRole('button', { name: /: Feed the axolotl$/ }).first().isVisible())) await every.locator('summary').first().click();
  await every.getByRole('button', { name: /^Go on from Mon .+: Feed the axolotl$/ }).click();
  await expect(status()).toContainText('Feed the axolotl: goes on from Mon ');

  // The bins of a week in which everybody is away.
  const home = await createGroup(hub.admin, { name: 'Boat House', categoryId: tax!.groups.residence, meta: { trash_days: ['thursday'] } });
  await createGroup(hub.admin, { name: 'Sailing week', categoryId: tax!.groups.trip, meta: { starts_on: at(14), ends_on: at(20) } });
  await page.goto(`${WEEK}?week=${at(14)}`);
  const trip = page.locator('.fh-away', { hasText: 'Sailing week' });
  await trip.getByText('Skip what repeats while we are away').click();
  // In one go: by now a lot repeats in this household.
  await trip.locator('input[type="checkbox"]').evaluateAll((all) => all.forEach((one) => { (one as HTMLInputElement).checked = false; }));
  await trip.getByRole('checkbox', { name: /Bins out: Boat House/ }).check();
  await trip.getByRole('button', { name: /^(Save|Skip what is ticked)$/ }).click();
  await expect(status()).toContainText('Skipped while you are away: Bins out: Boat House.');
  await page.goto(`${WEEK}?week=${at(14)}`);
  await expect(col(at(17)).locator('.fh-item--off', { hasText: 'Bins out: Boat House' })).toHaveCount(1);
  await hub.admin.postForm(`/v1/group/delete?Id=${home}`, {});
});

test('a course that is over stops without this one, and Save is in sight on a laptop', async () => {
  const iso = addDays(monday, 9);
  const id = await createGroup(hub.admin, { name: 'Falconry', categoryId: tax!.groups.event, ownerId: ids.lena, meta: { date: addDays(iso, -14), time: '16:00', repeats: 'weekly' } });
  await page.setViewportSize({ width: 1280, height: 800 });
  await page.goto(`${WEEK}?week=${iso}`);
  await page.getByLabel(/^Change: Falconry/).first().click();
  const pop = page.locator('.fh-pop[open]');
  await unfold(pop);
  await expect(pop.getByRole('button', { name: /^Save this time/ })).toBeInViewport({ ratio: 1 });
  await pop.getByText('Stop or remove').click();
  await pop.getByRole('button', { name: /^Stop now, without this one/ }).click();
  await expect(status()).toContainText('Falconry: the last one');
  // The way back is there after the message is gone, and a wrong press costs nothing.
  await page.goto(HUB_PATH);
  await expect(page.locator('.fh-removed li', { hasText: 'Falconry' })).toContainText('Stopped: Falconry, the last one');
  await page.getByRole('button', { name: /^Let it go on: Falconry/ }).click();
  await expect(status()).toContainText('Falconry: it goes on.');
  await expect(page.locator('.fh-removed li', { hasText: 'Falconry' })).toHaveCount(0);
  await page.goto(`${WEEK}?week=${iso}`);
  await page.getByLabel(/^Change: Falconry/).first().click();
  await pop.getByText('Stop or remove').click();
  await pop.getByRole('button', { name: /^Stop now, without this one/ }).click();
  await expect(status()).toContainText('Falconry: the last one');
  await page.goto(`${WEEK}?week=${iso}`);
  await expect(col(iso).getByText('Falconry')).toHaveCount(0);
  await page.goto(`${WEEK}?week=${addDays(iso, -7)}`);
  await expect(col(addDays(iso, -7)).getByText('Falconry')).not.toHaveCount(0);
  await hub.admin.postForm(`/v1/group/delete?Id=${id}`, {});
});

test('a chore of every day changes hands on Mondays, and the panel says so and changes it', async () => {
  const id = await createNote(hub.admin, { name: 'Polish the samovar', noteTypeId: tax!.notes.todo, ownerId: ids.lena, meta: { status: 'open', due: today, repeats: 'daily' } });
  await page.goto(HUB_PATH);
  await page.locator('#fh-capture-text').fill('Polish the samovar, one week Lena, one week Theo');
  await expect(page.locator('.fh-capture__read')).toContainText('Lena and Theo in turns, a week each');
  await page.locator('#fh-capture-text').press('Enter');
  await expect(status()).toContainText('in turns with Theo, a week each');
  const next = monday;
  await page.goto(`${WEEK}?week=${next}`);
  const line = page.locator('.fh-week__daily .fh-daily, .fh-week__daily li, .fh-week__daily', { hasText: 'Polish the samovar' }).last();
  await expect(line).toContainText('Theo, in turns with Lena, a week each');
  await page.goto(`${WEEK}?week=${addDays(next, 7)}`);
  await expect(line).toContainText('Lena, in turns with Theo, a week each');
  await page.goto(HUB_PATH);
  await page.getByLabel('Change: Polish the samovar').first().click();
  const pop = page.locator('.fh-pop[open]').first();
  await pop.locator('summary', { hasText: 'Change the turns' }).click();
  await expect(pop.getByLabel('They change')).toHaveValue('week');
  await pop.getByLabel('They change').selectOption('');
  await pop.getByRole('button', { name: 'Change the turns' }).click();
  await expect(status()).toContainText('in turns with Theo.');
  await page.goto(`${WEEK}?week=${next}`);
  await expect(line).toContainText(/(Lena|Theo) \w{3}, \w{3}, \w{3}/);
  await hub.admin.postForm(`/v1/note/delete?Id=${id}`, {});
});

test('who is away for some days goes on another day as a whole, and the first and the last day can be set', async () => {
  const from = addDays(monday, 365);
  const id = await createGroup(hub.admin, { name: 'Theo away', categoryId: tax!.groups.event, ownerId: ids.theo, meta: { date: from, ends_on: addDays(from, 4) } });
  const days = async () => { const { Meta } = await (await hub.admin.get('/v1/group', { id })).json(); return `${Meta.date} ${Meta.ends_on}`; };
  await page.goto(`${WEEK}?week=${from}`);
  await col(addDays(from, 2)).getByLabel('Change: Theo away').click();
  const pop = page.locator('.fh-pop[open]');
  await expect(pop).toContainText('All days, begin on:');
  await expect(pop.getByLabel('First day')).toHaveValue(from);
  await expect(pop.getByLabel('Last day')).toHaveValue(addDays(from, 4));
  await pop.getByRole('group', { name: 'Move to' }).getByRole('button').last().click();
  await expect(status()).toContainText('Theo away: moved to');
  expect(await days()).toBe(`${addDays(from, 7)} ${addDays(from, 11)}`);
  await undo();
  await page.goto(`${WEEK}?week=${from}`);
  await col(addDays(from, 2)).getByLabel('Change: Theo away').click();
  // Two days later there, and home again as before.
  await pop.getByLabel('First day').fill(addDays(from, 2));
  await pop.getByRole('button', { name: 'Save all days' }).click();
  await expect(status()).toContainText('Theo away: moved to');
  expect(await days()).toBe(`${addDays(from, 2)} ${addDays(from, 4)}`);
  await hub.admin.postForm(`/v1/group/delete?Id=${id}`, {});
});

test('a bag that was missed is let go after a day, and the menu says so', async () => {
  const bag = async (name: string, meta: Record<string, unknown>) => createNote(hub.admin, { name, noteTypeId: tax!.notes.todo, ownerId: ids.lena, meta: { status: 'open', repeats: 'weekly', due: addDays(today, -3), ...meta } });
  await page.setViewportSize({ width: 1280, height: 800 });
  const gone = await bag('Pack the curling kit', { let_go: true });
  const late = await bag('Oil the garden gate', {});
  await page.goto(HUB_PATH);
  await expect(page.locator('#today')).toContainText('Oil the garden gate');
  await expect(page.locator('#today')).not.toContainText('Pack the curling kit');
  await page.goto(`${WEEK}?week=${addDays(today, 4)}`);
  await page.getByLabel('Change: Pack the curling kit').first().click();
  const pop = page.locator('.fh-pop[open]');
  const box = pop.getByLabel('If it is missed, let it go after a day');
  await everyTime(pop);
  await expect(box).toBeChecked();
  await box.uncheck();
  await pop.getByRole('button', { name: 'Save from now on' }).click();
  await expect(status()).toContainText('stays until it is ticked');
  for (const id of [gone, late]) await hub.admin.postForm(`/v1/note/delete?Id=${id}`, {});
});

test('another hour for what is there every week is one press, and the panel keeps the turns in one place', async () => {
  const at = addDays(monday, 0);
  await page.goto(HUB_PATH);
  const box = page.locator('#fh-capture-text');
  const add = async (line: string) => {
    await box.fill(line);
    await box.press('Enter');
  };
  await add('Trampoline Theo every Monday 17:00');
  await expect(status()).toContainText('Trampoline');
  await box.fill('trampoline Mondays 17:30');
  const ask = page.locator('.fh-capture__ask');
  await expect(ask.getByRole('button', { name: 'Make a new entry' })).toBeVisible();
  await expect(page.locator('#fh-capture-says')).toContainText('Trampoline at 17:30 on Mon, from now on, instead of 17:00');
  await box.press('Enter');
  await expect(status()).toContainText('17:30');
  await page.goto(`${WEEK}?week=${at}`);
  const rows = page.locator('#week .fh-week .fh-item', { has: page.getByRole('link', { name: 'Trampoline', exact: true }) });
  await expect(rows).toHaveCount(1);
  await expect(rows).toContainText('17:30');
  // Called off, and said once more: nothing is added.
  await page.goto(HUB_PATH);
  await add('no trampoline on Monday');
  await expect(status()).toContainText('not on Mon');
  await page.goto(HUB_PATH);
  await add('no trampoline on Monday');
  await expect(status()).toContainText(/is off on Mon .* already/);

  await add('Beat the doormats Mondays and Fridays Mira and Theo take turns, a week each');
  await expect(status()).toContainText('in turns with Theo');
  await page.goto(`${WEEK}?week=${at}`);
  const mats = page.locator('#week .fh-week .fh-item', { has: page.getByRole('link', { name: 'Beat the doormats', exact: true }) });
  await expect(mats).toHaveCount(2);
  await mats.first().locator('summary[aria-label="Change: Beat the doormats"]').click();
  const pop = page.locator('.fh-pop[open]');
  await expect(pop.locator('summary', { hasText: 'Change the turns' })).toBeVisible();
  await expect(pop.getByLabel('With', { exact: true })).toBeHidden();
  await expect(pop.getByLabel('Until', { exact: true })).toBeHidden();
  await everyTime(pop);
  await expect(pop.getByLabel('Until', { exact: true })).toBeVisible();
  expect(errors).toEqual([]);
  for (const [route, what] of [['/v1/groups', 'group'], ['/v1/notes', 'note']]) {
    for (const row of await listAll(hub.admin, route)) if (/trampoline|doormats/i.test(row.Name)) await hub.admin.postForm(`/v1/${what}/delete?Id=${row.ID}`, {});
  }
});

test('somebody else drives this once, a whole week of dishes changes hands, and the holidays say what is skipped', async () => {
  const at = (n: number) => addDays(monday, 364 + n);
  await page.setViewportSize({ width: 1280, height: 900 });
  const made = [
    await createGroup(hub.admin, { name: 'Bouldering', categoryId: tax!.groups.event, ownerId: ids.theo, meta: { date: at(1), time: '16:00', repeats: 'weekly', with: 'Jonas' } }),
    await createGroup(hub.admin, { name: 'School holidays', categoryId: tax!.groups.event, meta: { date: at(7), ends_on: at(13) } }),
  ];
  const pots = await createNote(hub.admin, { name: 'Scour the pots', noteTypeId: tax!.notes.todo, ownerId: ids.lena, meta: { status: 'open', due: today, repeats: 'daily' } });
  const sweep = await createNote(hub.admin, { name: 'Sweep the porch', noteTypeId: tax!.notes.todo, ownerId: ids.lena, meta: { status: 'open', due: today, repeats: 'daily' } });
  await page.goto(`${WEEK}?week=${at(0)}`);
  await page.getByLabel('Change: Bouldering').first().click();
  const pop = page.locator('.fh-pop[open]');
  await pop.getByRole('group', { name: 'This time with' }).getByRole('button', { name: 'Mira' }).click();
  await expect(status()).toContainText('with Mira');
  await undo();

  await page.goto(HUB_PATH);
  await page.locator('#fh-capture-text').fill('Jonas scours the pots next week');
  await expect(page.locator('.fh-capture__read')).toContainText('Give “Scour the pots” to Jonas');
  await page.locator('#fh-capture-text').press('Enter');
  await expect(status()).toContainText('Jonas has it Mon');
  // Added in haste as a second one: the way back stands in the message.
  await page.locator('#fh-capture-text').fill('Mira sweeps the porch every day');
  await expect(page.locator('.fh-capture')).toContainText('“Sweep the porch” is there already, every day.');
  await page.locator('#fh-capture-text').press('Enter');
  await expect(status()).toContainText('was there already, every day');
  await page.locator('#fh-toast').getByRole('button', { name: /^Give “Sweep the porch” to Mira/ }).click();
  await expect.poll(async () => (await listAll(hub.admin, '/v1/notes')).filter((row: any) => /porch/i.test(row.Name)).map((row: any) => row.OwnerId === ids.mira)).toEqual([true]);
  await page.goto(`${WEEK}?week=${monday}`);
  await expect(page.locator('.fh-week__daily li', { hasText: 'Scour the pots' })).toContainText('Jonas');

  await page.goto(`${WEEK}?week=${at(7)}`);
  const list = page.locator('.fh-away', { hasText: 'School holidays' });
  await list.getByText('Skip what repeats on these days').click();
  // What is done at home goes on, and is folded below what the children go to.
  const calm = list.getByText(/^Goes on as usual \(\d+\)$/);
  if (await calm.count()) await calm.click();
  for (const name of ['Scour the pots', 'Sweep the porch']) await list.locator('li', { hasText: name }).getByRole('checkbox').check();
  await list.getByRole('button', { name: 'Skip what is ticked' }).click();
  await expect(status()).toContainText('Skipped from');
  await expect(list.locator('summary').first()).toContainText(/^\d+ skipped · See list$/);
  const fold = page.locator('#week-off');
  await expect(fold.getByRole('button', { name: /^Put back/ }).first()).toBeHidden();
  await fold.locator('summary').click();
  await expect(fold.locator('li')).toContainText(['Scour the pots', 'Sweep the porch']);
  // A week longer: his next lesson is in it, and nobody has said yet whether it is on.
  await hub.admin.postForm('/v1/group', { ID: String(made[1]), Name: 'School holidays', categoryId: String(tax!.groups.event), Meta: JSON.stringify({ ...(await (await hub.admin.get('/v1/group', { id: made[1] })).json()).Meta, ends_on: at(20) }) });
  await page.reload();
  await expect(list.locator('summary').first()).toContainText(/^\d+ skipped, \d+ to decide · See list$/);
  expect((await new AxeBuilder({ page }).include('#week').analyze()).violations).toEqual([]);
  expect(errors).toEqual([]);
  for (const id of made) await hub.admin.postForm(`/v1/group/delete?Id=${id}`, {});
  for (const row of await listAll(hub.admin, '/v1/notes')) {
    if (row.ID === pots || row.ID === sweep || /Scour the pots/.test(row.Name)) await hub.admin.postForm(`/v1/note/delete?Id=${row.ID}`, {});
  }
});

test('a lesson that stops takes its bag along, a daily chore says on which day it is off, and a deleted trip is on Today', async () => {
  const at = (n: number) => addDays(monday, 378 + n);
  const lesson = await createGroup(hub.admin, { name: 'Canoeing', categoryId: tax!.groups.event, ownerId: ids.lena, meta: { date: at(2), time: '16:00', repeats: 'weekly', with: 'Jonas' } });
  const bag = await createNote(hub.admin, { name: 'Pack the canoeing bag', noteTypeId: tax!.notes.todo, ownerId: ids.lena, meta: { status: 'open', due: at(2), repeats: 'weekly' } });
  const goat = await createNote(hub.admin, { name: 'Brush the goat', noteTypeId: tax!.notes.todo, ownerId: ids.lena, meta: { status: 'open', due: at(0), repeats: 'daily', skips: at(4), called_off: at(4) } });
  await page.goto(`${WEEK}?week=${at(0)}`);
  const line = page.locator('.fh-week__daily li', { hasText: 'Brush the goat' });
  await expect(line).toHaveCount(1);
  await expect(line).toContainText('not Fri');
  await line.getByRole('button', { name: /^Put back/ }).click();
  await expect(line).not.toContainText('not Fri');

  await page.getByLabel('Change: Canoeing').first().click();
  const pop = page.locator('.fh-pop[open]');
  await pop.getByText('Stop or remove').click();
  await pop.getByRole('button', { name: /^Stop after this one/ }).click();
  await page.locator('#fh-toast').getByRole('button', { name: /^Stop Pack the canoeing bag too/ }).click();
  await expect.poll(async () => (await (await hub.admin.get('/v1/note', { id: bag })).json()).Meta.repeats_until).toBe(at(2));

  const trip = await createGroup(hub.admin, { name: 'Dune trip', categoryId: tax!.groups.event, ownerId: ids.lena, meta: { date: at(0), ends_on: at(6), with: 'Mira, Jonas, Theo' } });
  await page.goto(`${WEEK}?week=${at(0)}`);
  const list = page.locator('.fh-away', { hasText: 'Dune trip' });
  await list.locator('summary').first().click();
  await list.locator('li', { hasText: 'Brush the goat' }).getByRole('checkbox').check();
  await list.getByRole('button', { name: /^(Save|Skip what is ticked)$/ }).click();
  await expect(status()).toContainText('Skipped');
  await hub.admin.postForm(`/v1/group/delete?Id=${trip}`, {});
  await page.goto(HUB_PATH);
  const gone = page.locator('#needs-attention .fh-away', { hasText: 'Dune trip was deleted' });
  await gone.getByRole('button', { name: /^Put back/ }).click();
  await expect(gone).toHaveCount(0);
  expect(errors).toEqual([]);
  await hub.admin.postForm(`/v1/group/delete?Id=${lesson}`, {});
  for (const id of [bag, goat]) await hub.admin.postForm(`/v1/note/delete?Id=${id}`, {});
});
