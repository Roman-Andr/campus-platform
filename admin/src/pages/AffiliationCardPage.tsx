import {
  Alert,
  Button,
  Dialog,
  DialogActions,
  DialogContent,
  DialogTitle,
  MenuItem,
  Paper,
  Stack,
  TextField,
  Typography,
} from '@mui/material';
import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query';
import { type SubmitEvent, useState } from 'react';
import { HttpError, Title, useLocaleState, useTranslate } from 'react-admin';
import { useNavigate, useParams } from 'react-router-dom';
import {
  type AdminAffiliationDetails,
  type AffiliationDocument,
  confirmAffiliation,
  getAffiliationCard,
  revokeAffiliation,
} from '../api/affiliations';

type ClaimAction = 'confirm' | 'revoke';

function ProofDialog({
  user,
  claim,
  action,
  close,
}: {
  user: string;
  claim: AdminAffiliationDetails;
  action: ClaimAction;
  close: () => void;
}) {
  const t = useTranslate();
  const queryClient = useQueryClient();
  const [document, setDocument] = useState<AffiliationDocument | ''>('');
  const [reason, setReason] = useState('');
  const mutation = useMutation({
    mutationFn: async () => {
      if (action === 'confirm' && document) {
        await confirmAffiliation(user, claim.claim_id, { document_type: document });
      }
      if (action === 'revoke' && reason.trim()) {
        await revokeAffiliation(user, claim.claim_id, { reason: reason.trim() });
      }
    },
    onSettled: () => queryClient.invalidateQueries({ queryKey: ['affiliation-card', user] }),
    onSuccess: close,
  });
  const save = (event: SubmitEvent) => {
    event.preventDefault();
    if (action === 'confirm' ? document : reason.trim()) mutation.mutate();
  };
  return (
    <Dialog open onClose={mutation.isPending ? undefined : close}>
      <Stack component="form" onSubmit={save}>
        <DialogTitle>{t(`app.affiliations.${action}`)}</DialogTitle>
        <DialogContent>
          <Stack spacing={2} sx={{ pt: 1, minWidth: 280 }}>
            {action === 'confirm' ? (
              <TextField
                select
                id="affiliation-document"
                required
                label={t('app.affiliations.document')}
                value={document}
                onChange={(event) => {
                  setDocument(event.target.value as AffiliationDocument);
                }}
              >
                <MenuItem value="student_id">{t('app.affiliations.documents.student_id')}</MenuItem>
                <MenuItem value="pass">{t('app.affiliations.documents.pass')}</MenuItem>
              </TextField>
            ) : (
              <TextField
                id="affiliation-reason"
                label={t('app.affiliations.reason')}
                required
                multiline
                value={reason}
                onChange={(event) => {
                  setReason(event.target.value);
                }}
              />
            )}
            {mutation.error && (
              <Alert severity="error">
                {mutation.error instanceof HttpError
                  ? mutation.error.message
                  : t('app.affiliations.loadError')}
              </Alert>
            )}
          </Stack>
        </DialogContent>
        <DialogActions>
          <Button disabled={mutation.isPending} onClick={close}>
            {t('ra.action.cancel')}
          </Button>
          <Button
            type="submit"
            disabled={mutation.isPending || !(action === 'confirm' ? document : reason.trim())}
          >
            {t(`app.affiliations.${action}`)}
          </Button>
        </DialogActions>
      </Stack>
    </Dialog>
  );
}

export function UserAffiliations({ userId }: { userId: string }) {
  const t = useTranslate();
  const [locale] = useLocaleState();
  const [operation, setOperation] = useState<{
    claim: AdminAffiliationDetails;
    action: ClaimAction;
  }>();
  const card = useQuery({
    queryKey: ['affiliation-card', userId, locale],
    queryFn: ({ signal }) => getAffiliationCard(userId, signal),
    retry: false,
  });
  if (card.error)
    return (
      <Alert severity="error">
        {card.error instanceof HttpError ? card.error.message : t('app.affiliations.loadError')}
      </Alert>
    );
  if (!card.data) return <Typography>{t('ra.message.loading')}</Typography>;

  const expiry = new Intl.DateTimeFormat(locale, {
    dateStyle: 'medium',
    timeStyle: 'short',
    timeZone: 'UTC',
  });
  return (
    <Stack spacing={2}>
      <Typography variant="h6" component="h2">
        {card.data.first_name} {card.data.last_name}
      </Typography>
      {(['dormitory', 'faculty'] as const).map((kind) => {
        const claim = card.data.affiliations.find((item) => item.kind === kind);
        return (
          <Stack component={Paper} key={kind} variant="outlined" spacing={1} sx={{ p: 2 }}>
            <Typography variant="subtitle1">
              {t(`app.affiliations.kind.${kind}`)}
              {claim && ` · ${claim.area_name}`}
            </Typography>
            <Typography>{t(`app.affiliations.state.${claim?.state ?? 'unspecified'}`)}</Typography>
            {claim?.channel && (
              <Typography>{t(`app.affiliations.channel.${claim.channel}`)}</Typography>
            )}
            {claim?.expires_at && (
              <Typography>
                {t('app.affiliations.expires', { date: expiry.format(new Date(claim.expires_at)) })}
              </Typography>
            )}
            <Stack direction="row" spacing={1}>
              {claim?.can_confirm && (
                <Button
                  onClick={() => {
                    setOperation({ claim, action: 'confirm' });
                  }}
                >
                  {t('app.affiliations.confirm')}
                </Button>
              )}
              {claim?.can_revoke && (
                <Button
                  onClick={() => {
                    setOperation({ claim, action: 'revoke' });
                  }}
                >
                  {t('app.affiliations.revoke')}
                </Button>
              )}
            </Stack>
          </Stack>
        );
      })}
      {operation && (
        <ProofDialog
          user={userId}
          {...operation}
          close={() => {
            setOperation(undefined);
          }}
        />
      )}
    </Stack>
  );
}

const USER_ID = /^[\da-f]{8}-[\da-f]{4}-[\da-f]{4}-[\da-f]{4}-[\da-f]{12}$/i;

export function AffiliationCardPage() {
  const t = useTranslate();
  const { userId } = useParams();
  const [input, setInput] = useState('');
  const navigate = useNavigate();
  const open = (event: SubmitEvent) => {
    event.preventDefault();
    if (USER_ID.test(input.trim())) void navigate(`/affiliation-cards/${input.trim()}`);
  };
  return (
    <Stack spacing={3} sx={{ maxWidth: 720, py: 2 }}>
      <Title title="app.affiliations.title" />
      <Typography variant="h5" component="h1">
        {t('app.affiliations.title')}
      </Typography>
      <Stack component="form" direction={{ sm: 'row' }} spacing={2} onSubmit={open}>
        <TextField
          id="affiliation-user"
          label={t('app.affiliations.userId')}
          value={input}
          onChange={(event) => {
            setInput(event.target.value);
          }}
        />
        <Button type="submit" variant="contained" disabled={!USER_ID.test(input.trim())}>
          {t('app.affiliations.open')}
        </Button>
      </Stack>
      {userId && <UserAffiliations key={userId} userId={userId} />}
    </Stack>
  );
}
