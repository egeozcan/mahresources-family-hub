/**
 * Two pictures for the README: the window in which the host shows what goes out, and the page on which it is checked what an
 * AI has read. Writes to $VISUAL_OUT, like shoot.spec.ts.
 */
import { test, expect } from '@playwright/test';
import * as path from 'path';
import { startReading, review, pressSend } from '../fixtures/ai';
import { HUB_PATH, letter, own, photoOf, seedFamily } from '../fixtures/letters';

const OUT = process.env.VISUAL_OUT;

test('what goes out, and what was read', async ({ browser }) => {
  if (!OUT) throw new Error('VISUAL_OUT must name an output directory');
  const reading = await startReading();
  test.skip(!reading, 'this host has no agent for plugins');
  try {
    await seedFamily(reading!);
    const { ctx, page } = await own(browser, reading!, undefined, { viewport: { width: 1280, height: 900 }, deviceScaleFactor: 1 });
    reading!.ai.answers(letter());
    await page.goto(`${HUB_PATH}/read`);
    await page.setInputFiles('#read-files', await photoOf(browser, 'Dear parents of class 1b'));
    await page.fill('#read-note', 'this is for Theo');
    await page.click('#read-form [type=submit]');
    await expect(review(page).getByRole('button', { name: 'Send' })).toBeVisible();
    await page.waitForTimeout(500);
    await page.screenshot({ path: path.join(OUT, 'read_send.png') });
    await pressSend(page);
    await page.waitForURL(/\/read\?id=\w+/);
    await expect(page.locator('#read-3')).toBeVisible();
    await page.locator('#read-title').scrollIntoViewIfNeeded();
    await page.evaluate(() => window.scrollTo(0, document.querySelector('#read')!.getBoundingClientRect().top + window.scrollY - 60));
    await page.waitForTimeout(500);
    await page.screenshot({ path: path.join(OUT, 'read_check.png') });
    await ctx.close();
  } finally {
    await reading!.stop();
  }
});
