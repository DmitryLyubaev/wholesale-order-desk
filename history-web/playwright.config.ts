import { defineConfig } from '@playwright/test';

export default defineConfig({
  testDir: './tests',
  use: {
    baseURL: process.env.WOD_HISTORY_BASE_URL ?? 'http://127.0.0.1:5126',
    browserName: 'chromium',
    timezoneId: 'Australia/Brisbane',
    viewport: { width: 1340, height: 800 },
  },
});
