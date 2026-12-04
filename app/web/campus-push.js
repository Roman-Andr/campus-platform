// Loaded before Flutter so a notification click survives app initialization.
(() => {
  const parameter = 'campus-push';
  const url = new URL(location.href);
  let pending = url.searchParams.get(parameter);
  if (pending !== null) {
    url.searchParams.delete(parameter);
    history.replaceState(history.state, '', url);
  }

  if (!('serviceWorker' in navigator && 'PushManager' in window &&
        'Notification' in window)) return;

  const worker = new URL('campus-push-worker.js', document.baseURI);
  navigator.serviceWorker.addEventListener('message', (event) => {
    if (event.source?.scriptURL !== worker.href ||
        event.data?.type !== 'campus-push-open') return;
    pending = event.data.reference;
    window.dispatchEvent(new Event('campus-push-open'));
  });

  // A private worker scope keeps Flutter's asset worker independent.
  let registration;
  function register() {
    registration ??= navigator.serviceWorker.register(worker, {
      scope: new URL('campus-push/', document.baseURI).href,
    }).then(async (entry) => {
      if (entry.active?.state === 'activated') return entry;
      const installing = entry.installing ?? entry.waiting ?? entry.active;
      await new Promise((resolve, reject) => {
        function check() {
          if (installing.state === 'activated' || installing.state === 'redundant') {
            installing.removeEventListener('statechange', check);
            if (installing.state === 'activated') resolve();
            else reject(new Error('Push worker did not activate'));
          }
        }
        installing.addEventListener('statechange', check);
        check();
      });
      return entry;
    }).catch((error) => {
      registration = undefined;
      throw error;
    });
    return registration;
  }

  function keyBytes(key) {
    return Uint8Array.from(atob(key.replace(/-/g, '+').replace(/_/g, '/')),
      (character) => character.charCodeAt(0));
  }

  function serialize(subscription) {
    if (!subscription) return null;
    const { endpoint, keys } = subscription.toJSON();
    return JSON.stringify({ endpoint, p256dh: keys.p256dh, auth: keys.auth });
  }

  function matchesKey(subscription, key) {
    const existing = subscription.options.applicationServerKey;
    return existing && new Uint8Array(existing).toString() === keyBytes(key).toString();
  }

  window.campusPush = {
    permission: () => Notification.permission,
    prepare: async (key) => {
      const entry = await register();
      const subscription = await entry.pushManager.getSubscription();
      return subscription && matchesKey(subscription, key)
        && Notification.permission === 'granted' ? serialize(subscription) : null;
    },
    enable: async (key) => {
      // Permission must be the first operation in the trusted click handler.
      if (await Notification.requestPermission() !== 'granted') return null;
      const entry = await register();
      let subscription = await entry.pushManager.getSubscription();
      if (subscription && !matchesKey(subscription, key)) {
        await subscription.unsubscribe();
        subscription = null;
      }
      subscription ??= await entry.pushManager.subscribe({
        userVisibleOnly: true,
        applicationServerKey: keyBytes(key),
      });
      return serialize(subscription);
    },
    disable: async () => {
      // Signing out of an installation that never opted in needs no worker.
      const entry = await navigator.serviceWorker.getRegistration(
        new URL('campus-push/', document.baseURI).href,
      );
      if (entry?.scope !== new URL('campus-push/', document.baseURI).href) return;
      const subscription = await entry.pushManager.getSubscription();
      if (subscription) await subscription.unsubscribe();
      for (const notification of await entry.getNotifications()) notification.close();
    },
    takeOpen: () => {
      const reference = pending;
      pending = null;
      return reference;
    },
  };
})();
