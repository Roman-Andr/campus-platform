import { useQuery } from '@tanstack/react-query';
import { config } from '../config';
import { httpClient } from '../providers';
import type { components, operations } from './schema';

export type DashboardStatistics = components['schemas']['DashboardStatistics'];
export type DashboardFilters = NonNullable<operations['getAdminDashboard']['parameters']['query']>;

export function useDashboard(filters: DashboardFilters) {
  return useQuery({
    queryKey: ['admin-dashboard', filters],
    retry: false,
    gcTime: 0,
    queryFn: async ({ signal }) => {
      const params = new URLSearchParams();
      for (const [key, value] of Object.entries(filters)) {
        if (value) params.set(key, value);
      }
      const query = params.size ? `?${params.toString()}` : '';
      const { json } = await httpClient(`${config.apiUrl}/admin/dashboard${query}`, { signal });
      return json as DashboardStatistics;
    },
  });
}
