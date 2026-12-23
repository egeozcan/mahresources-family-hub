/**
 * Share pages. A shared Recipe, Itinerary, House Manual, Memory and Checklist
 * renders its CustomHeader publicly, styled by custom_header_css, and leaks
 * nothing private: no owner name, tags, group names, edit controls or plugin
 * markup. A Gift Idea is not template-styled. Run again with the plugin
 * disabled: the header and its styling come from the stored templates, so they
 * must not depend on the plugin VM.
 */
import { test, expect } from '@playwright/test';
import { startHub, enablePlugin, runSetup, pluginStatus, hostSupportsPlugin, Hub, PLUGIN_NAME } from '../fixtures/hub';
import { createGroup } from '../fixtures/seed';
import { pageFor } from '../fixtures/pages';
import { createNoteFull, shareNote, createTag, addDays, spoken } from '../fixtures/tpl';

const OWNER = 'Quentin Ownername';
const GROUP = 'Hidden Groupname Club';
const TAG = 'secret-tagname-zeta';

interface Case {
  type: string;
  key: string;
  meta: Record<string, unknown>;
  startDate?: string;
  endDate?: string;
  shows: string[];
}

const CASES: Case[] = [
  { type: 'Recipe', key: 'recipe', meta: { servings: 4, prep_minutes: 15, cook_minutes: 30, course: 'dessert', rating: 4 }, shows: ['Servings', '4', 'Dessert', '4/5', '15m', '30m'] },
  { type: 'Itinerary', key: 'itinerary', meta: { destination: 'Porto' }, startDate: `${addDays(30)}T00:00`, endDate: `${addDays(36)}T00:00`, shows: ['Destination', 'Porto', addDays(30), addDays(36)] },
  { type: 'House Manual', key: 'house_manual', meta: { topic: 'heating' }, shows: ['Topic', 'Heating'] },
  { type: 'Memory', key: 'memory', meta: { date: '2019-08-17', place: 'Lakeside' }, shows: ['Date', '2019-08-17', 'Place', 'Lakeside'] },
  { type: 'Checklist', key: 'checklist', meta: { purpose: 'packing' }, shows: ['Purpose', 'Packing'] },
];

let hub: Hub;
let supported = false;
const tokens: Record<string, string> = {};
let giftToken = '';
let recipe = 0;

test.describe.configure({ mode: 'serial' });

test.beforeAll(async () => {
  hub = await startHub();
  await enablePlugin(hub);
  supported = await hostSupportsPlugin(hub);
  if (!supported) return;
  const setup = await runSetup(hub.admin);
  if (setup.status !== 200 || !setup.body.ok) throw new Error(`setup failed: ${JSON.stringify(setup.body).slice(0, 800)}`);
  const tax = (await pluginStatus(hub.admin)).taxonomy;
  const owner = await createGroup(hub.admin, { name: OWNER, categoryId: tax.groups.person, meta: { birthday: '1985-05-05', role: 'parent', health: { allergies: 'Peanuts' } } });
  const club = await createGroup(hub.admin, { name: GROUP, categoryId: tax.groups.institution, meta: { kind: 'other' } });
  const tag = await createTag(hub.admin, TAG);
  for (const c of CASES) {
    const id = await createNoteFull(hub.admin, {
      name: `Shared ${c.type}`, noteTypeId: tax.notes[c.key], meta: c.meta, ownerId: owner, groups: [club], tags: [tag],
      description: `Body of the shared ${c.type}.${c.key === 'recipe' ? '\n\n## Ingredients\n\n- 3 EL Erdnussbutter' : ''}`, startDate: c.startDate, endDate: c.endDate,
    });
    tokens[c.key] = await shareNote(hub.admin, id);
    if (c.key === 'recipe') recipe = id;
  }
  const gift = await createNoteFull(hub.admin, {
    name: 'Shared Gift Idea', noteTypeId: tax.notes.gift_idea, meta: { occasion: 'birthday', price: 25, status: 'idea' },
    ownerId: owner, groups: [club], tags: [tag], description: 'A plain gift idea.',
  });
  giftToken = await shareNote(hub.admin, gift);
});

test.afterAll(async () => {
  await hub?.stop();
});

test.beforeEach(() => {
  test.skip(!supported, 'this binary lacks the host APIs');
});

async function openShare(page: import('@playwright/test').Page, token: string): Promise<string> {
  const res = await page.goto(`${hub.shareURL}/s/${token}`, { waitUntil: 'load' });
  expect(res?.status()).toBe(200);
  await page.waitForTimeout(400);
  return page.content();
}

function privacyChecks(fullHtml: string, text: string, label: string): void {
  // The stylesheet carries a version marker comment; the markup must carry nothing.
  const html = fullHtml.replace(/<style[\s\S]*?<\/style>/g, '');
  for (const secret of [OWNER, 'Quentin', GROUP, TAG, 'Family hub', 'family-hub']) {
    expect(text, `${label}: ${secret} in text`).not.toContain(secret);
    expect(html, `${label}: ${secret} in html`).not.toContain(secret);
  }
  expect(html, `${label}: plugin markup`).not.toMatch(/fh-due|plugin:family-hub|data-fh-due|meta-shortcode|data-editable="true"/);
}

for (const pass of ['enabled', 'disabled'] as const) {
  test.describe(`plugin ${pass}`, () => {
    test.beforeAll(async () => {
      if (!supported || pass === 'enabled') return;
      const res = await hub.admin.postForm('/v1/plugin/disable', { name: PLUGIN_NAME });
      expect(res.ok(), await res.text()).toBe(true);
    });

    for (const c of CASES) {
      test(`${c.type} share page is styled and public-safe (${pass})`, async ({ page }) => {
        const html = await openShare(page, tokens[c.key]);
        const text = await page.locator('body').innerText();
        // The note's own content is there.
        expect(text).toContain(`Shared ${c.type}`);
        // The header facts are.
        for (const s of c.shows) expect(text, `${c.type} shows ${s}`).toContain(spoken(s));
        // Styled by custom_header_css: the card has its accent stripe.
        const card = page.locator('.fh-share.fh-card, .fh-share .fh-card').first();
        await expect(card).toBeVisible();
        const style = await card.evaluate((el) => {
          const cs = getComputedStyle(el);
          return { stripe: cs.borderLeftWidth, radius: cs.borderTopLeftRadius };
        });
        expect(style.stripe).toBe('4px');
        expect(style.radius).not.toBe('0px');
        // No edit controls, no private data, no plugin markup.
        await expect(page.locator('input, textarea, select, [contenteditable="true"]')).toHaveCount(0);
        await expect(page.locator('.fh-share a')).toHaveCount(0);
        privacyChecks(html, text, c.type);
        expect(html, 'whose allergy').not.toMatch(/Peanuts|allerg|guarantee/i);
      });
    }

    if (pass === 'enabled') {
      test('the same recipe, for somebody who is signed in, names the allergy', async ({ browser }) => {
        const { ctx, page } = await pageFor(browser, hub);
        await page.goto(`/note?id=${recipe}`);
        await expect(page.locator('.fh-share .fh-allergy')).toHaveText('Allergy, Peanuts: Quentin');
        await ctx.close();
      });
    }

    test(`a Gift Idea share page is not template-styled (${pass})`, async ({ page }) => {
      const html = await openShare(page, giftToken);
      await expect(page.locator('.fh-card, .fh-share, .fh-facts')).toHaveCount(0);
      expect(html).not.toContain('family-hub:css');
      expect(await page.locator('body').innerText()).toContain('A plain gift idea.');
    });
  });
}
