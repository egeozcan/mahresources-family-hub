/**
 * The plugin installs from a git URL. A local repository stands in for a remote:
 * the host must allow the file scheme for that.
 */
import { test, expect } from '@playwright/test';
import { execFileSync } from 'node:child_process';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { startHub, pluginStatus, Client, REPO_ROOT, Hub } from '../fixtures/hub';

let hub: Hub;
let repo: string;

function git(cwd: string, ...args: string[]): void {
  execFileSync('git', args, {
    cwd,
    stdio: 'pipe',
    env: {
      ...process.env,
      GIT_AUTHOR_NAME: 'Alex Example',
      GIT_AUTHOR_EMAIL: 'alex@example.org',
      GIT_COMMITTER_NAME: 'Alex Example',
      GIT_COMMITTER_EMAIL: 'alex@example.org',
    },
  });
}

test.beforeAll(async () => {
  repo = fs.mkdtempSync(path.join(os.tmpdir(), 'fh-repo-'));
  fs.copyFileSync(path.join(REPO_ROOT, 'plugin.lua'), path.join(repo, 'plugin.lua'));
  git(repo, 'init', '-q');
  git(repo, 'add', 'plugin.lua');
  git(repo, 'commit', '-q', '-m', 'plugin');
  hub = await startHub({ installPlugin: false, env: { PLUGIN_GIT_SCHEMES: 'file' } });
});

test.afterAll(async () => {
  await hub?.stop();
  if (repo) fs.rmSync(repo, { recursive: true, force: true });
});

test('installing from a git URL gives a working plugin', async () => {
  const res = await hub.admin.postForm(`/v1/plugin/install?url=${encodeURIComponent('file://' + repo)}`, {});
  const out = await Client.read(res);
  expect(out.status, JSON.stringify(out.body)).toBeLessThan(300);

  const enable = await hub.admin.postForm('/v1/plugin/enable', { name: 'family-hub' });
  expect(enable.ok()).toBe(true);

  const manage = await Client.read(await hub.admin.get('/v1/plugins/manage'));
  expect(JSON.stringify(manage.body)).toContain('family-hub');

  const status = await pluginStatus(hub.admin);
  expect(typeof status.host_ok).toBe('boolean');
});
