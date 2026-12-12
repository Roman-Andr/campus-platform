import { useQuery } from '@tanstack/react-query';

export function useEvidenceQuery<T>(
  queryKey: readonly [string, string],
  read: (signal: AbortSignal) => Promise<T>,
) {
  return useQuery({ queryKey, queryFn: ({ signal }) => read(signal), gcTime: 0, retry: false });
}
