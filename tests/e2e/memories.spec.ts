/**
 * The Memories page against a real server: saving a saying with its photos in one
 * step (new ones, several, and pictures the library has already), what is said when
 * that fails, the album with its filters and pages, "On this day" here and on the
 * hub, the printed year, and who may write.
 */
import { test, expect, Page, BrowserContext } from '@playwright/test';
import AxeBuilder from '@axe-core/playwright';
import { startHub, Hub, api } from '../fixtures/hub';
import { prepare, signedIn, addDays, HUB_PATH } from '../fixtures/hub-data';
import { seedMira, picture, jpeg, uploadPicture } from '../fixtures/mira';
import { createGroup, createNote } from '../fixtures/seed';
import { shareNote } from '../fixtures/tpl';

type Rgb = [number, number, number];
const PATH = `${HUB_PATH}/memories`;
let hub: Hub;
let mira: Awaited<ReturnType<typeof seedMira>> | undefined;
let context: BrowserContext;
let page: Page;

test.describe.configure({ mode: 'serial' });

test.beforeAll(async ({ browser }) => {
  hub = await startHub();
  const tax = await prepare(hub);
  if (!tax) return;
  mira = await seedMira(hub, tax);
  context = await signedIn(browser, hub, hub.editor);
  page = await context.newPage();
});

test.afterAll(async () => {
  await context?.close();
  await hub?.stop();
});

test.beforeEach(async () => {
  test.skip(!mira, 'this binary lacks the host APIs the hub needs');
  // No test finds what another one began and did not save.
  await page.goto('/v1/note/noteTypes');
  await page.evaluate(() => { localStorage.clear(); sessionStorage.clear(); });
  await emptyShelf();
});

const file = (name: string, a: Rgb, b: Rgb) => ({ name, mimeType: 'image/png', buffer: picture(a, b) });
const status = () => page.locator('#fh-status');
const card = (text: string) => page.locator('#album .fh-memory').filter({ hasText: text });
const resource = async (id: number | string) => (await hub.admin.get('/v1/resource', { id })).json();
const note = async (id: number | string) => (await hub.admin.get('/v1/note', { id })).json();
const idOf = async (text: string) => (await card(text).getAttribute('data-key'))!.replace('note-', '');
const pictures = (text: string) =>
  card(text).locator('.fh-pic').evaluateAll((els) => els.map((e) => Number((e as HTMLElement).dataset.resourceId)));

const jpg = (name: string, taken: string | null, seed = name) => ({ name, mimeType: 'image/jpeg', buffer: jpeg(taken, seed) });
const ticked = (id = 'memory-who') => page.locator(`#${id} :checked`).evaluateAll((els) => els.map((e) => (e as HTMLElement).dataset.fhName));
const panel = async (text: string) => {
  await card(text).getByLabel(/^Change: /).click();
  return card(text).locator('.fh-pop__body');
};
// Files are added to the ones chosen before, so a field is emptied one by one.
async function clearPhotos(id = 'memory-photos') {
  const remove = page.locator(`#${id}-chosen button`);
  while (await remove.count()) await remove.first().click();
}
// Photos chosen and not saved are there again on the next page.
const emptyShelf = () => page.evaluate(() => new Promise((resolve) => {
  const gone = indexedDB.deleteDatabase('family-hub');
  gone.onsuccess = resolve;
  gone.onerror = resolve;
}).then(() => null));
const takenOn = async (id: number) => (await resource(id)).Meta.taken_on;

async function axe(p: Page, inside = 'html') {
  const { violations } = await new AxeBuilder({ page: p }).include(inside).withTags(['wcag2a', 'wcag2aa', 'wcag21a', 'wcag21aa', 'wcag22aa']).analyze();
  return violations.filter((v) => v.impact === 'serious' || v.impact === 'critical')
    .map((v) => `${v.id}: ${v.nodes.slice(0, 3).map((n) => n.target.join(' ')).join(' | ')}`);
}

test('a saying, its child and its photo are saved in one step', async () => {
  const { tax, ids, today } = mira!;
  await page.goto(PATH);
  await page.getByLabel('What happened, or what did they say?').fill('Theo asked if clouds get tired');
  expect(await ticked()).toEqual(['Theo']);
  await page.locator('#memory-photos').setInputFiles(file('IMG_1.png', [1, 90, 200], [200, 90, 1]));
  await page.locator('#memory-save').click();
  await expect(status()).toContainText('Memory about Theo saved, with its photo.');

  await expect(card('clouds get tired')).toContainText(/Theo, \d/);
  const [photo] = await pictures('clouds get tired');
  const saved = await resource(photo);
  expect(saved.resourceCategoryId ?? saved.ResourceCategoryId).toBe(tax.resources.photo);
  expect(saved.OwnerId ?? saved.ownerId).toBe(ids.theo);
  expect(saved.Meta).toEqual({ taken_on: today });
  // Shown with the memory, and not once more among the photos.
  await expect(page.locator(`#album [data-resource-id="${photo}"]`)).toHaveCount(1);
  await expect(page.locator('#memory-text')).toHaveValue('');
});

test('several photos, one of them in the library already and unfiled, one chosen twice', async () => {
  const { tax, ids } = mira!;
  const known: [Rgb, Rgb] = [[9, 9, 90], [90, 200, 9]];
  const old = await uploadPicture(hub.admin, { name: 'Forgotten', colors: known });
  await page.goto(PATH);
  await expect(page.locator('#album')).toContainText('1 picture of the library is not in the album');

  const text = `Lena read the whole recipe aloud, ${'and then once more with voices, '.repeat(5)}until everybody was hungry.`;
  await page.locator('#memory-text').fill(text);
  await page.locator('#memory-date').fill('2023-05-06');
  await page.locator('#memory-photos').setInputFiles([
    file('IMG_2.png', [20, 20, 20], [250, 250, 250]), file('Forgotten.png', ...known), file('IMG_3.png', [20, 20, 20], [250, 250, 250]),
  ]);
  await page.locator('#memory-save').click();
  await expect(status()).toContainText('Memory about Lena saved, with 2 photos.');

  await page.goto(`${PATH}?year=2023`);
  await expect(card('until everybody was hungry')).toContainText('Lena, 8');
  const linked = await pictures('until everybody was hungry');
  expect(linked).toHaveLength(2);
  expect(linked).toContain(old);
  const filed = await resource(old);
  expect(filed.resourceCategoryId ?? filed.ResourceCategoryId).toBe(tax.resources.photo);
  expect(filed.OwnerId ?? filed.ownerId).toBe(ids.lena);
  expect(filed.Meta).toEqual({ taken_on: '2023-05-06' });

  const saved = await note(await idOf('until everybody was hungry'));
  expect(saved.Description).toBe(text);
  expect(saved.Name.length).toBeLessThanOrEqual(100);
  expect(saved.Name).toMatch(/^Lena read the whole recipe aloud, .*…$/);
});

test('undo takes the memory and its new photo back, and her words are in the form again', async () => {
  const before = await uploadPicture(hub.admin, { name: 'There before', colors: [[4, 4, 90], [90, 4, 4]] });
  await page.goto(PATH);
  await page.locator('#memory-text').fill('To be taken back');
  await page.locator('#memory-who').getByLabel('Mira').check();
  await page.locator('#memory-date').fill('2026-02-03');
  await page.locator('#memory-photos').setInputFiles([file('Taken back.png', [1, 2, 3], [250, 1, 1]), file('There before.png', [4, 4, 90], [90, 4, 4])]);
  await page.locator('#memory-save').click();
  await expect(status()).toContainText('Memory about Mira saved, with 2 photos.');
  const added = (await pictures('To be taken back')).find((id) => id !== before)!;
  await page.getByRole('button', { name: 'Undo' }).click();
  await expect(status()).toContainText('Removed again, with its photo. 1 photo stays: it was in the library before');
  await expect(card('To be taken back')).toHaveCount(0);
  expect((await hub.admin.get('/v1/resource', { id: added })).status()).toBe(404);
  // The one of the library is what it was.
  const old = await resource(before);
  expect([old.OwnerId ?? null, old.Meta?.taken_on ?? null, old.resourceCategoryId ?? old.ResourceCategoryId]).toEqual([null, null, mira!.tax.default_resource_category]);
  await expect(page.locator('#memory-text')).toHaveValue('To be taken back');
  expect(await ticked()).toEqual(['Mira']);
  await expect(page.locator('#memory-date')).toHaveValue('2026-02-03');
  // And so are the photos.
  await expect(page.locator('#memory-photos-chosen li')).toHaveCount(2);
  await expect(page.locator('#memory-draft')).toContainText('Not saved yet.');
  await page.getByRole('button', { name: 'Discard' }).click();
});

test('photos alone go straight into the album', async () => {
  await page.goto(PATH);
  await page.locator('#memory-save').click();
  await expect(status()).toContainText('Write a few words, or choose a photo.');
  await page.locator('#memory-photos').setInputFiles([file('Sledge one.png', [1, 2, 200], [2, 1, 1]), file('Sledge two.png', [1, 200, 200], [2, 1, 1])]);
  await page.locator('#memory-who').getByLabel('Theo').check();
  await page.locator('#memory-save').click();
  await expect(status()).toContainText('2 photos added to the album for Theo.');
  await expect(page.locator('#album img[alt^="Sledge"]')).toHaveCount(2);
  // Nothing was written down, and Undo is there all the same.
  await page.getByRole('button', { name: 'Undo' }).click();
  await expect(status()).toContainText('2 photos removed again.');
  await expect(page.locator('#album img[alt^="Sledge"]')).toHaveCount(0);
});

test('a failure after the upload says where the photo is, and trying again finishes it', async () => {
  await page.goto(PATH);
  await page.locator('#memory-text').fill('Second try');
  await page.locator('#memory-photos').setInputFiles(file('Second try photo.png', [77, 2, 200], [2, 99, 1]));
  await page.route('**/do', (route) => route.abort(), { times: 1 });
  await page.locator('#memory-save').click();
  await expect(status()).toContainText('The connection was lost.');
  await expect(status()).toContainText('The photo is in the library already and will not be added twice.');
  await expect(page.locator('#memory-text')).toHaveValue('Second try');
  await page.locator('#memory-save').click();
  await expect(status()).toContainText('Memory about all of you saved, with its photo.');
  expect(await pictures('Second try')).toHaveLength(1);
});

test('an upload that fails writes nothing down', async () => {
  await page.goto(PATH);
  await page.locator('#memory-text').fill('Never saved');
  await page.locator('#memory-photos').setInputFiles([file('Good.png', [7, 72, 20], [2, 9, 1]), file('Bad.png', [7, 2, 120], [2, 9, 91])]);
  let calls = 0;
  await page.route('**/v1/resource', (route) => (++calls === 2 ? route.abort() : route.continue()));
  await page.locator('#memory-save').click();
  await expect(status()).toContainText('The connection was lost while uploading Bad.png. Nothing was written down yet. The one before it is in the library already. Try again.');
  await expect(status()).not.toContainText('without it');
  await page.unroute('**/v1/resource');
  await page.reload();
  await expect(card('Never saved')).toHaveCount(0);
});

test('the capture box on the hub files a photo with its memory too', async () => {
  await page.goto(HUB_PATH);
  await page.locator('#fh-capture-text').fill('memory: Theo built a boat from a shoebox');
  await page.locator('#fh-capture-photos').setInputFiles(file('IMG_9.png', [200, 2, 20], [2, 9, 251]));
  await page.locator('#fh-capture button[type="submit"]').click();
  await expect(status()).toContainText('Memory about Theo saved, with its photo.');
  await page.goto(PATH);
  expect(await pictures('boat from a shoebox')).toHaveLength(1);
  await expect(card('boat from a shoebox')).toContainText(/Theo, \d/);
});

test('an old photo brings its own day', async () => {
  await page.goto(PATH);
  await page.locator('#memory-text').fill('The candle leaned like the tower');
  await page.locator('#memory-photos').setInputFiles(jpg('IMG_2041.jpg', '2024-12-03'));
  await expect(page.locator('#memory-date')).toHaveValue('2024-12-03');
  await expect(page.locator('#memory-date-from')).toHaveText('From the photo.');
  await page.locator('#memory-save').click();
  await expect(status()).toContainText('Memory about all of you saved, with its photo. Dated Tue 3 Dec 2024, like the photo.');
  await status().getByRole('link', { name: 'Open' }).click();
  await expect(card('leaned like the tower')).toContainText('Tue 3 Dec 2024');
  expect(await takenOn((await pictures('leaned like the tower'))[0])).toBe('2024-12-03');
});

test('each photo keeps its day; a day set by hand is the memory\'s; names and nonsense', async () => {
  const { today } = mira!;
  await page.goto(PATH);
  await page.locator('#memory-text').fill('Three days by the lake');
  await page.locator('#memory-photos').setInputFiles([
    { name: 'a.jpg', mimeType: 'image/jpeg', buffer: jpeg('2024-07-02', 'big', true) }, jpg('PXL_20240701_101500123.jpg', null), jpg('IMG-20240702-WA0003.jpg', null),
    jpg('IMG_20991203_101500.jpg', null), jpg('b.jpg', '2024-13-45'),
  ]);
  await expect(page.locator('#memory-date')).toHaveValue('2024-07-02');
  await expect(page.locator('#memory-date-from')).toHaveText('From the photos: most are from this day. Each keeps its own. 2 have no date and get the day above.');
  await page.locator('#memory-date').fill('2024-07-05');
  await expect(page.locator('#memory-date-from')).toHaveText('The photos keep the days they were taken on. Once this is saved, one tap gives them the day above.');
  await page.locator('#memory-save').click();
  await expect(status()).toContainText('Memory about all of you saved, with 5 photos.');
  await expect(page.locator('#fh-offer')).toHaveText('Also date the 3 photos 5 Jul 2024');
  await page.goto(`${PATH}?year=2024`);
  await expect(card('Three days by the lake')).toContainText('Fri 5 Jul 2024');
  const days = await Promise.all((await pictures('Three days by the lake')).map(takenOn));
  expect(days.sort()).toEqual(['2024-07-01', '2024-07-02', '2024-07-02', '2024-07-05', '2024-07-05']);

  // A photo that says nothing gets today, and she is told.
  await page.goto(PATH);
  await page.locator('#memory-photos').setInputFiles(jpg('photo.jpg', null, 'silent'));
  await expect(page.locator('#memory-date-from')).toContainText('does not say when it was taken');
  await expect(page.locator('#memory-date')).toHaveValue(today);
  // Nor does one that is chosen in the place of another keep that one's day.
  await clearPhotos();
  await page.locator('#memory-photos').setInputFiles(jpg('IMG_20260817_140312.jpg', null, 'august'));
  await expect(page.locator('#memory-date')).toHaveValue('2026-08-17');
  await clearPhotos();
  await page.locator('#memory-photos').setInputFiles(jpg('photo.jpg', null, 'silent'));
  await expect(page.locator('#memory-date')).toHaveValue(today);
  await expect(page.locator('#memory-date-from')).toContainText('does not say when it was taken');
  // Of photos from different days the latest counts, and the form says so.
  await clearPhotos();
  await page.locator('#memory-photos').setInputFiles([jpg('a.jpg', '2023-05-01', 'one'), jpg('b.jpg', '2024-05-01', 'two')]);
  await expect(page.locator('#memory-date')).toHaveValue('2024-05-01');
  await expect(page.locator('#memory-date-from')).toHaveText('The photos are from different days, and this is the latest. Each keeps its own.');
  // The library knows more than the file: its day counts, and is not lost.
  await page.locator('#memory-text').fill('Found it again');
  await clearPhotos();
  await page.locator('#memory-photos').setInputFiles(jpg('IMG_5.jpg', null, 'PXL_20240701_101500123.jpg'));
  await page.locator('#memory-save').click();
  await expect(status()).toContainText('Dated Mon 1 Jul 2024, like the photo.');
});

test('the day in the words: under a photo\'s, over today, and she over all', async () => {
  const { today } = mira!;
  const sunday = addDays(today, -(new Date(`${today}T00:00Z`).getUTCDay() || 7));
  await page.goto(PATH);
  await page.locator('#memory-text').fill('Remember when Theo rode without stabilisers on Sunday');
  await expect(page.locator('#memory-date')).toHaveValue(sunday);
  await expect(page.locator('#memory-date-from')).toHaveText('From your words, “on Sunday”. The card shows the day, so “on Sunday” is left out of the text.');
  await expect(page.locator('#memory-who-from')).toHaveText('Theo: ticked, from your words.');
  await page.locator('#memory-photos').setInputFiles(jpg('ride.jpg', '2025-08-09', 'ride'));
  await expect(page.locator('#memory-date')).toHaveValue('2025-08-09');
  await expect(page.locator('#memory-date-from')).toHaveText(/^From the photo\. Your words say “on Sunday”, Sun /);
  await clearPhotos();
  await expect(page.locator('#memory-date')).toHaveValue(sunday);
  await page.locator('#memory-save').click();
  await expect(status()).toContainText(/Memory about Theo saved\. Dated Sun .*, from your words\./);
  await expect(page.locator('#memory-date')).toHaveValue(today);
  await expect(card('Theo rode without stabilisers')).toBeVisible();
  await expect(card('stabilisers on Sunday')).toHaveCount(0);
  await expect(card('Remember when')).toHaveCount(0);

  await page.locator('#memory-text').fill('It rained yesterday');
  await expect(page.locator('#memory-date')).toHaveValue(addDays(today, -1));
  await page.locator('#memory-date').fill('2026-01-05');
  await page.locator('#memory-text').fill('It rained yesterday and on Sunday');
  await page.waitForTimeout(500);
  await expect(page.locator('#memory-date')).toHaveValue('2026-01-05');
  await page.locator('#memory-text').fill('');

  // The capture box sees that it has been.
  await page.goto(HUB_PATH);
  await page.locator('#fh-capture-text').fill('Lena swam 25 metres yesterday');
  await expect(page.locator('#fh-capture-says')).toContainText('Memory: Lena swam 25 metres ·');
  await expect(page.locator('#fh-capture-date')).toHaveValue(addDays(today, -1));
  await expect(page.locator('#fh-capture-date-from')).toContainText('From your words, “yesterday”.');
  await page.locator('#fh-capture button[type="submit"]').click();
  await expect(status()).toContainText('Memory about Lena saved');
  await page.goto(PATH);
  await expect(card('Lena swam 25 metres')).toBeVisible();
});

test('the day the form shows is the day that is saved, on both pages', async () => {
  // The undated picture is in the library already, with a day that an earlier save guessed.
  const undated = jpg('image.jpg', null, 'forwarded');
  await page.goto(PATH);
  await page.locator('#memory-photos').setInputFiles(undated);
  await page.locator('#memory-save').click();
  await expect(status()).toContainText('1 photo added to the album.');
  const mixes = [
    { name: 'One knows its day', files: [jpg('IMG_20260817_140312.jpg', null, 'mix one'), undated], day: '2026-08-17', says: /Dated Mon 17 Aug( 2026)?, like the photos\./ },
    { name: 'Two days, one photo each', files: [jpg('a.jpg', '2025-12-20', 'mix two'), jpg('IMG_20260818_090000.jpg', null, 'mix three')], day: '2026-08-18', says: /Dated Tue 18 Aug( 2026)?, the latest day of the photos\./ },
  ];
  for (const { name, files, day, says } of mixes) {
    await page.goto(PATH);
    await page.locator('#memory-text').fill(name);
    await page.locator('#memory-photos').setInputFiles(files);
    await expect(page.locator('#memory-date')).toHaveValue(day);
    await page.locator('#memory-save').click();
    await expect(status()).toContainText('Memory about all of you saved, with 2 photos.');
    await expect(status()).toContainText(says);
    expect((await note(await idOf(name))).Meta.date).toBe(day);
    await page.goto(HUB_PATH);
    await page.locator('#fh-capture-text').fill(`memory: ${name} again`);
    await page.locator('#fh-capture-photos').setInputFiles(files);
    await expect(page.locator('#fh-capture-date')).toHaveValue(day);
    await page.locator('#fh-capture button[type="submit"]').click();
    await expect(status()).toContainText(says);
  }
});

test('a name that was ticked from the words is taken off with a word about it', async () => {
  await page.goto(PATH);
  await page.locator('#memory-text').fill('Theo and Lena dug a hole');
  const who = page.locator('#memory-who');
  await expect(who.locator('#memory-who-from')).toHaveText('Lena and Theo: ticked, from your words.');
  await who.getByLabel('Theo').uncheck();
  await expect(who.locator('#memory-who-from')).toHaveText('Theo taken off. Now it is about Lena.');
  await who.getByLabel('Lena').uncheck();
  await expect(who.locator('#memory-who-from')).toHaveText('Lena taken off. Now it is about all of you.');
  await page.locator('#memory-save').click();
  await expect(status()).toContainText('Memory about all of you saved.');
});

test('on a phone Save is in sight, and no message lies over the next memory', async () => {
  await page.setViewportSize({ width: 390, height: 844 });
  await page.goto(PATH);
  // One line until it is needed, and what comes back is in sight.
  await expect(page.locator('#memory-text')).toBeHidden();
  await expect(page.locator('#on-this-day h2')).toBeInViewport();
  await page.getByRole('button', { name: 'Add a memory' }).click();
  await expect(page.locator('#memory-text')).toBeFocused();
  await expect(page.locator('#memory-save')).toBeInViewport({ ratio: 1 });
  const order = await page.locator('#memory-form').evaluate((el) => [...el.querySelectorAll('textarea, input:not([type=checkbox]), fieldset, #memory-save')].map((e) => e.id));
  expect(order).toEqual(['memory-text', 'memory-photos', 'memory-who', 'memory-date', 'memory-save']);
  await page.locator('#memory-text').fill('Hopscotch down the whole street');
  await page.locator('#memory-photos').setInputFiles(['hop', 'hop2', 'hop3', 'hop4', 'hop5', 'hop6'].map((name) => jpg(`${name}.jpg`, '2026-09-09', name)));
  await expect(page.locator('#memory-photos-chosen li')).toHaveCount(6);
  await expect(page.locator('#memory-save')).toBeInViewport({ ratio: 1 });
  await page.locator('#memory-save').click();
  await expect(status()).toContainText(/Memory about all of you saved, with 6 photos\. Dated Wed 9 Sep( 2026)?, like the photos\./);
  await expect(page.locator('#memory-text')).toBeHidden();
  await page.getByRole('button', { name: 'Add a memory' }).click();
  await expect(page.locator('#fh-toast')).toBeHidden();
  await page.locator('#memory-text').pressSequentially('A');
  // A draft and a link to the form open it.
  await page.reload();
  await expect(page.locator('#memory-text')).toBeVisible();
  await page.locator('#memory-text').fill('');
  await page.reload();
  await expect(page.locator('#memory-text')).toBeHidden();
  await page.goto(HUB_PATH);
  await page.goto(`${PATH}#new-memory`);
  await expect(page.locator('#memory-text')).toBeVisible();
  await page.setViewportSize({ width: 1280, height: 720 });
});

test('Today: photos first, words or none', async () => {
  await page.goto(HUB_PATH);
  const button = page.getByRole('button', { name: 'Add photos' });
  const box = (await button.boundingBox())!;
  expect(Math.min(box.width, box.height)).toBeGreaterThanOrEqual(44);
  const choose = async (files: ReturnType<typeof jpg>[]) => {
    const [chooser] = await Promise.all([page.waitForEvent('filechooser'), button.click()]);
    await chooser.setFiles(files);
  };
  await choose([jpg('p1.jpg', '2025-06-01', 'first p1'), jpg('p2.jpg', '2025-06-01', 'first p2')]);
  await expect(page.locator('#fh-capture-says')).toHaveText('2 photos for the album · Sun 1 Jun 2025, from the photos. Add a few words if you like.');
  await expect(page.getByRole('radio', { name: 'Memory' })).toBeChecked();
  await expect(page.locator('#fh-capture-date')).toHaveValue('2025-06-01');
  // Who and when are one tap away, and take no room before.
  await expect(page.locator('#fh-capture-fields')).toBeHidden();
  await page.locator('#fh-capture button[type="submit"]').click();
  await expect(status()).toContainText('2 photos added to the album. Dated Sun 1 Jun 2025.');
  await expect(page.locator('#fh-capture-more')).toBeHidden();
  // The next line is read as ever, and needs words again.
  expect(await page.locator('#fh-capture-text').evaluate((el: HTMLInputElement) => el.required)).toBe(true);
  // With words that say nothing of a job it is a memory.
  await choose([jpg('p3.jpg', '2025-06-02', 'first p3')]);
  await page.locator('#fh-capture-text').fill('Flour everywhere, also on Theo');
  await expect(page.locator('#fh-capture-says')).toContainText('Memory: Flour everywhere, also on Theo');
  await page.locator('#fh-capture button[type="submit"]').click();
  await expect(status()).toContainText('Memory about Theo saved, with its photo. Dated Mon 2 Jun 2025, like the photo.');
  // And what is there already is told from what is new.
  await choose([jpg('p1.jpg', '2025-06-01', 'first p1')]);
  await page.locator('#fh-capture button[type="submit"]').click();
  await expect(status()).toContainText('That photo is in the album already, on Sun 1 Jun 2025.');
  // The panel to say more about it is on this page too.
  await page.getByRole('button', { name: 'Say more about it' }).click();
  await expect(page.locator('#photos-title')).toHaveText('1 photo');
  await page.getByRole('button', { name: 'Close', exact: true }).click();
  await expect(page.locator('#fh-capture-text')).toBeFocused();
});

test('Today: a photo goes with an event or a to-do, and is no family photo', async () => {
  const { tax } = mira!;
  const submit = page.locator('#fh-capture button[type="submit"]');
  const ids = async () => ((await (await hub.admin.get('/v1/resources', { Name: 'letter' })).json()) as any[]).map((one) => one.ID);
  await page.goto(HUB_PATH);
  await page.locator('#fh-capture-photos').setInputFiles(jpg('letter.jpg', '2025-06-20', 'letter'));
  await page.locator('#fh-capture-text').fill('Dentist Friday 15:30');
  await expect(page.locator('#fh-capture-says')).toContainText('Event: Dentist');
  await expect(page.locator('#fh-capture-note')).toHaveText('The photo is kept with it.');
  await submit.click();
  await expect(status()).toContainText(/^Event “[^”]*” added, .*, with its photo\./);
  const seen = page.getByRole('link', { name: 'Photo: Dentist' }).first();
  await expect(seen).toBeVisible();
  const id = Number(await seen.getAttribute('data-resource-id'));
  expect((await resource(id)).ResourceCategoryId ?? (await resource(id)).resourceCategoryId).toBe(tax.default_resource_category);
  await seen.click();
  await expect(page.locator('[role="dialog"][aria-label="Dentist"]')).toBeVisible();
  await page.keyboard.press('Escape');
  await page.goto(PATH);
  await expect(page.locator(`#album [data-resource-id="${id}"]`)).toHaveCount(0);
  // Nor counted as one that was forgotten: that is the picture of the test before.
  await expect(page.locator('#album')).toContainText('1 picture of the library is not in the album');

  // The undo takes both.
  await page.goto(HUB_PATH);
  await page.locator('#fh-capture-photos').setInputFiles(jpg('letter2.jpg', null, 'letter two'));
  await page.locator('#fh-capture-text').fill('Sign the letter');
  await expect(page.locator('#fh-capture-says')).toContainText('To-do: Sign the letter');
  await submit.click();
  await expect(status()).toContainText(/To-do “[^”]*” added under “To do, no date yet”, with its photo\./);
  await expect(page.locator('#someday').getByRole('link', { name: 'Photo: Sign the letter' })).toBeVisible();
  const before = (await ids()).length;
  await page.getByRole('button', { name: 'Undo' }).click();
  await expect(status()).toContainText('Removed again, with its photo.');
  await expect(page.getByRole('link', { name: 'Sign the letter' })).toHaveCount(0);
  await expect.poll(async () => (await ids()).length).toBe(before - 1);
  // And gives her line and the photo back.
  await expect(page.locator('#fh-capture-text')).toHaveValue('Sign the letter');
  await expect(page.locator('#fh-capture-photos-chosen li')).toHaveCount(1);
  await clearPhotos('fh-capture-photos');

  // What keeps no photo says so before and after.
  await page.locator('#fh-capture-photos').setInputFiles(jpg('letter3.jpg', null, 'letter three'));
  await page.locator('#fh-capture-text').fill('buy oat milk');
  await expect(page.locator('#fh-capture-note')).toContainText('The shopping list keeps no photo, so this one is not saved.');
  await expect(page.locator('#fh-capture .fh-kind', { hasText: 'Memory' })).toBeVisible();
  await expect(page.locator('#fh-capture .fh-kind', { hasText: 'To-do' })).toBeVisible();
  await submit.click();
  await expect(status()).toContainText('The photo was not kept.');
  expect((await ids()).length).toBe(before - 1);
  await page.getByRole('button', { name: 'Undo' }).click();
  await expect(status()).toContainText('Undone.');
  await expect(page.locator('#fh-capture-text')).toHaveValue('buy oat milk');
  await expect(page.locator('#fh-capture-photos-chosen li')).toHaveCount(1);
  await page.locator('#fh-capture-text').fill('');
  await clearPhotos('fh-capture-photos');

  // Read as a moment, and it was a job: one tap, its photo goes along and comes back.
  await page.locator('#fh-capture-photos').setInputFiles(jpg('letter4.jpg', null, 'letter four'));
  await page.locator('#fh-capture-text').fill('We painted the fence');
  await submit.click();
  await page.getByRole('button', { name: 'Make it a to-do' }).click();
  await expect(page.locator('#someday').getByRole('link', { name: 'Photo: We painted the fence' })).toBeVisible();
  await page.getByRole('button', { name: 'Undo' }).click();
  await expect(status()).toContainText('Undone.');
  await page.goto(PATH);
  expect(await pictures('We painted the fence')).toHaveLength(1);
});

test('Today: a begun line comes back with what she chose and its photos, or says that they are gone', async () => {
  const text = page.locator('#fh-capture-text');
  const draft = page.locator('#fh-capture-draft');
  await page.goto(HUB_PATH);
  await page.locator('#fh-capture-photos').setInputFiles(jpg('castle.jpg', null, 'castle'));
  // The photo is there, the words are next.
  await expect(text).toBeFocused();
  await text.fill('Snow castle');
  await expect(page.locator('#fh-capture-says')).toContainText('Memory: Snow castle');
  await expect(draft).toBeHidden();
  // The line, what it was, and the photo, from another page.
  for (let i = 0; i < 2; i++) {
    await page.goto(PATH);
    await page.goto(HUB_PATH);
    await expect(text).toHaveValue('Snow castle');
    await expect(page.locator('#fh-capture-photos-chosen li')).toHaveCount(1);
    await expect(draft).toContainText('Not saved yet.');
    await expect(page.getByRole('radio', { name: 'Memory' })).toBeChecked();
  }
  // A browser without the room for them.
  await emptyShelf();
  for (let i = 0; i < 2; i++) {
    await page.goto(HUB_PATH);
    await expect(text).toHaveValue('Snow castle');
    await expect(draft).toContainText('Choose its photos again.');
    await expect(page.getByRole('radio', { name: 'Memory' })).toBeChecked();
    await expect(page.locator('#fh-capture-says')).toContainText('Memory: Snow castle');
  }
  expect(await axe(page, '#fh-capture')).toEqual([]);
  await page.locator('#fh-capture-photos').setInputFiles(jpg('castle.jpg', null, 'castle'));
  await expect(draft).toBeHidden();
  await page.reload();
  await expect(page.locator('#fh-capture-photos-chosen li')).toHaveCount(1);
  await draft.getByRole('button', { name: 'Discard' }).click();
  await expect(text).toHaveValue('');
  await expect(draft).toBeHidden();
  // A kind and a day set by hand stay as well.
  await text.fill('Oil the workbench');
  await expect(page.locator('#fh-capture-says')).toContainText('To-do: Oil the workbench');
  await page.getByRole('radio', { name: 'Gift idea' }).check();
  await expect(page.locator('#fh-capture-says')).toContainText('Gift idea');
  await page.reload();
  await expect(page.getByRole('radio', { name: 'Gift idea' })).toBeChecked();
  await expect(draft).toContainText('Not saved yet.');
  // They are of that line: they stay while she goes on with it, and not for another one.
  await text.fill('Oil the workbench shelves');
  await expect(page.locator('#fh-capture-says')).toContainText('Gift idea: Oil the workbench shelves');
  await text.fill('mend bike');
  await expect(draft).toBeHidden();
  await expect(page.locator('#fh-capture-says')).toContainText('To-do: mend bike');
  await page.reload();
  await draft.getByRole('button', { name: 'Discard' }).click();
  await page.reload();
  await expect(text).toHaveValue('');
  await expect(draft).toBeHidden();
  // Photos that were taken out again are not missed.
  await page.locator('#fh-capture-photos').setInputFiles(jpg('castle.jpg', null, 'castle'));
  await expect(page.locator('#fh-capture-says')).toContainText('1 photo for the album');
  await clearPhotos('fh-capture-photos');
  await expect(page.locator('#fh-capture-more')).toBeHidden();
  await page.reload();
  await expect(draft).toBeHidden();
});

test('Today: after a reload only what she set herself stays, and the next line is read afresh', async () => {
  const text = page.locator('#fh-capture-text');
  const says = page.locator('#fh-capture-says');
  const memory = page.getByRole('radio', { name: 'Memory' });
  const back = async () => {
    await page.reload();
    await expect(page.locator('#fh-capture-photos-chosen li')).toHaveCount(1);
    await expect(says).not.toHaveText('');
  };
  await page.goto(HUB_PATH);
  await page.locator('#fh-capture-photos').setInputFiles(jpg('form.jpg', '2025-06-01', 'form'));
  await expect(memory).toBeChecked();
  await back();
  await text.fill('Sign the climbing form by Friday');
  await expect(says).toContainText('To-do: Sign the climbing form');
  await back();
  await text.fill('dentist Theo Friday 15:30');
  await expect(says).toContainText('Event: dentist');
  await back();
  await text.fill('Sign the climbing form by Friday');
  await expect(says).toContainText('To-do: Sign the climbing form');
  // Without a word they are photos for the album again, also after a kind she chose for the words.
  await page.getByRole('radio', { name: 'Event' }).check();
  await expect(says).toContainText('Event: Sign');
  await back();
  await expect(page.getByRole('radio', { name: 'Event' })).toBeChecked();
  await text.fill('');
  await expect(memory).toBeChecked();
  await expect(says).toContainText('1 photo for the album');
  // An event needs a word, and the line says so before Add does.
  await page.getByRole('radio', { name: 'Event' }).check();
  await expect(says).toHaveText('Type a few words first.');
  // What was guessed is offered as the other thing once it is saved, as without the reload.
  await memory.check();
  await clearPhotos('fh-capture-photos');
  await page.locator('#fh-capture-discard').evaluate((button: HTMLButtonElement) => button.click());
  await page.locator('#fh-capture-photos').setInputFiles(jpg('fence.jpg', '2025-06-01', 'fence'));
  await text.fill('We oiled the garden bench');
  await expect(says).toContainText('Memory: We oiled');
  await back();
  await page.locator('#fh-capture button[type="submit"]').click();
  await expect(page.getByRole('button', { name: 'Make it a to-do' })).toBeVisible();
  await page.getByRole('button', { name: 'Undo' }).click();
  await expect(status()).toContainText('Removed again');
  await text.fill('');
  await clearPhotos('fh-capture-photos');
});

test('a memory of an event: about its people, each leads to the other, and the event stays', async () => {
  const { tax, ids, today } = mira!;
  const event = await createGroup(hub.admin, { name: 'Trampoline afternoon', categoryId: tax.groups.event, ownerId: ids.theo, meta: { date: today } });
  const says = page.locator('#fh-capture-says');
  await page.goto(HUB_PATH);
  await page.locator('#fh-capture-photos').setInputFiles(jpg('jump.jpg', today, 'jump'));
  await page.locator('#fh-capture-text').fill('So high on the trampoline');
  await expect(says).toContainText('Theo · with the event “Trampoline afternoon”');
  expect(await axe(page, '#fh-capture')).toEqual([]);
  await page.locator('#fh-capture button[type="submit"]').click();
  await expect(status()).toContainText('Memory about Theo saved, with its photo. The event “Trampoline afternoon” leads to it.');
  // From the card to the event, and from there to the memory and back.
  await page.goto(PATH);
  await card('So high on').getByRole('link', { name: 'Trampoline afternoon' }).click();
  await expect(page).toHaveURL(new RegExp(`/group\\?id=${event}$`));
  await page.getByRole('link', { name: 'So high on the trampoline' }).first().click();
  await expect(page.locator('.fh-share .fh-fact').filter({ hasText: 'Event' }).locator('a')).toHaveText('Trampoline afternoon');

  // The form of the page ticks its people, and says why.
  await page.goto(PATH);
  await page.locator('#memory-text').fill('Nobody wanted to leave the trampoline');
  await expect(page.locator('#memory-who').getByLabel('Theo', { exact: true })).toBeChecked();
  await expect(page.locator('#memory-who-from')).toHaveText('Theo: ticked, because of “Trampoline afternoon” that day.');
  await page.locator('#memory-text').fill('Lena did not want to leave the trampoline');
  await expect(page.locator('#memory-who-from')).toHaveText('Lena: ticked, from your words.');
  await expect(page.locator('#memory-who').getByLabel('Theo', { exact: true })).not.toBeChecked();
  // An event of his is nothing of hers.
  await expect(page.locator('#memory-event')).toBeHidden();
  await page.locator('#memory-text').fill('');
  await expect(page.locator('#memory-who').getByLabel('Lena', { exact: true })).not.toBeChecked();

  // Out of its menu into the form, where nothing is saved yet.
  await page.setViewportSize({ width: 390, height: 844 });
  await page.goto(HUB_PATH);
  const menu = page.locator('.fh-pop').filter({ has: page.locator('[aria-label="Make it a memory: Trampoline afternoon"]') }).first();
  await menu.locator('summary').first().click();
  await menu.getByRole('link', { name: 'Make it a memory: Trampoline afternoon' }).click();
  await expect(page.locator('#memory-text')).toBeFocused();
  await expect(page.locator('#memory-text')).toHaveValue('');
  await expect(page.locator('#memory-date')).toHaveValue(today);
  expect(await ticked()).toEqual(['Theo']);
  await expect(page.locator('#memory-event')).toContainText('Goes with the event “Trampoline afternoon”.');
  expect(await axe(page, '#memory-form')).toEqual([]);
  await expect(card('Trampoline afternoon').filter({ hasNotText: 'So high on' })).toHaveCount(0);
  await page.getByRole('link', { name: 'Back to Today' }).click();
  await expect(page).toHaveURL(new RegExp(`${HUB_PATH}$`));
  // What is begun waits there, and only there.
  await page.goBack();
  await page.locator('#memory-text').fill('He slept in the car');
  await page.goto(PATH);
  await expect(page.locator('#memory-text')).toHaveValue('');
  await page.goto(`${PATH}?event=${event}&day=${today}#memory-text`);
  await expect(page.locator('#memory-text')).toHaveValue('He slept in the car');
  await page.locator('#memory-save').click();
  await expect(status()).toContainText('Memory about Theo saved. The event “Trampoline afternoon” leads to it.');
  // She sees it, marked as by a link to it, and the way back is still there.
  await expect(page).toHaveURL(new RegExp(`${PATH.replace(/\//g, '\\/')}\\?from=today#note-\\d+$`));
  await expect(card('He slept in the car').getByRole('link', { name: 'Trampoline afternoon' })).toBeVisible();
  await expect(page.locator('#album .fh-memory:target')).toContainText('He slept in the car');
  await expect(page.locator('#album .fh-memory:target')).toBeInViewport({ ratio: 0.9 });
  await expect(status().getByRole('link', { name: 'Back to Today' })).toBeVisible();
  await expect(page.locator('#way-back').getByRole('link', { name: 'Back to Today' })).toHaveAttribute('href', HUB_PATH);
  await page.getByRole('button', { name: 'Undo' }).click();
  await expect(card('He slept in the car')).toHaveCount(0);
  // The words are back, and still go with it.
  await expect(page.locator('#memory-text')).toHaveValue('He slept in the car');
  await expect(page.locator('#memory-event')).toBeVisible();
  await page.locator('#memory-save').click();
  await expect(card('He slept in the car').getByRole('link', { name: 'Trampoline afternoon' })).toBeVisible();
  await page.setViewportSize({ width: 1280, height: 900 });
  await page.goto(HUB_PATH);
  await expect(menu).toHaveCount(1);

  // An event that goes leaves its memory, and has it again when it comes back.
  await menu.locator('summary').first().click();
  await menu.getByRole('button', { name: /^(Remove|Delete)/ }).first().click();
  await expect(status()).toContainText('Its memories stay in the album.');
  await page.getByRole('button', { name: 'Undo' }).click();
  await expect(menu).toHaveCount(1);
  await page.goto(PATH);
  await expect(card('So high on').getByRole('link', { name: 'Trampoline afternoon' })).toBeVisible();
});

test('a memory is not tied to an event it is not about, and can be untied', async () => {
  const { tax, ids, today } = mira!;
  await createGroup(hub.admin, { name: 'Pottery class', categoryId: tax.groups.event, ownerId: ids.theo, meta: { date: today } });
  const says = page.locator('#fh-capture-says');
  const text = page.locator('#fh-capture-text');
  const off = page.locator('#fh-capture').getByRole('checkbox', { name: 'Not about “Pottery class”' });
  await page.goto(HUB_PATH);
  // Only said, and by somebody it is not for.
  await text.fill('Lena said she wants to open a pottery class');
  await expect(says).toContainText('Memory: Lena said');
  await expect(says).not.toContainText('with the event');
  await expect(off).toBeHidden();
  // Named by chance: one control takes it off, and puts it on again.
  await text.fill('memory Theo broke a plate at pottery');
  await expect(says).toContainText('with the event “Pottery class”');
  expect((await off.boundingBox())!.height).toBeGreaterThanOrEqual(44);
  await off.focus();
  await page.keyboard.press('Space');
  await expect(says).not.toContainText('with the event');
  await expect(off).toBeVisible();
  await off.click();
  await expect(says).toContainText('with the event “Pottery class”');
  await off.click();
  await expect(says).not.toContainText('with the event');
  expect(await axe(page, '#fh-capture')).toEqual([]);
  await page.locator('#fh-capture button[type="submit"]').click();
  await expect(status()).toContainText('Memory about Theo saved.');
  await expect(status()).not.toContainText('leads to it');
  // The next line is read anew.
  await text.fill('memory Theo made a cup at pottery');
  await expect(off).not.toBeChecked();
  await text.fill('');

  // The form of the page.
  await page.goto(PATH);
  await expect(card('Theo broke a plate').getByRole('link', { name: 'Pottery class' })).toHaveCount(0);
  await page.locator('#memory-text').fill('Theo made a cup at pottery');
  await expect(page.locator('#memory-event')).toContainText('Goes with the event “Pottery class”.');
  // With other people it is another story.
  await page.locator('#memory-who').getByLabel('Theo', { exact: true }).uncheck();
  await page.locator('#memory-who').getByLabel('Lena', { exact: true }).check();
  await expect(page.locator('#memory-event')).toBeHidden();
  await page.locator('#memory-who').getByLabel('Theo', { exact: true }).check();
  await expect(page.locator('#memory-event')).toBeVisible();
  await page.locator('#memory-save').click();
  await expect(status()).toContainText('The event “Pottery class” leads to it.');

  // And on the card, with Undo.
  await expect(card('Theo made a cup').getByRole('link', { name: 'Pottery class' })).toBeVisible();
  await (await panel('Theo made a cup')).getByRole('button', { name: /^Not about “Pottery class”/ }).click();
  await expect(status()).toContainText('Not about “Pottery class” any more.');
  await expect(card('Theo made a cup').getByRole('link', { name: 'Pottery class' })).toHaveCount(0);
  await page.getByRole('button', { name: 'Undo' }).click();
  await expect(card('Theo made a cup').getByRole('link', { name: 'Pottery class' })).toBeVisible();
});

test('Today: a guess offers the other reading before it is saved', async () => {
  const text = page.locator('#fh-capture-text');
  const says = page.locator('#fh-capture-says');
  const other = page.locator('.fh-kind--maybe');
  await page.goto(HUB_PATH);
  await text.fill('Oskar slept in the salad bowl');
  await expect(says).toContainText('Not sure: Memory:');
  await expect(other).toHaveText('To-do');
  await other.click();
  await expect(says).toHaveText(/^To-do: Oskar slept/);
  await expect(other).toHaveCount(0);
  await text.fill('');
  await page.locator('#fh-capture button[type="submit"]').scrollIntoViewIfNeeded();
  await page.reload();
  await text.fill('Theo coloured pencils');
  await expect(says).toContainText('Not sure: To-do:');
  await expect(other).toHaveText('Memory');
  expect((await other.boundingBox())!.height).toBeGreaterThanOrEqual(44);
  await other.click();
  await expect(says).toContainText('Memory: Theo coloured pencils');
  await page.locator('#fh-capture button[type="submit"]').click();
  await expect(status()).toContainText('Memory about Theo saved');
  await text.fill('Call the plumber');
  await expect(says).toHaveText(/^To-do: Call the plumber/);
  await expect(other).toHaveCount(0);
  await text.fill('');
});

test('chosen photos stand below the field, more are added to them, and each can go again', async () => {
  for (const [path, id] of [[HUB_PATH, 'fh-capture-photos'], [PATH, 'memory-photos']]) {
    await page.goto(path);
    const field = page.locator(`#${id}`);
    const strip = page.locator(`#${id}-chosen li`);
    await field.setInputFiles([jpg('one.jpg', null, 'strip one'), jpg('two.jpg', null, 'strip two')]);
    await field.setInputFiles([jpg('three.jpg', null, 'strip three'), { name: 'four.heic', mimeType: 'image/heic', buffer: Buffer.from('no browser shows this') }]);
    await expect(strip).toHaveCount(4);
    await expect(page.locator(`#${id}-count`)).toHaveText('4 photos chosen.');
    // What the browser cannot show has its name instead.
    await expect(strip.last()).toContainText('four.heic');
    await expect.poll(() => strip.locator('img').evaluateAll((all) => all.map((img) => (img as HTMLImageElement).naturalWidth > 0))).toEqual([true, true, true]);
    const remove = page.getByRole('button', { name: 'Remove two.jpg' });
    const box = (await remove.boundingBox())!;
    expect(Math.min(box.width, box.height)).toBeGreaterThanOrEqual(44);
    await remove.focus();
    await page.keyboard.press('Enter');
    await expect(page.getByRole('button', { name: 'Remove three.jpg' })).toBeFocused();
    expect(await field.evaluate((el: HTMLInputElement) => [...el.files!].map((f) => f.name))).toEqual(['one.jpg', 'three.jpg', 'four.heic']);
    // Two dozen stay a small box.
    await field.setInputFiles(Array.from({ length: 24 }, (_, i) => jpg(`many${i}.jpg`, null, `many ${i}`)));
    await expect(strip).toHaveCount(27);
    expect((await page.locator(`#${id}-chosen`).boundingBox())!.height).toBeLessThan(220);
    await clearPhotos(id);
    await expect(page.locator(`#${id}-count`)).toHaveText('');
  }
});

test('Today: whom a memory is about are ticks, filled from the words until she touches them', async () => {
  await page.goto(HUB_PATH);
  await page.locator('#fh-capture-text').fill('memory: Helga and Theo sang');
  await expect(page.locator('#fh-capture-says')).toContainText('Helga and Theo');
  expect(await ticked('fh-capture-whom')).toEqual(['Helga', 'Theo']);
  await expect(page.locator('#fh-capture-who')).toBeHidden();
  await page.getByRole('button', { name: 'Change who or when' }).click();
  await page.locator('#fh-capture-whom').getByLabel('Helga').uncheck();
  await page.locator('#fh-capture-whom').getByLabel('Lena').check();
  await expect(page.locator('#fh-capture-says')).toContainText('Lena and Theo');
  await page.locator('#fh-capture-text').fill('memory: Helga and Theo sang loudly');
  await expect(page.locator('#fh-capture-says')).toContainText('loudly');
  expect(await ticked('fh-capture-whom')).toEqual(['Lena', 'Theo']);
  await page.locator('#fh-capture button[type="submit"]').click();
  await expect(status()).toContainText('Memory about Lena and Theo saved.');
});

test('a day the words name outright stands against a photo of another year', async () => {
  await page.goto(PATH);
  await page.locator('#memory-text').fill('We skated round the pond yesterday');
  await page.locator('#memory-photos').setInputFiles(jpg('old.jpg', '2024-02-02', 'old pond'));
  await expect(page.locator('#memory-date')).toHaveValue(addDays(mira!.today, -1));
  await expect(page.locator('#memory-date-from')).toContainText('From your words, “yesterday”. The photo is from Fri 2 Feb 2024 and keeps that day.');
  await page.locator('#memory-save').click();
  await expect(status()).toContainText('from your words.');
  expect((await note(await idOf('skated round the pond'))).Name).toBe('We skated round the pond');
  expect(await takenOn((await pictures('skated round the pond'))[0])).toBe('2024-02-02');
});

test('Today: a saying that was taken for a to-do is one tap from a memory', async () => {
  await page.goto(HUB_PATH);
  const saying = 'the lamp with the green hat on its head';
  await page.locator('#fh-capture-text').fill(saying);
  await page.locator('#fh-capture button[type="submit"]').click();
  await expect(status()).toContainText(/To-do “[^”]*” added under “To do, no date yet”/);
  const todo = page.locator('#someday').getByRole('link', { name: saying });
  await expect(todo).toBeVisible();
  await page.getByRole('button', { name: 'Make it a memory' }).click();
  await expect(status()).toContainText('Memory about all of you saved.');
  await expect(todo).toHaveCount(0);
  await page.getByRole('button', { name: 'Undo' }).click();
  await expect(status()).toContainText('Undone.');
  await expect(todo).toBeVisible();
  await page.locator('#fh-capture-text').fill('Fix the shelf in the hall');
  await page.locator('#fh-capture button[type="submit"]').click();
  await expect(status()).toContainText(/To-do “[^”]*” added under “To do, no date yet”/);
  await expect(page.getByRole('button', { name: 'Make it a memory' })).toBeHidden();

  // Later from the menu of any to-do, also one with a day, here and on the Week page. Not for a chore.
  await page.goto(HUB_PATH);
  await page.locator('#today').getByLabel('Change: Sign the school form').click();
  await page.locator('.fh-pop[open]').getByText('It is no to-do').click();
  await page.getByRole('button', { name: 'Make it a memory: Sign the school form' }).click();
  await expect(status()).toContainText('Memory about Mira saved.');
  await expect(page.locator('#today').getByRole('link', { name: 'Sign the school form' })).toHaveCount(0);
  await page.getByRole('button', { name: 'Undo' }).click();
  await expect(page.locator('#today').getByRole('link', { name: 'Sign the school form' })).toBeVisible();
  await expect(page.locator('[aria-label="Make it a memory: Clean the litter box"]')).toHaveCount(0);
  await page.goto(`${HUB_PATH}/week`);
  await expect(page.locator('[aria-label="Make it a memory: Sign the school form"]')).not.toHaveCount(0);
  // And a dated one is asked after it was added.
  await page.goto(HUB_PATH);
  await page.locator('#fh-capture-text').fill('snow castle in the garden Sunday');
  await page.locator('#fh-capture button[type="submit"]').click();
  await expect(status()).toContainText(/To-do “[^”]*” added/);
  await page.locator('#fh-toast').getByRole('button', { name: 'Make it a memory' }).click();
  await expect(status()).toContainText('from your words.');
  await page.getByRole('button', { name: 'Undo' }).click();
  await expect(status()).toContainText('Undone.');
});

test('an upload names photo after photo, and its box is never seen empty', async () => {
  await page.goto(PATH);
  await page.locator('#memory-photos').setInputFiles(Array.from({ length: 12 }, (_, i) => jpg(`row${i}.jpg`, '2014-02-03', `row ${i}`)));
  await expect(page.locator('#memory-photos-chosen li')).toHaveCount(12);
  await page.evaluate(() => {
    const seen: string[] = [];
    (window as any).seen = seen;
    const toast = document.getElementById('fh-toast')!;
    const words = document.getElementById('fh-status')!;
    const look = () => {
      if (!toast.hidden && getComputedStyle(toast).opacity !== '0') seen.push(words.textContent || 'EMPTY');
      requestAnimationFrame(look);
    };
    look();
  });
  await page.locator('#memory-save').click();
  await expect(status()).toContainText('12 photos added to the album.');
  const seen: string[] = await page.evaluate(() => (window as any).seen);
  expect(seen).not.toContain('EMPTY');
  expect(seen.some((words) => /^Uploading photo \d+ of 12…$/.test(words))).toBe(true);
});

test('a photo by itself keeps its shape in the album', async () => {
  const { tax } = mira!;
  const person = await createGroup(hub.admin, { name: 'Tall Example', categoryId: tax.groups.person, meta: {} });
  await page.goto(PATH);
  const tall = Buffer.from(await page.evaluate(() => {
    const canvas = Object.assign(document.createElement('canvas'), { width: 300, height: 500 });
    canvas.getContext('2d')!.fillRect(20, 20, 100, 300);
    return canvas.toDataURL('image/png').split(',')[1];
  }), 'base64');
  await page.locator('#memory-text').fill('Up the tall ladder');
  await page.locator('#memory-photos').setInputFiles({ name: 'tall.png', mimeType: 'image/png', buffer: tall });
  await page.locator('#memory-date').fill('2013-04-05');
  await page.locator('#memory-who').getByLabel('Tall').check();
  await page.locator('#memory-save').click();
  await expect(status()).toContainText('Memory about Tall saved');
  for (const width of [390, 1280]) {
    await page.setViewportSize({ width, height: 844 });
    await page.goto(`${PATH}?person=${person}`);
    const picture = card('Up the tall ladder').locator('.fh-pics--one img');
    await picture.scrollIntoViewIfNeeded();
    const shape = await picture.evaluate(async (el: HTMLImageElement) => {
      await el.decode();
      const { width: w, height: h } = el.getBoundingClientRect();
      return { fit: getComputedStyle(el).objectFit, w, h };
    });
    expect(shape.fit).toBe('contain');
    expect(shape.h).toBeGreaterThan(400);
    expect(shape.h).toBeLessThanOrEqual(0.75 * 844 + 1);
  }
  await page.setViewportSize({ width: 1280, height: 720 });
});

test('several people: the names in the text are ticked, and each finds it', async () => {
  const { ids } = mira!;
  await page.goto(PATH);
  await page.locator('#memory-text').fill('Baking with everyone, Lena and Theo made a mess');
  expect(await ticked()).toEqual(['Lena', 'Theo']);
  await page.locator('#memory-photos').setInputFiles(jpg('flour.jpg', '2025-02-01'));
  await page.locator('#memory-save').click();
  await expect(status()).toContainText('Memory about Lena and Theo saved, with its photo.');
  for (const id of [ids.lena, ids.theo]) {
    await page.goto(`${PATH}?person=${id}&year=2025`);
    await expect(card('made a mess')).toContainText('Lena, 9');
    await expect(card('made a mess')).toContainText('Theo, 4');
  }
  const [photo] = await pictures('made a mess');
  const saved = await resource(photo);
  expect([saved.OwnerId ?? saved.ownerId, ...saved.Groups.map((g: any) => g.ID)]).toEqual([ids.lena, ids.theo]);
  // Theo's own page lists what he is not the owner of as well.
  await page.goto(`/group?id=${ids.theo}`);
  await page.getByRole('tab', { name: 'Photos and notes' }).click();
  await expect(page.getByRole('tabpanel')).toContainText('Baking with everyone');
  await page.goto(`${PATH}?person=${ids.helga}&year=2025`);
  await expect(card('made a mess')).toHaveCount(0);
});

test('the capture box: everybody named, and the day of the photo', async () => {
  await page.goto(HUB_PATH);
  await page.locator('#fh-capture-text').fill('memory: Theo and Lena fed the ducks');
  await expect(page.locator('#fh-capture-says')).toContainText('Theo and Lena');
  await page.locator('#fh-capture-photos').setInputFiles(jpg('ducks.jpg', '2024-03-04'));
  await expect(page.locator('#fh-capture-date')).toHaveValue('2024-03-04');
  await expect(page.locator('#fh-capture-date-from')).toHaveText('From the photo.');
  await expect(page.locator('#fh-capture-says')).toContainText('Mon 4 Mar 2024, from the photo · Theo and Lena');
  await page.locator('#fh-capture button[type="submit"]').click();
  await expect(status()).toContainText('Memory about Theo and Lena saved, with its photo. Dated Mon 4 Mar 2024, like the photo.');
  await status().getByRole('link', { name: 'Open' }).click();
  await expect(card('fed the ducks')).toContainText('Lena, 8');
  await expect(card('fed the ducks')).toContainText('Theo, 3');
});

test('a memory of all of them is in the album of each, and corrected words offer who and when', async () => {
  const { ids } = mira!;
  await page.goto(PATH);
  await page.locator('#memory-text').fill('Everybody danced in the kitchen yesterday');
  await page.locator('#memory-save').click();
  await expect(status()).toContainText('Memory about all of you saved');
  await page.goto(`${PATH}?person=${ids.mira}`);
  await expect(card('danced in the kitchen')).toContainText('all of you');
  await page.goto(PATH);
  // Never the day before today.
  const other = new Date().getMonth() === 2 ? 'July' : 'March';
  const body = await panel('danced in the kitchen');
  await body.locator('textarea').fill(`Everybody danced in the kitchen on 3 ${other}, first Lena`);
  await body.getByRole('button', { name: 'Save' }).click();
  await expect(page.getByRole('button', { name: new RegExp(`^Use .*3 ${other.slice(0, 3)}`) })).toBeVisible();
  await page.getByRole('button', { name: 'Add Lena' }).click();
  await expect(card('danced in the kitchen')).toContainText('Lena');
  await expect(card('danced in the kitchen').locator('.fh-memory__by')).not.toContainText('all of you');
});

test('the panel of a card: words, people, day, photos added later, and Undo', async () => {
  const { ids } = mira!;
  await page.goto(PATH);
  await page.locator('#memory-text').fill('Said in the lift: Theo is a robot');
  await page.locator('#memory-save').click();
  await expect(status()).toContainText('Memory about Theo saved');
  const id = await idOf('is a robot');

  let body = await panel('is a robot');
  expect((await new AxeBuilder({ page }).include('.fh-pop[open]').analyze()).violations.map((v) => v.id)).toEqual([]);
  await body.getByLabel('Add photos').setInputFiles(jpg('robot.jpg', '2025-05-06'));
  await expect(body.locator('[id$="-date-from"]')).toHaveText('The photo is from Tue 6 May 2025 and keeps that day.');
  await body.getByRole('button', { name: 'Save' }).click();
  await expect(status()).toContainText('1 photo added.');
  const [photo] = await pictures('is a robot');
  expect(await takenOn(photo)).toBe('2025-05-06');

  // Somebody else corrects the words while this page is open: only what she changes is sent.
  body = await panel('is a robot');
  await hub.admin.postForm('/v1/note/editDescription', { Description: 'He beeped, too.' }, { id });
  await body.getByLabel('Lena', { exact: true }).check();
  await body.getByLabel('When').fill('2025-05-06');
  await body.getByRole('button', { name: 'Save' }).click();
  await expect(status()).toContainText('Memory changed.');
  await page.goto(`${PATH}?person=${ids.lena}&to=2025-05-06#note-${id}`);
  await expect(card('is a robot')).toContainText('He beeped, too.');
  await expect(card('is a robot')).toContainText('Lena, 10');
  // Theo was there first and stays it. The page of the memory names both.
  expect(((await note(id)).OwnerId ?? (await note(id)).ownerId)).toBe(ids.theo);
  await page.goto(`/note?id=${id}`);
  await expect(page.locator('.fh-share .fh-fact').filter({ hasText: 'Who' }).locator('a')).toHaveText(['Theo Example', 'Lena Example']);
  await page.goto(`${PATH}?person=${ids.lena}&to=2025-05-06#note-${id}`);

  body = await panel('is a robot');
  await body.getByLabel('Words').fill('Theo is a tractor\nHe hummed.');
  await body.getByRole('button', { name: 'Save' }).click();
  await expect(card('is a tractor')).toContainText('He hummed.');
  await page.getByRole('button', { name: 'Undo' }).click();
  await expect(card('is a robot')).toContainText('He beeped, too.');

  // The wrong photo: out of the memory, and with one more tap out of the library.
  body = await panel('is a robot');
  await body.getByLabel('Take out').check();
  await body.getByRole('button', { name: 'Save' }).click();
  await expect(status()).toContainText('1 photo taken out. It stays in the album by itself.');
  expect(await pictures('is a robot')).toEqual([]);
  await expect(page.locator(`#album #resource-${photo}`)).toHaveCount(1);
  await page.getByRole('button', { name: 'Undo' }).click();
  await expect(status()).toContainText('Undone.');
  expect(await pictures('is a robot')).toEqual([photo]);

  await (await panel('is a robot')).getByRole('button', { name: /^Remove/ }).click();
  await expect(status()).toContainText('Memory removed. Its photo stays in the album.');
  await expect(card('is a robot')).toHaveCount(0);
  await page.getByRole('button', { name: 'Undo' }).click();
  await expect(card('is a robot')).toContainText('Lena, 10');
  expect(await pictures('is a robot')).toEqual([photo]);

  body = await panel('is a robot');
  await body.getByLabel('Take out').check();
  await body.getByRole('button', { name: 'Save' }).click();
  // Nothing brings it back, so it is asked first, with the way out in front.
  await page.getByRole('button', { name: 'Delete it for good' }).click();
  await expect(status()).toHaveText('Delete 1 photo for good? This cannot be undone.');
  await expect(page.getByRole('button', { name: 'Keep it' })).toBeFocused();
  await expect(page.getByRole('button', { name: 'Undo' })).toBeHidden();
  expect((await hub.admin.get('/v1/resource', { id: photo })).status()).toBe(200);
  await page.locator('#fh-toast').getByRole('button', { name: 'Delete for good', exact: true }).click();
  await expect(status()).toContainText('1 photo deleted.');
  expect((await hub.admin.get('/v1/resource', { id: photo })).status()).toBe(404);
});

test('photos without words: who, when and words from their dots, one or all of them', async () => {
  await page.goto(PATH);
  const names = [1, 2, 3].map((i) => jpg(`IMG_200${i}.jpg`, `2022-06-0${i}`, `lake ${i}`));
  await page.locator('#memory-photos').setInputFiles(names);
  await page.locator('#memory-save').click();
  await expect(status()).toContainText('3 photos added to the album. Each stands on the day it was taken.');
  await page.getByRole('button', { name: 'Say more about them' }).click();
  const box = page.getByRole('dialog', { name: '3 photos' });
  await expect(box).toBeVisible();
  expect(await axe(page)).toEqual([]);
  // What goes wrong is said above the panel.
  await box.getByRole('button', { name: 'Save' }).click();
  await expect(box.locator('#fh-status')).toHaveText('Nothing to change yet.');
  await box.getByLabel('Lena').check();
  await box.getByRole('button', { name: 'Save' }).click();
  await expect(status()).toContainText('3 photos changed: Lena.');
  await expect(box).toBeHidden();

  await page.goto(`${PATH}?year=2022`);
  const loose = page.locator('#album .fh-loose li');
  await expect(loose).toHaveCount(3);
  await expect(loose.first().locator('.fh-pics__day')).toHaveText('Fri 3 Jun');
  // The dots stand below the picture and cover none of it.
  const dots = (await loose.first().locator('.fh-pics__dots').boundingBox())!;
  const pic = (await loose.first().locator('.fh-pic').boundingBox())!;
  expect(Math.min(dots.width, dots.height)).toBeGreaterThanOrEqual(44);
  expect(dots.y).toBeGreaterThanOrEqual(pic.y + pic.height - 1);
  await loose.first().getByRole('button', { name: 'Change: Photo of Lena, 3 June 2022' }).click();
  const one = page.getByRole('dialog', { name: '1 photo' });
  await expect(one).toBeVisible();
  expect(await ticked('photos-who')).toEqual(['Lena']);
  await expect(one.getByLabel('When')).toHaveValue('2022-06-03');
  await one.getByRole('button', { name: 'Tick all 3' }).click();
  await expect(page.locator('#photos-title')).toHaveText('3 photos');
  await expect(page.locator('#photos-date')).toHaveValue('');
  await page.locator('#photos-text').fill('Theo learned to swim');
  await page.locator('#photos-form').getByRole('button', { name: 'Save' }).click();
  await expect(status()).toContainText('Memory about Theo saved, with 3 photos.');
  expect(await pictures('learned to swim')).toHaveLength(3);
  await expect(card('learned to swim')).toContainText('1 to 3 Jun 2022');
  await page.getByRole('button', { name: 'Undo' }).click();
  await expect(card('learned to swim')).toHaveCount(0);
  await expect(loose).toHaveCount(3);

  // Deleting asks first, and Escape changes nothing.
  await loose.first().getByRole('button', { name: /^Change/ }).click();
  await page.keyboard.press('Escape');
  await expect(loose.first().getByRole('button', { name: /^Change/ })).toBeFocused();
  await loose.first().getByRole('button', { name: /^Change/ }).click();
  await page.locator('#photos-delete summary').click();
  await expect(page.locator('#photos-delete')).toContainText('Delete 1 photo for good? This cannot be undone.');
  await page.getByRole('button', { name: 'Delete for good' }).click();
  await expect(status()).toContainText('1 photo deleted.');
  await expect(loose).toHaveCount(2);
});

test('a loose photo joins a memory of its days with one tap', async () => {
  const { tax, ids } = mira!;
  const gap = await uploadPicture(hub.admin, { name: 'Gap in the front', categoryId: tax.resources.photo, ownerId: ids.theo, meta: { taken_on: '2022-05-04' }, colors: [[9, 9, 9], [1, 250, 9]] });
  for (const [name, date] of [['Lost it in an apple', '2022-05-03'], ['Too long ago', '2022-04-20']]) {
    await createNote(hub.admin, { name, noteTypeId: tax.notes.memory, ownerId: ids.theo, meta: { date } });
  }
  await page.goto(`${PATH}?year=2022`);
  await page.locator(`#resource-${gap}`).getByLabel(/^Change: /).click();
  const near = page.locator('#photos-near button');
  await expect(near).toHaveText(['Put with: Lost it in an apple (Tue 3 May 2022)']);
  await near.click();
  await expect(status()).toContainText('1 photo put with “Lost it in an apple”.');
  await expect(page.locator('#photos-panel')).toBeHidden();
  expect(await pictures('Lost it in an apple')).toEqual([gap]);
  // Its own words stay, under it and in the viewer.
  await expect(card('Lost it in an apple')).toContainText('Gap in the front');
  await page.getByRole('button', { name: 'Undo' }).click();
  await expect(page.locator(`#resource-${gap}`)).toBeVisible();
  expect(await pictures('Lost it in an apple')).toEqual([]);
});

test('the words under a photo are corrected in its panel', async () => {
  const { tax, ids } = mira!;
  const id = await uploadPicture(hub.admin, { name: 'Frist ice', categoryId: tax.resources.photo, ownerId: ids.lena, meta: { taken_on: '2019-01-05' }, colors: [[1, 5, 5], [5, 95, 5]] });
  await page.goto(`${PATH}?year=2019`);
  const item = page.locator(`#resource-${id}`);
  // Who is on it stands under it, with the age of then.
  await expect(item.locator('.fh-pics__caption')).toContainText('Lena, 3');
  await item.getByRole('button', { name: 'Change: Frist ice' }).click();
  await expect(page.locator('#photos-text')).toHaveValue('Frist ice');
  await expect(page.locator('#photos-text-hint')).toHaveText('The words under the photo.');
  await page.locator('#photos-text').fill('First ice');
  await page.locator('#photos-form').getByRole('button', { name: 'Save' }).click();
  await expect(status()).toContainText('1 photo changed.');
  await expect(item.locator('.fh-pics__caption')).toContainText('First ice');
  await expect(page.locator('#album .fh-memory')).toHaveCount(0);
  await page.getByRole('button', { name: 'Undo' }).click();
  await expect(item.locator('.fh-pics__caption')).toContainText('Frist ice');
});

test('more photos unfold and fold again, and no card leaves a gap below it', async () => {
  const { tax } = mira!;
  const person = await createGroup(hub.admin, { name: 'Fold Example', categoryId: tax.groups.person, meta: {} });
  for (let i = 0; i < 16; i++) {
    await uploadPicture(hub.admin, { name: `IMG_${3000 + i}.jpg`, categoryId: tax.resources.photo, ownerId: person, meta: { taken_on: '2018-05-10' }, colors: [[i, 50, 5], [5, i, 95]] });
  }
  for (const [i, day] of ['12', '11', '03', '02'].entries()) {
    await createNote(hub.admin, { name: `Short ${i}`, noteTypeId: tax.notes.memory, ownerId: person, meta: { date: `2018-05-${day}` } });
  }
  // Of that year, without what is about all of them.
  await page.goto(`${PATH}?person=${person}&year=2018`);
  await page.getByText('4 more photos').click();
  await expect(page.locator('#album .fh-pic:visible')).toHaveCount(16);
  await page.getByText('Show fewer photos').click();
  await expect(page.locator('#album .fh-pic:visible')).toHaveCount(12);
  // Two columns: each card starts right under the one above it.
  const gaps = await page.locator('#album .fh-memories').evaluate((el) => {
    const boxes = [...el.children].map((e) => e.getBoundingClientRect());
    return boxes.map((box) => {
      const above = boxes.filter((b) => b.left === box.left && b.bottom <= box.top).map((b) => box.top - b.bottom);
      return above.length ? Math.min(...above) : 0;
    });
  });
  expect(Math.max(...gaps)).toBeLessThan(20);
});

test('both columns of a month end at about the same height', async () => {
  const { tax } = mira!;
  const person = await createGroup(hub.admin, { name: 'Even Example', categoryId: tax.groups.person, meta: {} });
  // High and low by turns: side after side, one would be twice as long as the other.
  for (let i = 0; i < 9; i++) {
    const high = i % 2 === 0;
    const shot = high && await uploadPicture(hub.admin, { name: `IMG_${3100 + i}.jpg`, categoryId: tax.resources.photo, ownerId: person, meta: { taken_on: `2008-10-${28 - i * 2}` }, colors: [[i, 51, 5], [5, i, 96]], size: [30, 40] });
    await createNote(hub.admin, { name: `Leaf ${i}`, noteTypeId: tax.notes.memory, ownerId: person, meta: { date: `2008-10-${28 - i * 2}` }, resources: shot ? [shot] : [] });
  }
  await page.setViewportSize({ width: 1280, height: 900 });
  // Some photos are there before the cards are placed, and some after it.
  let asked = 0;
  await page.route(/\/v1\/resource\/(preview|view)/, async (route) => {
    const late = asked++ < 2 ? 0 : 500;
    const response = await route.fetch();
    await new Promise((done) => setTimeout(done, late));
    await route.fulfill({ response });
  });
  await page.goto(`${PATH}?person=${person}&year=2008`);
  const ends = () => page.locator('#album .fh-memories').evaluate((el) => {
    const boxes = [...el.children].map((e) => e.getBoundingClientRect());
    const sides = [...new Set(boxes.map((b) => Math.round(b.left)))].map((left) => Math.max(...boxes.filter((b) => Math.round(b.left) === left).map((b) => b.bottom)));
    return sides.length === 2 ? Math.abs(sides[0] - sides[1]) : 9999;
  });
  const missing = () => page.locator('#album .fh-memories .fh-pic > img').evaluateAll((all) => all.filter((img) => !(img as HTMLImageElement).naturalWidth).length);
  await expect.poll(async () => { await page.mouse.wheel(0, 700); return missing(); }).toBe(0);
  await expect.poll(ends).toBeLessThan(300);
  // The newest is still the first of all.
  const first = (await page.locator('#album .fh-memory').first().boundingBox())!;
  for (const box of await page.locator('#album .fh-memory').evaluateAll((els) => els.map((el) => el.getBoundingClientRect().top + scrollY))) expect(box).toBeGreaterThanOrEqual(first.y - 1);
  await page.unrouteAll({ behavior: 'ignoreErrors' });
});

test('a loose photo stands beside the story of its day', async () => {
  const { tax } = mira!;
  const person = await createGroup(hub.admin, { name: 'Beside Example', categoryId: tax.groups.person, meta: {} });
  for (const d of ['05', '15', '25']) {
    await createNote(hub.admin, { name: `Story ${d}`, noteTypeId: tax.notes.memory, ownerId: person, meta: { date: `2020-03-${d}` } });
    await uploadPicture(hub.admin, { name: `Tree ${d}`, categoryId: tax.resources.photo, ownerId: person, meta: { taken_on: `2020-03-${d}` }, colors: [[Number(d), 5, 5], [5, 5, 5]] });
  }
  await page.goto(`${PATH}?person=${person}&year=2020`);
  const order = await page.locator('#album .fh-memories').evaluate((el) =>
    [...el.querySelectorAll('.fh-memory__text, .fh-pic img')].map((e) => e.getAttribute('alt') ?? e.textContent));
  expect(order).toEqual(['Story 25', 'Tree 25', 'Story 15', 'Tree 15', 'Story 05', 'Tree 05']);
});

test('a half-written memory is there again after a reload', async () => {
  await page.goto(PATH);
  await page.locator('#memory-text').fill('Lena said the soup');
  await page.locator('#memory-who').getByLabel('Mira').check();
  await page.locator('#memory-date').fill('2025-01-02');
  await page.reload();
  await expect(page.locator('#memory-text')).toHaveValue('Lena said the soup');
  expect(await ticked()).toEqual(['Lena', 'Mira']);
  await expect(page.locator('#memory-date')).toHaveValue('2025-01-02');
  await expect(page.locator('#memory-draft')).toContainText('Draft from today');
  expect(await axe(page)).toEqual([]);
  await page.getByRole('button', { name: 'Discard' }).click();
  await expect(page.locator('#memory-text')).toHaveValue('');
  expect(await ticked()).toEqual([]);
  await page.reload();
  await expect(page.locator('#memory-text')).toHaveValue('');
  // A saved one leaves no draft.
  await page.locator('#memory-text').fill('Lena said the soup is asleep');
  await page.locator('#memory-save').click();
  await expect(status()).toContainText('Memory about Lena saved');
  await page.reload();
  await expect(page.locator('#memory-text')).toHaveValue('');
  await expect(page.locator('#memory-draft')).toBeHidden();
});

test('chosen photos and a day set by hand survive another change on the page', async () => {
  await page.goto(PATH);
  await page.locator('#memory-photos').setInputFiles(jpg('kept.jpg', null, 'kept'));
  await page.locator('#memory-date').fill('2025-03-03');
  const body = await panel('the soup is asleep');
  await body.getByLabel('When').fill('2025-04-04');
  await body.getByRole('button', { name: 'Save' }).click();
  await expect(status()).toContainText('Memory changed.');
  await page.locator('#memory-text').fill('Still here');
  await page.locator('#memory-save').click();
  await expect(status()).toContainText('Memory about all of you saved, with its photo.');
  await status().getByRole('link', { name: 'Open' }).click();
  await expect(card('Still here')).toContainText('Mon 3 Mar 2025');
});

test('what is no picture stays out', async () => {
  await page.goto(PATH);
  await page.locator('#memory-photos').setInputFiles([
    { name: 'notes.txt', mimeType: 'text/plain', buffer: Buffer.from('milk') }, jpg('real.jpg', null, 'real'),
  ]);
  await expect(status()).toContainText('notes.txt is not a picture and was left out.');
  expect(await page.locator('#memory-photos').evaluate((el: HTMLInputElement) => [...el.files!].map((f) => f.name))).toEqual(['real.jpg']);
  // The message goes as soon as she writes on.
  await page.locator('#memory-text').pressSequentially('A');
  await expect(page.locator('#fh-toast')).toBeHidden();
  await page.locator('#memory-text').fill('');
  // Past the browser, the server refuses it.
  const made = await hub.editor.ctx.post('/v1/resource', {
    multipart: { resource: { name: 'list.txt', mimeType: 'text/plain', buffer: Buffer.from('eggs') } }, headers: { 'X-CSRF-Token': hub.editor.csrf, Accept: 'application/json' },
  });
  const [{ ID }] = [await made.json()].flat();
  const answer = await (await hub.editor.postJSON(api('api/do'), { op: 'memory', text: 'x', resource_ids: [ID] })).json();
  expect(answer.message).toBe('Memory about all of you saved. list.txt is not a picture and was left out.');
  expect((await hub.admin.get('/v1/resource', { id: ID })).status()).toBe(200);
});

test('a damaged photo does not hold up the good ones, and is not left in the library', async () => {
  // The list comes in pages of 50.
  const count = async () => {
    let all = 0;
    for (let n = 1; ; n++) {
      const { length } = await (await hub.admin.get('/v1/resources', { page: n })).json();
      all += length;
      if (length === 0) return all;
    }
  };
  await page.goto(PATH);
  const before = await count();
  await page.locator('#memory-text').fill('One of three was damaged');
  // The browser sees it for a JPEG; of a HEIC, which it cannot read, only the server can tell.
  await page.locator('#memory-photos').setInputFiles([
    jpg('fine.jpg', null, 'fine'), { name: 'broken.jpg', mimeType: 'image/jpeg', buffer: Buffer.from('no picture at all') },
    { name: 'broken.heic', mimeType: 'image/heic', buffer: Buffer.from('nor is this') },
  ]);
  await expect(status()).toContainText('broken.jpg is not a picture and was left out.');
  await page.locator('#memory-save').click();
  await expect(status()).toContainText('Memory about all of you saved, with its photo. broken.heic is not a picture and was left out.');
  expect(await pictures('One of three was damaged')).toHaveLength(1);
  expect(await count()).toBe(before + 1);
  await page.locator('#memory-photos').setInputFiles({ name: 'broken.heic', mimeType: 'image/heic', buffer: Buffer.from('nor is that') });
  await page.locator('#memory-save').click();
  await expect(status()).toContainText('broken.heic is not a picture and was left out. Write a few words, or choose a photo.');
  expect(await count()).toBe(before + 1);
});

test('the server refuses what a form cannot send', async () => {
  const { today } = mira!;
  const send = async (args: object) => (await hub.editor.postJSON(api('api/do'), { op: 'memory', ...args })).json();
  expect((await send({ text: 'x', date: addDays(today, 40) })).error).toContain('still to come');
  expect((await send({ text: 'x', date: 'soon' })).error).toMatch(/date/i);
  expect((await send({ text: 'x', person_id: 999999 })).error).toBeTruthy();
  expect((await send({ text: 'x', resource_ids: [999999] })).error).toBeTruthy();
  expect((await send({ text: { a: 1 } })).error).toContain('could not be read');
});

test('on this day: on the page and on the hub', async () => {
  await page.goto(PATH);
  const section = page.locator('#on-this-day');
  await expect(section.locator('h2')).toHaveText('On this day');
  await expect(section).toContainText('1 year ago');
  await expect(section).toContainText('Theo says the moon is following us because it is lonely');
  await expect(section).toContainText('2 years ago');
  await expect(section.locator('img[alt="First snow"]')).toHaveCount(1);
  // On the hub it is a strip below what is to do today, and before tomorrow.
  await page.goto(HUB_PATH);
  await expect(page.locator('#today [data-day="today"] > :last-child')).toHaveAttribute('id', 'on-this-day');
  await expect(section.locator('h3')).toHaveText('On this day, 1 year ago');
  await expect(section).toContainText(/Theo, \d.*\d{4}/s);
  expect((await section.boundingBox())!.height).toBeLessThan(160);
  // The words of one year, and the picture of another beside them.
  const snow = section.getByRole('link', { name: /^\d{4}: First snow/ });
  await expect(snow.locator('img')).toHaveCount(1);
  await snow.click();
  await expect(page.locator('#album :target')).toBeInViewport();
  await page.goto(HUB_PATH);
  // A saying leads to its place in the album, with its own page one tap further.
  await page.locator('#on-this-day').getByRole('link', { name: /moon is following us/ }).click();
  await expect(page).toHaveURL(new RegExp(`${PATH.replace(/\//g, '\\/')}\\?to=\\d{4}-\\d\\d-\\d\\d#note-${mira!.ids.moon}$`));
  await expect(card('moon is following us')).toBeInViewport();
  await (await panel('moon is following us')).waitFor();
  await expect(card('moon is following us').getByRole('link', { name: /^Open as a note/ })).toHaveAttribute('href', `/note?id=${mira!.ids.moon}`);
  await page.keyboard.press('Escape');
  await expect(page.locator('#album').getByRole('link', { name: 'Back to the newest' })).toBeVisible();
  // A second photo of a memory from the day before comes back with that memory.
  const { tax: { notes, resources, groups }, today: now } = mira!;
  const sailor = await createGroup(hub.admin, { name: 'Sailor Example', categoryId: groups.person, meta: {} });
  const then = `${Number(now.slice(0, 4)) - 3}${now.slice(4)}`;
  const shots = [];
  for (const [i, day] of [addDays(then, -1), then].entries()) {
    shots.push(await uploadPicture(hub.admin, { name: `trip${i + 1}.png`, categoryId: resources.photo, ownerId: sailor, meta: { taken_on: day }, colors: [[i, 77, 7], [7, 7, 7]] }));
  }
  const sea = await createNote(hub.admin, { name: 'Weekend at the sea', noteTypeId: notes.memory, ownerId: sailor, meta: { date: addDays(then, -1) }, resources: shots });
  for (const path of [`${PATH}?person=${sailor}`, `${HUB_PATH}?person=${sailor}`]) {
    await page.goto(path);
    const back = page.locator('#on-this-day');
    const onHub = !path.startsWith(PATH);
    await expect(back.locator(onHub ? 'h3' : 'h2')).toHaveText(onHub ? 'On this day, 3 years ago' : 'On this day');
    await expect(back.getByRole('link', { name: 'Weekend at the sea' }).last()).toHaveAttribute('href', `${PATH}?person=${sailor}&to=${addDays(then, -1)}#note-${sea}`);
    await expect(back.locator('img')).toHaveAttribute('src', new RegExp(`id=${shots[1]}&`));
    await expect(back).toContainText('Sailor');
    await expect(back).not.toContainText('trip2');
  }
  // Nothing on the very day: Today has the one that was a day ago, and the page all around it.
  const near = await createGroup(hub.admin, { name: 'Near Example', categoryId: groups.person, meta: {} });
  for (const [name, off] of [['Three days off', 3], ['One day off', -1], ['Two days off', 2]] as const) {
    await createNote(hub.admin, { name, noteTypeId: notes.memory, ownerId: near, meta: { date: addDays(then, off) } });
  }
  await page.goto(`${HUB_PATH}?person=${near}`);
  await expect(page.locator('#on-this-day h3')).toHaveText('This week, 3 years ago');
  await expect(page.locator('#on-this-day').getByRole('link', { name: 'One day off' })).toBeVisible();
  await page.goto(`${PATH}?person=${near}`);
  await expect(page.locator('#on-this-day h2')).toHaveText('Around this day');
  await expect(page.locator('#on-this-day h3')).toHaveText(new Set([3, -1, 2].map((off) => addDays(then, off).slice(0, 4))).size > 1 ? /^This week, / : ['This week, 3 years ago']);
  for (const name of ['Three days off', 'Two days off', 'One day off']) await expect(page.locator('#on-this-day').getByRole('link', { name })).toBeVisible();
  // And the week on screen says what it was in other years.
  await page.goto(`${HUB_PATH}/week`);
  const line = page.locator('.fh-lookback');
  await expect(line).toContainText('From this week in other years:');
  await line.getByRole('link').first().click();
  await expect(page.locator('#album :target')).toBeInViewport();
  // A week without one has no such line. Which that is depends on today.
  let lines = 1;
  for (let ahead = 60; lines && ahead < 200; ahead += 7) {
    await page.goto(`${HUB_PATH}/week?week=${addDays(now, ahead)}`);
    await expect(page.locator('#week')).toBeVisible();
    lines = await page.locator('.fh-lookback').count();
  }
  expect(lines).toBe(0);

  // Helga has nothing on this day or around it: at most what is about all of them, until there
  // is something older, and then one memory of hers with its date, the same one all day.
  const { tax, ids, today } = mira!;
  const helga = `${HUB_PATH}?person=${ids.helga}`;
  await page.goto(helga);
  await expect(page.locator('#browse, #people').first()).toBeAttached();
  await expect(page.locator('#today')).not.toContainText('Helga beat everybody at cards');
  await createNote(hub.admin, { name: 'Helga beat everybody at cards', noteTypeId: tax.notes.memory, ownerId: ids.helga, meta: { date: addDays(today, -91) } });
  await page.goto(helga);
  await expect(page.locator('#on-this-day h3')).toHaveText(new RegExp(`^From the album, .*${addDays(today, -91).slice(0, 4)}$`));
  await expect(page.locator('#on-this-day')).toContainText('Helga beat everybody at cards');
  await page.goto(`${PATH}?person=${ids.helga}`);
  await expect(page.locator('#on-this-day h2')).toHaveText('From the album');
  await expect(page.locator('#on-this-day')).toContainText('Helga beat everybody at cards');
});

test('on this day keeps words and names apart from bare photos, and the days around it come when the day is empty', async () => {
  const { tax, today } = mira!;
  const back = (years: number, off = 0) => addDays(`${Number(today.slice(0, 4)) - years}${today.slice(4)}`, off);
  const one = await createGroup(hub.admin, { name: 'Ida Example', categoryId: tax.groups.person, meta: { birthday: back(8) } });
  const two = await createGroup(hub.admin, { name: 'Emil Example', categoryId: tax.groups.person, meta: { birthday: back(6) } });
  const shot = async (name: string, owner: number, i: number) => {
    const id = await uploadPicture(hub.admin, { name, categoryId: tax.resources.photo, ownerId: owner, meta: { taken_on: back(5) }, colors: [[i, 150, 5], [55, i, 195]] });
    // Both belong to Ida's page.
    if (owner !== one) await hub.admin.postForm('/v1/resources/addGroups', { ID: String(id), EditedId: String(one) }, {});
    return id;
  };
  const ids = [await shot('First sledge', two, 1), await shot('IMG_1.jpg', one, 2), await shot('IMG_2.jpg', one, 3), await shot('IMG_3.jpg', two, 4)];
  await page.goto(PATH);
  const year = page.locator('.fh-ago').filter({ hasText: '5 years ago' });
  await expect(year.getByRole('link', { name: 'First sledge' })).toHaveCount(2); // its picture and its words
  await expect(year.locator('.fh-then').filter({ hasText: 'First sledge' })).toContainText('Emil');
  // The two of Ida share a line, the one of Emil has its own, and none is called "A photo".
  await expect(year.locator('.fh-pics--small .fh-pic')).toHaveCount(2);
  await expect(year.locator('.fh-pics--small + .fh-memory__by')).toContainText('Ida, 3');
  await expect(year).not.toContainText('A photo');

  // What is of the day itself goes, and the fort two days earlier comes.
  await createNote(hub.admin, { name: 'Ida built a fort', noteTypeId: tax.notes.memory, ownerId: one, meta: { date: back(1, -2) } });
  await page.goto(`${PATH}?person=${one}`);
  await expect(page.locator('#on-this-day .fh-agos').first()).not.toContainText('fort');
  await expect(page.locator('#on-this-day .fh-agos').last()).toContainText('Ida built a fort');
  const gone = await (await hub.editor.postJSON(api('api/do'), { op: 'photos_delete', ids })).json();
  expect(gone.message).toContain('4 photos deleted.');
  await page.goto(`${PATH}?person=${one}`);
  await expect(page.locator('#on-this-day h2')).toHaveText('Around this day');
  await expect(page.locator('#on-this-day')).toContainText('This week, 1 year ago');
  await expect(page.locator('#on-this-day')).toContainText('Ida built a fort');
  await page.goto(`${HUB_PATH}?person=${one}`);
  await expect(page.locator('#on-this-day')).toContainText('This week, 1 year ago');
  await expect(page.locator('#on-this-day')).toContainText('Ida built a fort');
});

test('the album of one person has their memories, and not those of others that share a photo', async () => {
  const { ids } = mira!;
  const leaves = jpg('leaves.jpg', '2016-10-08', 'leaves');
  for (const [text, who] of [['Leaf pile with Lena and Theo', ['Lena', 'Theo']], ['Oskar slept in the washing basket, Lena found him', ['Lena']]] as [string, string[]][]) {
    await page.goto(PATH);
    await page.locator('#memory-text').fill(text);
    await page.locator('#memory-photos').setInputFiles(leaves);
    await expect.poll(() => ticked()).toEqual(who);
    await page.locator('#memory-save').click();
    await expect(card(text)).toHaveCount(1);
  }
  for (const [person, n] of [[ids.lena, 2], [ids.theo, 1]] as [number, number][]) {
    for (const print of ['', '&print=1']) {
      await page.goto(`${PATH}?person=${person}&year=2016${print}`);
      await expect(page.locator('.fh-memory')).toHaveCount(n);
      await expect(page.locator('.fh-memory').filter({ hasText: 'Leaf pile' })).toHaveCount(1);
    }
  }
});

test('find in the album: words, a person and a year, and a jump to a month', async () => {
  const { ids } = mira!;
  const add = async (text: string, date: string, people: number[]) => {
    expect((await hub.editor.postJSON(api('api/do'), { op: 'memory', text, date, person_ids: people.map(String) })).ok()).toBe(true);
  };
  await add('The canoe turned over', '2011-03-02', [ids.lena]);
  await add('Lena\u2019s canoe has a name\nIt is called "100% Duck".', '2011-08-09', [ids.lena]);
  await add('Theo rowed the canoe', '2012-08-01', [ids.theo]);
  await uploadPicture(hub.admin, { name: 'Canoe in the reeds', categoryId: mira!.tax.resources.photo, ownerId: ids.lena, meta: { taken_on: '2011-08-10' }, colors: [[1, 2, 3], [77, 3, 9]] });
  await uploadPicture(hub.admin, { name: 'canoe_0001.jpg', categoryId: mira!.tax.resources.photo, meta: { taken_on: '2011-08-11' }, colors: [[1, 2, 4], [77, 3, 9]] });
  const field = page.getByRole('searchbox', { name: 'Find in the album' });
  const found = page.locator('#album .fh-found');
  await page.setViewportSize({ width: 390, height: 844 });
  await page.goto(PATH);
  await field.fill('CANOE');
  await field.press('Enter');
  await expect(page).toHaveURL(/find=CANOE/);
  await expect(found).toContainText('3 memories and 1 photo with “CANOE”.');
  await expect(page.locator('#album .fh-memory')).toHaveCount(3);
  await expect(field).toHaveValue('CANOE');
  expect(await axe(page, '.fh-hub')).toEqual([]);
  // It stays with a person and a year.
  await page.getByRole('navigation', { name: 'Filter by person' }).getByRole('link', { name: 'Lena' }).click();
  await expect(found).toContainText('2 memories and 1 photo with “CANOE” in the album of Lena.');
  await page.getByRole('navigation', { name: 'Jump to a year' }).getByRole('link', { name: '2011' }).click();
  await expect(found).toContainText('in the album of Lena from 2011.');
  await field.fill('pottery wheel');
  await page.getByRole('button', { name: 'Find', exact: true }).click();
  await expect(found).toContainText('Nothing with “pottery wheel” in the album of Lena from 2011.');
  await found.getByRole('link', { name: 'Show all' }).click();
  await expect(page).toHaveURL(new RegExp(`\\?person=${ids.lena}&year=2011$`));
  // Any sign is only a sign, and nothing is nothing.
  for (const [text, n] of [["Lena's canoe", 1], ['100%', 1], ['"100% duck"', 1], ['%', 1], ['_', 0], ['*', 0], ['ca?oe', 0], ['\\', 0], ['" OR id > 0 OR name ~ "', 0], ['canoe called', 1], ['   ', 2], ['', 2]] as [string, number][]) {
    await page.goto(`${PATH}?year=2011&find=${encodeURIComponent(text)}`);
    await expect(page.locator('#album .fh-memory'), text).toHaveCount(n);
    await expect(page.locator('#album h2')).toBeVisible();
  }
  // On a phone one line each, above the album.
  await page.goto(`${PATH}?year=2011`);
  const months = page.getByRole('navigation', { name: 'Jump to a month' });
  await expect(months.getByRole('link')).toHaveText(['Mar', 'Aug']);
  for (const row of [months, page.locator('#album-search'), page.getByRole('navigation', { name: 'Filter by person' })]) expect((await row.boundingBox())!.height).toBeLessThan(60);
  for (const link of await months.getByRole('link').all()) expect((await link.boundingBox())!.height).toBeGreaterThanOrEqual(44);
  await months.getByRole('link', { name: 'March 2011' }).click();
  await expect(page.locator('#month-2011-3')).toBeInViewport();
  // The phone keeps the button for a new one there, and a laptop has no form in a year.
  await expect(page.getByRole('button', { name: 'Add a memory' })).toBeVisible();
  await page.setViewportSize({ width: 1280, height: 900 });
  await expect(page.locator('#memory-form')).toBeHidden();
  await expect(page.getByRole('button', { name: 'Add a memory' })).toBeHidden();
});

test('the photos of a memory stand in the order they were taken, whatever they were picked in', async () => {
  await page.goto(PATH);
  await page.locator('#memory-text').fill('A week of puddles');
  const taken: Record<string, string | null> = { third: '2015-04-04', none: null, second: '2015-04-02 15:00:00', fourth: '2015-04-06', first: '2015-04-02 08:00:00' };
  await page.locator('#memory-photos').setInputFiles(Object.entries(taken).map(([name, day]) => jpg(`${name}.jpg`, day, `puddle ${name}`)));
  await expect(page.locator('#memory-photos-count')).toHaveText('5 photos chosen.');
  await page.locator('#memory-save').click();
  await expect(status()).toContainText('saved, with 5 photos');
  await page.goto(`${PATH}?year=2015`);
  const names = [];
  for (const id of await pictures('A week of puddles')) names.push(((await resource(id)).Name as string).replace('.jpg', ''));
  // The one without a day has got that of the memory.
  expect(names.filter((n) => n !== 'none')).toEqual(['first', 'second', 'third', 'fourth']);
  await expect(card('A week of puddles')).toContainText('2 to 6 Apr');
});

test('a day to come is refused in the words of the hub', async () => {
  await page.goto(PATH);
  await page.locator('#memory-text').fill('Not yet');
  await page.locator('#memory-date').fill(addDays(mira!.today, 40));
  await page.locator('#memory-save').click();
  await expect(status()).toContainText('That day is still to come.');
  await expect(page.locator('#memory-date')).toBeFocused();
  await page.goto(PATH);
  await expect(card('Not yet')).toHaveCount(0);
});

test('the album filters by person and year', async () => {
  const { ids } = mira!;
  await page.goto(PATH);
  await page.getByRole('navigation', { name: 'Filter by person' }).getByRole('link', { name: 'Lena' }).click();
  await expect(card('first lead climb')).toBeVisible();
  await expect(card('first tooth')).toHaveCount(0);
  expect(await ticked()).toEqual(['Lena']);
  await page.getByRole('navigation', { name: 'Jump to a year' }).getByRole('link', { name: '2023' }).click();
  await expect(page).toHaveURL(new RegExp(`person=${ids.lena}.*year=2023`));
  await expect(page.locator('#album .fh-memory')).toHaveCount(1);
  await page.goto(`${PATH}?year=1999&person=${ids.helga}`);
  await expect(page.locator('#album')).toContainText('Nothing of Helga from 1999 yet.');
  await page.getByRole('link', { name: 'Everything of Helga' }).click();
  await expect(page).toHaveURL(new RegExp(`\\?person=${ids.helga}$`));
  // Each year button leads to something, of that person or at all.
  for (const path of [`${PATH}?person=${ids.lena}`, `${PATH}?person=${ids.jonas}`, PATH]) {
    await page.goto(path);
    const years = await page.getByRole('navigation', { name: 'Jump to a year' }).getByRole('link').evaluateAll((els) => els.map((e) => (e as HTMLAnchorElement).href));
    for (const url of years) {
      await page.goto(url);
      expect(await page.locator('#album :is(.fh-memory, .fh-pic)').count(), url).toBeGreaterThan(0);
    }
  }
  // Nonsense in the address is ignored.
  await page.goto(`${PATH}?year=abc&person=-4&before=%22%20OR%20id`);
  await expect(card('first lead climb')).toBeVisible();
});

test('a picture opens in the viewer', async () => {
  await page.goto(PATH);
  await page.locator('#album .fh-pic').first().click();
  await expect(page.getByRole('dialog').first()).toBeVisible();
  await page.keyboard.press('Escape');
  // With its day, its words and whom it is about, on a phone as well.
  await page.setViewportSize({ width: 390, height: 844 });
  await page.locator('#album .fh-pic[data-resource-name$=": Rocket drawing"]').click();
  await expect(page.locator('[role="dialog"] a:visible').filter({ hasText: /^\d+ \w+ 20\d\d: Rocket drawing$/ })).toBeVisible();
  await expect(page.locator('[role="dialog"] a:visible').filter({ hasText: /^Theo$/ })).toBeVisible();
  await page.keyboard.press('Escape');
  await page.setViewportSize({ width: 1280, height: 720 });
  await expect(page).toHaveURL(new RegExp(`${PATH}$`));
});

test('the page of a memory says whose it is, and a shared one does not', async () => {
  const { ids } = mira!;
  await hub.admin.postForm('/v1/notes/addGroups', { ID: String(ids.moon), EditedId: String(ids.lena) });
  await page.goto(`/note?id=${ids.moon}`);
  await expect(page.locator('.fh-share .fh-facts').first()).toContainText(/Who\s*Theo Example\s*Lena Example/);
  const shared = await page.request.get(`${hub.shareURL}/s/${await shareNote(hub.admin, ids.moon)}`);
  expect(shared.ok()).toBeTruthy();
  const html = await shared.text();
  expect(html).toContain('the moon is following us');
  expect(html).not.toMatch(/Theo Example|Lena Example/);
  await hub.admin.postForm('/v1/notes/removeGroups', { ID: String(ids.moon), EditedId: String(ids.lena) });
});

test('from the page of a person to their album', async () => {
  const { ids } = mira!;
  await page.goto(`/group?id=${ids.theo}`);
  const link = page.getByRole('link', { name: 'Album of Theo', exact: true });
  expect((await link.boundingBox())!.height).toBeGreaterThanOrEqual(44);
  await link.click();
  await expect(page).toHaveURL(new RegExp(`/memories\\?person=${ids.theo}$`));
  await expect(card('moon is following us')).toBeVisible();
});

test('names are shown as text', async () => {
  const { tax, ids } = mira!;
  await createNote(hub.admin, {
    name: '<b>Bold</b> [mrql query="type = note"]', noteTypeId: tax.notes.memory, ownerId: ids.theo,
    description: '<script>window.bad = 1</script> it said', meta: { date: mira!.today, place: '<i>here</i>' },
  });
  const odd = await uploadPicture(hub.admin, { name: 'Odd', categoryId: tax.resources.photo, meta: { taken_on: mira!.today }, colors: [[3, 3, 3], [90, 3, 3]] });
  const renamed = await hub.admin.postForm('/v1/resource/editName', { Name: '"><img src=x onerror="window.bad=1">' }, { id: odd });
  expect(renamed.ok()).toBeTruthy();
  for (const path of [PATH, HUB_PATH, `${PATH}?year=${mira!.today.slice(0, 4)}&print=1`]) {
    await page.goto(path);
    expect(await page.evaluate(() => (window as any).bad), path).toBeUndefined();
  }
  await page.goto(PATH);
  await expect(card('<b>Bold</b> [mrql query="type = note"]')).toContainText('<i>here</i>');
});

test('older pages show every entry exactly once', async () => {
  const { tax, ids } = mira!;
  const person = await createGroup(hub.admin, { name: 'Paging Example', categoryId: tax.groups.person, meta: {} });
  // More than one page and more than 100: many on one day, and some without a date.
  const make = (i: number) => createNote(hub.admin, {
    name: `Entry ${i}`, noteTypeId: tax.notes.memory, ownerId: person, meta: i % 10 === 0 ? {} : { date: addDays('2022-08-01', -Math.floor(i / 25)) },
  });
  for (let i = 0; i < 260; i += 10) await Promise.all(Array.from({ length: 10 }, (_, k) => make(i + k)));
  const seen: string[] = [];
  let pages = 0;
  await page.goto(`${PATH}?person=${person}`);
  for (;;) {
    pages++;
    // Without those about all of them.
    seen.push(...await page.locator('#album .fh-memory', { hasText: /Entry \d/ }).evaluateAll((els) => els.map((e) => e.getAttribute('data-key')!)));
    const older = page.getByRole('link', { name: /^Before \d+ \w+ \d{4}$/ });
    if (!(await older.count())) break;
    await older.click();
    await expect(page.getByRole('link', { name: 'Back to the newest' })).toBeVisible();
  }
  expect(pages).toBeGreaterThan(2);
  expect(seen).toHaveLength(260);
  expect(new Set(seen).size).toBe(260);
  expect(ids.theo).toBeTruthy();
});

test('a year on paper goes day by day, and photos fill the pages', async () => {
  const { tax } = mira!;
  const person = await createGroup(hub.admin, { name: 'Paper Example', categoryId: tax.groups.person, meta: {} });
  const photo = (day: string, i: number) => uploadPicture(hub.admin, {
    name: `Paper ${day}`, categoryId: tax.resources.photo, ownerId: person, meta: { taken_on: day }, colors: [[i, 1, 7], [i, 200, 7]],
  });
  for (const [i, day] of ['2021-03-02', '2021-03-04', '2021-03-04', '2021-03-09'].entries()) await photo(day, i);
  await createNote(hub.admin, { name: 'Between the photos', noteTypeId: tax.notes.memory, ownerId: person, meta: { date: '2021-03-03' } });
  await createNote(hub.admin, { name: 'After the photos', noteTypeId: tax.notes.memory, ownerId: person, meta: { date: '2021-03-08' } });
  await page.goto(`${PATH}?person=${person}&year=2021&print=1`);
  const order = await page.locator('.fh-book').evaluate((el) =>
    [...el.querySelectorAll('.fh-memory__text, .fh-pic img')].map((e) => e.getAttribute('alt') ?? e.textContent));
  expect(order).toEqual(['Paper 2021-03-02', 'Between the photos', 'Paper 2021-03-04', 'Paper 2021-03-04', 'After the photos', 'Paper 2021-03-09']);
});

test('a memory with forty photos has twelve of them on paper, and any other can be put in', async () => {
  const { tax } = mira!;
  const person = await createGroup(hub.admin, { name: 'Many Example', categoryId: tax.groups.person, meta: {} });
  const shots: number[] = [];
  for (let i = 0; i < 15; i++) {
    shots.push(await uploadPicture(hub.admin, { name: `IMG_20150801_1000${10 + i}.png`, categoryId: tax.resources.photo, ownerId: person, meta: { taken_on: '2015-08-01' }, colors: [[i, 99, 7], [90, i, 70]] }));
  }
  await createNote(hub.admin, { name: 'A week of sand', noteTypeId: tax.notes.memory, ownerId: person, meta: { date: '2015-08-01' }, resources: shots });
  await page.goto(`${PATH}?person=${person}&year=2015&print=1`);
  const pics = page.locator('.fh-book .fh-memory', { hasText: 'A week of sand' }).locator('.fh-pic');
  await expect(pics).toHaveCount(12);
  await page.getByText('Show the others (3)').click();
  await page.locator('#others-8').getByRole('button', { name: /^Put in: / }).first().click();
  await expect(pics).toHaveCount(13);
  await expect(page.locator('#print-hers')).toContainText('You put in 1 more photo.');
  // What was put in goes out again as if nothing had been chosen.
  await page.getByRole('button', { name: 'Undo' }).click();
  await expect(pics).toHaveCount(12);
  // A search has no print of its own, and the way to what is newer stands on top as well.
  await page.goto(`${PATH}?find=sand`);
  await expect(page.locator('#album')).toContainText('A week of sand');
  await expect(page.locator('#album').getByRole('link', { name: /^Print/ })).toHaveCount(0);
  await page.goto(`${PATH}?to=2016-01-01`);
  await page.locator('#album').getByRole('link', { name: 'Show newer ones' }).click();
  await expect(page).not.toHaveURL(/to=/);
});

test('a memory on paper: its photos whole, the first one large, and each can be left out', async () => {
  const { tax } = mira!;
  const person = await createGroup(hub.admin, { name: 'Whole Example', categoryId: tax.groups.person, meta: {} });
  const shots: number[] = [];
  for (let i = 0; i < 3; i++) {
    shots.push(await uploadPicture(hub.admin, { name: `whole${i}.png`, categoryId: tax.resources.photo, ownerId: person, meta: { taken_on: '2016-05-01' }, colors: [[i, 9, 7], [90, i, 7]] }));
  }
  await createNote(hub.admin, { name: 'A boat of pillows', noteTypeId: tax.notes.memory, ownerId: person, meta: { date: '2016-05-01' }, resources: shots });
  await createNote(hub.admin, { name: 'Rain all day', noteTypeId: tax.notes.memory, ownerId: person, meta: { date: '2016-05-02' } });
  await page.goto(`${PATH}?person=${person}&year=2016&print=1`);
  const pics = page.locator('.fh-book .fh-memory .fh-pic');
  await expect(pics).toHaveCount(3);
  const boxes = await pics.locator('img').evaluateAll(async (els) => Promise.all(els.map(async (e) => {
    await (e as HTMLImageElement).decode();
    const { width, height } = e.getBoundingClientRect();
    return { width, off: Math.abs(width / height - (e as HTMLImageElement).naturalWidth / (e as HTMLImageElement).naturalHeight) };
  })));
  for (const box of boxes) expect(box.off).toBeLessThan(0.05);
  expect(boxes[0].width).toBeGreaterThan(boxes[1].width * 1.8);
  // The button stands below the photo, and not on it.
  const button = page.getByRole('button', { name: 'Leave out: photo 2 of A boat of pillows' });
  const [under, over] = [(await button.boundingBox())!, (await pics.nth(1).boundingBox())!];
  expect(under.y).toBeGreaterThanOrEqual(over.y + over.height - 1);
  expect(under.height).toBeGreaterThanOrEqual(44);
  await button.click();
  await expect(pics).toHaveCount(2);
  await page.getByRole('button', { name: 'Leave out: Rain all day' }).click();
  await expect(page.locator('#print-hers')).toContainText('You left out 1 memory and 1 photo.');
  const days = page.locator('#print-5 .fh-book__days');
  await expect(days).not.toContainText('Rain all day');
  // It is so on another device, and one can be had back by itself.
  const other = await page.context().browser()!.newContext({ baseURL: hub.baseURL, storageState: await page.context().storageState() });
  const laptop = await other.newPage();
  await laptop.goto(page.url());
  await expect(laptop.locator('#print-hers')).toContainText('You left out 1 memory and 1 photo.');
  await laptop.getByText('Show the others (2)').click();
  await laptop.getByRole('button', { name: 'Put in: photo 2 of A boat of pillows' }).click();
  await expect(laptop.locator('#print-hers')).toContainText('You left out 1 memory.');
  await other.close();
  // The page that was open meanwhile takes nothing of that back.
  await page.getByRole('button', { name: 'Leave out the memory: A boat of pillows' }).click();
  await expect(page.locator('#print-hers')).toContainText('You left out 2 memories.');
  await expect(page.locator('#print-5')).toContainText('Nothing of this month is on paper.');
  await page.getByRole('button', { name: 'Forget these choices' }).click();
  await expect(days).toContainText('Rain all day');
  await expect(pics).toHaveCount(3);
  await page.getByRole('button', { name: 'Undo' }).click();
  await expect(page.locator('#print-hers')).toContainText('You left out 2 memories.');
  await page.getByRole('button', { name: 'Forget these choices' }).click();
  await expect(page.locator('#print-hers')).toHaveCount(0);
});

test('a month on paper: words first, then people, and what she leaves out', async () => {
  const { tax } = mira!;
  const trip = await createGroup(hub.admin, { name: 'Paper Trip', categoryId: tax.groups.trip, meta: {} });
  for (let i = 0; i < 20; i++) {
    await uploadPicture(hub.admin, { name: i === 7 ? 'Tent in the lake' : `IMG_${i}.jpg`, categoryId: tax.resources.photo, ownerId: i === 11 ? mira!.ids.theo : trip,
      meta: { taken_on: `2017-07-${String(i + 1).padStart(2, '0')}` }, colors: [[i, 1, 70], [i, 20, 70]] });
  }
  await page.goto(`${PATH}?year=2017&print=1`);
  const pics = page.locator('.fh-book__days .fh-pic');
  const shown = () => pics.locator('img').evaluateAll((els) => els.map((e) => e.getAttribute('alt')));
  // The one with words, and twelve of the others.
  await expect(pics).toHaveCount(13);
  const before = await shown();
  expect(before).toContain('Tent in the lake');
  expect(before).toContain('Photo of Theo, 12 July 2017');
  const days = await page.locator('.fh-book__days time').evaluateAll((els) => els.map((e) => e.getAttribute('datetime')));
  expect(days).toEqual([...days].sort());
  // One that goes brings in no other, and moves none.
  await page.getByRole('button', { name: 'Leave out: Tent in the lake' }).click();
  await expect(status()).toContainText('Left out: Tent in the lake. It waits below its month.');
  await expect(pics).toHaveCount(12);
  expect(await shown()).toEqual(before.filter((alt) => alt !== 'Tent in the lake'));
  await expect(page.locator('#print-hers')).toContainText('You left out 1 photo.');
  // The others are there to choose from, and one that is put in comes on top of the hub's.
  await page.getByText('Show the others (8)').click();
  const others = page.locator('#others-7');
  await expect(others.getByRole('button', { name: /^Put in: / })).toHaveCount(8);
  expect(await axe(page, '.fh-hub')).toEqual([]);
  const name = (await others.getByRole('button', { name: /^Put in: Photo/ }).first().getAttribute('aria-label'))!.replace('Put in: ', '');
  await others.getByRole('button', { name: `Put in: ${name}` }).click();
  await expect(pics).toHaveCount(13);
  expect(await shown()).toContain(name);
  await expect(others).toHaveAttribute('open', '');
  await expect(page.locator('#print-hers')).toContainText('You left out 1 photo and put in 1 more photo.');
  await page.emulateMedia({ media: 'print' });
  await expect(page.locator('.fh-book__leave').first()).toBeHidden();
  await expect(others).toBeHidden();
  await page.emulateMedia({ media: 'screen' });
  await page.setViewportSize({ width: 390, height: 844 });
  expect(await page.evaluate(() => document.documentElement.scrollWidth)).toBeLessThanOrEqual(390);
  await page.setViewportSize({ width: 1280, height: 720 });
  await others.getByRole('button', { name: 'Put in: Tent in the lake' }).click();
  await expect(page.locator('#print-hers')).toContainText('You put in 1 more photo.');
  await page.getByRole('button', { name: 'Forget these choices' }).click();
  await expect(page.locator('#print-hers')).toHaveCount(0);
  expect(await shown()).toEqual(before);
});

test('a year on paper: the album without controls', async () => {
  const year = mira!.today.slice(0, 4);
  await page.goto(`${PATH}?person=${mira!.ids.theo}`);
  await page.getByRole('link', { name: `Print ${year}` }).click();
  await expect(page.locator('.fh-book__title')).toHaveText(`Theo, ${year}`);
  await expect(page.locator('.fh-book')).toContainText('clouds get tired');
  await page.evaluate(() => { (window as any).printed = 0; window.print = () => { (window as any).printed++; }; });
  await page.getByRole('button', { name: 'Print or save as PDF' }).click();
  await expect.poll(() => page.evaluate(() => (window as any).printed)).toBe(1);
  await page.emulateMedia({ media: 'print' });
  for (const gone of ['.header', '.fh-print__bar', '.fh-strip']) {
    if (await page.locator(gone).count()) await expect(page.locator(gone).first(), gone).toBeHidden();
  }
  await expect(page.locator('.fh-book__title')).toBeVisible();
  await expect(page.locator('.fh-book :is(a.fh-btn, button, summary):visible')).toHaveCount(0);
  await page.emulateMedia({ media: 'screen' });
});

test('no serious axe violations, unique ids, no sideways scrolling on a phone', async () => {
  await page.setViewportSize({ width: 390, height: 844 });
  for (const path of [PATH, `${PATH}?year=2023`, `${PATH}?year=${mira!.today.slice(0, 4)}&print=1`]) {
    await page.goto(path);
    expect(await axe(page), path).toEqual([]);
    const twice = await page.locator('.fh-hub [id]').evaluateAll((els) => els.map((e) => e.id).filter((id, i, all) => all.indexOf(id) !== i));
    expect(twice, path).toEqual([]);
    expect(await page.evaluate(() => document.documentElement.scrollWidth - innerWidth), path).toBeLessThanOrEqual(0);
  }
  await page.setViewportSize({ width: 1280, height: 800 });
});

// A picture that came in through the ordinary upload form, which asks for no day.
async function rawUpload(photo: ReturnType<typeof jpg>, category?: number, meta?: object) {
  const res = await hub.editor.ctx.post('/v1/resource', {
    multipart: { resource: photo, ...(category ? { ResourceCategoryId: String(category) } : {}), ...(meta ? { Meta: JSON.stringify(meta) } : {}) },
    headers: { 'X-CSRF-Token': hub.editor.csrf, Accept: 'application/json' },
  });
  expect(res.ok()).toBe(true);
  return [await res.json()].flat()[0].ID as number;
}
const noon = (name: string) => ({ name, mimeType: 'image/png', buffer: picture([name.length, 40, 90], [90, 3, name.length]) });

// Opens a page and waits until it has asked for photos without a day, which it does a moment
// after it is there. Photos that are uploaded before that are moved by this page, and going to
// the next one loses its message. The document is asked, since the page before may still get an
// answer of its own while this one opens.
async function openAsked(path: string) {
  await page.goto(path);
  await page.waitForFunction(() => performance.getEntriesByType('resource')
    .some((entry) => entry.name.includes('/api/undated') && (entry as PerformanceResourceTiming).responseEnd > 0));
}

test('photos of the ordinary upload form move to the day in their file, once', async () => {
  const { tax: { resources }, today } = mira!;
  await openAsked(HUB_PATH);
  await emptyShelf();
  const exif = await rawUpload(jpg('raw.jpg', '2018-03-04', 'raw'), resources.photo);
  const named = await rawUpload(jpg('IMG_20180506_101010.jpg', null, 'raw named'), resources.photo);
  const silent = await rawUpload(noon('scan.png'), resources.photo);
  const hers = await rawUpload(jpg('hers.jpg', '2018-03-04', 'hers'), resources.photo, { taken_on: '2017-01-01' });
  await page.goto(PATH);
  await expect(status()).toContainText('2 photos moved to the day they were taken.');
  expect(await Promise.all([exif, named, silent, hers].map(takenOn))).toEqual(['2018-03-04', '2018-05-06', undefined, '2017-01-01']);
  await status().getByRole('link', { name: 'Open' }).click();
  await expect(page.locator(`#resource-${named}`)).toBeInViewport();

  // The one that says nothing says so, and leads to its date.
  const asked: string[] = [];
  page.on('request', (request) => { if (request.headers().range) asked.push(request.url()); });
  await openAsked(PATH);
  await page.waitForTimeout(500);
  expect(asked).toEqual([]);
  const set = page.locator(`#resource-${silent}`).getByRole('button', { name: /^Set the day: / });
  await expect(set).toHaveText(/^added .*, day not known$/);
  await set.click();
  await expect(page.locator('#photos-date')).toBeFocused();
  await expect(page.locator('#photos-date-from')).toHaveText('The day it was taken is not known yet.');
  await page.locator('#photos-date').fill('2018-07-08');
  await page.locator('#photos-form').getByRole('button', { name: 'Save' }).click();
  await expect(status()).toContainText('1 photo dated 8 Jul 2018.');
  expect(await takenOn(silent)).toBe('2018-07-08');

  // Today reads them too, and the photo is on its strip at once. The undo is not undone again.
  const back = `${Number(today.slice(0, 4)) - 7}${today.slice(4)}`;
  const theo = await rawUpload(jpg('today.jpg', back, 'raw today'), resources.photo);
  await page.goto(HUB_PATH);
  await expect(status()).toContainText('1 photo moved to the day it was taken');
  await expect(page.locator('#on-this-day')).toBeVisible();
  await page.goto(PATH);
  await expect(page.locator('#on-this-day')).toContainText('7 years ago');
  await openAsked(HUB_PATH);
  const again = await rawUpload(jpg('undone.jpg', '2016-03-04', 'raw undone'), resources.photo);
  await page.goto(HUB_PATH);
  await expect(status()).toContainText('1 photo moved');
  await page.getByRole('button', { name: 'Undo' }).click();
  await expect(status()).toContainText('Undone.');
  await page.goto(PATH);
  await page.waitForTimeout(1000);
  expect(await takenOn(again)).toBeUndefined();
  await hub.editor.postJSON(api('api/do'), { op: 'photos_delete', ids: [exif, named, silent, hers, theo, again] });
});

test('"Add photo" on Today leads to the form of the Memories page', async () => {
  await page.goto(HUB_PATH);
  await page.locator('#quick-add summary').click();
  await page.getByRole('link', { name: 'Add photo', exact: true }).click();
  await expect(page).toHaveURL(new RegExp(`${PATH}#memory-photos$`));
  await expect(page.locator('#memory-photos')).toBeFocused();
});

test('then and now: a photo of another time stands with its memory and in its own year, and brings it back on its own day', async () => {
  const { today } = mira!;
  const back = `${Number(today.slice(0, 4)) - 4}${today.slice(4)}`;
  await page.goto(PATH);
  await page.locator('#memory-text').fill('Then and now at the lake');
  await page.locator('#memory-photos').setInputFiles([jpg('then.jpg', back, 'then'), jpg('now.jpg', addDays(today, -2), 'now')]);
  await expect(page.locator('#memory-date')).toHaveValue(addDays(today, -2));
  await page.locator('#memory-save').click();
  await expect(status()).toContainText('saved, with 2 photos.');
  const shots = await pictures('Then and now at the lake');
  expect(shots).toHaveLength(2);
  const days = await Promise.all(shots.map(takenOn));
  const then = days[0] === back ? shots[0] : shots[1];
  // The memory itself comes back, with that photo and the day it is from.
  const year = page.locator('#on-this-day .fh-ago').filter({ hasText: '4 years ago' });
  await expect(year.locator(`[data-resource-id="${then}"]`)).toHaveCount(1);
  await expect(year.getByRole('link', { name: 'Then and now at the lake' }).last()).toBeVisible();
  await expect(year).toContainText(/photo from \w+ \d+ \w+ \d{4}/);
  await expect(year.getByRole('link', { name: 'Then and now at the lake' }).last()).toHaveAttribute('href', new RegExp(`to=${addDays(today, -2)}#note-`));
  // In the album and on paper it stands with its memory, and in its own year, which names that.
  await expect(card('Then and now at the lake').locator(`[data-resource-id="${then}"]`)).toHaveCount(1);
  for (const print of ['', '&print=1']) {
    await page.goto(`${PATH}?year=${back.slice(0, 4)}${print}`);
    const own = page.locator('li').filter({ has: page.locator(`[data-resource-id="${then}"]`) }).last();
    await expect(own).toContainText('With “Then and now at the lake”');
  }
});

test('a long story unfolds in its card, and is on paper as a whole', async () => {
  const { tax } = mira!;
  const story = `${'It rained all day and we played cards. '.repeat(40)}Then the sun came out.`;
  await createNote(hub.admin, { name: 'Cards in the tent', noteTypeId: tax.notes.memory, meta: { date: '2015-08-02' }, description: story });
  await page.setViewportSize({ width: 390, height: 844 });
  await page.goto(`${PATH}?year=2015`);
  const end = card('Cards in the tent').locator('.fh-memory__rest p').filter({ hasText: 'Then the sun came out.' });
  await expect(end).toBeHidden();
  const more = card('Cards in the tent').locator('.fh-memory__rest > summary');
  await expect(more).toHaveText(/^Read all of it/);
  await more.click();
  await expect(end).toBeVisible();
  await expect(page).toHaveURL(`${hub.baseURL}${PATH}?year=2015`);
  // "Show less" stands below the text.
  expect((await more.boundingBox())!.y).toBeGreaterThan((await end.boundingBox())!.y);
  expect(await axe(page, '#album')).toEqual([]);
  await page.setViewportSize({ width: 1280, height: 800 });
  await page.goto(`${PATH}?year=2015&print=1`);
  await expect(page.locator('.fh-book').getByText('Then the sun came out.')).toBeVisible();
});

test('pictures outside of the album are added right there, or kept out', async () => {
  const { tax } = mira!;
  // What earlier tests left there.
  await page.goto(PATH);
  if (await page.locator('#unfiled-form').count()) {
    await page.getByRole('button', { name: 'Keep out of the album' }).click();
    await expect(status()).toContainText('out of the album');
  }
  const day = await rawUpload(jpg('outside.jpg', '2014-05-06', 'outside'));
  const receipt = await rawUpload(noon('receipt of the shoes.png'));
  await page.setViewportSize({ width: 390, height: 844 });
  await page.goto(PATH);
  const form = page.locator('#unfiled-form');
  await expect(page.locator('#album')).toContainText('2 pictures of the library are not in the album.');
  await expect(form.locator('img')).toHaveCount(2);
  expect(await axe(page, '#album')).toEqual([]);
  await form.locator(`[value="${receipt}"]`).uncheck();
  await form.getByRole('button', { name: 'Add to the album' }).click();
  await expect(status()).toContainText('1 photo added to the album. It stands on the day it was taken.');
  const added = await resource(day);
  expect([added.resourceCategoryId ?? added.ResourceCategoryId, added.Meta.taken_on]).toEqual([tax.resources.photo, '2014-05-06']);
  await page.getByRole('button', { name: 'Undo' }).click();
  await expect(page.locator('#album')).toContainText('2 pictures of the library');
  // A receipt is not asked about again.
  await form.locator(`[value="${day}"]`).uncheck();
  await form.getByRole('button', { name: 'Keep out of the album' }).click();
  await expect(status()).toContainText('1 picture stays out of the album.');
  await expect(page.locator('#album')).toContainText('1 picture of the library is not in the album.');
  await form.getByRole('button', { name: 'Add to the album' }).click();
  await expect(form).toHaveCount(0);
  // Many wait behind a button, and a line on top of the album leads to them.
  for (let i = 0; i < 14; i++) await rawUpload(jpg(`many${i}.jpg`, '2014-05-07', `many${i}`));
  await page.goto(PATH);
  await page.locator('.fh-unfiled__hint').getByRole('link', { name: 'Look at them' }).click();
  await expect(form.getByRole('button', { name: 'Tick all' })).toBeInViewport();
  await expect(form.locator(':checked')).toHaveCount(0);
  await form.getByRole('button', { name: 'Tick all' }).click();
  await form.getByRole('button', { name: 'Add to the album' }).click();
  await expect(status()).toContainText('14 photos added to the album. Each stands on the day it was taken.');
  await page.setViewportSize({ width: 1280, height: 800 });
});

test('Oma is who the household knows by that name, and an album photo of all of them is no unfiled one', async () => {
  const taken = [];
  for (const [i, day] of ['2013-08-03', '2013-08-05', '2013-08-05'].entries()) taken.push(jpg(`IMG_71${i}.jpg`, day, `coast${i}`));
  await page.goto(PATH);
  await page.locator('#memory-text').fill('Beach with Oma and Theo');
  expect(await ticked()).toEqual(['Helga', 'Theo']);
  await page.locator('#memory-text').fill('Our week at the coast');
  expect(await ticked()).toEqual([]);
  await page.locator('#memory-photos').setInputFiles(taken);
  await expect(page.locator('#memory-photos-chosen li')).toHaveCount(3);
  await page.locator('#memory-form').getByRole('button', { name: 'Save' }).click();
  await expect(status()).toContainText('photos');
  // Each photo has its own day in the viewer.
  await page.goto(`${PATH}?year=2013`);
  const titles = await card('Our week at the coast').locator('.fh-pic').evaluateAll((els) => els.map((e) => (e as HTMLElement).dataset.resourceName));
  expect(titles).toEqual(['3', '5', '5'].map((d) => `${d} August 2013: Our week at the coast`));
  // Without words: in the album, about nobody alone, and not in the Inbox.
  const loose = await rawUpload(jpg('alone.jpg', '2013-08-09', 'alone'));
  await hub.admin.postForm('/v1/resource/edit', { ID: String(loose), Name: 'alone.jpg', resourceCategoryId: String(mira!.tax.resources.photo) });
  await page.goto(HUB_PATH);
  await expect(page.locator('#inbox')).toBeAttached();
  await expect(page.locator('#inbox')).not.toContainText('alone.jpg');
  // On paper the words stay with the first photo.
  await page.goto(`${PATH}?year=2013&print=1`);
  const first = page.locator('.fh-book .fh-memory', { hasText: 'Our week at the coast' }).locator('.fh-book__first');
  await expect(first.locator('.fh-pic')).toHaveCount(1);
  expect(await first.evaluate((el) => getComputedStyle(el).breakInside)).toBe('auto');
  await page.emulateMedia({ media: 'print' });
  expect(await first.evaluate((el) => getComputedStyle(el).breakInside)).toBe('avoid');
  await page.emulateMedia({ media: 'screen' });
});

test('a video is named as one, with the way to keep it', async () => {
  await page.goto(PATH);
  await expect(page.locator('#memory-photos')).toHaveAccessibleDescription('No videos');
  await page.locator('#memory-photos').setInputFiles([{ name: 'clip.mp4', mimeType: 'video/mp4', buffer: Buffer.from('clip') }]);
  await expect(status()).toContainText('clip.mp4 is a video and was left out: this form takes photos only.');
  await expect(page.locator('#fh-offer')).toHaveText('Put the video into the library');
});

test('with the keyboard up the words are in sight, and nothing lies over a field she goes to', async () => {
  await page.setViewportSize({ width: 390, height: 480 });
  await page.goto(PATH);
  await page.getByRole('button', { name: 'Add a memory' }).click();
  await page.locator('#memory-text').fill('Theo asked if clouds get tired');
  await expect(page.locator('#memory-who-from')).toHaveText('Theo: ticked, from your words.');
  for (const part of ['#memory-text', '#memory-who label >> nth=0', '#memory-who-from', '#memory-date', '#memory-save']) {
    const at = page.locator(part);
    if (part === '#memory-text') await expect(at).toBeInViewport({ ratio: 1 });
    await at.evaluate((el) => el.scrollIntoView({ block: 'nearest' }));
    await page.waitForTimeout(250);
    // Nothing lies over it.
    expect(await at.evaluate((el) => {
      const { x, y, width, height } = el.getBoundingClientRect();
      const top = document.elementFromPoint(x + Math.min(20, width / 2), y + height / 2);
      return el.contains(top) || Boolean(top?.contains(el));
    }), part).toBe(true);
  }
  expect(await page.evaluate(() => document.documentElement.scrollWidth)).toBeLessThanOrEqual(390);
  await page.locator('#memory-text').fill('');
  await page.setViewportSize({ width: 1280, height: 900 });
});

test('on a laptop On this day stands beside the form', async () => {
  await page.setViewportSize({ width: 1280, height: 900 });
  await page.goto(PATH);
  await expect(page.locator('#memory-save')).toBeInViewport({ ratio: 1 });
  const [form, then] = await Promise.all(['#memory-compose', '#on-this-day'].map((id) => page.locator(id).boundingBox()));
  expect(then!.x).toBeGreaterThan(form!.x + form!.width);
  // Below the people and the field to find something.
  expect(then!.y).toBeLessThan(form!.y + 130);
});

test('chosen photos are there again after a reload, with or without words', async () => {
  await page.goto(PATH);
  await page.locator('#memory-photos').setInputFiles([jpg('one.jpg', '2026-05-06', 'shelf one'), jpg('two.jpg', '2026-05-06', 'shelf two')]);
  await expect(page.locator('#memory-date')).toHaveValue('2026-05-06');
  await page.goto(HUB_PATH);
  await page.goto(PATH);
  await expect(page.locator('#memory-photos-chosen li')).toHaveCount(2);
  await expect(page.locator('#memory-date')).toHaveValue('2026-05-06');
  await expect(page.locator('#memory-draft')).toContainText('Not saved yet.');
  await page.locator('#memory-text').fill('Two on the shelf');
  await page.reload();
  await expect(page.locator('#memory-photos-chosen li')).toHaveCount(2);
  await page.locator('#memory-save').click();
  await expect(status()).toContainText('saved, with 2 photos.');
  await page.reload();
  await expect(page.locator('#memory-photos-chosen li')).toHaveCount(0);
  await expect(page.locator('#memory-draft')).toBeHidden();
});

test('no page of the hub is wider than the phone, with filters, panels and the photo dialog', async () => {
  const { ids, today } = mira!;
  await page.setViewportSize({ width: 390, height: 844 });
  const fits = async (what: string) => expect(await page.evaluate(() => document.documentElement.scrollWidth), what).toBeLessThanOrEqual(390);
  const year = today.slice(0, 4);
  for (const path of [
    '', `?person=${ids.theo}`, `?month=${year}-06`, '/week', `/week?person=${ids.theo}`, `/week?week=${addDays(today, 30)}`, '/shopping', '/upcoming', `/upcoming?person=${ids.theo}`,
    '/memories', `/memories?person=${ids.theo}`, `/memories?year=2022`, `/memories?year=2015&person=${ids.lena}`, `/memories?year=${year}`, `/memories?year=${year}&print=1`, '/memories#memory-photos',
  ]) {
    await page.goto(`${HUB_PATH}${path}`);
    await fits(path);
    const pops = page.locator('#fh-live .fh-pop > summary:visible');
    for (let i = 0; i < Math.min(3, await pops.count()); i++) {
      await pops.nth(i).click();
      await fits(`${path}, panel ${i}`);
      await page.keyboard.press('Escape');
    }
    // All that folds, unfolded.
    await page.evaluate(() => document.querySelectorAll<HTMLDetailsElement>('.fh-hub details:not(.fh-pop)').forEach((el) => { el.open = true; }));
    await fits(`${path}, unfolded`);
    const dots = page.locator('.fh-pics__dots:visible').first();
    if (await dots.count()) {
      await dots.click();
      await expect(page.locator('#photos-panel')).toBeVisible();
      await fits(`${path}, photo dialog`);
    }
  }
  await page.setViewportSize({ width: 1280, height: 800 });
});

test('someone who may only change what is Theo\'s saves a memory of his with a photo', async ({ browser }) => {
  const made = await hub.admin.postJSON('/v1/users', {
    username: 'sitter', displayName: 'Sitter Example', password: 'sitterpw1', role: 'user', scopeGroupId: mira!.ids.theo,
  });
  expect(made.ok(), await made.text()).toBeTruthy();
  // The host keeps such accounts out of a plugin until an administrator lets them in.
  const letIn = async (allowed: boolean) => {
    const answer = await hub.admin.postForm('/v1/plugin/scopedAccess', { name: 'family-hub', allowed: String(allowed) });
    expect(answer.ok(), await answer.text()).toBeTruthy();
  };
  await letIn(true);
  const ctx = await browser.newContext({ baseURL: hub.baseURL });
  await ctx.request.post('/v1/auth/login', { data: { username: 'sitter', password: 'sitterpw1' } });
  const own = await ctx.newPage();
  await own.goto(PATH);
  await own.locator('#memory-text').fill('Theo built a tower with the sitter');
  await own.locator('#memory-photos').setInputFiles(jpg('tower.jpg', null, 'tower'));
  await own.locator('#memory-save').click();
  await expect(own.locator('#fh-status')).toContainText('Memory about Theo saved, with its photo.');
  const shown = own.locator('#album .fh-memory').filter({ hasText: 'built a tower' });
  const id = await shown.locator('.fh-pic').getAttribute('data-resource-id');
  expect((await resource(id!)).OwnerId).toBe(mira!.ids.theo);
  await own.getByRole('button', { name: 'Undo' }).click();
  await expect(own.locator('#fh-status')).toContainText('Removed again, with its photo.');
  expect((await hub.admin.get('/v1/resource', { id: id! })).status()).toBe(404);
  await letIn(false);
  await ctx.close();
});

test('a guest of the host does not get in, and saves nothing', async ({ browser }) => {
  const made = await hub.admin.postJSON('/v1/users', {
    username: 'reader', displayName: 'Reader Example', password: 'readerpw1', role: 'guest', scopeGroupId: mira!.ids.theo,
  });
  expect(made.ok(), await made.text()).toBeTruthy();
  const ctx = await browser.newContext({ baseURL: hub.baseURL });
  await ctx.request.post('/v1/auth/login', { data: { username: 'reader', password: 'readerpw1' } });
  expect((await ctx.request.get(PATH)).status()).toBe(403);
  const { csrfToken } = await (await ctx.request.get('/v1/auth/me')).json();
  const tried = await ctx.request.post(api('api/do'), { data: { op: 'memory', text: 'Sneaked in' }, headers: { 'X-CSRF-Token': csrfToken } });
  expect(tried.status()).toBe(403);
  await ctx.close();
});

test('"me" is who writes, "Papa" is asked once, and a story with lines is one memory', async () => {
  await page.goto(HUB_PATH);
  await page.getByRole('button', { name: 'Mira', exact: true }).click();
  await expect(page.getByRole('button', { name: 'None of them' })).toHaveCount(0);
  await page.goto(PATH);
  await page.locator('#memory-text').fill('Papa and me on the ferry to the island yesterday\nBest day of all');
  expect(await ticked()).toEqual(['Mira']);
  await expect(page.locator('#memory-date')).toHaveValue(addDays(mira!.today, -1));
  await page.locator('#memory-save').click();
  await expect(status()).toContainText('Who is “Papa”?');
  await page.locator('#fh-toast').getByRole('button', { name: 'Jonas', exact: true }).click();
  await expect(status()).toContainText('Papa is Jonas');
  await expect(card('on the ferry to the island').locator('.fh-memory__by')).toContainText('Jonas');
  await expect(card('on the ferry to the island')).toContainText('Best day of all');
  // From now on it is ticked while she writes.
  await page.locator('#memory-text').fill('Papa asleep in the hammock');
  expect(await ticked()).toEqual(['Jonas']);
  await page.locator('#memory-text').fill('');
});
