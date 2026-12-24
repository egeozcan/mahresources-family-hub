/**
 * Every generated template slot of all 25 carriers lints clean through the
 * host's own lint tool (the same one generation runs and the MCP server
 * exposes), with zero errors and zero warnings. Also checks the structural
 * rules of the plan: no Alpine, lazy, reload or action on the surfaces that
 * have no Alpine, and the public-safe shape of a shareable note's header.
 */
import { test, expect } from '@playwright/test';
import { startHub, enablePlugin, runSetup, hostSupportsPlugin, listAll, Client, Hub } from '../fixtures/hub';

const KINDS = [
  { route: '/v1/categories', tool: '/v1/category/templateTool', kind: 'group' },
  { route: '/v1/note/noteTypes', tool: '/v1/noteType/templateTool', kind: 'note' },
  { route: '/v1/resourceCategories', tool: '/v1/resourceCategory/templateTool', kind: 'resource' },
];

/** Slot fields (host JSON names) and whether the surface has Alpine. */
const SLOTS = [
  'CustomHeader', 'CustomSidebar', 'CustomSummary', 'CustomAvatar', 'CustomHoverCard', 'CustomPanelSummary',
  'CustomListHeader', 'CustomMRQLResult', 'CustomDetailFooter', 'CustomCell', 'CustomLightbox',
];
const NO_ALPINE = ['CustomListHeader', 'CustomListFooter', 'CustomCell', 'CustomMRQLResult'];
const SHAREABLE = ['Recipe', 'Checklist', 'Itinerary', 'House Manual', 'Memory'];
const PLUGIN_CODE = /\[plugin:|\[mrql|\[relations|\[using|\[lazy|\[similar|\[tabs|\[calendar|\[chart/;

let hub: Hub;
let supported = false;
const rows: Array<{ kind: string; id: number; name: string; row: any; tool: string }> = [];

test.describe.configure({ mode: 'serial' });

test.beforeAll(async () => {
  hub = await startHub();
  await enablePlugin(hub);
  supported = await hostSupportsPlugin(hub);
  if (!supported) return;
  const setup = await runSetup(hub.admin);
  if (setup.status !== 200 || !setup.body.ok) throw new Error(`setup failed: ${JSON.stringify(setup.body).slice(0, 800)}`);
  const own = new Set(setup.body.carriers.map((c: any) => c.name ?? c.key));
  for (const k of KINDS) {
    for (const row of await listAll(hub.admin, k.route)) {
      if (row.Name === 'Default' || !row.CustomCSS?.includes('family-hub:css:v1')) continue;
      rows.push({ kind: k.kind, id: row.ID, name: row.Name, row, tool: k.tool });
    }
  }
  expect(own.size).toBeGreaterThan(0);
});

test.afterAll(async () => {
  await hub?.stop();
});

test.beforeEach(() => {
  test.skip(!supported, 'this binary lacks the host APIs');
});

async function lint(tool: string, id: number, field: string, content: string) {
  const out = await Client.read(await hub.admin.postJSON(tool, { tool: 'lint', categoryId: id, arguments: { field, content } }));
  expect(out.status, JSON.stringify(out.body).slice(0, 400)).toBe(200);
  const body = out.body as { result: string; isError: boolean };
  // The result is a fenced JSON report: {"errors":n,"issues":[...],"warnings":n}.
  const json = body.result.replace(/<<<[^>]*>>>/g, '').trim();
  const report = JSON.parse(json) as { errors: number; warnings: number; issues: unknown[] };
  return { isError: body.isError, report, text: json };
}

function dirty(res: Awaited<ReturnType<typeof lint>>): boolean {
  return res.isError || res.report.errors !== 0 || res.report.warnings !== 0 || res.report.issues.length !== 0;
}

test('the lint control: a broken template is reported', async () => {
  const r = rows.find((x) => x.name === 'Contract')!;
  const res = await lint(r.tool, r.id, 'CustomHeader', '[conditional path="status" eq="active"]never closed [plugin:family-hub:nope] [meta]');
  expect(dirty(res)).toBe(true);
});

test('all 25 carriers were provisioned with templates', () => {
  expect(rows).toHaveLength(25);
  for (const r of rows) expect(r.row.CustomHeader, r.name).toBeTruthy();
});

test('every generated slot lints clean', async () => {
  const problems: string[] = [];
  let slots = 0;
  for (const r of rows) {
    for (const slot of SLOTS) {
      const content: string = r.row[slot];
      if (!content) continue;
      slots++;
      const res = await lint(r.tool, r.id, slot, content);
      // A clean lint says so; anything else lists issues.
      if (dirty(res)) problems.push(`${r.name}.${slot}: ${res.text.slice(0, 600)}`);
    }
    for (const css of ['CustomCSS', 'CustomHeaderCSS']) {
      const content: string = r.row[css];
      if (!content) continue;
      slots++;
      const res = await lint(r.tool, r.id, css, content);
      if (dirty(res)) problems.push(`${r.name}.${css}: ${res.text.slice(0, 600)}`);
    }
  }
  console.log(`linted ${slots} slots`);
  expect(problems, problems.join('\n')).toEqual([]);
});

test('surfaces without Alpine carry no x- or @ attributes, lazy, reload or action', () => {
  const bad: string[] = [];
  for (const r of rows) {
    for (const slot of NO_ALPINE) {
      const content: string = r.row[slot] ?? '';
      if (/\sx-[a-z]|\s@[a-z]|\[lazy|\[reload|\[action|\[details/.test(content)) bad.push(`${r.name}.${slot}`);
    }
  }
  expect(bad).toEqual([]);
});

test('plugin shortcodes appear only where the plan allows them', () => {
  const bad: string[] = [];
  for (const r of rows) {
    for (const slot of ['CustomSummary', 'CustomPanelSummary', 'CustomHoverCard', 'CustomMRQLResult', 'CustomCell', 'CustomAvatar']) {
      if ((r.row[slot] ?? '').includes('[plugin:')) bad.push(`${r.name}.${slot}`);
    }
    for (const slot of ['CustomSummary', 'CustomPanelSummary', 'CustomHoverCard', 'CustomMRQLResult', 'CustomCell', 'CustomAvatar', 'CustomLightbox']) {
      if (/\[(mrql|lazy|relations|using|tabs|similar|calendar|chart)/.test(r.row[slot] ?? '')) bad.push(`${r.name}.${slot} has a query shortcode`);
    }
  }
  expect(bad).toEqual([]);
});

test('a shareable note header is read-only and public-safe', () => {
  for (const name of SHAREABLE) {
    const r = rows.find((x) => x.name === name)!;
    // A memory names whose it is through a shortcode of the plugin, which the host does not run on a share page;
    // share.spec.ts and memories.spec.ts check that the names stay off it. Nothing else of the kind is allowed.
    // A recipe has two links and the allergy marks behind a query, which a share page does not run
    // either: share.spec.ts checks that a shared recipe has neither.
    const plan = /\[conditional mrql='type = note AND noteType = \d+' limit="1" scope="global" gt="0"\]<p class="fh-actions"><a class="fh-btn" href="\/plugins\/family-hub\/week\?recipe=\[property path="ID"\]">Plan it or shop for it<\/a> <a class="fh-btn" href="\/plugins\/family-hub\/week\?change=\[property path="ID"\]#change">Change this recipe<\/a><\/p>\[plugin:family-hub:recipe-allergies\]\[\/conditional\]/;
    if (name === 'Recipe') expect(r.row.CustomHeader).toMatch(plan);
    const header: string = r.row.CustomHeader.replace(/^(<div[^>]*><dl[^>]*>)\[plugin:family-hub:who\]/, name === 'Memory' ? '$1' : '$&')
      .replace(plan, name === 'Recipe' ? '' : '$&');
    expect(header, name).not.toMatch(PLUGIN_CODE);
    expect(header, name).not.toMatch(/<a\s|href=|editable|\sx-[a-z]|\s@[a-z]|\[pills|\[datetime|\[link|\[property path="Owner/);
    expect(header, name).not.toContain('Family hub');
    expect(r.row.CustomSidebar, name).toContain('/plugins/family-hub');
    expect(r.row.CustomHeaderCSS ?? r.row.customHeaderCSS ?? '', name).toContain('.fh-share');
    expect(r.row.ApplyTemplatesToShares ?? r.row.applyTemplatesToShares, name).toBeTruthy();
  }
});
