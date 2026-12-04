import { useQuery } from '@tanstack/react-query';
import { config } from '../config';
import { httpClient } from '../providers';
import type { components, operations } from './schema';

export type DashboardStatistics = components['schemas']['DashboardStatistics'];
export type DashboardFilters = NonNullable<operations['getAdminDashboard']['parameters']['query']>;
export type DashboardReportName =
  operations['exportAdminDashboard']['parameters']['path']['report'];

function dashboardQuery(filters: DashboardFilters) {
  const params = new URLSearchParams();
  for (const [key, value] of Object.entries(filters)) {
    if (value) params.set(key, value);
  }
  return params.size ? `?${params.toString()}` : '';
}

export async function downloadDashboardReport(
  report: DashboardReportName,
  filters: DashboardFilters & Pick<DashboardStatistics, 'start' | 'end'>,
) {
  const { blob, headers } = await httpClient(
    `${config.apiUrl}/admin/dashboard/export/${report}${dashboardQuery(filters)}`,
    {
      responseType: 'blob',
      headers: new Headers({ Accept: 'text/csv, application/problem+json' }),
    },
  );
  if (!blob) throw new Error('Missing CSV response');
  const filename = headers
    .get('Content-Disposition')
    ?.match(/^attachment; filename="(campus-[a-z0-9-]+\.csv)"$/i)?.[1];
  const url = URL.createObjectURL(blob);
  const link = document.createElement('a');
  link.href = url;
  link.download = filename ?? `campus-${report}-${filters.start}-${filters.end}.csv`;
  link.click();
  // Let the browser start the download before releasing the in-memory file.
  window.setTimeout(() => {
    URL.revokeObjectURL(url);
  }, 0);
}

export function useDashboard(filters: DashboardFilters) {
  return useQuery({
    queryKey: ['admin-dashboard', filters],
    retry: false,
    gcTime: 0,
    queryFn: async ({ signal }) => {
      const { json } = await httpClient(
        `${config.apiUrl}/admin/dashboard${dashboardQuery(filters)}`,
        { signal },
      );
      return json as DashboardStatistics;
    },
  });
}
