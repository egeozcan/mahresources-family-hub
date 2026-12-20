import { defineConfig, devices } from '@playwright/test';

// Not part of the default run: `npx playwright test -c playwright.visual.config.ts`
// seeds a fictional household and writes screenshots to $VISUAL_OUT (a directory
// outside the repository). It needs MAHRESOURCES_BIN like the end-to-end suite.
export default defineConfig({
  testDir: './tests/visual',
  fullyParallel: false,
  workers: 1,
  retries: 0,
  timeout: 300_000,
  reporter: [['list']],
  use: { ...devices['Desktop Chrome'], actionTimeout: 10_000, navigationTimeout: 20_000 },
});
