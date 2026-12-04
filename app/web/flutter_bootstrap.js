{{flutter_js}}
{{flutter_build_config}}

async function prepareTelegram() {
  const fragment = new URLSearchParams(location.hash.slice(1));
  const launch = fragment.has('tgWebAppData') || fragment.has('tgWebAppVersion');
  const marker = 'campus.telegramMiniApp';
  let reopening = false;
  try {
    reopening = sessionStorage.getItem(marker) === '1';
  } catch {
    // Some WebViews disable session storage.
  }
  if (!launch && !reopening) return;

  await new Promise((resolve) => {
    const sdk = document.createElement('script');
    sdk.src = 'https://telegram.org/js/telegram-web-app.js?65';
    const done = () => {
      clearTimeout(timeout);
      resolve();
    };
    const timeout = setTimeout(() => {
      sdk.remove();
      resolve();
    }, 4000);
    sdk.onload = done;
    sdk.onerror = done;
    document.head.append(sdk);
  });

  if (launch) {
    // Give the SDK the original fragment, then clear it before GoRouter
    // interprets it as a route. The SDK handles its own launch state.
    history.replaceState(history.state, '', location.pathname + location.search);
  }
  try {
    if (window.Telegram?.WebApp?.initData) sessionStorage.setItem(marker, '1');
    else sessionStorage.removeItem(marker);
  } catch {
    // A fresh launch still works entirely in memory.
  }
}

prepareTelegram().finally(() => {
  // Keep bookmarks from builds that used hash-based routing.
  if (location.pathname === '/' && location.hash.startsWith('#/')) {
    const previousRoute = new URL(location.hash.slice(1), location.origin);
    if (previousRoute.origin === location.origin) {
      history.replaceState(history.state, '', previousRoute);
    }
  }
  _flutter.loader.load();
});
