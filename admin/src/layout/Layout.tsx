import ForumIcon from '@mui/icons-material/Forum';
import GroupsIcon from '@mui/icons-material/Groups';
import PsychologyIcon from '@mui/icons-material/Psychology';
import PeopleIcon from '@mui/icons-material/People';
import LibraryBooksIcon from '@mui/icons-material/LibraryBooks';
import GavelIcon from '@mui/icons-material/Gavel';
import PolicyIcon from '@mui/icons-material/Policy';
import EventAvailableIcon from '@mui/icons-material/EventAvailable';
import FlagIcon from '@mui/icons-material/Flag';
import CampaignIcon from '@mui/icons-material/Campaign';
import { ClientUpdateNotice } from './ClientUpdateNotice';
import { ErrorScreen } from './AppErrorBoundary';
import FactCheckIcon from '@mui/icons-material/FactCheck';
import UploadFileIcon from '@mui/icons-material/UploadFile';
import MonitorHeartIcon from '@mui/icons-material/MonitorHeart';
import HistoryIcon from '@mui/icons-material/History';
import { useEffect, useRef, type ReactNode } from 'react';
import { useQueryClient } from '@tanstack/react-query';
import { useLocation } from 'react-router-dom';
import { authProvider, panelAuth } from '../providers';
import { Layout as RaLayout, Menu as RaMenu, useLogout, usePermissions } from 'react-admin';

const Menu = () => {
  const { permissions } = usePermissions<string[]>();
  return (
    <RaMenu>
      {permissions?.includes('administrator') && (
        <RaMenu.DashboardItem primaryText="app.dashboard.title" />
      )}
      <RaMenu.ResourceItems />
      {permissions?.some((role) => role === 'moderator' || role === 'administrator') && (
        <RaMenu.Item
          to="/moderation-queue"
          primaryText="app.queue.title"
          leftIcon={<GavelIcon />}
        />
      )}
      {permissions?.some((role) => role === 'moderator' || role === 'administrator') && (
        <RaMenu.Item
          to="/community-pages"
          primaryText="app.communities.title"
          leftIcon={<GroupsIcon />}
        />
      )}
      {permissions?.length ? (
        <RaMenu.Item to="/forum" primaryText="app.forum.title" leftIcon={<ForumIcon />} />
      ) : null}
      {permissions?.includes('administrator') && (
        <>
          <RaMenu.Item
            to="/resources"
            primaryText="app.resources.title"
            leftIcon={<EventAvailableIcon />}
          />
          <RaMenu.Item to="/users" primaryText="app.users.title" leftIcon={<PeopleIcon />} />
          <RaMenu.Item
            to="/official-affiliation-lists"
            primaryText="app.officialLists.title"
            leftIcon={<UploadFileIcon />}
          />
          <RaMenu.Item
            to="/affiliation-cards"
            primaryText="app.affiliations.title"
            leftIcon={<FactCheckIcon />}
          />
          <RaMenu.Item
            to="/reference-data"
            primaryText="app.referenceData.title"
            leftIcon={<LibraryBooksIcon />}
          />
          <RaMenu.Item
            to="/campus-reference"
            primaryText="app.campusReference.title"
            leftIcon={<LibraryBooksIcon />}
          />
          <RaMenu.Item
            to="/ai-settings"
            primaryText="app.aiSettings.title"
            leftIcon={<PsychologyIcon />}
          />
          <RaMenu.Item to="/audit" primaryText="app.audit.title" leftIcon={<HistoryIcon />} />
          <RaMenu.Item
            to="/announcements"
            primaryText="app.announcements.title"
            leftIcon={<CampaignIcon />}
          />
          <RaMenu.Item
            to="/documents"
            primaryText="app.documents.title"
            leftIcon={<PolicyIcon />}
          />
          <RaMenu.Item
            to="/complaint-reasons"
            primaryText="app.reasons.title"
            leftIcon={<FlagIcon />}
          />
        </>
      )}
      <RaMenu.Item
        to="/api-status"
        primaryText="app.apiStatus.menu"
        leftIcon={<MonitorHeartIcon />}
      />
    </RaMenu>
  );
};

export const Layout = ({ children }: { children: ReactNode }) => {
  const logout = useLogout();
  const queries = useQueryClient();
  const { pathname } = useLocation();
  const previousPath = useRef(pathname);

  useEffect(
    () =>
      panelAuth.subscribe(
        () => void logout(),
        () => void queries.invalidateQueries({ queryKey: ['auth', 'getPermissions'] }),
      ),
    [logout, queries],
  );

  useEffect(() => {
    const recheck = () => void authProvider.checkAuth().catch(() => undefined);
    window.addEventListener('focus', recheck);
    if (previousPath.current !== pathname) {
      previousPath.current = pathname;
      recheck();
    }
    return () => {
      window.removeEventListener('focus', recheck);
    };
  }, [pathname]);

  return (
    <RaLayout menu={Menu} error={ErrorScreen}>
      <ClientUpdateNotice />
      {children}
    </RaLayout>
  );
};
