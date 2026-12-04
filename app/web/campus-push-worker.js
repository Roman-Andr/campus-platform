const app = new URL('../', self.registration.scope);
const localized = {
  en: ['Campus', 'You have a new notification.'],
  ru: ['Кампус', 'У вас новое уведомление.'],
};

self.addEventListener('install', (event) => event.waitUntil(self.skipWaiting()));

function reference(data) {
  if (!/^[\da-f]{8}-(?:[\da-f]{4}-){3}[\da-f]{12}$/i.test(data?.id) ||
      !Number.isSafeInteger(data.sequence) || data.sequence < 1) return null;
  return JSON.stringify({ id: data.id, sequence: data.sequence });
}

async function showPush(event) {
  const data = event.data?.json();
  const target = reference(data);
  if (!target) return;
  const subscription = await self.registration.pushManager.getSubscription();
  if (!subscription) return;
  const digest = await crypto.subtle.digest(
    'SHA-256', new TextEncoder().encode(subscription.endpoint),
  );
  const binding = Array.from(new Uint8Array(digest), (n) => n.toString(16).padStart(2, '0')).join('');
  if (binding !== data.binding) return;

  const code = self.navigator.language?.split('-')[0] === 'ru' ? 'ru' : 'en';
  const [title, generic] = localized[code];
  const body = typeof data.text?.[code] === 'string' ? data.text[code] : generic;
  await self.registration.showNotification(title, {
    body,
    data: target,
    icon: new URL('icons/Icon-192.png', app).href,
    tag: data.id,
  });
}

self.addEventListener('push', (event) => event.waitUntil(showPush(event)));

self.addEventListener('notificationclick', (event) => {
  event.notification.close();
  if (typeof event.notification.data !== 'string') return;
  event.waitUntil((async () => {
    // The notification only carries an inbox reference. Flutter checks it
    // against the signed-in user's inbox before opening the object.
    const target = new URL(app);
    target.searchParams.set('campus-push', event.notification.data);
    const windows = await self.clients.matchAll({ type: 'window', includeUncontrolled: true });
    const client = windows.find((candidate) => new URL(candidate.url).pathname === app.pathname);
    if (client) {
      client.postMessage({ type: 'campus-push-open', reference: event.notification.data });
      await client.focus();
    } else {
      await self.clients.openWindow(target.href);
    }
  })());
});
