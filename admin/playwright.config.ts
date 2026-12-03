import { defineConfig, devices } from '@playwright/test';

export default defineConfig({
  testDir: './e2e',
  fullyParallel: true,
  forbidOnly: true,
  workers: 2,
  reporter: 'github',
  timeout: 90_000,
  use: {
    ...devices['Desktop Chrome'],
    baseURL: 'https://localhost:8443',
    ignoreHTTPSErrors: true,
    actionTimeout: 12_000,
    navigationTimeout: 15_000,
    trace: {
      mode: 'retain-on-failure',
      screenshots: false,
      snapshots: false,
      sources: false,
      attachments: false,
    },
  },
  projects: [
    { name: 'live-ru', testIgnore: '**/*.mock.spec.ts', use: { locale: 'ru-RU' } },
    { name: 'live-en', testIgnore: '**/*.mock.spec.ts', use: { locale: 'en-US' } },
    { name: 'mocked-affiliations', testMatch: '**/*.mock.spec.ts', use: { locale: 'ru-RU' } },
  ],
});
