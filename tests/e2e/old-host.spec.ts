/**
 * The plugin refuses to set up on a mahresources that lacks the Lua APIs it was
 * written against, and says so. This spec runs only against such a binary; it is
 * the one path (there is no partial-feature mode to test).
 */
import { test, expect } from '@playwright/test';
import { startHub, enablePlugin, runSetup, pluginStatus, hostSupportsPlugin, listAll, Hub } from '../fixtures/hub';

let hub: Hub;
let oldHost = false;

test.beforeAll(async () => {
  hub = await startHub();
  await enablePlugin(hub);
  oldHost = !(await hostSupportsPlugin(hub));
});

test.afterAll(async () => {
  await hub?.stop();
});

test.describe('host without the saved-query and relation-type APIs', () => {
  test.beforeEach(() => {
    test.skip(!oldHost, 'this binary has the host APIs; the full-setup specs cover it');
  });

  test('setup refuses with the update-the-host message and creates nothing', async () => {
    const { status, body } = await runSetup(hub.admin);
    expect(status).toBe(409);
    expect(body.ok).toBe(false);
    expect(body.code).toBe('host_too_old');
    expect(body.error).toBe('this mahresources is too old; update it first');
    expect(body.missing).toContain('mah.db.list_saved_mrql_queries');
    expect(body.missing).toContain('mah.db.list_relation_types');

    const categories = await listAll(hub.admin, '/v1/categories');
    expect(categories.map((c) => c.Name)).not.toContain('Residence');
    const noteTypes = await listAll(hub.admin, '/v1/note/noteTypes');
    expect(noteTypes.map((c) => c.Name)).not.toContain('Recipe');
  });

  test('status says the host is too old and nothing is configured', async () => {
    const status = await pluginStatus(hub.admin);
    expect(status.host_ok).toBe(false);
    expect(status.configured).toBe(false);
    expect(status.host_missing.length).toBeGreaterThan(0);
  });

  test('an editor is refused before the host check', async () => {
    const { status } = await runSetup(hub.editor);
    expect(status).toBe(403);
  });
});
