import { expect } from '@playwright/test';
import { enterPanel, seed, test } from './fixtures/panel';

const city = '018d0b6e-7f00-7000-8000-000000000001';
const area = '018d0b6e-7f00-7000-8000-000000000002';
const upload = '018d0b6e-7f00-7000-8000-000000000003';
const user = '018d0b6e-7f00-7000-8000-000000000004';
const claim = '018d0b6e-7f00-7000-8000-000000000005';

test('retries an upload safely, reads the report and acts on a user affiliation', async ({
  page,
}) => {
  const {
    accounts: [administrator],
  } = await seed('administrator');
  await page.goto('/#/official-affiliation-lists');
  const authorization = await enterPanel(page, administrator, 'ru');
  const roster = `email,area_id\nstudent@university.example,${area}\n`;
  const report = {
    id: upload,
    kind: 'dormitory',
    area_id: area,
    failure: null,
    status: 'completed',
    matched: 1,
    confirmed: 1,
    not_found: 0,
    error_count: 1,
    errors: [{ row: 3, code: 'invalid_address' }],
  };
  let stores = 0;
  let startRequests = 0;
  let completeRequests = 0;
  let reads = 0;
  let state = 'claimed';
  const mutationKeys = new Map<string, string>();
  let releaseFirstStart!: () => void;
  const firstStart = new Promise<void>((resolve) => {
    releaseFirstStart = resolve;
  });

  await page.route('**/api/v1/university/cities', (route) =>
    route.fulfill({ json: { items: [{ id: city, name: 'Москва' }] } }),
  );
  await page.route('**/api/v1/university/dormitories?*', (route) =>
    route.fulfill({ json: { items: [{ id: area, name: 'Дубки', city_id: city }] } }),
  );
  await page.route('**/test-storage', async (route) => {
    expect(route.request().method()).toBe('POST');
    expect(route.request().headers()['idempotency-key']).toBeUndefined();
    expect(route.request().postData()).toContain(roster);
    expect(route.request().postData()).toContain('name="key"');
    stores += 1;
    await route.fulfill({ status: 204 });
  });
  await page.route('**/api/v1/admin/**', async (route) => {
    const request = route.request();
    expect(request.headers().authorization).toBe(authorization);
    const path = new URL(request.url()).pathname;
    if (request.method() === 'POST') {
      const key = request.headers()['idempotency-key'];
      if (!key) throw new Error('Missing Idempotency-Key');
      expect(key).toMatch(/^[0-9a-f-]{36}$/i);
      expect(mutationKeys.get(path) ?? key).toBe(key);
      mutationKeys.set(path, key);
    }
    const lists = '/api/v1/admin/official-affiliation-lists';
    const claims = `/api/v1/admin/users/${user}/affiliations`;
    switch (path) {
      case lists:
        expect(request.postDataJSON()).toEqual({
          area_id: area,
          kind: 'dormitory',
          size: Buffer.byteLength(roster),
        });
        startRequests += 1;
        if (startRequests === 1) await firstStart;
        // Lose both the original reply and the retry sent by the shared client.
        if (startRequests < 3) {
          await route.abort('failed');
          break;
        }
        await route.fulfill({
          status: 201,
          json: { id: upload, url: '/test-storage', fields: { key: 'temporary-file' } },
        });
        break;
      case `${lists}/${upload}/complete`:
        expect(stores).toBe(1);
        completeRequests += 1;
        if (completeRequests < 3) {
          await route.abort('failed');
          break;
        }
        await route.fulfill({ status: 202, json: { ...report, status: 'processing' } });
        break;
      case `${lists}/${upload}`:
        reads += 1;
        await route.fulfill({
          json: { ...report, status: reads < 2 ? 'processing' : 'completed' },
        });
        break;
      case `${claims}/card`:
        await route.fulfill({
          json: {
            first_name: 'Анна',
            last_name: 'Иванова',
            affiliations: [
              {
                claim_id: claim,
                kind: 'dormitory',
                area_id: area,
                area_name: 'Дубки',
                state,
                channel: state === 'claimed' ? null : 'administrator',
                expires_at: null,
                can_confirm: state === 'claimed',
                can_revoke: state === 'confirmed',
              },
            ],
          },
        });
        break;
      case `${claims}/${claim}/confirm`:
        expect(request.postDataJSON()).toEqual({ document_type: 'student_id' });
        state = 'confirmed';
        await route.fulfill({ json: { state } });
        break;
      case `${claims}/${claim}/revoke`:
        expect(request.postDataJSON()).toEqual({ reason: 'Студент выехал' });
        state = 'revoked';
        await route.fulfill({ json: { state } });
        break;
      default:
        throw new Error(`Unexpected API path: ${path}`);
    }
  });

  await page.getByRole('menuitem', { name: 'Официальные списки' }).click();
  await page.getByRole('combobox', { name: 'Город-кампус' }).click();
  await page.getByRole('option', { name: 'Москва' }).click();
  await page.getByRole('combobox', { name: 'Область', exact: true }).click();
  await page.getByRole('option', { name: 'Дубки' }).click();
  await page.getByLabel('Файл CSV').setInputFiles({
    name: 'roster.csv',
    mimeType: 'text/csv',
    buffer: Buffer.from(roster),
  });
  const uploadButton = page.getByRole('button', { name: 'Загрузить список' });
  const confirmation = page.getByRole('dialog', { name: 'Заменить официальный список?' });
  const submit = confirmation.getByRole('button', { name: 'Заменить список' });
  const requestError = confirmation.getByText('Не удалось выполнить запрос. Попробуйте ещё раз.');

  const dismissAfterError = async () => {
    await expect(requestError).toBeVisible();
    await expect(confirmation.locator(':focus')).toHaveCount(1);
    await page.keyboard.press('Escape');
    await expect(confirmation).toBeHidden();
    await expect(uploadButton).toBeFocused();
  };

  try {
    await uploadButton.press('Enter');
    await submit.press('Enter');
    await expect(submit).toBeDisabled();
    await expect(confirmation.locator(':focus')).toHaveCount(1);
    await page.keyboard.press('Escape');
    await expect(confirmation).toBeVisible();
  } finally {
    releaseFirstStart();
  }
  await dismissAfterError();
  await page.keyboard.press('Enter');
  await submit.press('Enter');
  await dismissAfterError();
  await page.keyboard.press('Enter');
  await submit.press('Enter');
  await expect(page.getByText('Импорт завершён')).toBeVisible();
  expect(startRequests).toBe(3);
  expect(completeRequests).toBe(3);
  expect(stores).toBe(1);
  await expect(page.getByText(/Совпало: 1 · Подтверждено: 1/)).toBeVisible();
  await expect(page.getByText('Строка 3: Некорректный адрес электронной почты')).toBeVisible();

  await page.getByRole('menuitem', { name: 'Принадлежность пользователей' }).click();
  await page.getByLabel('Идентификатор пользователя').fill(user);
  await page.getByRole('button', { name: 'Открыть карточку' }).click();
  await expect(page.getByRole('heading', { name: 'Анна Иванова' })).toBeVisible();
  await expect(page.getByText('Заявлено', { exact: true })).toBeVisible();
  await page.getByRole('button', { name: 'Подтвердить принадлежность' }).click();
  const dialog = page.getByRole('dialog');
  await dialog.getByRole('combobox', { name: 'Документ, проверенный очно' }).click();
  await page.getByRole('option', { name: 'Студенческий билет' }).click();
  await dialog.getByRole('button', { name: 'Подтвердить принадлежность' }).click();
  await expect(page.getByText('Подтверждено', { exact: true })).toBeVisible();
  await page.getByRole('button', { name: 'Отозвать подтверждение' }).click();
  await dialog.getByLabel('Причина отзыва').fill('Студент выехал');
  await dialog.getByRole('button', { name: 'Отозвать подтверждение' }).click();
  await expect(page.getByText('Отозвано', { exact: true })).toBeVisible();
  expect(new Set(mutationKeys.values()).size).toBe(4);
});
