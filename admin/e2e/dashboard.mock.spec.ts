import { readFile } from 'node:fs/promises';
import { expect } from '@playwright/test';
import { api, enterPanel, seed, strings, test } from './fixtures/panel';
import type { components } from '../src/api/schema';

test('downloads a localized dashboard CSV using the applied dates and area', async ({ page }) => {
  const { dashboard } = strings('ru');
  const {
    accounts: [administrator],
    dormitory,
  } = await seed('administrator');
  const path = `${api}/admin/dashboard`;
  const start = '2026-12-01';
  const end = '2026-12-03';
  const filename = `campus-activity-${start}-${end}.csv`;
  const csv = Buffer.from('\uFEFFДата,DAU,WAU,MAU,Новые регистрации\r\n2026-12-01,5,8,10,1\r\n');
  const report: components['schemas']['DashboardStatistics'] = {
    start,
    end,
    today: end,
    max_days: 366,
    university_timezone: 'Europe/Moscow',
    area_timezone: 'Europe/Moscow',
    activity: [{ day: start, dau: 5, wau: 8, mau: 10, registrations: 1 }],
    scenarios: [],
    categories: [],
    trust: [],
    reviews: [],
    review_days: [],
    ai: [],
  };
  await page.route(
    (url) => url.pathname === path,
    (route) => route.fulfill({ json: report }),
  );
  await page.route(
    (url) => url.pathname === `${path}/export/activity`,
    async (route) => {
      const request = route.request();
      expect(Object.fromEntries(new URL(request.url()).searchParams)).toEqual({
        start,
        end,
        dormitory_id: dormitory,
      });
      expect(request.headers()['accept-language']).toBe('ru');
      expect(request.headers().authorization).toMatch(/^Bearer /);
      await route.fulfill({
        body: csv,
        contentType: 'text/csv; charset=utf-8',
        headers: { 'Content-Disposition': `attachment; filename="${filename}"` },
      });
    },
  );

  await page.goto('/');
  await enterPanel(page, administrator, 'ru');
  const exportButton = page.getByRole('button', { name: dashboard.exportCsv });
  await expect(exportButton).toBeEnabled();
  await page.getByLabel(dashboard.start).fill(start);
  await page.getByLabel(dashboard.end).fill(end);
  await page.getByRole('combobox', { name: dashboard.area }).click();
  await page.getByRole('option', { name: /Дубки/ }).click();
  await page.getByRole('button', { name: dashboard.apply }).click();

  await exportButton.click();
  const file = page.waitForEvent('download');
  await page.getByRole('menuitem', { name: dashboard.activityDaily }).click();
  const download = await file;
  expect(download.suggestedFilename()).toBe(filename);
  expect(await readFile(await download.path())).toEqual(csv);
});
