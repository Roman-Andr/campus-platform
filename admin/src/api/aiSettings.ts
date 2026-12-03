import { useQuery } from '@tanstack/react-query';
import { config } from '../config';
import { httpClient } from '../providers';
import type { components } from './schema';

export type AiPolicy = components['schemas']['AiPolicy'];
export type AiSettingsReport = components['schemas']['AiSettingsReport'];

const path = config.apiUrl + '/admin/ai/settings';
export const aiSettingsKey = ['admin-ai-settings'];

export const useAiSettings = () =>
  useQuery({
    queryKey: aiSettingsKey,
    retry: false,
    refetchOnWindowFocus: false,
    queryFn: async ({ signal }) => {
      const { json } = await httpClient(path, { signal });
      return json as AiSettingsReport;
    },
  });

export async function saveAiSettings(policy: AiPolicy, version: number, key: string) {
  await httpClient(path + '?version=' + String(version), {
    method: 'PUT',
    body: JSON.stringify(policy),
    headers: new Headers({ 'Idempotency-Key': key }),
  });
}
