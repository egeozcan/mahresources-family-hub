/**
 * A school letter as an AI answers it, the photo of it, and the way to the check page: for the specs of what is read with
 * AI. The days are counted from today, since what is past is not ticked.
 */
import { expect, type Browser, type BrowserContext, type Page } from '@playwright/test';
import { FakeAI, pressSend, reader, Reading } from './ai';
import type { Client } from './hub';
import { addDays, isoDay, weekdayOf } from './hub-data';
import { createGroup } from './seed';

export const HUB_PATH = '/plugins/family-hub';
export const PHONE = { viewport: { width: 390, height: 844 }, hasTouch: true, isMobile: true };
export const day = (n: number) => addDays(isoDay(new Date()), n);

/** Theo and his family, with the parents' evening that is in the letter as well. */
export async function seedFamily({ hub, tax }: Reading) {
  const person = (name: string, role: string) => createGroup(hub.admin, { name, categoryId: tax.groups.person, meta: { role } });
  const ids = { mira: await person('Mira Example', 'parent'), jonas: await person('Jonas Example', 'partner'), theo: await person('Theo Example', 'child'), lena: await person('Lena Example', 'child') };
  const evening = await createGroup(hub.admin, { name: 'Parents’ evening 1b', categoryId: tax.groups.event, ownerId: ids.theo, meta: { kind: 'other', date: day(20), time: '19:00' } });
  return { ...ids, evening };
}

/** Two entries that are sure, and with `asks` one that is not: its weekday and its date do not go together. */
export function letter(asks = true) {
  return {
    letter: 'School letter', letter_date: day(-1), entries: [
      { n: 1, kind: 'event', title: 'Trip to the museum', date: day(16), day_from: 'full', weekday: weekdayOf(day(16)), time: '08:00', time_to: '15:30', location: 'Example Museum', about: ['Theo'], bring: ['rain jacket', 'lunch box'], quote: 'We go to the museum. We meet at 8.', files: [1] },
      { n: 2, kind: 'todo', title: 'Hand in the form', date: day(14), day_from: 'full', weekday: weekdayOf(day(14)), about: ['Theo'], quote: 'Please return the form.', files: [1] },
      ...(asks ? [{ n: 3, kind: 'event', title: 'Sports day', date: day(24), day_from: 'full', weekday: weekdayOf(day(25)), time: '09:00', about: ['Theo'], quote: 'Sports day in the stadium, 9 am.', files: [1] }] : []),
    ],
  };
}

/** A photo of a page of paper, as large as asked for. */
export async function photoOf(browser: Browser, title: string, { name = 'IMG_1.jpg', width = 600, height = 800 } = {}) {
  const page = await browser.newPage({ viewport: { width, height } });
  await page.setContent(`<body style="margin:0;background:#b9a58a"><div style="background:#fdfcf7;margin:${width / 20}px;padding:${width / 15}px;height:80vh;font:${width / 30}px/1.5 serif"><p style="text-align:right">Example Primary School</p><h2>${title}</h2><p>We go to the museum. We meet at 8.</p><p>Please bring: rain jacket, lunch box.</p><p>Please return the form.</p><p>Sports day in the stadium, 9 am.</p></div></body>`);
  const buffer = await page.screenshot({ type: 'jpeg', quality: 80 });
  await page.close();
  return { name, mimeType: 'image/jpeg', buffer };
}

/** The smallest PDF that a browser opens. */
export const pdfFile = (name = 'letter.pdf') => ({
  name, mimeType: 'application/pdf',
  buffer: Buffer.from('%PDF-1.4\n1 0 obj<</Type/Catalog/Pages 2 0 R>>endobj\n2 0 obj<</Type/Pages/Kids[3 0 R]/Count 1>>endobj\n3 0 obj<</Type/Page/Parent 2 0 R/MediaBox[0 0 200 200]>>endobj\ntrailer<</Root 1 0 R>>\n%%EOF\n'),
});

/** A page of an account of its own; as a phone, unless other options are given. */
export async function own(browser: Browser, reading: Reading, client?: Client, options: Parameters<Browser['newContext']>[0] = PHONE): Promise<{ ctx: BrowserContext; page: Page; client: Client }> {
  const account = client ?? await reader(reading.hub);
  const ctx = await browser.newContext({ baseURL: reading.hub.baseURL, storageState: await account.ctx.storageState(), ...options });
  return { ctx, page: await ctx.newPage(), client: account };
}

type Files = Parameters<Page['setInputFiles']>[1];

/** Has something read from the read page, and stands on the check page with the answer. */
export async function toCheck(page: Page, ai: FakeAI, answer: unknown, given: { files?: Files; text?: string; note?: string }): Promise<string> {
  ai.answers(answer);
  await page.goto(`${HUB_PATH}/read`);
  if (given.files) await page.setInputFiles('#read-files', given.files);
  if (given.text) await page.fill('#read-text', given.text);
  if (given.note) await page.fill('#read-note', given.note);
  await page.click('#read-form [type=submit]');
  await pressSend(page);
  await page.waitForURL(/\/read\?id=\w+/);
  await expect(page.locator('#read')).toBeVisible();
  return page.url();
}
