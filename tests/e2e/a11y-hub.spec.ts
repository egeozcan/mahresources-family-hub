/**
 * Accessibility of the hub: axe with no serious or critical violations on the
 * hub and the upcoming page, under forced colors, and at a 390 px viewport with
 * no horizontal scroll. Also checks the status colors against their backgrounds.
 */
import { test, expect, Page, BrowserContext } from '@playwright/test';
import AxeBuilder from '@axe-core/playwright';
import { startHub, Hub } from '../fixtures/hub';
import { addDays, prepare, seedHousehold, seedTagged, signedIn, HUB_PATH, Seeded } from '../fixtures/hub-data';

let hub: Hub;
let seeded: Seeded | undefined;
let context: BrowserContext;
let page: Page;

test.describe.configure({ mode: 'serial' });

test.beforeAll(async ({ browser }) => {
  hub = await startHub();
  const tax = await prepare(hub);
  if (tax) {
    seeded = await seedHousehold(hub, tax);
    await seedTagged(hub, seeded);
    context = await signedIn(browser, hub, hub.admin);
    page = await context.newPage();
  }
});

test.afterAll(async () => {
  await context?.close();
  await hub?.stop();
});

test.beforeEach(() => {
  test.skip(!seeded, 'this binary lacks the host APIs the hub needs');
});

async function violations(p: Page) {
  const results = await new AxeBuilder({ page: p }).withTags(['wcag2a', 'wcag2aa', 'wcag21a', 'wcag21aa', 'wcag22aa']).analyze();
  return results.violations.filter((v) => v.impact === 'serious' || v.impact === 'critical');
}

function describeViolations(list: Awaited<ReturnType<typeof violations>>): string {
  return list.map((v) => `${v.id}: ${v.nodes.slice(0, 3).map((n) => n.target.join(' ')).join(' | ')}`).join('\n');
}

test('the hub has no serious or critical axe violations', async () => {
  await page.goto(HUB_PATH);
  await expect(page.locator('#browse')).toBeVisible();
  const found = await violations(page);
  expect(found, describeViolations(found)).toEqual([]);
});

test('the upcoming page has none either', async () => {
  await page.goto(`${HUB_PATH}/upcoming`);
  await expect(page.locator('#coming-up')).toBeVisible();
  const found = await violations(page);
  expect(found, describeViolations(found)).toEqual([]);
});

test('two things on one day of the month have room for a finger each', async () => {
  // The passport and the service of the car, whatever month that day is in.
  const day = addDays(seeded!.today, 20);
  await page.goto(`${HUB_PATH}?month=${day.slice(0, 7)}`);
  await expect(page.locator(`.fh-month [data-date="${day}"] a`)).toHaveCount(2);
  const found = await violations(page);
  expect(found, describeViolations(found)).toEqual([]);
});

test('the person-filtered hub has none, and the chosen chip says so', async () => {
  await page.goto(`${HUB_PATH}?person=${seeded!.ids.alex}`);
  const chosen = page.locator('nav[aria-label="Filter by person"] a[aria-current="true"]');
  await expect(chosen).toHaveCount(1);
  await expect(chosen).toContainText('(selected)');
  const found = await violations(page);
  expect(found, describeViolations(found)).toEqual([]);
});

test('under forced colors the hub stays readable and axe still passes', async () => {
  await page.emulateMedia({ forcedColors: 'active' });
  await page.goto(HUB_PATH);
  await expect(page.locator('#browse')).toBeVisible();
  const found = await violations(page);
  expect(found, describeViolations(found)).toEqual([]);
  // Badges keep a real border, so they do not depend on a background tint.
  const border = await page.locator('.fh-due').first().evaluate((el) => getComputedStyle(el).borderTopStyle);
  expect(border).toBe('solid');
  const width = await page.locator('.fh-due').first().evaluate((el) => parseFloat(getComputedStyle(el).borderTopWidth));
  expect(width).toBeGreaterThan(0);
  await page.emulateMedia({ forcedColors: 'none' });
});

test('at 390 px the hub reflows with no horizontal scroll', async () => {
  await page.setViewportSize({ width: 390, height: 844 });
  for (const path of [HUB_PATH, `${HUB_PATH}/upcoming`, `${HUB_PATH}?month=${seeded!.today.slice(0, 7)}`]) {
    await page.goto(path);
    await expect(page.locator('.fh-hub')).toBeVisible();
    const overflow = await page.evaluate(() => ({
      doc: document.documentElement.scrollWidth - document.documentElement.clientWidth,
      body: document.body.scrollWidth - document.body.clientWidth,
    }));
    expect(overflow.doc, `${path} document overflow`).toBeLessThanOrEqual(0);
    expect(overflow.body, `${path} body overflow`).toBeLessThanOrEqual(0);
    const found = await violations(page);
    expect(found, describeViolations(found)).toEqual([]);
  }
  await page.setViewportSize({ width: 1280, height: 720 });
});

/** Relative luminance contrast of two sRGB colors given as css rgb() strings. */
function contrast(a: string, b: string): number {
  const lum = (css: string) => {
    const [r, g, bl] = css.match(/[\d.]+/g)!.slice(0, 3).map(Number).map((v) => {
      const c = v / 255;
      return c <= 0.03928 ? c / 12.92 : Math.pow((c + 0.055) / 1.055, 2.4);
    });
    return 0.2126 * r + 0.7152 * g + 0.0722 * bl;
  };
  const [hi, lo] = [lum(a), lum(b)].sort((x, y) => y - x);
  return (hi + 0.05) / (lo + 0.05);
}

test('every due-badge state clears 4.5:1 against its own background', async () => {
  await page.goto(HUB_PATH);
  const states = await page.locator('.fh-due').evaluateAll((els) => {
    const seen: Record<string, { fg: string; bg: string }> = {};
    for (const el of els) {
      const key = [...el.classList].find((c) => c.startsWith('fh-due--'))!;
      const cs = getComputedStyle(el);
      seen[key] = { fg: cs.color, bg: cs.backgroundColor };
    }
    return seen;
  });
  expect(Object.keys(states)).toEqual(expect.arrayContaining(['fh-due--overdue', 'fh-due--soon']));
  for (const [state, { fg, bg }] of Object.entries(states)) {
    expect(contrast(fg, bg), `${state}: ${fg} on ${bg}`).toBeGreaterThanOrEqual(4.5);
  }
});
