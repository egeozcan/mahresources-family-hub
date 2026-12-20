import { defineConfig, devices } from '@playwright/test';

// Every spec file starts its own ephemeral mahresources server (see
// tests/fixtures/hub.ts), so the suite needs MAHRESOURCES_BIN: the path of a
// built mahresources binary. Specs that need the host APIs this plugin was
// written against skip themselves when the binary lacks them.
export default defineConfig({
  testDir: './tests/e2e',
  fullyParallel: false,
  workers: 1,
  forbidOnly: !!process.env.CI,
  retries: 0,
  timeout: 120_000,
  reporter: [['list']],
  use: {
    ...devices['Desktop Chrome'],
    trace: 'retain-on-failure',
    actionTimeout: 10_000,
    navigationTimeout: 20_000,
  },
  expect: { timeout: 10_000 },
});
