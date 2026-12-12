import { Stack, Typography } from '@mui/material';
import type { ReactNode } from 'react';
import { CaseTime } from './caseFields';

export function EvidenceText({ children }: { children: string }) {
  return (
    <Typography sx={{ whiteSpace: 'pre-wrap', overflowWrap: 'anywhere' }}>{children}</Typography>
  );
}

export function EvidenceHistory<Version extends { replaced_at: string; body: string }>({
  versions,
  title,
  attachments,
}: {
  versions: Version[];
  title?: (version: Version) => string | null | undefined;
  attachments?: (version: Version) => ReactNode;
}) {
  return versions.map((version, index) => {
    const name = title?.(version);
    return (
      <Stack key={`${version.replaced_at}:${String(index)}`} spacing={1} sx={{ pl: 2 }}>
        <Typography variant="caption">
          <CaseTime iso={version.replaced_at} />
        </Typography>
        {name && <Typography variant="subtitle2">{name}</Typography>}
        <EvidenceText>{version.body}</EvidenceText>
        {attachments?.(version)}
      </Stack>
    );
  });
}
