import { HttpError } from 'react-admin';
import type { AreaKind } from '../../api/affiliations';

export const scopeKinds = ['dormitory', 'faculty'] as const satisfies readonly AreaKind[];
export type ScopeNames = Record<AreaKind, Record<string, string>>;

export function refreshAfterRejection(error: Error, refresh: () => Promise<void>) {
  if (
    error instanceof HttpError &&
    typeof error.status === 'number' &&
    [403, 404, 409, 422].includes(error.status)
  ) {
    return refresh();
  }
}
