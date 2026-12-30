/**
 * Save and Undo of what an AI has read, on the real host: its transaction, its savepoints and its files. What each kind of
 * entry becomes is in tests/lua/read_save_test.lua. The pages are left out: this talks to the endpoints as they do.
 */
import { test, expect, request as pwRequest, type Page } from '@playwright/test';
import { pressSend, reader, Reading, startReading } from '../fixtures/ai';
import { api, Client, listAll } from '../fixtures/hub';
import { addDays, isoDay, weekdayOf } from '../fixtures/hub-data';
import { picture } from '../fixtures/mira';
import { pageFor } from '../fixtures/pages';
import { createGroup, createNote } from '../fixtures/seed';

let reading: Reading | undefined;
const ids: Record<string, number> = {};
const day = (n: number) => addDays(isoDay(new Date()), n);

test.beforeAll(async () => {
  test.setTimeout(180_000);
  reading = await startReading();
  if (!reading) return;
  const { hub: { admin }, tax } = reading;
  const person = (name: string, role: string) => createGroup(admin, { name, categoryId: tax.groups.person, meta: { role } });
  ids.mira = await person('Mira Example', 'parent');
  ids.jonas = await person('Jonas Example', 'partner');
  ids.theo = await person('Theo Example', 'child');
  ids.football = await createGroup(admin, { name: 'Football', categoryId: tax.groups.event, ownerId: ids.theo, meta: { kind: 'activity', date: day(2), time: '16:00', repeats: 'weekly' } });
  ids.party = await createGroup(admin, { name: 'Summer party', categoryId: tax.groups.event, meta: { kind: 'party', date: day(10), time: '15:00' } });
  ids.list = await createNote(admin, { name: 'Groceries', noteTypeId: tax.notes.shopping_list });
  expect(await post(admin, { op: 'capture', text: 'Buy milk' })).toMatchObject({ ok: true });
});
test.afterAll(async () => { await reading?.stop(); });
test.beforeEach(() => { test.skip(!reading, 'this host has no agent for plugins'); });

/** Has the AI answer with this, and says which reading it became. */
async function read(page: Page, entries: object[], files: string[] = []): Promise<string> {
  reading!.ai.answers({ letter: 'School letter', entries: entries.map((e, i) => ({ n: i + 1, quote: 'As it is there.', files: files.map((_, k) => k + 1), day_from: 'full', ...e })) });
  await page.goto('/plugins/family-hub');
  const pictures = files.map((name, i) => ({ name, data: photo(name, i).toString('base64') }));
  await page.evaluate((list) => {
    const one = ({ name, data }: { name: string; data: string }) => new File([Uint8Array.from(atob(data), (c) => c.charCodeAt(0))], name, { type: 'image/png' });
    (window as any).ended = (window as any).mahAgent.run('family-hub:read', { params: { text: 'The letter.' }, files: list.map(one) });
  }, pictures);
  await pressSend(page);
  const ended = await page.evaluate(() => Promise.race([(window as any).ended, new Promise((resolve) => { setTimeout(() => resolve(document.querySelector('dialog.agent-window')?.textContent), 15_000); })]));
  expect(ended, JSON.stringify(ended)).toMatchObject({ status: 'done', result: { id: expect.any(String) } });
  return ended.result.id;
}
let shade = 0;
const shades: Record<string, number> = {};
/** A picture that no other file of this name looks like. */
function photo(name: string, i: number): Buffer {
  const n = (shades[name] ??= ++shade * 9 % 250);
  return picture([n, 100, i * 40], [250 - n, 30, 200]);
}
async function post(client: Client, op: object): Promise<any> {
  return (await client.postJSON(api('api/do'), op)).json();
}
/** As the page does: asks what goes along, uploads that, and saves. */
async function save(client: Client, id: string, files: string[] = [], owner?: number): Promise<any> {
  const before = await library();
  const asked = await post(client, { op: 'read_save', id, check: true });
  expect(asked).toMatchObject({ ok: true });
  expect(await library()).toEqual(before);
  const photos: Record<string, number> = {};
  for (const n of asked.keep.length ? asked.keep as number[] : []) {
    const name = files[n - 1];
    const res = await client.ctx.post('/v1/resource', { multipart: { resource: { name, mimeType: 'image/png', buffer: photo(name, n - 1) }, Name: name, ...(owner ? { OwnerId: String(owner) } : {}) }, headers: { 'X-CSRF-Token': client.csrf, Accept: 'application/json' } });
    expect(res.ok(), await res.text()).toBeTruthy();
    const body = await res.json();
    photos[n] = (Array.isArray(body) ? body[0] : body).ID;
  }
  return { ...(await post(client, { op: 'read_save', id, photos, fresh: Object.values(photos) })), photos, files: Object.values(photos) };
}
/** All there is, with what hangs together, to compare before and after. */
async function library(): Promise<Record<string, unknown>> {
  const { admin } = reading!.hub;
  const out: Record<string, unknown> = {};
  const held = (list: any[] | undefined) => (list ?? []).map((one) => one.ID).sort((a, b) => a - b);
  for (const kind of ['group', 'note', 'resource']) {
    for (const { ID } of await listAll(admin, `/v1/${kind}s`)) {
      const one = await (await admin.get(`/v1/${kind}`, { id: ID })).json();
      out[`${kind} ${ID}`] = {
        name: one.Name, text: one.Description, meta: one.Meta, owner: one.OwnerId ?? one.ownerId, category: one.CategoryId ?? one.NoteTypeId ?? one.resourceCategoryId,
        items: kind === 'note' ? (await (await admin.get('/v1/note/blocks', { noteId: ID })).json()).flatMap((block: any) => (block.content.items ?? []).map((item: any) => item.label)) : undefined,
        tags: held(one.Tags), resources: held(one.Resources ?? one.RelatedResources), groups: held(one.Groups ?? one.RelatedGroups), notes: held(one.Notes ?? one.RelatedNotes),
      };
    }
  }
  return out;
}
const named = (all: Record<string, any>, name: string) => Object.entries(all).filter(([, one]) => one.name === name);

test('a letter becomes its entries with the photo of it, and is gone again with one Undo', async ({ browser }) => {
  const { hub, tax } = reading!;
  const client = await reader(hub);
  const { ctx, page } = await pageFor(browser, hub, client);
  const before = await library();
  const id = await read(page, [
    { kind: 'event', title: 'Trip to the museum', date: day(16), weekday: weekdayOf(day(16)), time: '08:00', time_to: '15:30', location: 'Example Museum', about: ['Theo'], bring: ['rain jacket', 'lunch box'] },
    { kind: 'todo', title: 'Hand in the form', date: day(14), weekday: weekdayOf(day(14)), about: ['Theo'] },
    { kind: 'shopping', lines: ['glue stick', 'milk'] },
    { kind: 'event', title: 'Football', date: day(9), cancelled: true, about: ['Theo'] },
    { kind: 'event', title: 'Summer party', date: day(12), old_date: day(10), change: 'once' },
  ], ['IMG_1.png']);
  expect(await library()).toEqual(before);
  const out = await save(client, id, ['IMG_1.png']);
  expect(out).toMatchObject({ ok: true, undo: { op: 'read_undo', id } });
  expect(Object.keys(out.photos)).toEqual(['1']);

  const now = await library();
  const [[trip, event]] = named(now, 'Trip to the museum') as [[string, any]];
  expect(event).toMatchObject({ owner: ids.theo, category: tax.groups.event, meta: { date: day(16), time: '08:00' } });
  expect(event.text).toContain('- rain jacket');
  expect(named(now, 'Theo: Hand in the form')).toHaveLength(1);
  expect((now[`note ${ids.list}`] as any).items.sort()).toEqual(['glue stick', 'milk']);
  expect((now[`group ${ids.football}`] as any).meta.skips).toContain(day(9));
  expect((now[`group ${ids.party}`] as any).meta.date).toBe(day(12));
  expect(now[`resource ${out.files[0]}`]).toMatchObject({ category: tax.default_resource_category, owner: Number(trip.slice(6)) });

  // Pressed once more, it is not done once more.
  await post(client, { op: 'read_save', id });
  expect(await library()).toEqual(now);

  expect(await post(client, { op: 'read_undo', id })).toMatchObject({ ok: true, message: 'Undone.' });
  expect(await library()).toEqual(before);
  expect((await hub.admin.get('/v1/resource', { id: out.files[0] })).status()).toBe(404);
  await ctx.close();
});

test('cards, a contract and a receipt are filed, with the contacts they need', async ({ browser }) => {
  const { hub, tax } = reading!;
  const client = await reader(hub);
  const { ctx, page } = await pageFor(browser, hub, client);
  const before = await library();
  const files = ['card.png', 'police.png', 'receipt.png'];
  const id = await read(page, [
    { kind: 'contact', title: 'Example Dental Practice', company: 'Example Dental Practice', phone: '030 5550123', files: [1] },
    { kind: 'contract', contract_kind: 'insurance', provider: 'Example Insurance', starts_on: day(-20), files: [2] },
    { kind: 'receipt', title: 'Bicycle', store: 'Example Bikes', date: day(-3), files: [3] },
  ], files);
  const asked = await post(client, { op: 'read_save', id, check: true });
  expect(Object.keys(asked.open)).toEqual([]);
  const out = await save(client, id, files);
  expect(out).toMatchObject({ ok: true });
  const now = await library();
  expect(named(now, 'Example Dental Practice')[0][1]).toMatchObject({ category: tax.groups.institution, meta: { phone: '030 5550123' } });
  expect(named(now, 'Example Insurance')[0][1]).toMatchObject({ category: tax.groups.contract });
  expect((now[`resource ${out.photos[3]}`] as any).category).toBe(tax.resources.receipt);

  // Something has come under the contract since: it stays, and only it.
  const contract = Number(named(now, 'Example Insurance')[0][0].slice(6));
  const todo = await createNote(hub.admin, { name: 'Ask about the glass', noteTypeId: tax.notes.todo, ownerId: contract, meta: { status: 'open' } });
  const undone = await post(client, { op: 'read_undo', id });
  expect(undone.message).toMatch(/^Undone\. “Example Insurance”: /);
  const left = await library();
  expect(Object.keys(left).filter((key) => !(key in before)).sort()).toEqual([`group ${contract}`, `note ${todo}`, `resource ${out.photos[2]}`].sort());
  await ctx.close();
});

test('what somebody has changed since stays, until she wants that back too', async ({ browser }) => {
  const { hub } = reading!;
  const client = await reader(hub);
  const { ctx, page } = await pageFor(browser, hub, client);
  const before = await library();
  const id = await read(page, [
    { kind: 'event', title: 'Flute concert', date: day(18), about: ['Theo'] },
    { kind: 'todo', title: 'Oil the flute', date: day(15), about: ['Theo'] },
  ]);
  // Pressed on two devices at the same time.
  const both = await Promise.all([post(client, { op: 'read_save', id }), post(client, { op: 'read_save', id })]);
  expect(both.map((one) => one.ok).sort()).toEqual([false, true]);
  expect(both.find((one) => !one.ok).error).toBe('This one is saved already. Reload the page.');
  expect(named(await library(), 'Flute concert')).toHaveLength(1);
  const [key] = named(await library(), 'Theo: Oil the flute')[0];
  expect((await post(hub.editor, { op: 'done', rule: 'todo_due', id: Number(key.slice(5)), due: day(15) })).ok).toBe(true);
  const undone = await post(client, { op: 'read_undo', id });
  expect(undone).toMatchObject({ ok: true, message: 'Undone, but for “Theo: Oil the flute”, which was changed since.', offer: { label: 'Take it back too' } });
  expect(Object.keys(await library()).filter((one) => !(one in before))).toEqual([key]);
  expect(await post(client, undone.offer.op)).toMatchObject({ ok: true });
  expect(await library()).toEqual(before);
  await ctx.close();
});

test('a photo that somebody has put into the album since stays there', async ({ browser }) => {
  const { hub } = reading!;
  const mira = await reader(hub);
  const jonas = await reader(hub);
  const hers = await pageFor(browser, hub, mira);
  const id = await read(hers.page, [{ kind: 'event', title: 'Party of Ada', date: day(16), about: ['Theo'] }], ['ada.png']);
  const { files: [file] } = await save(mira, id, ['ada.png']);
  const [event] = named(await library(), 'Party of Ada')[0];
  expect((await post(jonas, { op: 'delete', carrier: 'event', id: Number(event.slice(6)) })).ok).toBe(true);
  const his = await pageFor(browser, hub, jonas);
  await his.page.goto('/plugins/family-hub/memories');
  await his.page.locator('#unfiled-form').getByRole('button', { name: 'Add to the album' }).click();
  await expect(his.page.locator('#fh-toast')).toContainText('1 photo added to the album');
  await hers.page.goto(`/plugins/family-hub/read?id=${id}`);
  await hers.page.getByRole('button', { name: 'Undo it' }).click();
  await expect(hers.page.locator('#fh-toast')).toContainText('“ada.png” stays in the library, used or changed since.');
  expect((await hub.admin.get('/v1/resource', { id: file })).status()).toBe(200);
  await hub.admin.postForm('/v1/resource/delete', { id: String(file) });
  await his.ctx.close();
  await hers.ctx.close();
});

test('two entries on one photo: the first is taken back, and the photo belongs to the second', async ({ browser }) => {
  const { hub } = reading!;
  const client = await reader(hub);
  const { ctx, page } = await pageFor(browser, hub, client);
  const before = await library();
  const id = await read(page, [{ kind: 'event', title: 'Concert A', date: day(17), about: ['Theo'] }, { kind: 'event', title: 'Concert B', date: day(18), about: ['Theo'] }], ['concert.png']);
  const { files: [file] } = await save(client, id, ['concert.png']);
  expect((await post(client, { op: 'read_undo', id, only: 1 })).message).toContain('The photo is kept with “Concert B” now.');
  const now = await library();
  expect((now[`resource ${file}`] as any).owner).toBe(Number(named(now, 'Concert B')[0][0].slice(6)));
  expect(await post(client, { op: 'read_undo', id })).toMatchObject({ ok: true, message: 'Undone.' });
  expect(await library()).toEqual(before);
  await ctx.close();
});

test('a photo goes from the event to the contract, gets a receipt later, and goes with the last of them', async ({ browser }) => {
  const { hub } = reading!;
  const client = await reader(hub);
  const { ctx, page } = await pageFor(browser, hub, client);
  const before = await library();
  const off = { op: 'change', changes: [{ n: 2, on: false }] };
  const about = { kind: 'event', title: 'Visit of the heating company', date: day(19), about: ['Theo'] };
  const id = await read(page, [about, { kind: 'contract', title: 'Northern Heating', provider: 'Northern Heating', amount: 80, billing: 'monthly' }], ['heating.png']);
  await client.postJSON(api('api/reading'), { ...off, id });
  const { files: [file] } = await save(client, id, ['heating.png']);
  expect(await post(client, { op: 'read_save', id, only: 2 })).toMatchObject({ ok: true, saved: 1 });
  expect(await post(client, { op: 'read_undo', id, only: 1 })).toMatchObject({ ok: true, message: 'Undone.' });
  expect((await library())[`resource ${file}`]).toMatchObject({ name: 'Contract Northern Heating' });
  expect(await post(client, { op: 'read_undo', id })).toMatchObject({ ok: true, message: 'Undone.' });
  expect(await library()).toEqual(before);
  const other = await read(page, [{ ...about, title: 'Fair' }, { kind: 'receipt', store: 'Example Shop', amount: 12.5, date: day(-3) }], ['fair.png']);
  await client.postJSON(api('api/reading'), { ...off, id: other });
  await save(client, other, ['fair.png']);
  expect(await post(client, { op: 'read_save', id: other, only: 2 })).toMatchObject({ ok: true, saved: 1 });
  expect(await post(client, { op: 'read_undo', id: other })).toMatchObject({ ok: true, message: 'Undone.' });
  expect(await library()).toEqual(before);
  await ctx.close();
});

test('two devices save at the same time, each with its own photo: one is saved, and the photo of the other goes again', async ({ browser }) => {
  const { hub } = reading!;
  const client = await reader(hub);
  const { ctx, page } = await pageFor(browser, hub, client);
  const id = await read(page, [{ kind: 'event', title: 'Museum night', date: day(20), about: ['Theo'] }], ['night.png']);
  const upload = async (name: string) => {
    const answer = await client.ctx.post('/v1/resource', { multipart: { resource: { name, mimeType: 'image/png', buffer: photo(name, 0) }, Name: name }, headers: { 'X-CSRF-Token': client.csrf, Accept: 'application/json' } });
    const body = await answer.json();
    return (Array.isArray(body) ? body[0] : body).ID as number;
  };
  const [one, two] = [await upload('night-1.png'), await upload('night-2.png')];
  expect(await post(client, { op: 'read_save', id, photos: { 1: one }, fresh: [one] })).toMatchObject({ ok: true });
  expect((await post(client, { op: 'read_save', id, photos: { 1: two }, fresh: [two, one] })).error).toBe('This one is saved already. Reload the page.');
  const now = await library();
  expect([`resource ${one}` in now, `resource ${two}` in now]).toEqual([true, false]);
  expect(await post(client, { op: 'read_undo', id })).toMatchObject({ ok: true, message: 'Undone.' });
  await ctx.close();
});

test('one entry that is refused leaves nothing of the others, and nobody else saves a reading', async ({ browser }) => {
  const { hub } = reading!;
  const client = await reader(hub);
  const { ctx, page } = await pageFor(browser, hub, client);
  const id = await read(page, [
    { kind: 'event', title: 'Choir evening', date: day(18), about: ['Theo'] },
    { kind: 'id_document', title: 'Passport', document_kind: 'passport', number: 'X0000001', expires_on: day(900), about: ['Theo'] },
  ], ['passport.png']);
  const before = await library();
  // The paper itself is missing: the choir evening, which was written before it, is taken back by the host.
  const refused = await post(client, { op: 'read_save', id });
  expect(refused).toMatchObject({ field: '2.file' });
  expect(refused.error).toMatch(/^“/);
  expect(await library()).toEqual(before);
  for (const other of [await reader(hub), hub.admin]) {
    expect((await post(other, { op: 'read_save', id })).error).toBe('This reading is no longer kept. Read it once more.');
    expect((await post(other, { op: 'read_undo', id })).error).toBeTruthy();
  }
  expect(await library()).toEqual(before);
  await ctx.close();
});

test('an account that may only change what is Theo\'s saves under Theo, and can take it back', async ({ browser }) => {
  const { hub } = reading!;
  const user = { username: 'sitter', displayName: 'Sitter Example', password: 'sitterpw1' };
  expect((await hub.admin.postJSON('/v1/users', { ...user, role: 'user', scopeGroupId: ids.theo })).ok()).toBe(true);
  expect((await hub.admin.postForm('/v1/plugin/scopedAccess', { name: 'family-hub', allowed: 'true' })).ok()).toBe(true);
  const request = await pwRequest.newContext({ baseURL: hub.baseURL });
  await request.post('/v1/auth/login', { data: user });
  const client = new Client(request, (await (await request.get('/v1/auth/me')).json()).csrfToken, user.username);
  const { ctx, page } = await pageFor(browser, hub, client);
  const before = await library();
  const files = ['form.png'];
  const id = await read(page, [
    { kind: 'event', title: 'Zoo with the class', date: day(17), about: ['Theo'] },
    { kind: 'todo', title: 'Hand in the slip', date: day(15) },
    { kind: 'id_document', document_kind: 'passport', number: 'X0000002', expires_on: day(900), about: ['Theo'], files: [1] },
    { kind: 'event', title: 'Summer party', date: day(13), old_date: day(10), change: 'once' },
  ], files);
  expect(await save(client, id, files, ids.theo)).toMatchObject({ ok: true });
  // The party is not hers to move, and as in the box she cannot know of it: hers is a new one.
  const now = await library();
  const added = Object.keys(now).filter((key) => !(key in before)).map((key) => now[key] as any);
  expect(added.map((one) => one.name).sort()).toEqual(['Hand in the slip', 'Passport Theo', 'Summer party', 'Zoo with the class']);
  expect(added.map((one) => one.owner)).toEqual([ids.theo, ids.theo, ids.theo, ids.theo]);
  expect(now[`group ${ids.party}`]).toEqual(before[`group ${ids.party}`]);
  // Who else has the picture by now she cannot see, so it stays.
  const picture = Object.keys(now).find((key) => key.startsWith('resource ') && !(key in before))!;
  expect(await post(client, { op: 'read_undo', id })).toMatchObject({ ok: true, message: 'Undone. “form.png” stays in the library.' });
  const after = await library();
  expect((after[picture] as any).name).toBe('form.png');
  delete after[picture];
  expect(after).toEqual(before);
  await request.dispose();
  await ctx.close();
});
