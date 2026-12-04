import assert from 'node:assert/strict';
import { createHash, createECDH } from 'node:crypto';

import { chromium } from '@playwright/test';

const origin = 'https://localhost';
const endpoint = 'https://fcm.googleapis.com/fcm/send/ci-fixture';
const reference = { id: '01890a5d-ac96-774b-bcce-b302099a8061', sequence: 42 };
const binding = createHash('sha256').update(endpoint).digest('hex');
const vapid = createECDH('prime256v1').generateKeys().toString('base64url');
const browser = await chromium.launch();
try {
  const context = await browser.newContext({ ignoreHTTPSErrors: true, locale: 'en-US' });
  const tab = await context.newPage();
  const workerReady = context.waitForEvent(
    'serviceworker',
    (worker) => worker.url() === `${origin}/campus-push-worker.js`,
  );
  await tab.goto(origin);
  assert.equal(await tab.evaluate((key) => window.campusPush.prepare(key), vapid), null);
  assert.equal(await tab.evaluate(() => Notification.permission), 'default');
  const worker = await workerReady;
  await context.grantPermissions(['notifications'], { origin });
  await tab.close();
  assert.equal(context.pages().length, 0);

  // The push service and browser chrome are outside the test. Inject a
  // received push into the deployed worker and inspect Chromium's real
  // notification store after the tab has closed.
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
      if (!notification) throw new Error('No notification with the student tab closed');
      const { body } = notification;

      // A synthetic notificationclick has no browser user activation. Capture
      // the requested destination, then visit it in a real new page below.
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
  const opened = await context.newPage();
  await opened.goto(destination.href);
  const pending = await opened.evaluate(() => window.campusPush.takeOpen());
  assert.deepEqual(JSON.parse(pending), reference);
  assert.equal(new URL(opened.url()).searchParams.has('campus-push'), false);
  console.log(
    'Chromium handled a PushEvent with the Campus tab closed and resolved the cold-start reference under Caddy CSP.',
  );
} finally {
  await browser.close();
}
