import assert from 'node:assert/strict';
import { createECDH, createHash, randomBytes } from 'node:crypto';

import { expect } from '@playwright/test';

const registration = '/api/v1/notifications/web-push/subscription';

export async function enableWebPush(page, origin, id, timeout) {
  const subscription = {
    endpoint: `https://fcm.googleapis.com/fcm/send/${id}`,
    keys: {
      p256dh: createECDH('prime256v1').generateKeys().toString('base64url'),
      auth: randomBytes(16).toString('base64url'),
    },
  };
  // Keep Chromium's permission and actual service worker. Replace only the
  // browser vendor's subscription service, which requires external credentials.
  await page.evaluate((subscription) => {
    let active = null;
    PushManager.prototype.getSubscription = async () => active;
    PushManager.prototype.subscribe = async ({ applicationServerKey }) => {
      active = {
        options: { applicationServerKey },
        toJSON: () => subscription,
      };
      return active;
    };
    window.campusPermissionRequests = [];
    const requestPermission = Notification.requestPermission.bind(Notification);
    Notification.requestPermission = () => {
      window.campusPermissionRequests.push(navigator.userActivation.isActive);
      return requestPermission();
    };
  }, subscription);
  await page.context().grantPermissions(['notifications'], { origin });
  await page.evaluate(() => {
    history.pushState(null, '', '/settings/notifications');
    window.dispatchEvent(new PopStateEvent('popstate'));
  });
  await expect(page).toHaveURL(origin + '/settings/notifications', { timeout });
  const enable = page.getByRole('button', { name: 'Enable on this browser' });
  await expect(enable).toBeVisible({ timeout });
  assert.deepEqual(await page.evaluate(() => window.campusPermissionRequests), []);
  const [registered] = await Promise.all([
    page.waitForResponse(
      (response) =>
        new URL(response.url()).pathname === registration && response.request().method() === 'PUT',
      { timeout },
    ),
    enable.click({ force: true }),
  ]);
  assert.equal(registered.status(), 204);
  assert.deepEqual(await page.evaluate(() => window.campusPermissionRequests), [true]);
  return subscription.endpoint;
}

export async function receiveWithTabClosed(tab, endpoint, reference, origin) {
  const context = tab.context();
  const worker = context
    .serviceWorkers()
    .find((candidate) => candidate.url() === `${origin}/campus-push-worker.js`);
  assert.ok(worker, 'The browser did not register the Campus Push worker');
  const binding = createHash('sha256').update(endpoint).digest('hex');
  await tab.close();
  assert.equal(context.pages().length, 0);

  // Inject a received push at the vendor boundary. The deployed service worker
  // must put a real notification in Chromium's notification store.
  const result = await worker.evaluate(
    async ({ endpoint, reference, binding }) => {
      self.registration.pushManager.getSubscription = async () => ({ endpoint });

      async function dispatch(event) {
        let task;
        event.waitUntil = (promise) => {
          task = promise;
        };
        self.dispatchEvent(event);
        await task;
      }

      await dispatch(new PushEvent('push', { data: JSON.stringify({ ...reference, binding }) }));
      const [notification] = await self.registration.getNotifications({ tag: reference.id });
      if (!notification) throw new Error('No notification with the Campus tab closed');
      const { body } = notification;

      // Synthetic clicks lack native user activation. Capture the requested
      // URL and open it in a real new page with the authenticated session.
      let destination;
      self.clients.openWindow = async (url) => {
        destination = url;
      };
      await dispatch(new NotificationEvent('notificationclick', { notification }));
      return { body, destination };
    },
    { endpoint, reference, binding },
  );

  assert.equal(result.body, 'You have a new notification.');
  const destination = new URL(result.destination);
  assert.equal(destination.origin, origin);
  assert.equal(destination.pathname, '/');
  assert.deepEqual(JSON.parse(destination.searchParams.get('campus-push')), reference);
  return destination;
}
