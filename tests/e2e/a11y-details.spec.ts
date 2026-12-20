/**
 * Accessibility of the generated templates: axe on a detail page and a list
 * page (no serious or critical violations), the computed contrast of every due
 * state and status pill against its actual background (at least 4.5:1, because
 * axe may not resolve custom-property backgrounds), forced-colors borders, and
 * reflow of a detail page at 390 px.
 */
import { test, expect, Page } from '@playwright/test';
import AxeBuilder from '@axe-core/playwright';
import { startHub, enablePlugin, runSetup, pluginStatus, hostSupportsPlugin, Hub } from '../fixtures/hub';
import { createGroup } from '../fixtures/seed';
import { createNoteFull, addDays } from '../fixtures/tpl';
import { pageFor, open } from '../fixtures/pages';

let hub: Hub;
let supported = false;
let tax: any;
let page: Page;
const ids: Record<string, number> = {};

test.beforeAll(async ({ browser }) => {
  hub = await startHub();
  await enablePlugin(hub);
  supported = await hostSupportsPlugin(hub);
  if (!supported) return;
  const setup = await runSetup(hub.admin);
  if (setup.status !== 200 || !setup.body.ok) throw new Error(`setup failed: ${JSON.stringify(setup.body).slice(0, 800)}`);
  tax = (await pluginStatus(hub.admin)).taxonomy;
  page = (await pageFor(browser, hub)).page;
  const contract = (name: string, meta: Record<string, unknown>) =>
    createGroup(hub.admin, { name, categoryId: tax.groups.contract, meta: { kind: 'insurance', provider: 'Example Mutual', cost: 30, billing: 'monthly', ...meta } });
  ids.main = await contract('Contents Insurance', { status: 'active', cancel_by: addDays(26), renews_on: addDays(90), auto_renews: true });
  ids.overdue = await contract('Old Phone Plan', { status: 'active', cancel_by: addDays(-4) });
  ids.today = await contract('Streaming Plan', { status: 'cancelled', cancel_by: addDays(0) });
  ids.ok = await contract('Gym Membership', { status: 'ended', cancel_by: addDays(300) });
  ids.person = await createGroup(hub.admin, { name: 'Alex Example', categoryId: tax.groups.person, meta: { birthday: '1990-03-04', role: 'parent' } });
  ids.recipe = await createNoteFull(hub.admin, { name: 'Soup', noteTypeId: tax.notes.recipe, meta: { servings: 4, course: 'main', rating: 4 } });
});

test.afterAll(async () => {
  await hub?.stop();
});

test.beforeEach(() => {
  test.skip(!supported, 'this binary lacks the host APIs');
});

/**
 * Runs axe and fails on serious or critical violations. `skipRules` names host
 * rules the plugin cannot fix (the list page's filter sidebar has an unnamed
 * multi-select of its own).
 */
async function axeSerious(p: Page, label: string, skipRules: string[] = []): Promise<void> {
  // Deferred [lazy] blocks show a transient "Loading..." line; test the settled page.
  const lazy = p.locator('lazy-shortcode:visible');
  if (await lazy.count()) {
    await lazy.last().scrollIntoViewIfNeeded();
    await expect(p.locator('.deferred-loading:visible')).toHaveCount(0, { timeout: 15_000 });
  }
  const results = await new AxeBuilder({ page: p })
    .withTags(['wcag2a', 'wcag2aa', 'wcag21a', 'wcag21aa', 'wcag22aa'])
    .disableRules(skipRules)
    .analyze();
  const bad = results.violations.filter((v) => v.impact === 'serious' || v.impact === 'critical');
  const report = bad.map((v) => `${v.id} (${v.impact}): ${v.nodes.map((n) => n.target.join(' ')).slice(0, 4).join(' | ')}`);
  expect(report, `${label}\n${report.join('\n')}`).toEqual([]);
}

test('axe: a contract detail page', async () => {
  await open(page, `/group?id=${ids.main}`);
  await expect(page.locator('.fh-due')).toBeVisible();
  await axeSerious(page, 'contract detail');
});

test('axe: a person detail page', async () => {
  await open(page, `/group?id=${ids.person}`);
  await expect(page.locator('.fh-card').first()).toBeVisible();
  await axeSerious(page, 'person detail');
});

test('axe: a recipe detail page (public header and private sidebar)', async () => {
  await open(page, `/note?id=${ids.recipe}`);
  await expect(page.locator('.fh-share')).toBeVisible();
  await axeSerious(page, 'recipe detail');
});

test('axe: a filtered contract list page', async () => {
  await open(page, `/groups?Categories=${tax.groups.contract}`);
  await expect(page.locator('.fh-card').first()).toBeVisible();
  await axeSerious(page, 'contract list', ['select-name']);
});

// --- contrast -----------------------------------------------------------------

/** Relative luminance and contrast of two CSS rgb() strings. */
function parse(rgb: string): [number, number, number, number] {
  const m = rgb.match(/rgba?\(([^)]+)\)/);
  if (!m) throw new Error(`not a color: ${rgb}`);
  const p = m[1].split(/[ ,/]+/).filter(Boolean).map(Number);
  return [p[0], p[1], p[2], p.length > 3 ? p[3] : 1];
}
function lum([r, g, b]: number[]): number {
  const f = (c: number) => {
    const s = c / 255;
    return s <= 0.03928 ? s / 12.92 : Math.pow((s + 0.055) / 1.055, 2.4);
  };
  return 0.2126 * f(r) + 0.7152 * f(g) + 0.0722 * f(b);
}
function contrast(a: number[], b: number[]): number {
  const [hi, lo] = [lum(a), lum(b)].sort((x, y) => y - x);
  return (hi + 0.05) / (lo + 0.05);
}

/** The text color of an element, and the first opaque background walking up from it. */
async function colors(p: Page, selector: string): Promise<{ fg: string; bg: string }> {
  return p.locator(selector).first().evaluate((el) => {
    const fg = getComputedStyle(el).color;
    let node: Element | null = el;
    let bg = 'rgb(255, 255, 255)';
    while (node) {
      const c = getComputedStyle(node).backgroundColor;
      const m = c.match(/rgba?\(([^)]+)\)/);
      if (m) {
        const parts = m[1].split(/[ ,/]+/).filter(Boolean).map(Number);
        const alpha = parts.length > 3 ? parts[3] : 1;
        if (alpha > 0.99) {
          bg = c;
          break;
        }
      }
      node = node.parentElement;
    }
    return { fg, bg };
  });
}

test('the due states and the status pills meet 4.5:1 on their real backgrounds', async () => {
  const cases: Array<{ path: string; selector: string; label: string }> = [
    { path: `/group?id=${ids.main}`, selector: '.fh-due[data-fh-due="soon"]', label: 'due soon' },
    { path: `/group?id=${ids.overdue}`, selector: '.fh-due[data-fh-due="overdue"]', label: 'due overdue' },
    { path: `/group?id=${ids.today}`, selector: '.fh-due[data-fh-due="today"]', label: 'due today' },
    { path: `/group?id=${ids.ok}`, selector: '.fh-due[data-fh-due="ok"]', label: 'due ok' },
  ];
  for (const c of cases) {
    await open(page, c.path);
    const { fg, bg } = await colors(page, c.selector);
    const ratio = contrast(parse(fg), parse(bg));
    expect(ratio, `${c.label}: ${fg} on ${bg} = ${ratio.toFixed(2)}`).toBeGreaterThanOrEqual(4.5);
  }
  // Status pills on cards: every color class, read from the contract list.
  await open(page, `/groups?Categories=${tax.groups.contract}`);
  for (const klass of ['ok', 'warn', 'neutral']) {
    const { fg, bg } = await colors(page, `.fh-pill--${klass}`);
    const ratio = contrast(parse(fg), parse(bg));
    expect(ratio, `pill ${klass}: ${fg} on ${bg} = ${ratio.toFixed(2)}`).toBeGreaterThanOrEqual(4.5);
  }
});

test('every pill and badge color pair in the stylesheet meets 4.5:1', async () => {
  // The remaining classes (bad, info) have no seeded card; render each on a probe.
  await open(page, `/group?id=${ids.main}`);
  const ratios = await page.evaluate(() => {
    const out: Record<string, { fg: string; bg: string }> = {};
    for (const cls of ['fh-pill--ok', 'fh-pill--warn', 'fh-pill--bad', 'fh-pill--info', 'fh-pill--neutral', 'fh-due--ok', 'fh-due--soon', 'fh-due--overdue', 'fh-due--none', 'fh-notice--warn', 'fh-crumb a']) {
      const probe = document.createElement('span');
      const [base] = cls.split(' ');
      probe.className = cls.startsWith('fh-pill') ? `fh-pill ${cls}` : cls.startsWith('fh-due') ? `fh-due ${cls}` : base;
      probe.textContent = 'x';
      const host = document.querySelector('.fh-card') ?? document.body;
      host.appendChild(probe);
      const cs = getComputedStyle(probe);
      out[cls] = { fg: cs.color, bg: cs.backgroundColor };
      probe.remove();
    }
    return out;
  });
  for (const [cls, { fg, bg }] of Object.entries(ratios)) {
    const alpha = parse(bg)[3];
    const effective = alpha < 0.99 ? 'rgb(255, 255, 255)' : bg;
    const ratio = contrast(parse(fg), parse(effective));
    expect(ratio, `${cls}: ${fg} on ${effective} = ${ratio.toFixed(2)}`).toBeGreaterThanOrEqual(4.5);
  }
});

test('forced-colors: badges and cards keep real borders', async ({ browser }) => {
  const { ctx, page: p } = await pageFor(browser, hub);
  await p.emulateMedia({ forcedColors: 'active' });
  await open(p, `/group?id=${ids.main}`);
  const border = await p.locator('.fh-due').first().evaluate((el) => getComputedStyle(el).borderTopWidth);
  expect(border).toBe('1px');
  await ctx.close();
});

// --- reflow -------------------------------------------------------------------

test('a detail page reflows at 390 px without horizontal scrolling', async ({ browser }) => {
  const { ctx, page: p } = await pageFor(browser, hub);
  await p.setViewportSize({ width: 390, height: 844 });
  for (const path of [`/group?id=${ids.main}`, `/group?id=${ids.person}`, `/note?id=${ids.recipe}`]) {
    await open(p, path);
    const overflow = await p.evaluate(() => document.documentElement.scrollWidth - document.documentElement.clientWidth);
    expect(overflow, `${path} overflows by ${overflow}px`).toBeLessThanOrEqual(0);
    const wide = await p.locator('.fh-card').first().evaluate((el) => el.getBoundingClientRect().right);
    expect(wide).toBeLessThanOrEqual(390);
  }
  await axeSerious(p, 'contract detail at 390px');
  await ctx.close();
});
