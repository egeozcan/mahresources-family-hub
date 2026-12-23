/**
 * Setup: an administrator provisions the taxonomy, a re-run changes nothing, an
 * operator's edit survives a re-run, reset takes it back, and an editor is
 * refused. Skipped when the binary lacks the host APIs (see old-host.spec.ts).
 *
 * Run it against Postgres with FH_TEST_PG_DSN: the ledger hashes what the
 * database returns, and JSONB re-orders keys, so the no-op re-run below is also
 * the Postgres round-trip check for section_config.
 */
import { test, expect } from '@playwright/test';
import { startHub, enablePlugin, runSetup, runReset, pluginStatus, hostSupportsPlugin, listAll, api, Client, Hub } from '../fixtures/hub';
import { createGroup } from '../fixtures/seed';

const GROUPS = ['Person', 'Residence', 'Vehicle', 'Contract', 'Institution', 'Trip', 'Event', 'Project'];
const NOTE_TYPES = ['Recipe', 'Checklist', 'Shopping List', 'Itinerary', 'House Manual', 'Visit Log', 'Memory', 'Gift Idea'];
const RESOURCE_CATEGORIES = ['ID Document', 'Receipt', 'Contract Document', 'Medical Record', 'Manual', 'Keepsake', 'Photo'];
const SHAREABLE = ['Recipe', 'Checklist', 'Itinerary', 'House Manual', 'Memory'];

let hub: Hub;
let supported = false;

test.describe.configure({ mode: 'serial' });

test.beforeAll(async () => {
  hub = await startHub();
  await enablePlugin(hub);
  supported = await hostSupportsPlugin(hub);
});

test.afterAll(async () => {
  await hub?.stop();
});

test.beforeEach(() => {
  test.skip(!supported, 'this binary lacks the host APIs; old-host.spec.ts covers it');
});

/** The host returns SectionConfig as a JSON value on lists, a string elsewhere. */
function asObject(v: unknown): any {
  return typeof v === 'string' ? JSON.parse(v) : v;
}

function byName<T extends { Name: string }>(rows: T[], name: string): T {
  const row = rows.find((r) => r.Name === name);
  if (!row) throw new Error(`no ${name} in ${rows.map((r) => r.Name).join(', ')}`);
  return row;
}

test('before setup the status says so, and an editor can read it', async () => {
  const status = await pluginStatus(hub.editor);
  expect(status.host_ok).toBe(true);
  expect(status.configured).toBe(false);
  expect(status.is_admin).toBe(false);
  const admin = await pluginStatus(hub.admin);
  expect(admin.is_admin).toBe(true);
});

test('an editor cannot run setup or reset', async () => {
  const setup = await runSetup(hub.editor);
  expect(setup.status).toBe(403);
  expect(setup.body.ok).toBe(false);
  const reset = await runReset(hub.editor);
  expect(reset.status).toBe(403);
  const categories = await listAll(hub.admin, '/v1/categories');
  expect(categories.map((c) => c.Name)).not.toContain('Residence');
});

test('an administrator provisions the whole taxonomy in one request', async () => {
  const started = Date.now();
  const { status, body } = await runSetup(hub.admin);
  const wall = Date.now() - started;
  expect(status, JSON.stringify(body).slice(0, 2000)).toBe(200);
  expect(body.ok, JSON.stringify(body.errors) + JSON.stringify(body.summary)).toBe(true);
  expect(body.summary.failed).toBe(0);
  expect(body.carriers).toHaveLength(25);
  // About 50 small writes: well under the 120 s endpoint deadline.
  expect(wall, `setup took ${wall} ms`).toBeLessThan(15_000);
  console.log(`setup: ${wall} ms wall, ${body.duration_ms} ms in the plugin, summary ${JSON.stringify(body.summary)}`);

  const categories = await listAll(hub.admin, '/v1/categories');
  for (const name of GROUPS) expect(categories.map((c) => c.Name), name).toContain(name);
  const noteTypes = await listAll(hub.admin, '/v1/note/noteTypes');
  for (const name of NOTE_TYPES) expect(noteTypes.map((c) => c.Name), name).toContain(name);
  const resourceCategories = await listAll(hub.admin, '/v1/resourceCategories');
  for (const name of RESOURCE_CATEGORIES) expect(resourceCategories.map((c) => c.Name), name).toContain(name);
  expect(resourceCategories.map((c) => c.Name)).toContain('Default');

  const tags = await listAll(hub.admin, '/v1/tags');
  for (const name of ['important', 'to-file', 'tax']) expect(tags.map((t) => t.Name), name).toContain(name);

  const relationTypes = await listAll(hub.admin, '/v1/relationTypes');
  const names = relationTypes.map((r) => r.Name);
  for (const name of ['parent of', 'child of', 'partner of', 'sibling of', 'lives in', 'residents', 'drives', 'driven by',
    'travels on', 'travelers', 'attends', 'attended by', 'takes part in', 'participants', 'covers', 'covered by',
    'improves', 'improved by']) {
    expect(names, name).toContain(name);
  }
  expect(names.filter((n) => n === 'covers')).toHaveLength(3);

  const status2 = await pluginStatus(hub.admin);
  expect(status2.configured).toBe(true);
  expect(status2.taxonomy_ok).toBe(true);
  expect(status2.taxonomy.groups.person).toBe(byName(categories, 'Person').ID);
  expect(status2.taxonomy.notes.recipe).toBe(byName(noteTypes, 'Recipe').ID);
  expect(status2.taxonomy.resources.photo).toBe(byName(resourceCategories, 'Photo').ID);
  expect(status2.taxonomy.default_resource_category).toBe(byName(resourceCategories, 'Default').ID);
});

test('each carrier got a schema, a section layout and the stylesheet', async () => {
  const categories = await listAll(hub.admin, '/v1/categories');
  for (const name of GROUPS) {
    const c = byName(categories, name);
    const schema = JSON.parse(c.MetaSchema);
    expect(schema.type, name).toBe('object');
    expect(Object.keys(schema.properties).length, name).toBeGreaterThan(0);
    expect(c.CustomCSS, name).toContain('family-hub:css:v1');
    expect(asObject(c.sectionConfig).metaJson, name).toBe(false);
  }
  const person = JSON.parse(byName(categories, 'Person').MetaSchema);
  // Fields keep their authored order (the form renders them in this order).
  expect(Object.keys(person.properties).slice(0, 3)).toEqual(['birthday', 'year_unknown', 'role']);
  expect(person.properties.health.type).toBe('object');
  expect(person.properties.sizes.type).toBe('object');

  const noteTypes = await listAll(hub.admin, '/v1/note/noteTypes');
  for (const name of NOTE_TYPES) {
    const t = byName(noteTypes, name);
    expect(JSON.parse(t.MetaSchema).type, name).toBe('object');
    expect(t.CustomCSS, name).toContain('family-hub:css:v1');
    const shares = SHAREABLE.includes(name);
    expect(t.ApplyTemplatesToShares, name).toBe(shares);
    if (shares) expect(t.CustomHeaderCSS, name).toContain('.fh-share');
    else expect(t.CustomHeaderCSS ?? '', name).not.toContain('.fh-share');
  }

  const resourceCategories = await listAll(hub.admin, '/v1/resourceCategories');
  for (const name of RESOURCE_CATEGORIES) {
    expect(JSON.parse(byName(resourceCategories, name).MetaSchema).type, name).toBe('object');
  }
  // Photo auto-categorization is off unless the operator opts in.
  expect(byName(resourceCategories, 'Photo').AutoDetectRules ?? '').toBe('');
});

test('a re-run is a no-op', async () => {
  const before = await listAll(hub.admin, '/v1/categories');
  const { status, body } = await runSetup(hub.admin);
  expect(status).toBe(200);
  expect(body.ok).toBe(true);
  expect(body.summary.created).toBe(0);
  expect(body.summary.updated).toBe(0);
  expect(body.summary.unchanged).toBe(25);
  expect(body.summary.kept_fields).toBe(0);
  for (const q of body.saved_queries) expect(q.status, q.key).toBe('unchanged');
  for (const t of body.tags) expect(t.created, t.name).toBe(false);
  for (const r of body.relation_types) expect(r.status, r.key).toBe('unchanged');
  const after = await listAll(hub.admin, '/v1/categories');
  expect(after.length).toBe(before.length);
});

test('an operator edit survives a re-run, and reset takes it back', async () => {
  const categories = await listAll(hub.admin, '/v1/categories');
  const contract = byName(categories, 'Contract');
  const edited = { ...contract, CustomCSS: '.mine{color:#123456}' } as Record<string, unknown>;
  delete edited.sectionConfig; // empty keeps the stored layout
  const saved = await hub.admin.postJSON('/v1/category', edited);
  expect(saved.ok(), await saved.text()).toBe(true);

  const { body } = await runSetup(hub.admin);
  expect(body.ok).toBe(true);
  const result = body.carriers.find((c: any) => c.key === 'contract');
  expect(result.fields.kept).toContain('custom_css');
  const after = byName(await listAll(hub.admin, '/v1/categories'), 'Contract');
  expect(after.CustomCSS).toBe('.mine{color:#123456}');
  // The schema was untouched by the edit and is still the bundled one.
  expect(JSON.parse(after.MetaSchema).properties.cancel_by.format).toBe('date');

  const reset = await runReset(hub.admin);
  expect(reset.status).toBe(200);
  expect(reset.body.ok).toBe(true);
  expect(reset.body.mode).toBe('reset');
  const restored = byName(await listAll(hub.admin, '/v1/categories'), 'Contract');
  expect(restored.CustomCSS).toContain('family-hub:css:v1');
  expect(restored.CustomCSS).not.toContain('.mine');

  // And the next plain re-run is a no-op again: reset updated the ledger.
  const again = await runSetup(hub.admin);
  expect(again.body.summary.updated).toBe(0);
  expect(again.body.summary.kept_fields).toBe(0);
});

test('a field the operator cleared is refilled by the next run', async () => {
  const contract = byName(await listAll(hub.admin, '/v1/categories'), 'Contract');
  const cleared = { ...contract, MetaSchema: '' } as Record<string, unknown>;
  delete cleared.sectionConfig;
  const saved = await hub.admin.postJSON('/v1/category', cleared);
  expect(saved.ok(), await saved.text()).toBe(true);
  expect(byName(await listAll(hub.admin, '/v1/categories'), 'Contract').MetaSchema).toBe('');

  const { body } = await runSetup(hub.admin);
  expect(body.ok).toBe(true);
  const result = body.carriers.find((c: any) => c.key === 'contract');
  expect(result.fields.written).toContain('meta_schema');
  expect(byName(await listAll(hub.admin, '/v1/categories'), 'Contract').MetaSchema).toContain('cancel_by');
});

test('a deleted category is recreated by the next run and the status notices', async () => {
  const categories = await listAll(hub.admin, '/v1/categories');
  const event = byName(categories, 'Event');
  const del = await hub.admin.postForm('/v1/category/delete', {}, { Id: event.ID });
  expect(del.ok(), await del.text()).toBe(true);

  const broken = await pluginStatus(hub.admin);
  expect(broken.taxonomy_ok).toBe(false);
  expect(broken.problems.join(' ')).toContain('Event');

  const { body } = await runSetup(hub.admin);
  expect(body.ok).toBe(true);
  const result = body.carriers.find((c: any) => c.key === 'event');
  expect(result.status).toBe('created');
  const fixed = await pluginStatus(hub.admin);
  expect(fixed.taxonomy_ok).toBe(true);
  expect(fixed.taxonomy.groups.event).not.toBe(event.ID);
});

test('the auto-categorize setting writes the photo rule and turning it off clears it', async () => {
  const settings = (value: boolean) => hub.admin.postJSON('/v1/plugin/settings', { auto_categorize_photos: value }, { name: 'family-hub' });
  let res = await settings(true);
  expect(res.ok(), await res.text()).toBe(true);
  await runSetup(hub.admin);
  let photo = byName(await listAll(hub.admin, '/v1/resourceCategories'), 'Photo');
  expect(JSON.parse(photo.AutoDetectRules).contentTypes).toContain('image/jpeg');
  expect(JSON.parse(photo.AutoDetectRules).priority).toBe(1);

  res = await settings(false);
  expect(res.ok(), await res.text()).toBe(true);
  await runSetup(hub.admin);
  photo = byName(await listAll(hub.admin, '/v1/resourceCategories'), 'Photo');
  expect(photo.AutoDetectRules ?? '').toBe('');
});

test('setup moves an event\'s old yearly checkbox to the Repeats field, once', async () => {
  const tax = (await pluginStatus(hub.admin)).taxonomy;
  const id = await createGroup(hub.admin, {
    name: 'Old Anniversary', categoryId: tax.groups.event, meta: { date: '2015-06-20', yearly: true, location: 'Lakeside Hall' },
  });
  const first = await runSetup(hub.admin);
  expect(first.body.notes.join(' ')).toContain('1 event moved to the new Repeats field');
  const group = (await Client.read(await hub.admin.get('/v1/group', { id }))).body;
  expect(group.Meta).toEqual({ date: '2015-06-20', repeats: 'yearly', location: 'Lakeside Hall' });
  expect(Object.keys((await runSetup(hub.admin)).body.notes ?? {})).toEqual([]);
});

test('the rules endpoint is for administrators', async () => {
  const forbidden = await Client.read(await hub.editor.get(api('api/rules')));
  expect(forbidden.status).toBe(403);
  const ok = await Client.read(await hub.admin.get(api('api/rules'), { today: '2026-12-20' }));
  expect(ok.status).toBe(200);
  expect(ok.body.rules.length).toBe(14);
  const bad = await Client.read(await hub.admin.get(api('api/rules'), { today: 'soon' }));
  expect(bad.status).toBe(400);
});
