import { ClientUpdateNotice } from './ClientUpdateNotice';
import MonitorHeartIcon from '@mui/icons-material/MonitorHeart';
import { useEffect, useRef, type ReactNode } from 'react';
import { useQueryClient } from '@tanstack/react-query';
import { useLocation } from 'react-router-dom';
import { authProvider, panelAuth } from '../providers';
import { Layout as RaLayout, Menu as RaMenu, useLogout } from 'react-admin';

const Menu = () => (
  <RaMenu>
    <RaMenu.DashboardItem />
    <RaMenu.ResourceItems />
    <RaMenu.Item
      to="/api-status"
      primaryText="app.apiStatus.menu"
      leftIcon={<MonitorHeartIcon />}
    />
  </RaMenu>
);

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
    <RaLayout menu={Menu}>
      <ClientUpdateNotice />
      {children}
    </RaLayout>
  );
};
