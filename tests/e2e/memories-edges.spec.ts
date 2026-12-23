/**
 * The edges of the memories: printing with something folded away, days on which nothing
 * comes back, photos that are from another day than their memory, a video among the photos,
 * and one memory edited in two places.
 */
import { test, expect, Page, BrowserContext } from '@playwright/test';
import AxeBuilder from '@axe-core/playwright';
import { startHub, Hub, api } from '../fixtures/hub';
import { prepare, signedIn, addDays, HUB_PATH } from '../fixtures/hub-data';
import { seedMira, picture, jpeg, uploadPicture } from '../fixtures/mira';
import { createGroup, createNote } from '../fixtures/seed';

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
  await page.setViewportSize({ width: 1280, height: 900 });
});

const status = () => page.locator('#fh-status');
// No two pictures are the same file.
let shots = 0;
const shot = (name: string, day: string, owner?: number) => uploadPicture(hub.admin, {
  name, categoryId: mira!.tax.resources.photo, ownerId: owner, meta: { taken_on: day }, colors: [[shots++, 90, 140], [140, shots, 30]],
});

const countPrints = () => page.evaluate(() => { (window as any).printed = 0; window.print = () => { (window as any).printed++; }; });
const printed = () => page.evaluate(() => (window as any).printed);

test('a year with something folded away is printed, and the button comes back', async () => {
  const button = page.getByRole('button', { name: 'Print or save as PDF' });
  // One of three left out.
  for (let i = 0; i < 3; i++) await shot(`Kite ${i}`, '2009-05-06');
  await page.goto(`${PATH}?year=2009&print=1`);
  await page.getByRole('button', { name: 'Leave out: Kite 1' }).click();
  await expect(page.locator('#others-5')).toBeAttached();
  await page.reload();
  await countPrints();
  await button.click();
  await expect.poll(printed).toBe(1);
  await expect(button).toBeEnabled();
  // More of a month than go on paper.
  for (let i = 0; i < 15; i++) await shot(`IMG_${i}.jpg`, '2008-05-06');
  await page.goto(`${PATH}?year=2008&print=1`);
  await expect(page.locator('#others-5')).toContainText('Show the others (3)');
  await countPrints();
  await button.click();
  await expect.poll(printed).toBe(1);
  // Again, after they were looked at.
  await page.getByText('Show the others').click();
  await button.click();
  await expect.poll(printed).toBe(2);
});

test('a photo that does not come holds the print up for ten seconds, not for ever', async () => {
  const id = await shot('Never there', '2007-05-06');
  // Neither the small picture nor the photo itself, which would stand in for it.
  const never = new RegExp(`/v1/resource/(preview|view)\\?id=${id}&`);
  await page.route(never, () => { /* no answer */ });
  await page.goto(`${PATH}?year=2007&print=1`, { waitUntil: 'domcontentloaded' });
  await countPrints();
  const button = page.locator('[data-fh-print]');
  await button.click();
  await expect(button).toHaveText('Loading photos…');
  expect(await printed()).toBe(0);
  await expect.poll(printed, { timeout: 15000 }).toBe(1);
  await expect(button).toHaveText('Print or save as PDF');
  await page.unroute(never);
});

// How large a PDF's pictures are and how many pages it has, from the file itself.
const inPdf = (pdf: Buffer) => {
  const text = pdf.toString('latin1');
  const sizes = [...text.matchAll(/<<[^>]*\/Subtype \/Image[^>]*>>/g)].map(([one]) => [Number(one.match(/\/Width (\d+)/)![1]), Number(one.match(/\/Height (\d+)/)![1])]);
  return { pages: [...text.matchAll(/\/Type \/Page\b(?!s)/g)].length, long: Math.max(0, ...sizes.map((one) => Math.max(...one))) };
};
// A photo as large as a phone makes them, upright.
const upright = (seed: number) => page.evaluate(async (n) => {
  const canvas = Object.assign(document.createElement('canvas'), { width: 1200, height: 1600 });
  const pen = canvas.getContext('2d')!;
  for (let i = 0; i < 40; i++) {
    pen.fillStyle = `hsl(${(i * 47 + n * 31) % 360} 60% 50%)`;
    pen.fillRect(0, i * 40, 1200, 40);
  }
  return canvas.toDataURL('image/jpeg', 0.8).split(',')[1];
}, seed);

test('a small year is one sheet with both columns used, and its photos are sharp on it', async () => {
  await page.goto(PATH);
  const { tax } = mira!;
  const upload = async (name: string, day: string, seed: number) => {
    const response = await hub.admin.ctx.post('/v1/resource', { headers: { 'X-CSRF-Token': hub.admin.csrf, Accept: 'application/json' }, multipart: {
      resource: { name: `${name}.jpg`, mimeType: 'image/jpeg', buffer: Buffer.from(await upright(seed), 'base64') }, Name: name, ResourceCategoryId: String(tax.resources.photo), Meta: JSON.stringify({ taken_on: day }),
    } });
    const body = await response.json();
    return (Array.isArray(body) ? body[0] : body).ID as number;
  };
  await memory('Rain on the tent', '1996-06-03', [await upload('Tent', '1996-06-03', 1)]);
  await memory('A whole book alone', '1996-09-09');
  await upload('Boat race', '1996-10-01', 2);
  await upload('One alone', '1995-10-01', 3);
  for (const year of [1996, 1995]) {
    await page.goto(`${PATH}?year=${year}&print=1`);
    const images = page.locator('.fh-book .fh-pic img');
    // Made in the background, without a tap: the menu of the browser prints the page as it is.
    await expect.poll(() => images.evaluateAll((all) => all.every((img) => (img as HTMLImageElement).naturalHeight >= 1200))).toBe(true);
    for (const format of ['A4', 'Letter']) {
      const { pages, long } = inPdf(await page.pdf({ format }));
      expect(pages, `${year} on ${format}`).toBe(1);
      expect(long, `${year} on ${format}`).toBeGreaterThanOrEqual(1200);
    }
    await page.emulateMedia({ media: 'print' });
    const lefts = await page.locator('.fh-book__month').evaluateAll((all) => new Set(all.map((el) => Math.round(el.getBoundingClientRect().left))).size);
    expect(lefts).toBe(year === 1996 ? 2 : 1);
    await page.emulateMedia({ media: null });
  }
  // On a phone they are made when she asks for the print, and not before.
  await page.setViewportSize({ width: 390, height: 844 });
  await page.goto(`${PATH}?year=1996&print=1`);
  const first = page.locator('.fh-book .fh-pic img').first();
  await first.evaluate((img) => (img as HTMLImageElement).decode());
  expect(await first.evaluate((img) => (img as HTMLImageElement).naturalHeight)).toBeLessThan(1200);
  await countPrints();
  await page.getByRole('button', { name: 'Print or save as PDF' }).click();
  await expect.poll(printed).toBe(1);
  expect(await first.evaluate((img) => (img as HTMLImageElement).naturalHeight)).toBe(1600);
});

test('on paper pictures of any shape stand in full rows, and the bar ends with them', async () => {
  const { tax } = mira!;
  const shape = (width: number, height: number, seed: number) => page.evaluate(([w, h, n]) => {
    const canvas = Object.assign(document.createElement('canvas'), { width: w, height: h });
    const pen = canvas.getContext('2d')!;
    pen.fillStyle = `hsl(${n * 47} 60% 50%)`;
    pen.fillRect(0, 0, w, h);
    return canvas.toDataURL('image/jpeg', 0.8).split(',')[1];
  }, [width, height, seed]);
  await page.goto(PATH);
  const shots: number[] = [];
  for (let i = 0; i < 24; i++) {
    const [w, h] = [[800, 600], [600, 800], [600, 800], [600, 600]][i % 4];
    const response = await hub.admin.ctx.post('/v1/resource', { headers: { 'X-CSRF-Token': hub.admin.csrf, Accept: 'application/json' }, multipart: {
      resource: { name: `row${i}.jpg`, mimeType: 'image/jpeg', buffer: Buffer.from(await shape(w + i, h, i), 'base64') }, Name: `row${i}.jpg`, ResourceCategoryId: String(tax.resources.photo), Meta: JSON.stringify({ taken_on: '1994-06-03' }),
    } });
    const body = await response.json();
    shots.push((Array.isArray(body) ? body[0] : body).ID);
  }
  await memory('All sizes', '1994-06-03', shots);
  await page.goto(`${PATH}?year=1994&print=1`);
  await expect(page.locator('.fh-book .fh-pic img')).toHaveCount(24);
  await page.emulateMedia({ media: 'print' });
  await page.locator('.fh-book .fh-pic img').evaluateAll((all) => { for (const img of all) (img as HTMLImageElement).loading = 'eager'; });
  await expect.poll(() => page.locator('.fh-book .fh-pic img').evaluateAll((all) => all.filter((img) => (img as HTMLImageElement).complete && (img as HTMLImageElement).naturalWidth > 0).length)).toBe(24);
  const rows = await page.locator('.fh-book .fh-row').evaluateAll((all) => all.map((row) => {
    const boxes = [...row.querySelectorAll('.fh-pic')].map((el) => el.getBoundingClientRect());
    const inner = row.getBoundingClientRect().right;
    return { heights: boxes.map((box) => box.height), short: inner - boxes.at(-1)!.right };
  }));
  for (const { heights, short } of rows) {
    expect(Math.max(...heights) - Math.min(...heights)).toBeLessThan(2);
    expect(short).toBeLessThan(2);
  }
  // The bar belongs to each part, and not to the whole that is cut in two.
  const bars = await page.locator('.fh-book .fh-memory').first().evaluate((el) => [getComputedStyle(el).borderLeftWidth, ...[...el.children].filter((one) => (one as HTMLElement).offsetHeight).map((one) => getComputedStyle(one).borderLeftWidth)]);
  expect(bars.shift()).toBe('0px');
  expect(new Set(bars)).toEqual(new Set(['3px']));
  await page.emulateMedia({ media: null });
});

test('what is left out of the family\'s year stays in the print of the one it is about', async () => {
  const kim = await createGroup(hub.admin, { name: 'Kim Example', categoryId: mira!.tax.groups.person, meta: {} });
  await memory('Kim learned to whistle', '2004-06-03', [], kim);
  await memory('Kim lost a mitten', '2004-07-03', [], kim);
  await page.goto(`${PATH}?year=2004&print=1`);
  await page.getByRole('button', { name: 'Leave out: Kim learned to whistle' }).click();
  await expect(page.locator('#print-hers')).toHaveText('You left out 1 memory. This is kept, for all of you.');
  await page.goto(`${PATH}?person=${kim}&year=2004&print=1`);
  await expect(page.locator('.fh-book__days')).toHaveCount(2);
  await expect(page.locator('#print-hers')).toHaveCount(0);
  await page.getByRole('button', { name: 'Leave out: Kim lost a mitten' }).click();
  await expect(page.locator('#print-hers')).toHaveText('You left out 1 memory. This is kept, for this print of Kim only.');
  await page.getByRole('button', { name: 'Undo' }).click();
  await expect(page.locator('#print-hers')).toHaveCount(0);
  await page.goto(`${PATH}?year=2004&print=1`);
  await expect(page.locator('#print-hers')).toHaveText('You left out 1 memory. This is kept, for all of you.');
});

const card = (text: string) => page.locator('#album .fh-memory').filter({ hasText: text });
const jpg = (name: string, taken: string | null, seed = name) => ({ name, mimeType: 'image/jpeg', buffer: jpeg(taken, seed) });
const takenOn = async (id: number) => (await (await hub.admin.get('/v1/resource', { id })).json()).Meta.taken_on;
const save = async () => { await page.locator('#memory-save').click(); };
const lena = () => mira!.ids.lena;
const memory = (name: string, day: string, resources: number[] = [], ownerId?: number) =>
  createNote(hub.admin, { name, noteTypeId: mira!.tax.notes.memory, ownerId, meta: { date: day }, resources });
const panel = async (text: string) => {
  await card(text).getByLabel(/^Change: /).click();
  return card(text).locator('.fh-pop__body');
};

test('a day on which nothing comes back shows one memory of the album, the same all day', async () => {
  const { tax, today } = mira!;
  const rosa = await createGroup(hub.admin, { name: 'Rosa Example', categoryId: tax.groups.person, meta: {} });
  const strip = page.locator('#on-this-day');
  // One of last week is no memory to come back yet.
  await memory('Rosa cut her own hair', addDays(today, -7), [], rosa);
  await page.goto(`${HUB_PATH}?person=${rosa}`);
  await expect(page.locator('#browse, #people').first()).toBeAttached();
  // At most one that is about all of them.
  await expect(page.locator('#today')).not.toContainText('Rosa cut her own hair');
  for (let i = 0; i < 6; i++) await memory(`Rosa story ${i}`, addDays(today, -100 - i), [], rosa);
  await page.goto(`${HUB_PATH}?person=${rosa}`);
  await expect(strip.locator('h3')).toHaveText(/^From the album, \d+ \w+ \d{4}$/);
  const said = await strip.innerText();
  expect(said.match(/Rosa story \d/g)).toHaveLength(1);
  await page.reload();
  expect(await strip.innerText()).toBe(said);
  await page.goto(`${PATH}?person=${rosa}`);
  await expect(strip.locator('h2')).toHaveText('From the album');
  await expect(strip).toContainText(said.match(/Rosa story \d/)![0]);
  // The day is in its line; half a year is not called a year.
  await expect(strip).not.toContainText('ago');
  // It leads to its place, as everything there does.
  await strip.getByRole('link').first().click();
  await expect(page.locator('#album :target')).toBeInViewport();
});

test('a day set by hand: its photos move along, and one of another day is a tap away', async () => {
  const [one, two, scan] = [await shot('Pier one', '2013-05-01'), await shot('Pier two', '2013-05-01'), await shot('Pier scan', '2011-02-03')];
  const id = await memory('Ice cream on the pier', '2013-05-01', [one, two, scan]);
  await page.goto(`${PATH}?year=2013#note-${id}`);
  const body = await panel('on the pier');
  await body.getByLabel('When').fill('2013-05-09');
  await expect(body.locator('.fh-when')).toHaveText('2 of its photos get this day too. One photo is from another day: once this is saved, one tap gives it this one.');
  await body.getByRole('button', { name: 'Save' }).click();
  await expect(status()).toContainText('2 photos have the new day too.');
  expect(await Promise.all([one, two, scan].map(takenOn))).toEqual(['2013-05-09', '2013-05-09', '2011-02-03']);
  await page.getByRole('button', { name: 'Undo' }).click();
  await expect(status()).toContainText('Undone.');
  expect(await Promise.all([one, two, scan].map(takenOn))).toEqual(['2013-05-01', '2013-05-01', '2011-02-03']);
  const again = await panel('on the pier');
  await again.getByLabel('When').fill('2013-05-09');
  await again.getByRole('button', { name: 'Save' }).click();
  await page.getByRole('button', { name: 'Also date the photo 9 May 2013' }).click();
  await expect(status()).toContainText('1 photo dated 9 May 2013.');
  expect(await takenOn(scan)).toBe('2013-05-09');

  // The form says the same for a new one.
  await page.goto(PATH);
  await page.locator('#memory-text').fill('Found in a drawer');
  await page.locator('#memory-photos').setInputFiles(jpg('drawer.jpg', '2024-03-02'));
  await expect(page.locator('#memory-date')).toHaveValue('2024-03-02');
  await page.locator('#memory-date').fill('2012-06-09');
  await expect(page.locator('#memory-date-from')).toHaveText('The photo is from Sat 2 Mar 2024 and keeps that day. Once this is saved, one tap gives it the day above.');
  await save();
  await page.getByRole('button', { name: 'Also date the photo 9 Jun 2012' }).click();
  await expect(status()).toContainText('1 photo dated 9 Jun 2012.');
  await page.getByRole('button', { name: 'Undo' }).click();
  await expect(status()).toContainText('Undone.');
});

test('a photo that belongs to a memory is not deleted, and the message leads to that memory', async () => {
  const photo = await shot('Owl', '2013-07-01');
  const id = await memory('An owl on the roof', '2013-07-01', [photo]);
  const refused = await (await hub.editor.postJSON(api('api/do'), { op: 'photos_delete', ids: [photo] })).json();
  expect(refused.error).toBe('This photo belongs to the memory “An owl on the roof”, so it was not deleted. Take it out there first.');
  expect(refused.url).toContain(`#note-${id}`);
});

test('the photos of a memory: the first one whole and wide, the others in full rows', async () => {
  const shots = [];
  for (let i = 0; i < 4; i++) shots.push(await shot(`Boat ${i}`, '2013-08-01'));
  await memory('Four boats', '2013-08-01', shots);
  for (const width of [390, 1280]) {
    await page.setViewportSize({ width, height: 844 });
    await page.goto(`${PATH}?year=2013`);
    const pics = card('Four boats').locator('.fh-pic');
    await expect(pics).toHaveCount(4);
    const boxes = await pics.evaluateAll((els) => els.map((el) => { const { left, top, width: w } = el.getBoundingClientRect(); return { left, top, w }; }));
    expect(boxes[0].w).toBeGreaterThan(boxes[1].w * 2.8);
    expect(new Set(boxes.slice(1).map(({ top }) => Math.round(top))).size).toBe(1);
    expect(await pics.first().locator('img').evaluate((el) => getComputedStyle(el).objectFit)).toBe('contain');
    expect(await page.evaluate(() => document.documentElement.scrollWidth)).toBeLessThanOrEqual(width);
  }
});

test('on a laptop short months share a row, and one that is left over takes all of it', async () => {
  await memory('Rain in March', '2014-03-01');
  await memory('Sun in May', '2014-05-01');
  await memory('Wind in June', '2014-06-01');
  await page.goto(`${PATH}?year=2014`);
  const boxes = await page.locator('.fh-album .fh-month').evaluateAll((els) => els.map((el) => { const { top, width } = el.getBoundingClientRect(); return { top, width }; }));
  const album = (await page.locator('.fh-album').boundingBox())!.width;
  expect(boxes).toHaveLength(3);
  expect(boxes.filter(({ width }) => width > album * 0.95)).toHaveLength(1);
  expect(boxes.filter(({ width }) => width < album * 0.55)).toHaveLength(2);
});

test('a video goes into the library with one tap, and stands with its memory', async () => {
  const film = (name: string) => ({ name, mimeType: 'video/mp4', buffer: Buffer.concat([Buffer.from([0, 0, 0, 24]), Buffer.from(`ftypmp42\0\0\0\0mp42isom${name}`)]) });
  await page.goto(PATH);
  // After the memory is saved ...
  await page.locator('#memory-photos').setInputFiles([film('VID_20240613_101112.mp4'), jpg('dance.jpg', '2024-06-13')]);
  await expect(status()).toContainText('VID_20240613_101112.mp4 is a video and was left out');
  await page.locator('#memory-text').fill('Everybody danced');
  await save();
  await expect(status()).toContainText('saved, with its photo.');
  await page.getByRole('button', { name: 'Put the video into the library' }).click();
  await expect(status()).toContainText('VID_20240613_101112.mp4 is in the library, with “Everybody danced”.');
  await status().getByRole('link', { name: 'Open' }).click();
  await expect(card('Everybody danced')).toBeInViewport();
  const video = card('Everybody danced').locator('.fh-pic--video');
  await expect(video).toHaveCount(1);
  const id = Number(await video.getAttribute('data-resource-id'));
  expect(await takenOn(id)).toBe('2024-06-13');
  expect((await new AxeBuilder({ page }).include('.fh-hub').analyze()).violations.map((v) => v.id)).toEqual([]);

  // ... or before, and Undo takes it out again.
  await page.goto(PATH);
  await page.locator('#memory-photos').setInputFiles(film('song.mp4'));
  await page.getByRole('button', { name: 'Put the video into the library' }).click();
  await expect(status()).toContainText('song.mp4 is in the library. It goes with the memory when you save one now.');
  await page.locator('#memory-text').fill('The song about soup');
  await save();
  await expect(status()).toContainText('saved, with its video.');
  await expect(card('song about soup').locator('.fh-pic--video')).toHaveCount(1);

  // The same from the capture box on Today.
  await page.goto(HUB_PATH);
  await page.locator('#fh-capture-text').fill('Theo built a fort');
  await page.locator('#fh-capture-photos').setInputFiles(film('fort.mp4'));
  await expect(status()).toContainText('fort.mp4 is a video');
  await expect(page.locator('#fh-capture-photos-count')).toHaveText('No videos.');
  await page.locator('#fh-capture').getByRole('button', { name: 'Add', exact: true }).click();
  await expect(status()).toContainText('Memory about Theo saved.');
  await page.getByRole('button', { name: 'Put the video into the library' }).click();
  await expect(status()).toContainText('fort.mp4 is in the library, with “Theo built a fort”.');

  await expect(page.locator('#fh-capture-photos-count')).toBeHidden();
  // Dropped onto the box they are chosen, and the page stays.
  await page.evaluate(() => {
    const files = new DataTransfer();
    files.items.add(new File(['clip'], 'clip.mp4', { type: 'video/mp4' }));
    document.getElementById('fh-capture-text')!.dispatchEvent(new DragEvent('drop', { dataTransfer: files, bubbles: true, cancelable: true }));
  });
  await expect(status()).toContainText('clip.mp4 is a video');
  await expect(page.locator('#fh-capture-photos-count')).toHaveText('No videos.');

  // An upload that fails keeps the offer.
  await page.goto(PATH);
  await page.locator('#memory-photos').setInputFiles(film('lost.mp4'));
  await page.route('**/v1/resource', (route) => route.fulfill({ status: 500, body: 'no' }));
  await page.getByRole('button', { name: 'Put the video into the library' }).click();
  await expect(status()).toContainText('lost.mp4 could not be uploaded.');
  await page.unroute('**/v1/resource');
  await page.getByRole('button', { name: 'Try again' }).click();
  await expect(status()).toContainText('lost.mp4 is in the library.');
  await page.getByRole('button', { name: 'Undo' }).click();
  await expect(status()).toContainText('The video is out of the library again.');
});

test('a photo without a date among dated ones: where it was put, and one tap to change it', async () => {
  await page.goto(PATH);
  await page.locator('#memory-photos').setInputFiles([jpg('a.jpg', '2022-12-22', 'sled a'), jpg('b.jpg', '2022-12-22', 'sled b'), jpg('c.jpg', null, 'sled c')]);
  await save();
  await expect(status()).toContainText('3 photos added to the album. One has no date: put on 22 Dec 2022.');
  await page.getByRole('button', { name: 'Change', exact: true }).click();
  await expect(page.locator('#photos-title')).toHaveText('1 photo');
  await page.locator('#photos-date').fill('2022-12-24');
  await page.locator('#photos-form').getByRole('button', { name: 'Save' }).click();
  await expect(status()).toContainText('1 photo dated 24 Dec 2022.');
});

test('on a phone the day stays whole when a photo has filled it in', async () => {
  await page.setViewportSize({ width: 390, height: 844 });
  await page.goto(PATH);
  await page.getByText('Add a memory', { exact: true }).click();
  await page.locator('#memory-photos').setInputFiles(jpg('wide.jpg', '2022-12-22', 'wide'));
  const hint = page.locator('#memory-date-from');
  await expect(hint).toHaveText(/^From the photo/);
  const [when, below] = [(await page.locator('#memory-date').boundingBox())!, (await hint.boundingBox())!];
  expect(when.width).toBeGreaterThanOrEqual(190);
  expect(below.y).toBeGreaterThanOrEqual(when.y + when.height - 1);
  expect(below.width).toBeGreaterThan(300);
  await page.getByRole('button', { name: 'Remove wide.jpg' }).click();
});

test('one memory changed in two tabs: the later one is told, keeps her words, and decides', async () => {
  const id = await memory('The tent leaked', '2013-09-01', [], lena());
  const url = `${PATH}?year=2013#note-${id}`;
  await page.goto(url);
  const other = await context.newPage();
  await other.goto(url);
  const mine = await panel('The tent leaked');
  await mine.getByLabel('Words').fill('The tent leaked all night');
  await hub.editor.postJSON(api('api/do'), { op: 'memory_edit', id, text: 'The tent leaked on Theo' });
  await mine.getByRole('button', { name: 'Save' }).click();
  await expect(status()).toContainText('This memory was changed since you opened it, so yours was not saved. It now reads: “The tent leaked on Theo”');
  const words = page.locator(`#change-${id}-form [name="text"]`);
  await expect(words).toHaveValue('The tent leaked all night');
  // The newer one, and hers again.
  await page.getByRole('button', { name: 'Load the newer one' }).click();
  await expect(words).toBeVisible();
  await expect(words).toHaveValue('The tent leaked on Theo');
  await page.getByRole('button', { name: 'Back to mine' }).click();
  await expect(words).toHaveValue('The tent leaked all night');
  await page.locator(`#change-${id}-form`).getByRole('button', { name: 'Save' }).click();
  await expect(status()).toContainText('Memory changed.');
  await expect(card('leaked all night')).toHaveCount(1);
  // Straight over it, from the tab that is behind.
  await other.locator(`#note-${id}`).getByLabel(/^Change: /).click();
  await other.locator(`#change-${id}-form [name="text"]`).fill('The tent, again');
  await other.locator(`#change-${id}-form`).getByRole('button', { name: 'Save' }).click();
  await other.getByRole('button', { name: 'Save mine anyway' }).click();
  await expect(other.locator('#fh-status')).toContainText('Memory changed.');
  await expect(other.locator(`#note-${id}`)).toContainText('The tent, again');
  await other.close();
});

test('after a change the memory is in sight, also when it stands elsewhere now', async () => {
  await page.setViewportSize({ width: 390, height: 844 });
  for (let i = 1; i < 9; i++) await memory(`Long year ${i}`, `2015-0${i}-10`, [await shot(`Long ${i}`, `2015-0${i}-10`)]);
  await page.goto(`${PATH}?year=2015`);
  const body = await panel('Long year 2');
  await body.getByLabel('When').fill('2015-08-20');
  await body.getByRole('button', { name: 'Save' }).click();
  await expect(status()).toContainText('Memory changed.');
  await expect(card('Long year 2')).toBeInViewport();
  await expect(card('Long year 2')).toBeFocused();
});

test('the capture box: about all of you, and a to-do after all, above the kinds', async () => {
  await page.goto(HUB_PATH);
  await page.locator('#fh-capture-text').fill('Cellar stairs');
  await page.locator('#fh-capture-photos').setInputFiles(jpg('stairs.jpg', null, 'stairs'));
  await expect(page.locator('#fh-capture-says')).toContainText('about all of you');
  // With a photo the kinds in sight say it, and who and when stay folded: the line has them.
  await expect(page.locator('.fh-kind--maybe')).toHaveCount(0);
  await expect(page.locator('#fh-capture-says')).toContainText(', the photo has no date');
  const change = page.locator('#fh-capture-change');
  await expect(change).toHaveText('Change who or when');
  await expect(change).toHaveAttribute('aria-expanded', 'false');
  await change.click();
  await expect(change).toHaveAttribute('aria-expanded', 'true');
  await expect(page.locator('#fh-capture-fields')).toBeVisible();
  await page.getByRole('radio', { name: 'To-do' }).check();
  await expect(page.locator('#fh-capture-says')).toContainText('To-do: Cellar stairs · nobody yet');
  // Closed by her they stay closed while she types on.
  await change.click();
  await expect(change).toHaveText('Change who or when');
  await expect(change).toHaveAttribute('aria-expanded', 'false');
  await page.locator('#fh-capture-text').fill('Cellar stairs again');
  await expect(page.locator('#fh-capture-says')).toContainText('again');
  await expect(page.locator('#fh-capture-fields')).toBeHidden();
  // Without a photo the other reading is marked among the kinds.
  await page.getByRole('button', { name: 'Remove stairs.jpg' }).click();
  await page.locator('#fh-capture-text').fill('');
  await page.goto(HUB_PATH);
  await page.locator('#fh-capture-text').fill('Oskar slept in the salad bowl');
  await expect(page.locator('.fh-kind--maybe')).toHaveText('To-do');
  await page.locator('#fh-capture-text').fill('');
});

test('the caption of a photo is a memory of a day that has been, and a plan is one tap from it', async () => {
  const { today, ids } = mira!;
  const sunday = addDays(today, -(new Date(`${today}T00:00Z`).getUTCDay() || 7));
  const text = page.locator('#fh-capture-text');
  const says = page.locator('#fh-capture-says');
  const submit = page.locator('#fh-capture button[type="submit"]');
  await page.goto(HUB_PATH);
  await page.locator('#fh-capture-photos').setInputFiles(jpg('zoo.jpg', null, 'zoo'));
  await text.fill('Lena and Jonas at the zoo on Sunday');
  await expect(says).toContainText('Memory: Lena and Jonas at the zoo');
  await expect(page.locator('#fh-capture-date')).toHaveValue(sunday);
  await submit.click();
  await expect(status()).toContainText('Memory about Lena and Jonas saved, with its photo.');
  // A month and a year are about then, and she sees it before she saves. The words stay.
  await page.locator('#fh-capture-photos').setInputFiles(jpg('ski.jpg', null, 'ski'));
  await text.fill('Skiing in February 2024');
  await expect(page.locator('#fh-capture-date')).toHaveValue('2024-02-15');
  await expect(page.locator('#fh-capture-date-from')).toHaveText('The album will say “February 2024”. Change it if you know the day.');
  await submit.click();
  await expect(status()).toContainText('Dated “February 2024”, because your words name no day.');
  await page.goto(PATH);
  await page.locator('#memory-text').fill('Christmas 2023 at the cabin');
  await expect(page.locator('#memory-date')).toHaveValue('2023-12-25');
  await page.locator('#memory-photos').setInputFiles(jpg('cabin.jpg', '2023-12-24', 'cabin'));
  await expect(page.locator('#memory-date')).toHaveValue('2023-12-24');
  await expect(page.locator('#memory-date-from')).toHaveText('From the photo.');
  await page.locator('#memory-photos').setInputFiles(jpg('other.jpg', '2025-07-01', 'other'));
  await expect(page.locator('#memory-date-from')).toHaveText('From the photos that fit your words, “Christmas 2023”. Each keeps its own.');
  await expect(page.locator('#memory-date')).toHaveValue('2023-12-24');
  await page.getByRole('button', { name: 'Remove other.jpg' }).click();
  await save();
  await expect(status()).toContainText('Dated Sun 24 Dec 2023, like the photo.');
  await page.goto(`${PATH}?year=2023`);
  await expect(card('Christmas 2023 at the cabin')).toContainText('Sun 24 Dec 2023');

  // An appointment is an event with its photo, and a memory after all when she says so.
  await page.goto(HUB_PATH);
  await page.locator('#fh-capture-photos').setInputFiles(jpg('brave.jpg', '2026-05-04', 'brave'));
  await text.fill('Theo dentist Friday 15:30');
  await expect(says).toContainText(/Event: dentist · .* · Theo/);
  await submit.click();
  await expect(status()).toContainText('with its photo.');
  await page.getByRole('button', { name: 'Make it a memory' }).click();
  await expect(status()).toContainText('Memory about Theo saved, with its photo. Dated Mon 4 May');
  await status().getByRole('link', { name: 'Open' }).click();
  await expect(card('Theo dentist Friday 15:30').locator('.fh-pic')).toHaveCount(1);
  const photo = Number(await card('Theo dentist Friday 15:30').locator('.fh-pic').getAttribute('data-resource-id'));
  const { OwnerId, ownerId } = await (await hub.admin.get('/v1/resource', { id: photo })).json();
  expect(OwnerId ?? ownerId).toBe(ids.theo);
});

test('a photo the album has under another day: the form shows that day, and it is saved', async () => {
  const again = jpg('forwarded.jpg', null, 'known to the album');
  await page.goto(PATH);
  await page.locator('#memory-photos').setInputFiles(again);
  await page.locator('#memory-date').fill('2026-03-04');
  await save();
  await expect(status()).toContainText('1 photo added to the album.');
  for (const [path, words, photos, date, button] of [[HUB_PATH, '#fh-capture-text', '#fh-capture-photos', '#fh-capture-date', '#fh-capture button[type="submit"]'],
    [PATH, '#memory-text', '#memory-photos', '#memory-date', '#memory-save']]) {
    await page.goto(path);
    await page.locator(photos).setInputFiles(again);
    await page.locator(words).fill('What a sky');
    await expect(page.locator(date)).toHaveValue('2026-03-04');
    await page.locator(button).click();
    await expect(status()).toContainText('Dated Wed 4 Mar 2026, like the photo.');
  }
});

test('the form on a phone can be folded again, and what was in it is a tap away', async () => {
  await page.setViewportSize({ width: 390, height: 844 });
  await page.goto(PATH);
  await page.locator('#memory-open').click();
  const cancel = page.locator('#memory-cancel');
  expect((await cancel.boundingBox())!.height).toBeGreaterThanOrEqual(44);
  await cancel.click();
  await expect(page.locator('#memory-form')).toBeHidden();
  await expect(page.locator('#memory-open')).toBeFocused();
  await expect(page.locator('#fh-toast')).toBeHidden();
  await page.locator('#memory-open').click();
  await page.locator('#memory-text').fill('Half a thought about Theo');
  await page.locator('#memory-photos').setInputFiles(jpg('half.jpg', '2026-05-06', 'half'));
  await expect(page.locator('#memory-date')).toHaveValue('2026-05-06');
  await cancel.click();
  await expect(status()).toHaveText('Not saved.');
  await page.getByRole('button', { name: 'Bring it back' }).click();
  await expect(page.locator('#memory-text')).toHaveValue('Half a thought about Theo');
  await expect(page.locator('#memory-photos-chosen li')).toHaveCount(1);
  await expect(page.locator('#memory-date')).toHaveValue('2026-05-06');
  await cancel.click();
  await page.reload();
  await page.locator('#memory-open').click();
  await expect(page.locator('#memory-text')).toHaveValue('');
  // On a laptop the form is always there, with nothing to fold.
  await page.setViewportSize({ width: 1280, height: 900 });
  await expect(cancel).toBeHidden();
});

test('what is said of a broken file has no button for a video from before', async () => {
  await page.goto(PATH);
  await page.locator('#memory-photos').setInputFiles({ name: 'swing.mp4', mimeType: 'video/mp4', buffer: Buffer.from('swing') });
  await expect(page.getByRole('button', { name: 'Put the video into the library' })).toBeVisible();
  await page.locator('#memory-photos').setInputFiles({ name: 'broken.jpg', mimeType: 'image/jpeg', buffer: Buffer.from('no picture') });
  await expect(status()).toHaveText('broken.jpg is not a picture and was left out.');
  await expect(page.getByRole('button', { name: 'Put the video into the library' })).toBeHidden();
  // One that looks like a picture until the server has it: said once, and not that it is in the library.
  await page.locator('#memory-photos').setInputFiles({ name: 'broken.heic', mimeType: 'image/heic', buffer: Buffer.from('no picture') });
  await page.locator('#memory-save').click();
  await expect(status()).toContainText('broken.heic is not a picture and was left out.');
  await expect(status()).not.toContainText('in the library already');
  await expect(page.getByRole('button', { name: 'Put the video into the library' })).toBeHidden();
});

test('on paper two photos stand side by side, and a memory with four stays in one piece', async () => {
  const taken = '2004-02-03';
  for (const [text, sizes] of [['Two at the lake', [[300, 400], [400, 300]]], ['Four on the hill', [[300, 400], [400, 300], [300, 400], [400, 300]]], ['Five in the snow', Array(5).fill([400, 300])]] as [string, [number, number][]][]) {
    const photos = [];
    for (const size of sizes) {
      photos.push(await uploadPicture(hub.admin, { name: `IMG_${shots}`, categoryId: mira!.tax.resources.photo, meta: { taken_on: taken }, colors: [[shots++, 30, 60], [90, shots, 200]], size }));
    }
    expect((await hub.editor.postJSON(api('api/do'), { op: 'memory', text, date: taken, resource_ids: photos })).ok()).toBe(true);
  }
  const rows = (text: string) => page.locator('.fh-book .fh-memory').filter({ hasText: text }).evaluate((el) => {
    const count: Record<string, number> = {};
    for (const pic of el.querySelectorAll('.fh-pic')) { const top = Math.round(pic.getBoundingClientRect().top); count[top] = (count[top] ?? 0) + 1; }
    return { rows: Object.values(count), whole: getComputedStyle(el).breakInside };
  });
  await page.goto(`${PATH}?year=2004&print=1`);
  const seen = [await rows('Two at the lake'), await rows('Four on the hill')];
  expect(seen.map((one) => one.rows)).toEqual([[2], [2, 2]]);
  await page.emulateMedia({ media: 'print' });
  expect([await rows('Two at the lake'), await rows('Four on the hill')]).toEqual([{ rows: [2], whole: 'avoid' }, { rows: [2, 2], whole: 'avoid' }]);
  expect((await rows('Five in the snow')).whole).toBe('auto');
  await page.emulateMedia({ media: null });
});

test('a story of the album has its first lines and a photo of its day; dates three across are whole', async () => {
  const { tax, today } = mira!;
  const pia = await createGroup(hub.admin, { name: 'Pia Example', categoryId: tax.groups.person, meta: {} });
  // One about all of them, from these days of another year, would come back before hers.
  await page.goto(`${PATH}?year=2023`);
  for (const key of await card('Christmas 2023 at the cabin').evaluateAll((all) => all.map((el) => (el as HTMLElement).dataset.key!))) {
    await hub.admin.postForm(`/v1/note/delete?Id=${key.replace('note-', '')}`, {});
  }
  const day = addDays(today, -120);
  await createNote(hub.admin, { name: 'The wet holiday', description: 'Rain for six days. On the seventh the tent blew into the lake.', noteTypeId: tax.notes.memory, ownerId: pia, meta: { date: day } });
  const tent = await shot('Tent in the pond', day, pia);
  await page.setViewportSize({ width: 390, height: 844 });
  await page.goto(`${HUB_PATH}?person=${pia}`);
  const strip = page.locator('#on-this-day');
  await expect(strip).toContainText('Rain for six days. On the seventh the tent blew into the lake.');
  await expect(strip.getByRole('img', { name: 'Tent in the pond' })).toHaveAttribute('src', new RegExp(`id=${tent}&`));
  expect((await strip.boundingBox())!.height).toBeLessThan(180);
  await page.goto(`${PATH}?person=${pia}`);
  await expect(strip).toContainText('Rain for six days.');
  await expect(strip.locator('.fh-then__pic')).toContainText('Tent in the pond');
  expect((await new AxeBuilder({ page }).include('#on-this-day').analyze()).violations.map((v) => v.id)).toEqual([]);
  // The widest dates, three across.
  for (const d of ['1997-11-26', '1997-11-19', '1997-11-12']) await shot(`IMG_${d}.jpg`, d);
  await page.goto(`${PATH}?year=1997`);
  const dates = page.locator('.fh-pics__day');
  await expect(dates).toHaveCount(3);
  for (const width of [390, 360]) {
    await page.setViewportSize({ width, height: 844 });
    expect(await dates.evaluateAll((all) => all.filter((el) => getComputedStyle(el).overflow !== 'visible' || el.getBoundingClientRect().right > el.closest('li')!.getBoundingClientRect().right).length)).toBe(0);
    expect(await page.evaluate(() => document.documentElement.scrollWidth)).toBeLessThanOrEqual(width);
  }
});

// What the row with Save lies over: the fields of the form, by id.
const covered = () => page.evaluate(() => {
  const row = document.querySelector('.fh-remember__save')!.getBoundingClientRect();
  return ['memory-text', 'memory-photos', 'memory-photos-chosen', 'memory-who', 'memory-date'].filter((id) => {
    const fields = id === 'memory-who' ? [...document.querySelectorAll('#memory-who .fh-kind')] : [document.getElementById(id)!];
    return fields.some((el) => {
      const box = el.getBoundingClientRect();
      return box.height > 0 && box.top < row.bottom && box.bottom > row.top;
    });
  });
});

for (const height of [664, 844]) {
  test(`on a phone of ${height} the row with Save lies over no field, and the chosen photos are in sight`, async () => {
    const jonas = await createGroup(hub.admin, { name: `Nobody${height} Example`, categoryId: mira!.tax.groups.person, meta: {} });
    await page.setViewportSize({ width: 390, height });
    // Nothing that an earlier test began.
    await page.goto('/v1/note/noteTypes');
    await page.evaluate(() => { localStorage.clear(); indexedDB.deleteDatabase('family-hub'); });
    await page.goto(PATH);
    await page.getByRole('button', { name: 'Add a memory' }).click();
    await page.locator('#memory-text').fill('Theo built a tower');
    await expect.poll(covered).toEqual([]);
    await page.locator('#memory-photos').setInputFiles([1, 2, 3, 4, 5, 6, 7].map((i) => jpg(`t${height}-${i}.jpg`, '2026-08-08')));
    await expect(page.locator('#memory-photos-count')).toHaveText('7 photos chosen.');
    await expect(page.locator('#memory-photos-chosen')).toBeInViewport({ ratio: 1 });
    await expect(page.locator('#memory-photos-count')).toBeInViewport({ ratio: 1 });
    await expect.poll(covered).toEqual([]);
    // On the smaller one it waits below the form when a field is where it would be.
    if (height === 844) await expect(page.locator('#memory-save')).toBeInViewport({ ratio: 1 });
    // Away and back: the draft is there, and nothing of it is hidden.
    await page.goto(HUB_PATH);
    await page.goto(PATH);
    await expect(page.locator('#memory-photos-chosen li')).toHaveCount(7);
    await expect.poll(covered).toEqual([]);
    // Wherever she stops.
    for (let y = 0; y < 900; y += 90) {
      await page.evaluate((top) => scrollTo(0, top), y);
      await expect.poll(covered).toEqual([]);
    }
    await page.locator('#memory-draft-discard').click();
    await expect(page.locator('#memory-photos-chosen li')).toHaveCount(0);
    // Those about all of them are his as well, so the form is one tap away.
    await page.goto(`${PATH}?person=${jonas}`);
    await page.locator('#memory-open').click();
    await expect(page.locator('#memory-text')).toBeInViewport({ ratio: 1 });
    await expect(page.locator('#memory-photos')).toBeInViewport({ ratio: 1 });
    await expect.poll(covered).toEqual([]);
  });
}

test('the photo field is a large button, for the finger, the keyboard and a screen reader', async () => {
  // Listening before the key is pressed: Playwright takes over the browser's own window only
  // from then on, and without a screen that window closes at once.
  page.on('filechooser', () => {});
  await page.goto(`${PATH}#new-memory`);
  const field = page.locator('#memory-photos');
  await expect(field).toHaveAccessibleName('Add photos');
  await page.locator('#memory-text').focus();
  await page.keyboard.press('Tab');
  await expect(field).toBeFocused();
  const button = page.locator('.fh-file label').first();
  expect(await button.evaluate((el) => getComputedStyle(el).outlineStyle)).toBe('solid');
  const box = (await button.boundingBox())!;
  expect(box.height).toBeGreaterThanOrEqual(48);
  for (const open of [() => page.keyboard.press('Enter'), () => button.click({ position: { x: 20, y: 20 }, force: true })]) {
    const [chooser] = await Promise.all([page.waitForEvent('filechooser'), open()]);
    expect(chooser.isMultiple()).toBe(true);
  }
  expect((await new AxeBuilder({ page }).include('#memory-form').analyze()).violations.map((v) => v.id)).toEqual([]);
});

test('removing a memory asks before its photos go, and leaves those of the album', async () => {
  const before = await shot('Barn before', '2016-04-01');
  await page.goto(PATH);
  await page.locator('#memory-text').fill('The barn owl');
  await page.locator('#memory-photos').setInputFiles([jpg('owl1.jpg', '2016-04-02'), jpg('owl2.jpg', '2016-04-02')]);
  await page.locator('#memory-save').click();
  await expect(status()).toContainText('with 2 photos');
  const id = Number((await status().getByRole('link').getAttribute('href'))!.match(/note-(\d+)/)![1]);
  await hub.editor.postJSON(api('api/do'), { op: 'photos_join', id, ids: [before] });
  const its = (await (await hub.admin.get('/v1/resources', { notes: id })).json()).map((one: any) => one.ID).filter((one: number) => one !== before);
  expect(its).toHaveLength(2);
  const there = async (one: number) => (await hub.admin.get('/v1/resource', { id: one })).status();
  const remove = async () => {
    await page.goto(`${PATH}?year=2016`);
    await (await panel('The barn owl')).getByRole('button', { name: /^Remove/ }).click();
    await expect(status()).toContainText('Memory removed.');
  };
  await remove();
  const offer = page.getByRole('button', { name: 'Delete 2 photos too' });
  await offer.click();
  await expect(status()).toHaveText('Delete 2 photos for good? This cannot be undone. Then the memory cannot be brought back either. The other one stays: it was here before the memory, or is used elsewhere.');
  await expect(page.getByRole('button', { name: 'Undo' })).toBeHidden();
  // Back to the message, with the Undo that was there.
  await page.getByRole('button', { name: 'Keep them' }).click();
  await expect(status()).toContainText('Memory removed.');
  await page.getByRole('button', { name: 'Undo' }).click();
  await expect(card('The barn owl')).toHaveCount(1);
  // A second tap at once is no answer.
  await remove();
  await offer.dblclick();
  expect(await Promise.all([before, ...its].map(there))).toEqual([200, 200, 200]);
  await expect(status()).toContainText('Delete 2 photos for good?');
  await page.locator('#fh-toast').getByRole('button', { name: 'Delete for good' }).click();
  await expect(status()).toHaveText('2 photos deleted.');
  await expect.poll(async () => Promise.all([before, ...its].map(there))).toEqual([200, 404, 404]);
});

test('a photo of another year stands in that year too, and leads to its memory', async () => {
  const [old, own] = [await shot('IMG_1.jpg', '2003-07-08'), await shot('IMG_2.jpg', '2006-05-05')];
  const id = await memory('Found the old raft', '2006-05-05', [own, old]);
  await page.goto(`${PATH}?year=2006`);
  await expect(card('the old raft').locator('.fh-pics__from')).toHaveText(['photo from Tue 8 Jul 2003']);
  await expect(page.getByRole('link', { name: '2003', exact: true })).toBeVisible();
  await page.goto(`${PATH}?year=2003`);
  await expect(page.locator(`#album #resource-${old}`)).toContainText('With “Found the old raft”, 2006');
  await expect(page.locator(`#resource-${own}`)).toHaveCount(0);
  expect((await new AxeBuilder({ page }).include('#album').analyze()).violations.map((v) => v.id)).toEqual([]);
  await page.locator(`#resource-${old}`).getByRole('link', { name: /old raft/ }).last().click();
  await expect(page.locator(`#note-${id}`)).toBeInViewport();
  await page.goto(`${PATH}?year=2003&print=1`);
  await expect(page.locator('.fh-book')).toContainText('With “Found the old raft”, 2006');
  await page.goto(`${PATH}?year=2006&print=1`);
  await expect(page.locator('.fh-book .fh-memory')).toContainText('photo from Tue 8 Jul 2003');
  // All of them from one other day: said once, as On this day says it.
  await memory('Two of the raft', '2005-05-05', [await shot('IMG_3.jpg', '2002-07-08'), await shot('IMG_4.jpg', '2002-07-08')]);
  await page.goto(`${PATH}?year=2005`);
  await expect(card('Two of the raft').locator('.fh-memory__by')).toContainText('photos from Mon 8 Jul 2002');
  await expect(card('Two of the raft').locator('.fh-pics__from')).toHaveCount(0);
});

test('the day of the photos is told as it is', async () => {
  const from = page.locator('#memory-date-from');
  for (const [days, day, says, saved] of [
    [['2024-05-01', '2024-05-01', '2024-05-02', '2024-05-02', '2024-05-09'], '2024-05-02', 'The photos are from different days. This is the latest of the days with the most photos. Each keeps its own.', 'Dated Thu 2 May 2024, the latest of the days with the most photos.'],
    [['2024-06-01', '2024-06-01', '2024-06-02', '2024-06-03', '2024-06-04'], '2024-06-01', 'From the photos: more are from this day than from any other. Each keeps its own.', 'Dated Sat 1 Jun 2024, the day with the most photos.'],
  ] as [string[], string, string, string][]) {
    await page.goto(PATH);
    await page.locator('#memory-text').fill('A walk in the hills');
    await page.locator('#memory-photos').setInputFiles(days.map((one, i) => jpg(`${day}-${i}.jpg`, one)));
    await expect(from).toHaveText(says);
    await expect(page.locator('#memory-date')).toHaveValue(day);
    await page.locator('#memory-save').click();
    await expect(status()).toContainText(saved);
  }
});

test('what the household did is a memory, on the server as well', async () => {
  // The host's Lua knows fewer patterns than the one of the unit tests.
  const kind = async (text: string) => (await (await hub.editor.get(api('api/parse'), { text })).json()).kind;
  for (const text of ['Theo lost his second tooth', 'Theo lost a tooth', 'Lena got her orange belt', 'today was the best day of the holidays']) expect(await kind(text), text).toBe('memory');
  for (const text of ['Theo lost his jacket', 'Theo left his jacket at school']) expect(await kind(text), text).toBe('todo');
  // 8am is in the morning, also for a dinner.
  expect((await (await hub.editor.get(api('api/parse'), { text: 'dinner with friends Saturday 07:30' })).json()).time).toBe('07:30');
});

test('a day of many photos does not push Today off the edge of a phone', async () => {
  const [year, month, day] = mira!.today.split('-');
  for (const back of [1, 1, 1, 1, 1, 1, 2, 3]) await shot('IMG_9.jpg', `${Number(year) - back}-${month}-${day}`);
  await shot('The longest word on a small picture: Donaudampfschifffahrt', `${Number(year) - 4}-${month}-${day}`);
  for (const width of [320, 360, 390]) {
    await page.setViewportSize({ width, height: 844 });
    await page.goto(HUB_PATH);
    await expect(page.locator('.fh-thenline li')).toHaveCount(4);
    // What lies in a row that scrolls by itself, as the people and the tabs do, may be wider.
    const beyond = await page.locator('.fh-hub').evaluate((root) => [...root.querySelectorAll<HTMLElement>('*')]
      .filter((el) => {
        for (let up = el.parentElement; up && up !== root; up = up.parentElement) if (getComputedStyle(up).overflowX !== 'visible') return false;
        return el.offsetParent && el.checkVisibility();
      })
      .filter((el) => el.getBoundingClientRect().right > innerWidth).map((el) => `${el.tagName}.${el.className}`));
    expect(beyond, `${width} wide`).toEqual([]);
  }
  await page.setViewportSize({ width: 1280, height: 800 });
});

test('a time that is no day is called what it is, in the album and on paper', async () => {
  const { memory } = await (await hub.editor.postJSON(api('api/do'), { op: 'memory', text: 'Boats on the pond, summer 2021' })).json();
  await page.goto(`${PATH}?year=2021`);
  const card = page.locator(`#note-${memory}`);
  await expect(card.locator('.fh-memory__by')).toContainText('Summer 2021');
  await expect(card.locator('.fh-memory__by')).not.toContainText('Jul');
  await page.goto(`${PATH}?year=2021&print=1`);
  await expect(page.locator('.fh-book')).toContainText('Summer 2021');
  await expect(page.locator('.fh-book')).not.toContainText('15 Jul');
});
