/**
 * Who belongs to whom, as Mira says it (docs/personas/mira.md): questions answered with a tap,
 * a line typed at the school gate, and a panel for what is wrong. The household begins with
 * nobody's Role said, and each test goes on where the last one stopped.
 */
import { test, expect, Page, BrowserContext, Locator } from '@playwright/test';
import AxeBuilder from '@axe-core/playwright';
import { startHub, Hub, Client, api } from '../fixtures/hub';
import { prepare, signedIn, HUB_PATH, Tax } from '../fixtures/hub-data';
import { createGroup } from '../fixtures/seed';

const PEOPLE = `${HUB_PATH}/people`;

let hub: Hub;
let tax: Tax | undefined;
let context: BrowserContext;
let page: Page;
// An older mahresources has no way to tell a plugin about relations: the last tests are for it.
let tells = false;
const ids: Record<string, number> = {};

test.describe.configure({ mode: 'serial' });

const person = async (client: Client, name: string, meta: Record<string, unknown> = {}) => (ids[name.toLowerCase()] = await createGroup(client, { name: `${name} Example`, categoryId: tax!.groups.person, meta }));

test.beforeAll(async ({ browser }) => {
  hub = await startHub();
  tax = await prepare(hub);
  if (!tax) return;
  await person(hub.admin, 'Mira', { birthday: '1985-03-12' });
  await person(hub.admin, 'Jonas', { birthday: '1983-08-30' });
  await person(hub.admin, 'Lena', { birthday: '2015-01-09' });
  await person(hub.admin, 'Theo', { birthday: '2020-05-03' });
  await person(hub.admin, 'Helga', { birthday: '1954-02-02' });
  await person(hub.admin, 'Paul', { birthday: '2019-06-21' });
  context = await signedIn(browser, hub, hub.editor);
  page = await context.newPage();
  await page.setViewportSize({ width: 390, height: 844 });
  await page.goto(PEOPLE);
  tells = (await page.getByText('This mahresources cannot tell the hub yet').count()) === 0;
});

test.afterAll(async () => {
  await context?.close();
  await hub?.stop();
});

const status = () => page.locator('#fh-status');
const toast = () => page.locator('#fh-toast');
const question = () => page.locator('.fh-question');
const answer = (name: string) => question().getByRole('button', { name, exact: true }).click();
const row = (name: string) => page.locator(`[data-key="person:${ids[name.toLowerCase()]}"]`);
const box = () => page.getByLabel('What do you want to remember?');
const panel = () => page.locator('.fh-pop[open]');
const openPanel = (name: string) => row(name).getByRole('link', { name: `${name} Example` }).click();
const role = async (name: string) => (await (await hub.admin.get('/v1/group', { id: ids[name.toLowerCase()] })).json()).Meta?.role;
// What a row says, as it is read out: "Partner Jonas · Children Lena, Theo".
const ties = (where: Locator) => where.locator('.fh-kin li');
const violations = async () => {
  // From the top, or the host's sticky bar covers half of a link.
  await page.evaluate(() => scrollTo(0, 0));
  const found = await new AxeBuilder({ page }).withTags(['wcag2a', 'wcag2aa', 'wcag21a', 'wcag21aa', 'wcag22aa']).include('.fh-hub').analyze();
  return found.violations.map((v) => `${v.id}: ${v.nodes.slice(0, 3).map((n) => n.target.join(' ')).join(' | ')}`);
};
const type = async (text: string) => {
  await box().fill(text);
  await expect(page.locator('#fh-capture-says')).not.toBeEmpty();
};

test.describe('on a mahresources that can tell', () => {
  test.beforeEach(() => {
    test.skip(!tax || !tells, 'this binary cannot tell a plugin about relations');
  });

  test('the first question is who lives here, and everybody else waits behind a heading', async () => {
    await expect(question()).toContainText('Who lives here?');
    await expect(page.locator('#others')).toContainText('Everybody');
    await expect(row('Mira')).toBeHidden();
    const grown = page.getByRole('group', { name: 'Grown-ups' });
    const young = page.getByRole('group', { name: 'Sons and daughters, of any age' });
    // A child of six is no grown-up, and nobody's daughter is 72.
    await expect(grown.getByRole('checkbox')).toHaveCount(3);
    await expect(young.getByRole('checkbox')).toHaveCount(3);
    for (const name of ['Mira', 'Jonas']) await grown.getByLabel(name).check();
    for (const name of ['Lena', 'Theo']) await young.getByLabel(name).check();
    await answer('Save');
    await expect(status()).toContainText('Jonas, Lena, Mira and Theo live here.');
    expect([await role('Mira'), await role('Theo'), await role('Helga'), await role('Paul')]).toEqual(['parent', 'child', 'other', 'other']);
  });

  test('three taps tie the family together, and the focus goes from question to question', async () => {
    await expect(question()).toContainText('Who are the parents of Lena and Theo?');
    await expect(page.locator('#kin-question-text')).toBeFocused();
    // The next question stands in the same place: a double tap does not answer that as well.
    const held = page.evaluate(() => new Promise((done) => {
      const seen = new MutationObserver(() => {
        if (!document.querySelector('.fh-question')?.textContent?.includes('a couple?')) return;
        seen.disconnect();
        setTimeout(() => done([...document.querySelectorAll<HTMLButtonElement>('.fh-question button')].every((button) => button.disabled)), 100);
      });
      seen.observe(document.querySelector('.fh-hub')!, { childList: true, subtree: true });
    }));
    await answer('Jonas and Mira');
    await expect(question()).toContainText('Are Jonas and Mira a couple?');
    expect(await held, 'no tap counts right after it').toBe(true);
    await expect(page.locator('#kin-question-text')).toBeFocused();
    // Its buttons were at the top edge: what is asked next is in sight all the same.
    await expect(question().getByRole('button', { name: 'Yes', exact: true })).toBeEnabled();
    await question().getByRole('button', { name: 'Yes', exact: true }).evaluate((button) => scrollBy(0, button.getBoundingClientRect().top - 50));
    expect(await page.locator('#kin-question-text').evaluate((el) => el.getBoundingClientRect().bottom)).toBeLessThan(60);
    // Playwright would scroll before it clicks.
    await question().getByRole('button', { name: 'Yes', exact: true }).evaluate((button: HTMLElement) => button.click());
    await expect(question()).toContainText('Who is Helga?');
    await expect.poll(() => page.locator('#kin-question-text').evaluate((el) => el.getBoundingClientRect().top)).toBeGreaterThan(60);
    await answer("Mira's parent");
    await expect(status()).toContainText("Helga is Mira's parent now. Helga counts as a grandparent now. Mother or father?");
    // From the keyboard, the message leads on to the next question.
    await toast().getByRole('button', { name: 'Mother' }).focus();
    await page.keyboard.press('Enter');
    await expect(status()).toContainText("Helga is Mira's mother now.");
    await expect(question()).toContainText('Who is Paul?');
    await expect(page.locator('#kin-question-text')).toBeFocused();
    await expect(ties(row('Mira'))).toHaveText(['Partner Jonas', 'Mother Helga', 'Children Lena, Theo']);
    // Nobody has said that they are brother and sister.
    await expect(ties(row('Theo'))).toHaveText(['Parents Jonas, Mira', 'Sibling Lena']);
    expect(await role('Helga')).toBe('grandparent');
    await expect(page.locator('#family')).toContainText('Helga Example');
  });

  test('Undo takes an answer back, and the question is there again', async () => {
    await answer('A friend');
    await expect(status()).toHaveText('Paul is a friend and does not live here.');
    await expect(question()).toContainText('Whose friend is Paul?');
    await toast().getByRole('button', { name: 'Undo' }).click();
    await expect(question()).toContainText('Who is Paul?');
    expect(await role('Paul')).toBe('other');
    await answer("Don't ask: Who is Paul?");
    await expect(question()).toHaveCount(0);
    await toast().getByRole('button', { name: 'Undo' }).click();
    await expect(question()).toContainText('Who is Paul?');
  });

  test('"Something else…" opens the panel, and there who it is comes next', async () => {
    await answer('A friend');
    await expect(question()).toContainText('Whose friend is Paul?');
    await question().getByRole('link', { name: 'Somebody else…' }).click();
    await expect(panel().getByLabel("Paul's relation")).toHaveValue('friend');
    await expect(panel().getByLabel('is who')).toBeFocused();
    await panel().getByLabel('is who').selectOption({ label: 'Theo' });
    await panel().getByRole('button', { name: 'Add', exact: true }).click();
    await expect(status()).toContainText("Theo is Paul's friend now.");
    await expect(ties(row('Theo'))).toHaveText(['Parents Jonas, Mira', 'Sibling Lena', 'Friend Paul']);
    await expect(question()).toHaveCount(0);
  });

  test('a line says it as well, also of somebody new, and Undo takes the person along', async () => {
    await page.goto(HUB_PATH);
    await type("Yara is Lena and Theo's babysitter");
    await expect(page.locator('#fh-capture-says')).toHaveText("Yara is Lena and Theo's babysitter. Adds Yara as a new person.");
    await expect(page.locator('#fh-capture-ask')).toContainText('Not a person?');
    await page.keyboard.press('Enter');
    await expect(status()).toContainText("Yara is Lena and Theo's babysitter now. Yara is new in the hub.");
    await toast().getByRole('button', { name: 'Undo' }).click();
    await expect(status()).toContainText('Undone.');
    // The line is back in the box, to be put right.
    await expect(box()).toHaveValue("Yara is Lena and Theo's babysitter");
    await box().fill('');
    await page.goto(PEOPLE);
    await expect(page.locator('#fh-live')).not.toContainText('Yara');
  });

  test('several lines at once bring in people and use them', async () => {
    const said = await hub.editor.postJSON(api('api/do'), { op: 'capture', text: "Yara is Lena and Theo's babysitter\nSandra is Paul's mum\nTom is Sandra's husband" });
    expect(said.ok(), await said.text()).toBeTruthy();
    const first = await said.json();
    await page.goto(PEOPLE);
    await expect(page.locator('#people-others')).toContainText('Looks after Lena, Theo');
    await expect(page.locator('#people-others')).toContainText('Mother Sandra');
    const back = await hub.editor.postJSON(api('api/do'), first.undo);
    expect((await back.json()).message).toBe('Undone.');
    await page.goto(PEOPLE);
    await expect(page.locator('#fh-live')).not.toContainText(/Sandra|Yara|Tom/);
    expect((await hub.editor.postJSON(api('api/do'), { op: 'capture', text: "Yara is Lena and Theo's babysitter\nKarl and Ute are Jonas's parents\nSandra is Paul's mum" })).ok()).toBeTruthy();
    await page.goto(PEOPLE);
    for (const name of ['Yara', 'Karl', 'Ute', 'Sandra']) ids[name.toLowerCase()] = Number((await page.locator('li.fh-person', { has: page.getByRole('link', { name, exact: true }) }).getAttribute('data-key'))!.split(':')[1]);
    await expect(ties(row('Jonas'))).toHaveText(['Partner Mira', 'Parents Karl, Ute', 'Children Lena, Theo']);
  });

  test('a line that says something else stays what it was, and one tap keeps it as a note', async () => {
    await type("Theo is at Paul's");
    await expect(page.locator('#fh-capture-says')).not.toContainText('friend');
    await type("Theo is Paul's best friend");
    await expect(page.locator('#fh-capture-says')).toHaveText("Theo is Paul's best friend.");
    await page.locator('#fh-capture-ask').getByRole('button', { name: 'Keep it as a note' }).click();
    await expect(page.locator('#fh-capture-says')).toContainText('Note');
    await box().fill('');
  });

  test('the panel takes away what its line says, and brings it back', async () => {
    await page.goto(PEOPLE);
    await openPanel('Theo');
    await expect(panel().locator('.fh-ties li')).toHaveCount(4);
    await expect(panel()).toContainText('Worked out from these: sibling Lena, grandparents Helga, Karl and Ute.');
    await panel().getByRole('button', { name: "Remove: Theo's friend Paul" }).click();
    await expect(status()).toContainText("Paul is not Theo's friend any more.");
    await expect(ties(row('Theo'))).toHaveText(['Parents Jonas, Mira', 'Sibling Lena', 'Babysitter Yara']);
    await expect(row('Theo').locator('.fh-pop > summary')).toBeFocused();
    await toast().getByRole('button', { name: 'Undo' }).click();
    await expect(ties(row('Theo'))).toHaveText(['Parents Jonas, Mira', 'Sibling Lena', 'Friend Paul', 'Babysitter Yara']);
  });

  test('somebody new is added in the panel with nothing but the keyboard', async () => {
    await page.goto(PEOPLE);
    await row('Lena').locator('.fh-pop > summary').focus();
    await page.keyboard.press('Enter');
    await expect(panel().getByLabel('called')).toBeHidden();
    await panel().getByLabel('is who').focus();
    await panel().getByLabel('is who').selectOption('new');
    await page.keyboard.press('Tab');
    await expect(panel().getByLabel('called')).toBeFocused();
    await page.keyboard.type('Emma');
    await page.keyboard.press('Enter');
    await expect(status()).toContainText("Emma is Lena's friend now. Emma is new in the hub, as a friend.");
    await expect(ties(row('Lena'))).toContainText(['Parents Jonas, Mira', 'Sibling Theo', 'Friend Emma', 'Babysitter Yara']);
    // Somebody of that name is there now.
    await openPanel('Lena');
    await panel().getByLabel('is who').selectOption('new');
    await panel().getByLabel('called').fill('emma');
    await panel().getByRole('button', { name: 'Add', exact: true }).click();
    await expect(status()).toContainText('Emma is in the hub already. Choose Emma from the list.');
    // The panel stays, with the name in it, at the field that is wrong.
    await expect(panel().getByLabel('called')).toBeFocused();
  });

  test('what cannot be is refused where it was chosen, with a way on', async () => {
    await page.goto(PEOPLE);
    await openPanel('Mira');
    await panel().getByLabel("Mira's relation").selectOption({ label: 'Brother or sister' });
    await panel().getByLabel('is who').selectOption({ label: 'Jonas' });
    await panel().getByRole('button', { name: 'Add', exact: true }).click();
    await expect(status()).toContainText("Jonas is Mira's partner already.");
    await expect(toast().getByRole('button', { name: "Make Jonas Mira's sibling instead" })).toBeVisible();
    await page.keyboard.press('Escape');
    await expect(ties(row('Mira')).first()).toHaveText('Partner Jonas');
  });

  test('mother or father can still be said in the panel, once the message is gone', async () => {
    await page.goto(PEOPLE);
    await openPanel('Mira');
    await expect(panel().locator('.fh-which')).toContainText("Mira is Lena and Theo's");
    await panel().getByRole('button', { name: 'mother: what Mira is to Lena and Theo' }).click();
    await expect(status()).toContainText("Mira is Lena and Theo's mother now.");
    await expect(row('Mira').locator('.fh-which')).toHaveCount(0);
    await openPanel('Theo');
    await expect(panel().locator('.fh-ties li')).toContainText(['Parent Jonas', 'Mother Mira', 'Friend Paul', 'Babysitter Yara']);
    await page.keyboard.press('Escape');
    await toast().getByRole('button', { name: 'Undo' }).click();
    await expect(row('Mira').locator('.fh-which')).toHaveCount(1);
  });

  test('nobody moves in by a tie: that is said in the panel', async () => {
    await page.goto(PEOPLE);
    await openPanel('Helga');
    await panel().getByText('Lives elsewhere: grandparent').click();
    await panel().getByLabel("Helga's role").selectOption({ label: 'Parent' });
    await panel().getByRole('button', { name: 'Save' }).click();
    await expect(page.locator('#people-home')).toContainText('Helga Example');
    await toast().getByRole('button', { name: 'Undo' }).click();
    await expect(page.locator('#people-family')).toContainText('Helga Example');
  });

  test('a name is found in any of the lists, by whom somebody belongs to as well', async () => {
    await page.goto(PEOPLE);
    await page.getByLabel('Find somebody').fill('yara');
    await expect(page.locator('#kin-find-says')).toHaveText('3 found');
    await expect(row('Lena')).toBeVisible();
    await expect(row('Mira')).toBeHidden();
    // A list with nobody left makes room.
    await expect(page.locator('#family')).toBeHidden();
    await page.getByLabel('Find somebody').fill('');
    await expect(page.locator('#family')).toBeVisible();
    await expect(row('Mira')).toBeVisible();
  });

  test('Today asks one question a day, once it knows who is reading', async () => {
    await person(hub.admin, 'Emil', { birthday: '2021-01-01' });
    await page.goto(HUB_PATH);
    await expect(question()).toHaveCount(0);
    await page.getByRole('group', { name: 'Who are you?' }).getByRole('button', { name: 'Mira' }).click();
    await expect(question()).toContainText('Does Emil live here?');
    // Below the day, not above it.
    expect(await question().evaluate((el) => el.previousElementSibling !== null)).toBe(true);
    expect(await violations()).toEqual([]);
    await question().getByRole('button', { name: 'Not now' }).click();
    await expect(question()).toHaveCount(0);
    await toast().getByRole('button', { name: 'Undo' }).click();
    await expect(question()).toContainText('Does Emil live here?');
    await answer('No');
    await expect(question()).toHaveCount(0);
    await page.reload();
    await expect(question()).toHaveCount(0);
  });

  test('"Mum" is who the hub knows as such, and "Oma" is asked for among the grandmothers', async () => {
    await page.goto(HUB_PATH);
    await type('ring Mum back tomorrow with Jonas');
    await expect(page.locator('#fh-capture-ask')).toBeHidden();
    await expect(page.locator('#fh-capture-says')).not.toContainText('Who is');
    // Karl is a grandfather once somebody has said so, and Ute a grandmother.
    for (const line of ["Karl is Jonas's father", "Ute is Jonas's mother"]) expect((await hub.editor.postJSON(api('api/do'), { op: 'capture', text: line })).ok()).toBeTruthy();
    await box().fill('');
    await type('coffee with Oma on Saturday');
    const ask = page.locator('#fh-capture-ask');
    await expect(ask).toContainText('Who is “Oma”?');
    await expect(ask.getByRole('button')).toHaveText(['Helga', 'Ute']);
    await box().fill('');
  });

  test('the rest of the hub says who somebody is', async () => {
    await page.goto(HUB_PATH);
    await page.locator('#people-fold > summary').click();
    await expect(page.locator('#people li', { hasText: 'Helga Example' })).toContainText("Mira's mother");
    await expect(page.locator('#people li', { hasText: 'Theo Example' })).toContainText('child');
    await expect(page.locator('#coming-up li', { hasText: 'Helga Example' })).toContainText("Mira's mother");
    await page.locator('#people').getByRole('link', { name: 'Who belongs to whom' }).click();
    await expect(page.getByRole('heading', { name: 'People', level: 1 })).toBeVisible();
    // The page among the pages is in sight on a phone, too.
    await expect(page.locator('.fh-strip [aria-current]')).toBeInViewport();
  });

  test("a person's own page shows everything, and leads to the panel", async () => {
    await page.goto(`/group?id=${ids.theo}`);
    const kin = page.locator('.fh-card .fh-kin').first();
    await expect(kin.locator('li')).toHaveText(['Parents Jonas, Mira', 'Sibling Lena', 'Friend Paul', 'Babysitter Yara', 'Grandparents Helga, Karl, Ute']);
    await expect(kin.getByRole('link', { name: 'Helga' })).toHaveAttribute('href', `/group?id=${ids.helga}`);
    // A link among words is seen to be one.
    await expect(kin.getByRole('link', { name: 'Helga' })).toHaveCSS('text-decoration-line', 'underline');
    await expect(page.locator('.fh-crumb').getByRole('link', { name: 'People' })).toHaveAttribute('href', PEOPLE);
    await page.getByRole('link', { name: 'Who belongs to whom' }).click();
    await expect(panel()).toHaveCount(1);
    await expect(panel()).toContainText('Theo');
  });

  test('no axe violations with a panel open, and nothing scrolls sideways', async () => {
    await page.goto(PEOPLE);
    await openPanel('Theo');
    expect(await violations()).toEqual([]);
    await page.emulateMedia({ forcedColors: 'active' });
    expect(await violations()).toEqual([]);
    await page.emulateMedia({ forcedColors: 'none' });
    for (const width of [320, 390, 1280]) {
      await page.setViewportSize({ width, height: 844 });
      await page.goto(PEOPLE);
      await openPanel('Theo');
      expect(await page.evaluate(() => document.documentElement.scrollWidth - document.documentElement.clientWidth), `${width} px`).toBeLessThanOrEqual(0);
      const at = (await panel().locator('.fh-pop__body').boundingBox())!;
      expect(at.x, `${width} px`).toBeGreaterThanOrEqual(0);
      expect(at.x + at.width, `${width} px`).toBeLessThanOrEqual(width);
    }
    await page.setViewportSize({ width: 390, height: 844 });
  });

  test('who may not change relations sees them, without dots and questions', async ({ browser }) => {
    const made = await hub.admin.postJSON('/v1/users', { username: 'writer', displayName: 'Writer Example', password: 'writerpw1', role: 'user', scopeGroupId: ids.theo });
    expect(made.ok(), await made.text()).toBeTruthy();
    expect((await hub.admin.postForm('/v1/plugin/scopedAccess', { name: 'family-hub', allowed: 'true' })).ok()).toBeTruthy();
    const ctx = await browser.newContext({ baseURL: hub.baseURL });
    await ctx.request.post('/v1/auth/login', { data: { username: 'writer', password: 'writerpw1' } });
    const own = await ctx.newPage();
    await own.goto(PEOPLE);
    await expect(own.getByRole('link', { name: 'Theo Example' })).toHaveAttribute('href', `/group?id=${ids.theo}`);
    await expect(own.locator('.fh-person .fh-pop')).toHaveCount(0);
    await expect(own.locator('.fh-question')).toHaveCount(0);
    // Nobody is named whom that account may not see.
    await expect(own.locator('#fh-live')).not.toContainText('Mira');
    const { csrfToken } = await (await ctx.request.get('/v1/auth/me')).json();
    const tried = await ctx.request.post(api('api/do'), { data: { op: 'relate', kind: 'friend', person_id: ids.theo, of: ids.mira }, headers: { 'X-CSRF-Token': csrfToken } });
    expect(tried.status()).toBe(400);
    expect((await tried.json()).error).toBe('Only editors can change who belongs to whom.');
    await ctx.close();
  });
});

test('an older mahresources shows the people, and says what is missing', async () => {
  test.skip(!tax || tells, 'this binary can tell a plugin about relations');
  await page.goto(PEOPLE);
  await expect(page.getByText('This mahresources cannot tell the hub yet who belongs to whom.')).toBeVisible();
  await expect(row('Mira')).toBeVisible();
  await expect(page.locator('.fh-question')).toHaveCount(0);
  await expect(page.locator('.fh-person .fh-pop')).toHaveCount(0);
  await page.goto(HUB_PATH);
  await page.locator('#people-fold > summary').click();
  await expect(page.locator('#people li', { hasText: 'Mira Example' })).toBeVisible();
  // A line about who belongs to whom is kept as what it is.
  await box().fill("Helga is Mira's mother");
  await expect(page.locator('#fh-capture-says')).toContainText('Note');
  expect((await page.goto(`/group?id=${ids.theo}`))!.status()).toBe(200);
  await expect(page.locator('.fh-card .fh-kin')).toHaveCount(0);
});

test('places and practices stand below the people, each with its number to tap', async () => {
  test.skip(!tax, 'this binary lacks the APIs the hub needs');
  await page.goto(PEOPLE);
  await expect(page.locator('#places')).toHaveCount(0);
  const place = (name: string, meta = {}) => createGroup(hub.admin, { name, categoryId: tax!.groups.institution, meta });
  await place('Paediatrician Dr. Muster and colleagues in the example street', { phone: '+49 (0)30 555-0123, Mon to Thu 8:00 to 12:00' });
  await place('Dentist', { phone: '030 5550100' });
  await place('Library');
  await page.goto(PEOPLE);
  const places = page.getByRole('region', { name: 'Places and practices' });
  await expect(places.locator('.fh-item__main')).toHaveText(['Dentist', 'Library', /^Paediatrician/]);
  await expect(places.getByRole('link', { name: 'Call Dentist, 030 5550100' })).toHaveAttribute('href', 'tel:0305550100');
  for (const number of await places.locator('a[href^="tel:"]').all()) expect((await number.boundingBox())!.height).toBeGreaterThanOrEqual(44);
  expect(await violations()).toEqual([]);
  await page.setViewportSize({ width: 320, height: 844 });
  expect(await page.evaluate(() => document.documentElement.scrollWidth - document.documentElement.clientWidth)).toBeLessThanOrEqual(0);
  await page.setViewportSize({ width: 390, height: 844 });
});
