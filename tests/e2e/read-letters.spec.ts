/**
 * A letter from the camera to the check page: the way in, what is asked, what she changes and where it stays, the photos on
 * the device, and telling the AI what is wrong. Against the real host with a provider in this process.
 */
import { test, expect, type Page, type Locator } from '@playwright/test';
import AxeBuilder from '@axe-core/playwright';
import { agentWindow, offerAI, pressSend, reader, Reading, review, startReading } from '../fixtures/ai';
import { day, HUB_PATH, letter, own, pdfFile, PHONE, photoOf, seedFamily, toCheck } from '../fixtures/letters';
import { uploadPicture } from '../fixtures/mira';
import { addTag } from '../fixtures/seed';

let reading: Reading | undefined;
let family: Awaited<ReturnType<typeof seedFamily>>;
let photo: Awaited<ReturnType<typeof photoOf>>;

test.beforeAll(async ({ browser }) => {
  test.setTimeout(180_000);
  reading = await startReading();
  if (reading) family = await seedFamily(reading);
  photo = await photoOf(browser, 'Dear parents of class 1b');
});
test.afterAll(async () => { await reading?.stop(); });
test.beforeEach(() => {
  test.skip(!reading, 'this host has no agent for plugins');
  reading!.ai.reset();
});

const entry = (page: Page, n: number) => page.locator(`#read-${n}`);
const bar = (page: Page) => page.locator('#read-bar');
const saidOnce = (page: Page) => page.locator('.fh-hub > p.fh-sr-only[role=status]');
/** Waits until a change has arrived in the reading. */
const change = (page: Page) => page.waitForResponse((r) => r.url().endsWith('/api/reading') && r.request().postDataJSON().op === 'change');

async function axe(page: Page) {
  // The bar at the bottom lies over what is behind it, which would count as too small there.
  await page.addStyleTag({ content: '.fh-hub .fh-read-bar{position:static}' });
  const { violations } = await new AxeBuilder({ page }).include('.fh-hub').withTags(['wcag2a', 'wcag2aa', 'wcag21a', 'wcag21aa', 'wcag22aa']).analyze();
  await page.evaluate(() => [...document.querySelectorAll('style')].filter((one) => one.textContent === '.fh-hub .fh-read-bar{position:static}').forEach((one) => one.remove()));
  expect(violations.map((v) => `${v.id}: ${v.nodes.slice(0, 3).map((n) => n.target.join(' ')).join(' | ')}`)).toEqual([]);
}
/** No sideways scroll, and nothing that is tapped is smaller than a thumb. */
async function fits(page: Page) {
  expect(await page.evaluate(() => document.documentElement.scrollWidth - document.documentElement.clientWidth)).toBeLessThanOrEqual(0);
  const small = await page.locator('#read, #read-start').evaluateAll((places) => places.flatMap((place) => [...place.querySelectorAll<HTMLElement>('button, a, summary, select, textarea, input:not([type=file], [type=radio], [type=checkbox]), label:has(input)')])
    .filter((el) => el.offsetParent && !el.closest('.fh-sr-only, dialog') && el.getBoundingClientRect().height < 43.5)
    .map((el) => `${el.id || el.textContent?.trim()}: ${el.getBoundingClientRect().height}`));
  expect(small).toEqual([]);
}

test('a photo in the box becomes a list to check, and nothing goes out before Send', async ({ browser }) => {
  const { ai } = reading!;
  ai.answers(letter());
  const { ctx, page } = await own(browser, reading!);
  await page.goto(HUB_PATH);
  await expect(page.locator('#fh-capture-read')).toBeHidden();
  await page.setInputFiles('#fh-capture-photos', photo);
  await page.fill('#fh-capture-text', 'this is for Theo');
  await expect(page.locator('#fh-capture-read')).toHaveText('Read what is on it with AI');
  await page.click('#fh-capture-read');
  await expect(review(page).locator('main')).toContainText('this is for Theo');
  expect(ai.requests).toHaveLength(0);
  await pressSend(page);
  await page.waitForURL(/\/read\?id=/);
  expect(ai.pictures()).toBe(1);

  await expect(page.locator('#read-title')).toHaveText('Check what was read');
  await expect(page.locator('.fh-read__sub')).toContainText('School letter, 1 photo');
  await expect(page.locator('#read-large-1 img')).toBeVisible();
  await expect(entry(page, 1)).toContainText('To bring: rain jacket, lunch box');
  await expect(entry(page, 1).locator('blockquote')).toContainText('We meet at 8.');
  await expect(page.locator('#read-1-on')).toBeChecked();
  await expect(bar(page)).toContainText('Then 3 entries can be saved');
  await expect(saidOnce(page)).toHaveText('3 entries to check, 1 question.');
  // The box is empty again: what was read is not also kept as a memory.
  await page.goto(HUB_PATH);
  await expect(page.locator('#fh-capture-text')).toHaveValue('');
  await expect(page.locator('#fh-capture-photos-chosen li')).toHaveCount(0);
  await expect(page.locator('#read-waiting')).toContainText('1 letter read, not saved yet');
  await page.locator('#read-waiting a').click();
  await expect(page.locator('#read-large-1 img')).toBeVisible();
  await ctx.close();
});

test('a question holds Save, and its answer is a button', async ({ browser }) => {
  const { ctx, page } = await own(browser, reading!);
  const url = await toCheck(page, reading!.ai, letter(), { files: photo });
  await axe(page);
  await fits(page);
  await expect(page.locator('#read-save')).toHaveCount(0);
  await page.click('#read-go');
  const question = entry(page, 3).locator('[data-read-open]');
  await expect(question.locator('p')).toBeFocused();
  await expect(question).toBeInViewport();
  const [answer] = await Promise.all([change(page), question.getByRole('button').first().click()]);
  expect(await answer.json()).toMatchObject({ ok: true, ticked: 3 });
  await expect(page.locator('#read-save')).toHaveText('Save 3 entries');
  await expect(saidOnce(page)).toHaveText('Everything is answered. Save 3 entries');
  // The answer stays to be seen and changed, and she has not lost her place.
  await expect(entry(page, 3).getByRole('button', { pressed: true })).toBeFocused();
  await page.uncheck('#read-2-on');
  await expect(page.locator('#read-save')).toHaveText('Save 2 entries');
  await expect(page.locator('#read-2-on')).toBeFocused();
  await expect(entry(page, 2)).toContainText('left out');
  await page.goto(url);
  await expect(page.locator('#read-save')).toHaveText('Save 2 entries');
  await expect(page.locator('#read-2-on')).not.toBeChecked();
  await axe(page);
  await ctx.close();
});

test('whose a paper is, is asked and answered at the paper', async ({ browser }) => {
  const { ctx, page } = await own(browser, reading!);
  await toCheck(page, reading!.ai, { letter: 'Passport', entries: [{ n: 1, kind: 'id_document', document_kind: 'passport', number: 'X1', expires_on: `${new Date().getFullYear() + 5}-01-01`, files: [1] }] }, { files: photo });
  const question = entry(page, 1).locator('[data-read-open]');
  await expect(question).toContainText('Whose is it?');
  await Promise.all([change(page), question.getByRole('button', { name: 'Theo' }).click()]);
  await expect(page.locator('#read-save')).toHaveText('Save 1 entry');
  await expect(page.locator('#read-1-title')).toContainText('Theo');
  await ctx.close();
});

test('what she changes is in the reading at once, here and on another device', async ({ browser }) => {
  const { ctx, page, client } = await own(browser, reading!);
  const url = await toCheck(page, reading!.ai, letter(false), { files: photo });
  await page.locator('#read-1-change > summary').click();
  await axe(page);
  await fits(page);
  const title = entry(page, 1).locator('[data-read-field=title]');
  await expect(title.locator('.fh-ai__says')).toHaveText('read by AI');
  await page.fill('#read-1-f-title', 'Trip to the science museum');
  // On to the next field, which stays the one she is in while the entry is drawn again.
  await Promise.all([change(page), page.locator('#read-1-f-location').focus()]);
  await expect(page.locator('#read-1-title')).toHaveText('Trip to the science museum');
  await expect(page.locator('#read-1-f-location')).toBeFocused();
  await page.keyboard.press('End');
  await page.keyboard.type(', entrance B');
  await Promise.all([change(page), page.locator('#read-1-change > summary').focus()]);
  await expect(entry(page, 1).locator('.fh-read-facts')).toContainText('Example Museum, entrance B');
  await expect(page.locator('#read-1-change')).toHaveAttribute('open', '');
  await expect(title.locator('.fh-ai__says')).toHaveCount(0);
  // A day that is not whole yet empties nothing.
  await page.locator('#read-1-f-date').focus();
  await page.keyboard.press('Backspace');
  await page.locator('#read-1-f-location').focus();
  await expect(page.locator('#read-1-f-date-wrong')).toHaveText('That is not complete yet.');
  await page.click('#read-save');
  await expect(page.locator('#read-1-f-date')).toBeFocused();
  await Promise.all([change(page), page.fill('#read-1-f-date', day(17)).then(() => page.locator('#read-1-f-location').focus())]);
  await expect(page.locator('#read-1-f-date-wrong')).toBeHidden();
  // Whose job: one tap, no panel.
  await Promise.all([change(page), entry(page, 2).getByRole('radio', { name: 'Jonas' }).check()]);
  await expect(page.locator(`#read-2-f-whose-${family.jonas}`)).toBeChecked();

  const other = await own(browser, reading!, client, { viewport: { width: 1280, height: 800 } });
  await other.page.goto(url);
  await expect(other.page.locator('#read-1-title')).toHaveText('Trip to the science museum');
  await expect(other.page.locator(`#read-2-f-whose-${family.jonas}`)).toBeChecked();
  await expect(other.page.locator('#read-large-1 img')).toBeVisible();
  await expect(other.page.locator('#read-file-1')).toContainText('A smaller copy. The photo itself is on the device it was taken with.');
  await Promise.all([change(other.page), other.page.uncheck('#read-1-on')]);
  await axe(other.page);
  // Back on the phone it is as she left it there.
  await page.evaluate(() => document.dispatchEvent(new Event('visibilitychange')));
  await expect(page.locator('#read-1-on')).not.toBeChecked();
  await other.ctx.close();
  await ctx.close();
});

test('without a connection it is kept on the device, and sent when there is one', async ({ browser }) => {
  const { ctx, page } = await own(browser, reading!);
  const url = await toCheck(page, reading!.ai, letter(false), { files: photo });
  await expect(page.locator('#read-large-1 img')).toBeVisible();
  const away = '**/api/reading';
  await page.route(away, (route) => route.abort());
  await page.uncheck('#read-2-on');
  await expect(page.locator('#read-lost')).toHaveText('No connection. What you changed is kept on this device and sent when it is back.');
  await page.locator('#read-1-change > summary').click();
  await page.fill('#read-1-f-title', 'Museum');
  await page.locator('#read-1-f-location').focus();
  let saved = 0;
  await page.route('**/api/do', (route) => { saved++; return route.abort(); });
  await page.click('#read-save');
  await expect(page.locator('#fh-toast')).toContainText('nothing was saved yet');
  expect(saved).toBe(0);
  // The tab dies meanwhile.
  await page.unroute(away);
  await Promise.all([change(page), page.goto(url)]);
  await expect(page.locator('#read-2-on')).not.toBeChecked();
  await expect(page.locator('#read-1-title')).toHaveText('Museum');
  await expect(page.locator('#read-lost')).toBeHidden();
  await ctx.close();
});

test('signed out meanwhile, she changes it all the same, and it is there once she is signed in', async ({ browser }) => {
  const { ctx, page } = await own(browser, reading!);
  const url = await toCheck(page, reading!.ai, letter(false), { files: photo });
  const cookies = await ctx.cookies();
  await ctx.clearCookies();
  await page.uncheck('#read-2-on');
  await expect(page.locator('#fh-toast')).toContainText('You are signed out. What you changed is kept on this device');
  await ctx.addCookies(cookies);
  await Promise.all([change(page), page.goto(url)]);
  await expect(page.locator('#read-2-on')).not.toBeChecked();
  await ctx.close();
});

test('what cannot be used is said at its field, and holds Save', async ({ browser }) => {
  const { ctx, page } = await own(browser, reading!);
  await toCheck(page, reading!.ai, { letter: 'Receipt', entries: [{ n: 1, kind: 'receipt', title: 'Receipt Example Drugstore', date: day(-1), day_from: 'full', amount: 12.5, store: 'Example Drugstore', files: [1] }] }, { files: photo });
  await expect(entry(page, 1)).toContainText('12.50 EUR');
  await expect(page.locator('#read-keep')).toContainText('The photo will be filed as “Receipt Example Drugstore, ');
  await page.locator('#read-1-change > summary').click();
  await page.fill('#read-1-f-amount', 'twelve');
  await Promise.all([change(page), page.locator('#read-1-change > summary').focus()]);
  await expect(page.locator('#read-1-f-amount-wrong')).toHaveText('The hub cannot use that. Put it right, or empty the field.');
  await expect(page.locator('#read-1-f-amount')).toHaveAttribute('aria-invalid', 'true');
  await page.click('#read-save');
  await expect(page.locator('#read-1-f-amount')).toBeFocused();
  await page.fill('#read-1-f-amount', '13,20');
  await Promise.all([change(page), page.locator('#read-1-change > summary').focus()]);
  await expect(entry(page, 1).locator('.fh-read-dl')).toContainText('13.20 EUR');
  await expect(page.locator('#read-1-f-amount')).not.toHaveAttribute('aria-invalid', 'true');
  await ctx.close();
});

test('the photos: large, a copy for the other device, and one of its own for the second receipt', async ({ browser }) => {
  const { ctx, page, client } = await own(browser, reading!);
  const large = await photoOf(browser, 'Two receipts', { width: 3000, height: 2250, name: 'IMG_7.jpg' });
  const receipt = (n: number, store: string) => ({ n, kind: 'receipt', store, date: day(-1), day_from: 'full', amount: 10 + n, files: [1] });
  const copied = page.waitForResponse((r) => r.url().endsWith('/api/reading') && r.request().postDataJSON().op === 'keep_photo');
  const url = await toCheck(page, reading!.ai, { letter: 'Receipts', entries: [receipt(1, 'Shop one'), receipt(2, 'Shop two')] }, { files: large });
  const sent = (await copied).request().postDataJSON();
  expect((await (await copied).json()).ok).toBe(true);
  const [width, height] = await page.evaluate(async (jpeg) => { const image = new Image(); image.src = `data:image/jpeg;base64,${jpeg}`; await image.decode(); return [image.naturalWidth, image.naturalHeight]; }, sent.jpeg);
  expect([width, height]).toEqual([1600, 1200]);

  await page.click('#read-large-1');
  const dialog = page.getByRole('dialog', { name: 'IMG_7.jpg' });
  await expect(dialog.locator('img')).toBeVisible();
  await axe(page);
  const before = (await dialog.locator('img').boundingBox())!.width;
  await dialog.getByRole('button', { name: 'Closer' }).click();
  expect((await dialog.locator('img').boundingBox())!.width).toBeGreaterThan(before * 2);
  await page.keyboard.press('Escape');
  await expect(dialog).toBeHidden();
  await expect(page.locator('#read-large-1')).toBeFocused();

  // Two receipts, one photo: one of them gets another.
  await page.locator('input[data-read-own="2"]').setInputFiles(await photoOf(browser, 'Receipt two', { name: 'IMG_8.jpg' }));
  await expect(page.locator('#read-large-2 img')).toBeVisible();
  await expect(page.locator('#read-save')).toHaveText('Save 2 entries');
  await expect(page.locator('#read-keep')).toContainText('Photo 2 will be filed as “Receipt Shop two, ');

  const other = await own(browser, reading!, client);
  await other.page.goto(url);
  await expect(other.page.locator('#read-large-1 img')).toBeVisible();
  await expect(other.page.locator('[data-read-lacks]')).toContainText('The smaller copies of the photos are saved.');
  await fits(other.page);
  await other.page.setInputFiles('#read-again-1', large);
  await expect(other.page.locator('#read-file-1')).not.toContainText('A smaller copy');
  await expect(other.page.locator('[data-read-lacks]')).toContainText('The smaller copy of the photo is saved.');
  await other.ctx.close();
  await ctx.close();
});

test('a letter that arrives as a text is read from the paste itself', async ({ browser }) => {
  const { ai } = reading!;
  ai.answers(letter(false));
  const { ctx, page } = await own(browser, reading!);
  await page.goto(HUB_PATH);
  const text = `Dear parents,\n${'We go to the museum and look at many things. '.repeat(40)}\nThe end of the letter.`;
  await page.locator('#fh-capture-text').evaluate((el, words) => {
    el.focus();
    const data = new DataTransfer();
    data.setData('text/plain', words);
    el.dispatchEvent(new ClipboardEvent('paste', { clipboardData: data, bubbles: true, cancelable: true }));
  }, text);
  await expect(page.locator('#fh-capture-read')).toHaveText('Read this text with AI');
  await page.click('#fh-capture-read');
  await pressSend(page);
  await page.waitForURL(/\/read\?id=/);
  expect(ai.text()).toContain('The end of the letter.');
  await expect(page.locator('.fh-read__sub')).toContainText('a pasted text');
  await expect(page.locator('#read-pictures')).toHaveCount(0);
  await axe(page);
  await ctx.close();
});

test('what is changed in a pasted text is what goes out', async ({ browser }) => {
  const { ai } = reading!;
  const { ctx, page } = await own(browser, reading!);
  await ctx.grantPermissions(['clipboard-read', 'clipboard-write']);
  const line = page.locator('#fh-capture-text');
  const paste = async (text: string) => {
    await page.evaluate((words) => navigator.clipboard.writeText(words), text);
    await line.focus();
    await page.keyboard.press('ControlOrMeta+V');
    await expect(page.locator('#fh-capture-read')).toHaveText('Read this text with AI');
  };
  const sent = async () => {
    ai.reset();
    ai.answers(letter(false));
    await page.click('#fh-capture-read');
    await pressSend(page);
    await page.waitForURL(/\/read\?id=/);
    return ai.text();
  };
  const lines = ['Dear parents,', 'we go to the museum on Friday.', 'Please keep this to yourself: the teacher is ill.', 'Bring a rain jacket.', 'Yours, class 1b'];

  // A sentence that she takes out of the field stays with her, and what she writes goes along.
  await page.goto(HUB_PATH);
  await line.fill('Only for Theo.');
  await line.press('End');
  await paste(lines.join('\n'));
  await line.fill((await line.inputValue()).replace(lines[2], ''));
  await line.press('End');
  await line.pressSequentially(' And a lunch box.');
  let text = await sent();
  for (const one of ['Only for Theo.', lines[1], lines[3], 'And a lunch box.']) expect(text).toContain(one);
  expect(text).not.toContain('the teacher is ill');

  // One long line, of which the field holds the beginning only: the rest goes along, once.
  const long = `First of all: ${'We look at many things. '.repeat(60)}The end of the letter.`;
  await page.goto(HUB_PATH);
  await line.fill('');
  await paste(long);
  expect((await line.inputValue()).length).toBe(1000);
  await line.fill((await line.inputValue()).replace('First of all: ', ''));
  text = await sent();
  expect(text).not.toContain('First of all');
  expect(text.match(/We look at many things\./g)).toHaveLength(60);
  expect(text.match(/The end of the letter\./g)).toHaveLength(1);

  // Behind it something else is pasted, and both go whole.
  await page.goto(HUB_PATH);
  await line.fill('');
  await paste(long);
  await paste('And from the club: football is off.');
  await line.fill((await line.inputValue()).replace('First of all: ', ''));
  text = await sent();
  expect(text.match(/We look at many things\./g)).toHaveLength(60);
  expect(text).toMatch(/The end of the letter\.\s+And from the club: football is off\./);

  // What the field has no room for is not to be seen there. It goes when what stands before it is written over, undone or
  // taken out.
  const others: [string, () => Promise<void>][] = [
    ['Dentist Theo tomorrow 9:00', async () => { await line.selectText(); await page.keyboard.type('Dentist Theo tomorrow 9:00'); }],
    ['Only for Theo.', async () => { await page.keyboard.press('ControlOrMeta+Z'); }],
    ['Only for Theo. First of all', async () => {
      await line.evaluate((el: HTMLInputElement) => el.setSelectionRange('Only for Theo. First of all'.length, el.value.length));
      await page.keyboard.press('Delete');
    }],
    ['And from the club: football is off.', async () => { await line.selectText(); await paste('And from the club: football is off.'); }],
  ];
  for (const [stays, change] of others) {
    await page.goto(HUB_PATH);
    await line.fill('');
    await line.pressSequentially('Only for Theo.');
    await line.press('Space');
    await paste(long);
    await change();
    await expect(line).toHaveValue(new RegExp(`${stays}\\s?$`));
    text = await sent();
    expect(text).toContain(stays);
    expect(text).not.toContain('We look at many things.');
    expect(text).not.toContain('The end of the letter.');
  }

  // Untouched it goes as it was written, line by line.
  await page.goto(HUB_PATH);
  await line.fill('');
  await paste(lines.join('\n'));
  text = await sent();
  expect(text).toContain(lines.join('\n'));
  await ctx.close();
});

test('without a script the page says so, and a letter does not get into the address', async ({ browser }) => {
  const { ctx, page } = await own(browser, reading!, undefined, { ...PHONE, javaScriptEnabled: false });
  await page.goto(`${HUB_PATH}/read`);
  // (Playwright finds no text inside a noscript.)
  const says = page.locator('#read-start noscript .fh-notice');
  await expect(says).toBeVisible();
  await expect(says).toContainText('This page needs JavaScript.');
  await page.fill('#read-text', 'Dear parents, on Friday we go to the museum.');
  await page.click('#read-form [type=submit]');
  await page.fill('#read-note', 'for Theo');
  await page.press('#read-note', 'Enter');
  await expect(page.locator('#read-text')).toHaveValue(/museum/);
  expect(page.url()).toMatch(/\/read$/);
  await ctx.close();
});

test('a PDF, which the other device does not have', async ({ browser }) => {
  const { ctx, page, client } = await own(browser, reading!);
  const url = await toCheck(page, reading!.ai, { letter: 'Contract', entries: [{ n: 1, kind: 'contract', title: 'Example Mobile', provider: 'Example Mobile', amount: 20, billing: 'monthly', files: [1] }] }, { files: pdfFile() });
  await expect(page.locator('#read-large-1')).toHaveText('Open the PDF');
  await expect(page.locator('#read-keep')).toContainText('The PDF will be filed as “Example Mobile”.');
  await expect(page.locator('#read-file-1')).toContainText('letter.pdf');
  const [opened] = await Promise.all([ctx.waitForEvent('page'), page.click('#read-large-1')]);
  await opened.close();
  const other = await own(browser, reading!, client);
  await other.page.goto(url);
  await expect(other.page.locator('#read-file-1')).toContainText('It is on the device it was chosen on.');
  await expect(other.page.getByText('Choose the PDF again')).toBeVisible();
  await expect(other.page.locator('[data-read-lacks]')).toHaveText('letter.pdf is not on this device. Choose it again before you save.');
  await axe(other.page);
  await other.ctx.close();
  await ctx.close();
});

test('telling the AI: what is new is marked, and what she changed stays', async ({ browser }) => {
  const { ai } = reading!;
  const { ctx, page } = await own(browser, reading!);
  await toCheck(page, ai, letter(false), { files: photo });
  await page.locator('#read-1-change > summary').click();
  await page.fill('#read-1-f-time', '07:45');
  await Promise.all([change(page), page.locator('#read-1-f-location').focus()]);
  await page.fill('#read-1-f-location', 'Museum Street');
  await Promise.all([change(page), page.locator('#read-1-f-title').focus()]);
  // It answers with the differences: the day, and the place, which she had changed by hand.
  ai.answers({ entries: [{ n: 1, kind: 'event', date: day(23), location: 'Example Hall' }] });
  await page.locator('#read-tell > summary').click();
  await page.fill('#read-fix', 'the trip is a week later');
  await page.locator('#read-fix-form [type=submit]').click();
  await expect(review(page).locator('main')).toContainText('the trip is a week later');
  await pressSend(page);
  await expect(agentWindow(page)).toBeHidden();
  expect(ai.requests).toHaveLength(2);
  await expect(entry(page, 1).locator('.fh-read-now')).toContainText('changed now');
  await expect(entry(page, 1).locator('.fh-read-facts')).toContainText('07:45');
  await expect(entry(page, 1).locator('.fh-read-facts')).toContainText('Example Hall');
  await expect(page.locator('#read-1-title')).toBeFocused();
  await expect(page.locator('#read-fix')).toHaveValue('');
  await axe(page);
  await Promise.all([change(page), entry(page, 1).getByRole('button', { name: 'Take back Museum Street' }).click()]);
  await expect(entry(page, 1).locator('.fh-read-facts')).toContainText('Museum Street');
  await ctx.close();
});

test('the AI has forgotten the letter: it is read again with what she wrote', async ({ browser }) => {
  const { ai } = reading!;
  const { ctx, page } = await own(browser, reading!);
  await toCheck(page, ai, letter(false), { files: photo });
  // The host keeps a conversation for the browser it began in, and for half an hour.
  await page.locator('#read').evaluate((el) => { el.dataset.conversation = 'x'.repeat(32); });
  await page.locator('#read-tell > summary').click();
  await page.fill('#read-fix', 'Lena goes too');
  const again = page.locator('#read-fix-form [type=submit]');
  await again.click();
  await agentWindow(page).getByRole('button', { name: 'Close' }).click();
  await expect(again).toHaveText('Let the AI read it again with this');
  await expect(again).toBeFocused();
  await expect(page.locator('#read-fix')).toHaveValue('Lena goes too');
  const right = letter(false);
  right.entries[0].about = ['Theo', 'Lena'];
  ai.answers(right);
  await again.click();
  await pressSend(page);
  await expect(entry(page, 1).locator('.fh-read-facts')).toContainText('Lena');
  expect(ai.pictures()).toBe(1);
  await ctx.close();
});

test('nothing on it for the hub: once more with a word, or a memory after all', async ({ browser }) => {
  const { ai } = reading!;
  const { ctx, page } = await own(browser, reading!);
  await toCheck(page, ai, { entries: [] }, { files: photo, note: 'Theo made this' });
  await expect(page.locator('#read-title')).toHaveText('Nothing here for the hub');
  await axe(page);
  await fits(page);
  ai.answers(letter(false));
  await page.fill('#read-hint', 'the small print');
  await page.click('#read-again-form [type=submit]');
  await pressSend(page);
  await expect(page.locator('#read-title')).toHaveText('Check what was read');
  expect(ai.text()).toContain('the small print');
  expect(ai.pictures()).toBe(1);
  // A browser that has no room for the photo: the reading is not thrown away with it.
  await page.evaluate(() => { IDBObjectStore.prototype.put = () => { throw new DOMException('full', 'QuotaExceededError'); }; });
  await page.click('#read-memory');
  await expect(page.locator('#fh-toast')).toContainText('no room to take the photo along');
  await page.reload();
  await expect(page.locator('#read-title')).toHaveText('Check what was read');
  await page.click('#read-memory');
  await expect(page).toHaveURL(/family-hub(#fh-capture)?$/);
  await expect(page.locator('#fh-capture-photos-chosen li')).toHaveCount(1);
  await expect(page.locator('#fh-capture-text')).toHaveValue('the small print');
  await expect(page.locator('#fh-capture-says')).toContainText('Memory');
  await ctx.close();
});

test('the rest of a year planner is a reading of its own', async ({ browser }) => {
  const { ai } = reading!;
  const { ctx, page } = await own(browser, reading!);
  const first = await toCheck(page, ai, { ...letter(false), more: true, more_after: '14 March' }, { files: photo });
  await expect(page.locator('#read-top')).toContainText('There is more on it, after 14 March.');
  ai.answers({ letter: 'School letter', entries: [{ n: 1, kind: 'event', title: 'Summer fair', date: day(90), day_from: 'full', about: ['Theo'] }] });
  await page.click('#read-rest');
  await pressSend(page);
  await expect(page.locator('#read-1-title')).toHaveText('Summer fair');
  expect(ai.text()).toContain('14 March');
  expect(page.url()).not.toBe(first);
  await page.click('#read-save');
  await expect(page.locator('#read')).toContainText('What comes before this is not saved yet: ');
  await page.locator('#read').getByRole('link', { name: 'Check it' }).click();
  await expect(page).toHaveURL(first);
  await expect(page.locator('#read-top')).toContainText('What comes after that has been read as well.');
  await ctx.close();
});

test('discarded, brought back, and listed for the week', async ({ browser }) => {
  const { ctx, page } = await own(browser, reading!);
  await toCheck(page, reading!.ai, letter(false), { files: photo });
  await bar(page).getByRole('button', { name: 'Discard' }).click();
  await expect(page.locator('#read-title')).toHaveText('This one is discarded');
  await axe(page);
  await page.locator('#fh-toast').getByRole('button', { name: 'Undo' }).click();
  await expect(page.locator('#read-title')).toHaveText('Check what was read');
  await expect(page.locator('#read-large-1 img')).toBeVisible();
  await page.goto(`${HUB_PATH}/read`);
  await expect(page.locator('#lately')).toContainText('School letter, today');
  await expect(page.locator('#lately')).toContainText('not saved yet');
  await axe(page);
  await fits(page);
  // From Today as well: a reminder that stays for ever is one too many.
  await page.goto(HUB_PATH);
  await page.locator('#read-waiting').getByRole('button', { name: /^Discard/ }).click();
  await expect(page.locator('#read-waiting')).toHaveCount(0);
  await ctx.close();
});

test('nobody else sees it, and an address that is no longer kept says so', async ({ browser }) => {
  const { ctx, page } = await own(browser, reading!);
  const url = await toCheck(page, reading!.ai, letter(false), { files: photo });
  const other = await own(browser, reading!);
  await other.page.goto(url);
  await expect(other.page.locator('#read-title')).toHaveText('This reading is no longer kept');
  await expect(other.page.getByRole('link', { name: 'Read another with AI' })).toBeVisible();
  await axe(other.page);
  await other.page.goto(HUB_PATH);
  await expect(other.page.locator('#read-waiting')).toHaveCount(0);
  await other.ctx.close();
  await ctx.close();
});

test('what is chosen on the read page is there again after a reload', async ({ browser }) => {
  const { ctx, page } = await own(browser, reading!);
  await page.goto(`${HUB_PATH}/read`);
  await axe(page);
  await fits(page);
  await page.click('#read-form [type=submit]');
  await expect(page.locator('#read-form-says')).toHaveText('Choose a photo or a PDF first, or paste the text.');
  await page.setInputFiles('#read-files', [photo, pdfFile()]);
  await expect(page.locator('#read-form-says')).toBeHidden();
  await page.fill('#read-note', 'this is for Theo');
  await expect(page.locator('#read-files-chosen li')).toHaveCount(2);
  await page.waitForTimeout(300);
  await page.reload();
  await expect(page.locator('#read-files-chosen li')).toHaveCount(2);
  await expect(page.locator('#read-note')).toHaveValue('this is for Theo');
  const many = [];
  for (let i = 0; i < 7; i++) many.push(await photoOf(browser, `Page ${i}`, { name: `IMG_${i}.jpg`, width: 60, height: 80 }));
  await page.setInputFiles('#read-files', many);
  await page.click('#read-form [type=submit]');
  await expect(page.locator('#read-form-says')).toHaveText('6 files at most can be read at once. Take 3 out.');
  await expect(agentWindow(page)).toHaveCount(0);
  await ctx.close();
});

test('a long one that ended without an answer: only its first part', async ({ browser }) => {
  const { ai } = reading!;
  const { ctx, page } = await own(browser, reading!);
  await page.goto(`${HUB_PATH}/read`);
  await page.setInputFiles('#read-files', pdfFile());
  await page.click('#read-form [type=submit]');
  await expect(agentWindow(page)).toBeVisible();
  await expect(page.locator('#read-first')).toBeHidden();
  await review(page).getByRole('button', { name: /^(Cancel|Close|Do not send)/ }).first().click();
  await expect(page.locator('#read-first')).toHaveText('Read only the first part with AI');
  ai.answers(letter(false));
  await page.click('#read-first');
  await pressSend(page);
  await page.waitForURL(/\/read\?id=/);
  expect(ai.text()).toContain('Only the first part of it');
  await ctx.close();
});

test('a file of the library, from the hub and from its own page', async ({ browser }) => {
  const { ai, hub, tax } = reading!;
  const id = await uploadPicture(hub.admin, { name: 'Letter from school', colors: [[250, 250, 240], [180, 160, 130]] });
  await addTag(hub.admin, 'resources', id, tax.tags.to_file);
  ai.answers(letter(false));
  const { ctx, page } = await own(browser, reading!);
  await page.goto(HUB_PATH);
  const button = page.locator(`[data-read-library="${id}"]`).first();
  await expect(button).toHaveAccessibleName('Read with AI: Letter from school');
  await button.click();
  await pressSend(page);
  await page.waitForURL(/\/read\?id=/);
  await expect(page.locator('#read-large-1 img')).toHaveAttribute('src', new RegExp(`preview\\?id=${id}`));
  await page.setViewportSize({ width: 1280, height: 800 });
  await page.goto(`/resource?id=${id}`);
  await page.getByRole('button', { name: 'Read into the Family hub with AI' }).click();
  await pressSend(page);
  await page.waitForURL(/\/read\?id=/);
  await ctx.close();
});

test('what has the focus is never under the bar', async ({ browser }) => {
  const { ctx, page } = await own(browser, reading!, undefined, { viewport: { width: 1280, height: 600 } });
  await toCheck(page, reading!.ai, letter(false), { files: photo });
  await page.locator('#read-title').focus();
  const hidden: string[] = [];
  for (let i = 0; i < 60; i += 1) {
    await page.keyboard.press('Tab');
    const at = await page.evaluate(() => {
      const el = document.activeElement!;
      const bar = document.querySelector('.fh-read-bar')!;
      return { id: el.id || el.textContent!.trim().slice(0, 40), inside: Boolean(el.closest('.fh-read__main')) && !bar.contains(el), under: el.getBoundingClientRect().bottom > bar.getBoundingClientRect().top + 1, end: bar.contains(el) };
    });
    if (at.inside && at.under) hidden.push(at.id);
    if (at.end) break;
  }
  expect(hidden).toEqual([]);
  await ctx.close();
});

test('at 200 % zoom, and by the keyboard alone', async ({ browser }) => {
  // A phone in portrait at 200 % is 195 points wide.
  const { ctx, page } = await own(browser, reading!, undefined, { viewport: { width: 320, height: 420 } });
  await toCheck(page, reading!.ai, letter(), { files: photo });
  expect(await page.evaluate(() => document.documentElement.scrollWidth - document.documentElement.clientWidth)).toBeLessThanOrEqual(0);
  await page.locator('#read-go').focus();
  await page.keyboard.press('Enter');
  await page.keyboard.press('Tab');
  // What has the focus is not under the bar.
  const covered = () => page.evaluate(() => {
    const el = document.activeElement!.getBoundingClientRect();
    const at = document.querySelector('.fh-read-bar')!.getBoundingClientRect();
    return !document.activeElement!.closest('.fh-read-bar') && el.bottom > at.top + 1 && el.top < at.bottom;
  });
  expect(await covered()).toBe(false);
  await Promise.all([change(page), page.keyboard.press('Enter')]);
  await expect(page.locator('#read-save')).toHaveText('Save 3 entries');
  await page.keyboard.press('Shift+Tab');
  await expect.poll(covered).toBe(false);
  await ctx.close();
});

test('a model that reads only text, and a hub without AI', async ({ browser }) => {
  const { ai, hub } = reading!;
  const { ctx, page } = await own(browser, reading!);
  const url = await toCheck(page, ai, letter(false), { files: photo });
  try {
    await offerAI(hub, ai, 'text');
    await page.goto(HUB_PATH);
    await page.setInputFiles('#fh-capture-photos', photo);
    await expect(page.locator('#fh-capture-photos-chosen li')).toHaveCount(1);
    await expect(page.locator('#fh-capture-read')).toBeHidden();
    await expect(page.locator('.fh-read-way')).toHaveText('Read a letter or an e-mail with AI');
    await page.goto(`${HUB_PATH}/read`);
    await expect(page.locator('#read-files')).toHaveCount(0);
    await axe(page);
    await offerAI(hub, 'off');
    await page.goto(`${HUB_PATH}/read`);
    await expect(page.locator('#read-start')).toContainText('not possible here at the moment');
    await axe(page);
    // What was read before can be checked and saved all the same.
    await page.goto(url);
    await expect(page.locator('#read-save')).toHaveText('Save 2 entries');
    await expect(page.locator('#read-tell')).toHaveCount(0);
    await page.goto(HUB_PATH);
    await expect(page.locator('#fh-capture-read')).toHaveCount(0);
    await expect(page.locator('.fh-read-way')).toHaveCount(0);
    await expect(page.locator('#read-waiting')).toHaveCount(1);
  } finally {
    await offerAI(hub, ai);
  }
  await ctx.close();
});
