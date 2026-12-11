import { LinearProgress } from '@mui/material';
import { useEffect, useState } from 'react';
import { Admin, CustomRoutes } from 'react-admin';
import { HashRouter, Navigate, Route, useLocation } from 'react-router-dom';
import { i18nProvider } from './i18n';
import { AiSettingsPage } from './pages/AiSettingsPage';
import { CampusReferencePage } from './pages/CampusReferencePage';
import { Layout } from './layout/Layout';
import { ErrorScreen } from './layout/AppErrorBoundary';
import { AffiliationCardPage } from './pages/AffiliationCardPage';
import { AuditLogPage } from './pages/AuditLogPage';
import { OfficialListsPage } from './pages/OfficialListsPage';
import { ApiStatusPage } from './pages/ApiStatusPage';
import { AnnouncementsPage } from './pages/announcements/AnnouncementsPage';
import { ForumPage } from './pages/ForumPage';
import { CommunitiesPage } from './pages/CommunitiesPage';
import { Dashboard } from './pages/Dashboard';
import { ComplaintReasonsPage } from './pages/moderation/ComplaintReasonsPage';
import { ModerationQueueRoute, queueRoute } from './pages/moderation/QueuePage';
import { DocumentsPage } from './pages/moderation/DocumentsPage';
import { AdministratorOnly } from './pages/moderation/shared';
import { UsersPage } from './pages/users/UsersPage';
import { ReferenceDataPage } from './pages/reference-data/ReferenceDataPage';
import { ResourcesPage } from './pages/resources/ResourcesPage';
import { LoginPage } from './pages/LoginPage';
import { authProvider, dataProvider, httpClient, panelAuth } from './providers';

const Panel = () => {
  const { pathname, search } = useLocation();
  // An anonymous deep link goes straight to login without starting react-admin logout.
  if (pathname !== '/login' && !panelAuth.isSignedIn()) {
    return <Navigate to="/login" replace state={{ nextPathname: pathname, nextSearch: search }} />;
  }
  if (pathname === '/' && !panelAuth.getPermissions().includes('administrator')) {
    return <Navigate to={queueRoute} replace />;
  }

  return (
    <Admin
      disableTelemetry
      title="app.title"
      dataProvider={dataProvider}
      authProvider={authProvider}
      i18nProvider={i18nProvider}
      loginPage={LoginPage}
      dashboard={Dashboard}
      layout={Layout}
      error={ErrorScreen}
      requireAuth
    >
      <CustomRoutes>
        <Route path="/users/:userId?" element={<UsersPage />} />
        <Route path="/official-affiliation-lists/:uploadId?" element={<OfficialListsPage />} />
        <Route path="/affiliation-cards/:userId?" element={<AffiliationCardPage />} />
        <Route path="/forum" element={<ForumPage />} />
        <Route path="/community-pages" element={<CommunitiesPage />} />
        <Route path="/announcements/:announcementId?" element={<AnnouncementsPage />} />
        <Route path={`${queueRoute}/:kind?/:caseId?`} element={<ModerationQueueRoute />} />
        <Route path="/audit" element={<AuditLogPage />} />
        <Route
          path="/campus-reference"
          element={
            <AdministratorOnly>
              <CampusReferencePage />
            </AdministratorOnly>
          }
        />
        <Route
          path="/ai-settings"
          element={
            <AdministratorOnly>
              <AiSettingsPage />
            </AdministratorOnly>
          }
        />
        <Route
          path="/documents/:documentId?"
          element={
            <AdministratorOnly>
              <DocumentsPage />
            </AdministratorOnly>
          }
        />
        <Route
          path="/complaint-reasons/:reasonId?"
          element={
            <AdministratorOnly>
              <ComplaintReasonsPage />
            </AdministratorOnly>
          }
        />
        <Route
          path="/reference-data/:kind?/:entryId?"
          element={
            <AdministratorOnly>
              <ReferenceDataPage />
            </AdministratorOnly>
          }
        />
        <Route
          path="/resources"
          element={
            <AdministratorOnly>
              <ResourcesPage />
            </AdministratorOnly>
          }
        />
        <Route path="/api-status" element={<ApiStatusPage httpClient={httpClient} />} />
      </CustomRoutes>
    </Admin>
  );
};

export const App = () => {
  const [restored, setRestored] = useState(false);
  useEffect(() => {
    let active = true;
    const stop = panelAuth.syncLogout();
    void panelAuth.restore().then(() => {
      if (active) setRestored(true);
    });
    return () => {
      active = false;
      stop();
    };
  }, []);
  if (!restored) return <LinearProgress />;
  return (
    <HashRouter>
      <Panel />
    </HashRouter>
  );
};
