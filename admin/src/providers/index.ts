import { config } from '../config';
import { i18nProvider } from '../i18n';
import { createPanelAuth } from './authProvider';
import { createDataProvider } from './dataProvider';

export const panelAuth = createPanelAuth({
  apiUrl: config.apiUrl,
  getLocale: () => i18nProvider.getLocale(),
  ...config.panelSession,
});
export const { authProvider, httpClient } = panelAuth;
export const dataProvider = createDataProvider({ apiUrl: config.apiUrl, httpClient });
