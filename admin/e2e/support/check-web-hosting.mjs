import { chromium, firefox } from '@playwright/test';

for (const engine of [chromium, firefox]) {
  const browser = await engine.launch();
  try {
    for (const { url, ready } of [
      { url: 'https://localhost/', ready: 'flt-glass-pane' },
      { url: 'https://admin.localhost/', ready: 'input[type=email]' },
    ]) {
      const page = await browser.newPage({ ignoreHTTPSErrors: true });
      const errors = [];
      await page.addInitScript(() => {
        window.addEventListener('securitypolicyviolation', (violation) => {
          console.error(`CSP ${violation.violatedDirective}: ${violation.blockedURI}`);
        });
      });
      page.on('pageerror', (error) => errors.push(error.message));
      page.on('console', (message) => {
        if (message.text().startsWith('CSP ')) errors.push(message.text());
      });
      try {
        await page.goto(url);
        await page.locator(ready).waitFor({ state: 'attached', timeout: 60_000 });
      } catch (error) {
        errors.push(error.message);
      } finally {
        await page.close();
      }
      if (errors.length) {
        console.error(`${engine.name()} ${url}\n${errors.join('\n')}`);
        process.exitCode = 1;
        continue;
      }
      console.log(`${engine.name()} loaded ${url} under CSP`);
    }
  } finally {
    await browser.close();
  }
}
