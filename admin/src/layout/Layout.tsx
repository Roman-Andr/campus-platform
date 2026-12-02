import { ClientUpdateNotice } from './ClientUpdateNotice';
import FactCheckIcon from '@mui/icons-material/FactCheck';
import UploadFileIcon from '@mui/icons-material/UploadFile';
import MonitorHeartIcon from '@mui/icons-material/MonitorHeart';
import type { ReactNode } from 'react';
import { Layout as RaLayout, Menu as RaMenu } from 'react-admin';

const Menu = () => (
  <RaMenu>
    <RaMenu.DashboardItem />
    <RaMenu.ResourceItems />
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
      to="/api-status"
      primaryText="app.apiStatus.menu"
      leftIcon={<MonitorHeartIcon />}
    />
  </RaMenu>
);

export const Layout = ({ children }: { children: ReactNode }) => (
  <RaLayout menu={Menu}>
    <ClientUpdateNotice />
    {children}
  </RaLayout>
);
