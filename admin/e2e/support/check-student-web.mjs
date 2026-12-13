import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { appendFileSync, readFileSync } from 'node:fs';

import { chromium, expect, firefox } from '@playwright/test';

import { enableWebPush, receiveWithTabClosed } from './check-web-push.mjs';

const origin = new URL(process.env.CAMPUS_WEB_ORIGIN || 'https://localhost').origin;
const composeOverride = process.env.CAMPUS_CI_WEB_COMPOSE_OVERRIDE;
const cookieName = '__Secure-campus-web-refresh';
const browserOptions = {
  ignoreHTTPSErrors: true,
  locale: 'en-US',
  viewport: { width: 1280, height: 960 },
  reducedMotion: 'reduce',
};
const timeout = 45_000;
const feedPath = '/api/v1/listings';

function fixture(...args) {
  const result = execFileSync('docker', [
    'compose',
    '--env-file',
    '.env.example',
    '-f',
    'compose.yaml',
    ...(composeOverride ? ['-f', composeOverride] : []),
    'exec',
    '-T',
    'api',
    'python',
    '/tmp/student-scenario.py',
    ...args,
  ]);
  return JSON.parse(result.toString());
}

function watchPolicy(page) {
  const failures = [];
  page.on('pageerror', (error) => failures.push(error.message));
  page.on('console', (message) => {
    if (
      message.text().startsWith('CSP ') ||
      (message.type() === 'error' && message.text().includes('Content Security Policy'))
    ) {
      failures.push(message.text());
    }
  });
  return page
    .addInitScript(() => {
      window.addEventListener('securitypolicyviolation', (event) => {
        console.error(`CSP ${event.violatedDirective}: ${event.blockedURI}`);
      });
    })
    .then(() => () => assert.deepEqual(failures, [], 'Browser or CSP errors'));
}

async function enableSemantics(page) {
  await page.locator('flt-semantics-placeholder').evaluate((element) => element.click(), null, {
    timeout,
  });
}

function semanticsText(page, text) {
  return page.getByText(text).or(page.getByLabel(text)).first();
}

function getCode(page) {
  return page.getByRole('button', { name: 'Get code', exact: true });
}

async function apiResponse(page, path, method = 'POST') {
  try {
    return await page.waitForResponse(
      (response) =>
        new URL(response.url()).pathname === path && response.request().method() === method,
      { timeout },
    );
  } catch (error) {
    throw new Error(`No ${method} ${path} response`, { cause: error });
  }
}

async function openRoute(page, route) {
  await page.evaluate((path) => {
    history.pushState(null, '', path);
    window.dispatchEvent(new PopStateEvent('popstate'));
  }, route);
}

async function cookies(context) {
  return (await context.cookies()).filter((cookie) => cookie.name === cookieName);
}

async function assertCredentials(response, page, cookie) {
  assert.equal(response.status(), 200);
  const body = await response.json();
  assert.equal(typeof body.access_token, 'string');
  assert.ok(!('refresh_token' in body));
  assert.equal(await response.request().headerValue('origin'), origin);
  assert.ok(await response.request().headerValue('idempotency-key'));
  assert.ok(!(await response.request().headerValue('authorization')));
  const request = response.request().postDataJSON();
  assert.ok(typeof request.device_id === 'string' && !('refresh_token' in request));
  const storage = await page.evaluate(() =>
    JSON.stringify({
      local: { ...localStorage },
      session: { ...sessionStorage },
      cookie: document.cookie,
    }),
  );
  assert.ok(!storage.includes(cookie.value), 'Refresh credential is visible to JavaScript');
  assert.ok(!storage.includes(body.access_token), 'Access credential was persisted');
  assert.ok(!storage.includes('auth.refresh_token'), 'Legacy refresh storage remains');
}

async function signIn(page, data, fromSharedLink) {
  const listingPath = `/listings/${data.listing_id}`;
  const listingApiPath = `/api/v1${listingPath}`;
  const requests = [];
  const record = (request) => {
    if (new URL(request.url()).pathname === listingApiPath) requests.push(request);
  };
  page.on('request', record);
  await page.goto(origin + (fromSharedLink ? listingPath : '/'), {
    waitUntil: 'domcontentloaded',
  });
  if (fromSharedLink) await page.waitForURL(origin + '/sign-in', { timeout });
  await enableSemantics(page);
  await expect(getCode(page)).toBeEnabled({ timeout });
  assert.deepEqual(requests, [], 'Signed-out listing data was requested');
  await expect(semanticsText(page, data.listing)).toHaveCount(0);
  page.off('request', record);
  await page.getByRole('textbox').first().click({ force: true, timeout });
  const email = page.locator('flutter-view input[name="email"]:focus');
  await email.waitFor({ state: 'attached', timeout });
  await email.pressSequentially(data.email, { delay: 20, timeout });
  const [delivery] = await Promise.all([
    apiResponse(page, '/api/v1/auth/sign-in-codes'),
    getCode(page).click({ force: true }),
  ]);
  assert.equal(delivery.status(), 202);
  assert.equal(delivery.request().postDataJSON().email, data.email);
  await delivery.finished();

  const code = fixture('mail', data.email);
  await expect(semanticsText(page, 'Code from the e-mail')).toBeVisible({ timeout });
  assert.match(code, /^\d{6}$/, 'Fixture did not return a six-digit code');
  // The code screen autofocuses its editor. Fill Flutter's actual browser
  // input so the framework receives the six digits as one input event.
  const editor = page.locator('flutter-view input:focus');
  await editor.waitFor({ state: 'attached', timeout });
  const [response] = await Promise.all([
    apiResponse(page, '/api/v1/auth/web/sign-in'),
    page.keyboard.insertText(code),
  ]);
  assert.equal(response.status(), 200);
  await response.finished();
  return response;
}

function posterBudget() {
  const deadline = performance.now() + timeout;
  return () => {
    const milliseconds = Math.ceil(deadline - performance.now());
    if (milliseconds <= 0) throw new Error('Poster action exhausted its time budget');
    return milliseconds;
  };
}

async function posterStage(label, action, observe = async () => ({})) {
  const start = performance.now();
  try {
    await action();
  } catch (error) {
    const elapsedMs = Math.round(performance.now() - start);
    const observations = await observe().catch(() => ({}));
    throw new Error(
      `Poster smoke: ${label} failed after ${elapsedMs}ms ${JSON.stringify(observations)}`,
      { cause: error },
    );
  }
}

async function checkPoster(page, data) {
  const route = `/listings/${data.event_id}`;
  const share = page.getByRole('button', { name: 'Share', exact: true });
  const title = semanticsText(page, data.event_title);
  const poster = semanticsText(page, 'Poster QR code');
  await posterStage(
    'event readiness and Share',
    async () => {
      await openRoute(page, route);
      const action = posterBudget();
      await expect(page).toHaveURL(origin + route, { timeout: action() });
      // The preceding listing also has Share; wait for this seeded event first.
      await expect(title).toBeVisible({ timeout: action() });
      await share.click({ force: true, timeout: action() });
    },
    async () => ({
      onEventRoute: page.url() === origin + route,
      eventTitleVisible: await title.isVisible(),
      shareMatches: await share.count(),
    }),
  );
  await posterStage(
    'Poster QR code menu',
    () => poster.click({ force: true, timeout }),
    async () => ({ posterMatches: await poster.count(), shareMatches: await share.count() }),
  );
  for (const [label, file, signature] of [
    ['Save PNG', 'campus-poster.png', '89504e470d0a1a0a'],
    ['Save printable PDF', 'campus-poster.pdf', '255044462d'],
  ]) {
    const save = page.getByRole('button', { name: label, exact: true });
    const remaining = posterBudget();
    let saveReady = false;
    let downloadReceived = false;
    await posterStage(
      label,
      async () => {
        // Both controls are disabled while the previous export is still busy.
        await expect(save).toBeEnabled({ timeout: remaining() });
        saveReady = true;
        const [download] = await Promise.all([
          page.waitForEvent('download', { timeout: remaining() }),
          save.click({ force: true, timeout: remaining() }),
        ]);
        downloadReceived = true;
        assert.equal(download.suggestedFilename(), file);
        assert.ok(
          readFileSync(await download.path())
            .toString('hex')
            .startsWith(signature),
        );
      },
      async () => ({
        saveReady,
        downloadReceived,
        saveMatches: await save.count(),
        exportErrorVisible: await semanticsText(page, 'Could not export the poster').isVisible(),
        listingUnavailable: await semanticsText(page, 'The listing is unavailable.').isVisible(),
      }),
    );
  }
  await page.getByRole('button', { name: 'Close', exact: true }).click({ force: true, timeout });
}

async function runSession(browser, persistent) {
  const data = fixture('seed-web');
  const context = await browser.newContext(browserOptions);
  try {
    let page = await context.newPage();
    let assertPolicy = await watchPolicy(page);
    const initialListing = semanticsText(page, data.listing);
    const signedIn = await signIn(page, data, persistent).catch((error) => {
      assertPolicy();
      throw new Error(`Sign-in failed at ${page.url()}`, { cause: error });
    });
    // The Firefox automation API enumerates non-private cookies. Inspect
    // cookie attributes in regular contexts and exercise private cookies
    // through the requests the browser makes during reload and sign-out.
    let cookie;
    if (persistent) {
      await expect.poll(async () => (await cookies(context)).length, { timeout }).toBe(1);
      [cookie] = await cookies(context);
      assert.ok(cookie.httpOnly && cookie.secure);
      assert.equal(cookie.sameSite, 'Strict');
      assert.equal(cookie.path, '/api/v1/auth/web');
      assert.equal(cookie.domain, 'localhost');
      await assertCredentials(signedIn, page, cookie);
    }
    const listingPath = `/listings/${data.listing_id}`;
    if (!persistent) {
      await expect(initialListing).toBeVisible({ timeout });
      await openRoute(page, listingPath);
    }
    await expect(page).toHaveURL(origin + listingPath, { timeout });
    await expect(initialListing).toBeVisible({ timeout });
    if (persistent) await checkPoster(page, data);

    if (browser.browserType().name() === 'chromium') {
      await openRoute(page, '/');
      await expect(initialListing).toBeVisible({ timeout });
      const endpoint = await enableWebPush(page, origin, data.notification.id, timeout);
      const destination = await receiveWithTabClosed(page, endpoint, data.notification, origin);
      assertPolicy();
      page = await context.newPage();
      assertPolicy = await watchPolicy(page);
      await page.goto(destination.href, { waitUntil: 'domcontentloaded' });
      await enableSemantics(page);
      await expect(semanticsText(page, data.message)).toBeVisible({ timeout });
      assert.equal(new URL(page.url()).searchParams.has('campus-push'), false);
      [cookie] = await cookies(context);
      console.log('Chromium opened the authenticated chat from a closed-tab notification');
    }

    const listing = semanticsText(page, data.listing);
    await openRoute(page, `/chats/${data.chat}`);
    await expect(semanticsText(page, data.message)).toBeVisible({ timeout });

    // A shared link can land directly on the listing without opening its feed.
    await openRoute(page, '/');
    await expect(page.getByRole('heading', { name: 'Latest listings' })).toBeVisible({ timeout });
    await expect(listing).toBeVisible({ timeout });

    // Block only the live feed. The server still authenticates the reload,
    // so showing the same card now proves it was read from Drift.
    const feed = (url) => url.pathname === feedPath;
    await page.route(feed, (route) => route.abort('internetdisconnected'));
    const [response] = await Promise.all([
      apiResponse(page, '/api/v1/auth/web/refresh'),
      page.reload({ waitUntil: 'domcontentloaded' }),
    ]);
    await response.finished();
    await enableSemantics(page);
    assert.equal(response.status(), 200);
    if (persistent) {
      const [rotated] = await cookies(context);
      assert.ok(rotated?.value && rotated.value !== cookie.value, 'Cookie did not rotate');
      await assertCredentials(response, page, rotated);
      await expect(listing).toBeVisible({ timeout });
    } else {
      await expect(semanticsText(page, /Can't reach the server/)).toBeVisible({ timeout });
      await expect(listing).toHaveCount(0);
      await page.unroute(feed);
      const [retry] = await Promise.all([
        apiResponse(page, feedPath, 'GET'),
        page.reload({ waitUntil: 'domcontentloaded' }),
      ]);
      assert.equal(retry.status(), 200);
      await enableSemantics(page);
      await expect(listing).toBeVisible({ timeout });
    }

    await openRoute(page, '/settings');
    const signOut = page.getByRole('button', { name: 'Sign out', exact: true });
    await signOut.waitFor({ timeout });
    const [signedOut] = await Promise.all([
      apiResponse(page, '/api/v1/auth/web/sign-out'),
      signOut.click({ force: true }),
    ]);
    assert.equal(signedOut.status(), 204);
    await expect(getCode(page)).toBeEnabled({ timeout });
    if (persistent) assert.equal((await cookies(context)).length, 0);

    const [signedOutRefresh] = await Promise.all([
      apiResponse(page, '/api/v1/auth/web/refresh'),
      page.reload({ waitUntil: 'domcontentloaded' }),
    ]);
    assert.equal(signedOutRefresh.status(), 401);
    await enableSemantics(page);
    await expect(getCode(page)).toBeEnabled({ timeout });
    assertPolicy();
    console.log(
      `${browser.browserType().name()} passed cookie, feed, chat and CSP checks${persistent ? ' plus shared links and poster downloads' : ''} (${persistent ? 'persistent' : 'storage disabled'})`,
    );
  } finally {
    await context.close();
  }
}

async function measureStartup(browser) {
  const context = await browser.newContext({ ...browserOptions, ignoreHTTPSErrors: false });
  try {
    const page = await context.newPage();
    const session = await context.newCDPSession(page);
    await session.send('Network.enable');
    await session.send('Network.emulateNetworkConditions', {
      offline: false,
      latency: 0,
      downloadThroughput: 1_250_000,
      uploadThroughput: 1_250_000,
      connectionType: 'ethernet',
    });

    async function timeInteractive(navigate) {
      await navigate();
      await enableSemantics(page);
      await expect(getCode(page)).toBeEnabled({ timeout });
      return page.evaluate(() => {
        const resources = performance.getEntriesByType('resource');
        return {
          elapsed: Math.round(performance.now()),
          bytes: resources.reduce((total, resource) => total + resource.transferSize, 0),
          cached: resources.filter(
            (resource) => resource.transferSize === 0 && resource.decodedBodySize > 0,
          ).length,
        };
      });
    }

    const cold = await timeInteractive(() => page.goto(origin, { waitUntil: 'commit' }));
    const warm = await timeInteractive(() => page.reload({ waitUntil: 'commit' }));
    const result = [
      '### Student web startup at 10 Mbit/s',
      '',
      'Chrome, navigation start to the enabled Get code button.',
      'Fresh browser context for cold startup, normal reload for warm startup.',
      '',
      '| Run | Measured | Budget | Result | Resource bytes over network | Cached resources |',
      '| --- | ---: | ---: | --- | ---: | ---: |',
      `| Cold | ${cold.elapsed} ms | 5000 ms | ${cold.elapsed <= 5000 ? 'Met' : 'Exceeded'} | ${cold.bytes} | ${cold.cached} |`,
      `| Warm | ${warm.elapsed} ms | 2000 ms | ${warm.elapsed <= 2000 ? 'Met' : 'Exceeded'} | ${warm.bytes} | ${warm.cached} |`,
      '',
    ].join('\n');
    console.log(result);
    if (process.env.GITHUB_STEP_SUMMARY) appendFileSync(process.env.GITHUB_STEP_SUMMARY, result);
    assert.ok(warm.cached > 0, 'Warm startup did not use the HTTP cache');
  } finally {
    await context.close();
  }
}

const chrome = await chromium.launch({ channel: 'chrome' });
try {
  await measureStartup(chrome);
  await runSession(chrome, true);
} finally {
  await chrome.close();
}

for (const persistent of [true, false]) {
  const browser = await firefox.launch({
    firefoxUserPrefs: persistent
      ? {}
      : {
          'browser.privatebrowsing.autostart': true,
          'dom.indexedDB.privateBrowsing.enabled': false,
          'dom.fs.enabled': false,
        },
  });
  try {
    await runSession(browser, persistent);
  } finally {
    await browser.close();
  }
}
